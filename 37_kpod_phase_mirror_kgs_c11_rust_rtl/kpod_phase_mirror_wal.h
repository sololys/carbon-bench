#ifndef KPOD_PHASE_MIRROR_WAL_H
#define KPOD_PHASE_MIRROR_WAL_H

/* ============================================================================
 * CARBON 146 — kpod_phase_mirror_wal.h
 * Durable-First POSIX Witness WAL (0600, write + fsync + close < RAM < ACK, 0 malloc)
 * Null dobbelt-close, katalog-fsync og transaksjonsisolasjon under /dev/full.
 * ============================================================================ */

#if !defined(_POSIX_C_SOURCE) || _POSIX_C_SOURCE < 200809L
#undef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

#include "kpod_phase_mirror.h"

typedef struct {
    uint64_t chain_head_fnv64;
    uint32_t records_flushed;
} kpod_phase_mirror_wal_t;

static inline uint64_t kpod_wal_fnv1a64(uint64_t h, const uint8_t *buf, uint32_t len) {
    for (uint32_t i = 0u; i < len; ++i) {
        h ^= (uint64_t)buf[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static inline void kpod_wal_put_u32le(uint8_t *dst, uint32_t v) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline void kpod_wal_put_u64le(uint8_t *dst, uint64_t v) {
    for (uint32_t i = 0u; i < 8u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline bool kpod_wal_sync_parent_dir(const char *wal_path) {
    char dir_buf[512];
    size_t n = strlen(wal_path);
    if (n == 0u || n >= sizeof(dir_buf)) {
        return false;
    }
    memcpy(dir_buf, wal_path, n + 1u);
    char *slash = strrchr(dir_buf, '/');
    const char *dir_path = ".";
    if (slash == dir_buf) {
        dir_buf[1] = '\0';
        dir_path = dir_buf;
    } else if (slash != NULL) {
        *slash = '\0';
        dir_path = dir_buf;
    }
    if (strcmp(dir_path, "/dev") == 0) {
        return true;
    }
    int dfd = open(dir_path, O_RDONLY);
    if (dfd < 0) {
        return false;
    }
    int rc = fsync(dfd);
    int saved_err = errno;
    if (close(dfd) != 0) {
        return false;
    }
    if (rc != 0 && saved_err != EINVAL && saved_err != EROFS) {
        return false;
    }
    return true;
}

static inline bool kpod_wal_append_durable(
    kpod_phase_mirror_wal_t *wal,
    kpod_phase_mirror_regs_t *regs,
    const char *wal_path,
    uint32_t seq_tick,
    const kpod_phase_mirror_out_t *out
) {
    if (!wal || !regs || !wal_path || !out) {
        return false;
    }

    uint8_t rec[48];
    kpod_wal_put_u64le(&rec[0], wal->chain_head_fnv64);
    kpod_wal_put_u32le(&rec[8], seq_tick);
    uint32_t kgs_u = (uint32_t)out->kgs_dir_out;
    kpod_wal_put_u32le(&rec[12], (kgs_u << 8u) | (uint32_t)out->state_out);
    kpod_wal_put_u32le(&rec[16], (uint32_t)out->p_delta_out);
    kpod_wal_put_u32le(&rec[20], (uint32_t)out->p_deq_out);
    kpod_wal_put_u64le(&rec[24], (uint64_t)out->r_delta_out);
    kpod_wal_put_u64le(&rec[32], (uint64_t)out->r_deq_out);
    uint64_t next_head = kpod_wal_fnv1a64(14695981039346656037ULL, rec, 40u);
    kpod_wal_put_u64le(&rec[40], next_head);

    int fd = open(wal_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) {
        regs->kill_latched_q = true;
        regs->state_q        = KPOD_GATE_KILL;
        regs->reason_q       = KPOD_RSN_EXT_OR_CAPSULE;
        return false;
    }

    size_t written = 0u;
    while (written < sizeof(rec)) {
        ssize_t n = write(fd, &rec[written], sizeof(rec) - written);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            (void)close(fd);
            regs->kill_latched_q = true;
            regs->state_q        = KPOD_GATE_KILL;
            regs->reason_q       = KPOD_RSN_EXT_OR_CAPSULE;
            return false;
        }
        written += (size_t)n;
    }

    if (fsync(fd) != 0) {
        (void)close(fd);
        regs->kill_latched_q = true;
        regs->state_q        = KPOD_GATE_KILL;
        regs->reason_q       = KPOD_RSN_EXT_OR_CAPSULE;
        return false;
    }

    if (close(fd) != 0) {
        regs->kill_latched_q = true;
        regs->state_q        = KPOD_GATE_KILL;
        regs->reason_q       = KPOD_RSN_EXT_OR_CAPSULE;
        return false;
    }

    if (!kpod_wal_sync_parent_dir(wal_path)) {
        regs->kill_latched_q = true;
        regs->state_q        = KPOD_GATE_KILL;
        regs->reason_q       = KPOD_RSN_EXT_OR_CAPSULE;
        return false;
    }

    wal->chain_head_fnv64 = next_head;
    if (wal->records_flushed < 0xFFFFFFFFu) {
        wal->records_flushed += 1u;
    }
    return true;
}

static inline bool kpod_phase_mirror_step_durable(
    kpod_phase_mirror_wal_t *wal,
    kpod_phase_mirror_regs_t *regs,
    const kpod_phase_mirror_in_t *in,
    uint8_t mb_trap_limit,
    const char *wal_path,
    kpod_phase_mirror_out_t *out
) {
    if (!wal || !regs || !in || !wal_path || !out) {
        return false;
    }
    kpod_phase_mirror_regs_t staged = *regs;
    kpod_phase_mirror_out_t cand_out = kpod_phase_mirror_step(&staged, in, mb_trap_limit);

    if (!kpod_wal_append_durable(wal, regs, wal_path, in->seq_tick, &cand_out)) {
        out->state_out      = KPOD_GATE_KILL;
        out->reason_out     = KPOD_RSN_EXT_OR_CAPSULE;
        out->kgs_dir_out    = KGS_DIR_NONE;
        out->actuate_5v     = false;
        out->voltage_mv_out = 0u;
        out->p_delta_out    = 0;
        out->r_delta_out    = 0;
        out->p_deq_out      = 0;
        out->r_deq_out      = 0;
        out->kill_latched   = true;
        out->trap_latched   = regs->trap_latched_q;
        out->commit_count   = regs->commit_count_q;
        return false;
    }

    *regs = staged;
    *out  = cand_out;
    return true;
}

#endif /* KPOD_PHASE_MIRROR_WAL_H */
