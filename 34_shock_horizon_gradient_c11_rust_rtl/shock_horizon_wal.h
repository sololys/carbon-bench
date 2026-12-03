#ifndef SHOCK_HORIZON_WAL_H
#define SHOCK_HORIZON_WAL_H

/* ============================================================================
 * CARBON 143 — shock_horizon_wal.h
 * Durable-First POSIX Witness WAL (0600, write + fsync + close < RAM < ACK)
 * Null dobbelt-close, katalog-fsync og full transaksjonsisolasjon mot /dev/full.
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

#include "shock_horizon_sluice.h"

typedef struct {
    uint64_t chain_head_fnv64;
    uint32_t records_flushed;
} shock_horizon_wal_t;

static inline uint64_t shock_wal_fnv1a64(uint64_t h, const uint8_t *buf, uint32_t len) {
    for (uint32_t i = 0u; i < len; ++i) {
        h ^= (uint64_t)buf[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static inline void shock_wal_put_u32le(uint8_t *dst, uint32_t v) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline void shock_wal_put_u64le(uint8_t *dst, uint64_t v) {
    for (uint32_t i = 0u; i < 8u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline bool shock_wal_sync_parent_dir(const char *wal_path) {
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

static inline bool shock_wal_append_durable(
    shock_horizon_wal_t *wal,
    shock_horizon_regs_t *regs,
    const char *wal_path,
    uint32_t seq_tick,
    uint32_t cand_id,
    uint32_t wit_id,
    uint8_t verdict
) {
    if (!wal || !regs || !wal_path) {
        return false;
    }

    uint8_t rec[32];
    shock_wal_put_u64le(&rec[0], wal->chain_head_fnv64);
    shock_wal_put_u32le(&rec[8], seq_tick);
    shock_wal_put_u32le(&rec[12], cand_id);
    shock_wal_put_u32le(&rec[16], wit_id);
    shock_wal_put_u32le(&rec[20], (uint32_t)verdict);
    uint64_t next_head = shock_wal_fnv1a64(14695981039346656037ULL, rec, 24u);
    shock_wal_put_u64le(&rec[24], next_head);

    int fd = open(wal_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) {
        regs->kill_latched_q = true;
        regs->state_q        = SHOCK_GATE_KILL;
        regs->reason_q       = SHOCK_RSN_EXT_OR_STATE;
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
            regs->state_q        = SHOCK_GATE_KILL;
            regs->reason_q       = SHOCK_RSN_EXT_OR_STATE;
            return false;
        }
        written += (size_t)n;
    }

    if (fsync(fd) != 0) {
        (void)close(fd);
        regs->kill_latched_q = true;
        regs->state_q        = SHOCK_GATE_KILL;
        regs->reason_q       = SHOCK_RSN_EXT_OR_STATE;
        return false;
    }

    if (close(fd) != 0) {
        regs->kill_latched_q = true;
        regs->state_q        = SHOCK_GATE_KILL;
        regs->reason_q       = SHOCK_RSN_EXT_OR_STATE;
        return false;
    }

    if (!shock_wal_sync_parent_dir(wal_path)) {
        regs->kill_latched_q = true;
        regs->state_q        = SHOCK_GATE_KILL;
        regs->reason_q       = SHOCK_RSN_EXT_OR_STATE;
        return false;
    }

    wal->chain_head_fnv64 = next_head;
    if (wal->records_flushed < 0xFFFFFFFFu) {
        wal->records_flushed += 1u;
    }
    return true;
}

static inline bool shock_horizon_step_durable(
    shock_horizon_wal_t *wal,
    shock_horizon_regs_t *regs,
    const shock_horizon_in_t *in,
    const shock_horizon_cfg_t *cfg,
    const char *wal_path,
    shock_horizon_out_t *out
) {
    if (!wal || !regs || !in || !cfg || !wal_path || !out) {
        return false;
    }
    shock_horizon_regs_t staged = *regs;
    shock_horizon_out_t cand_out = shock_horizon_step(&staged, in, cfg);

    if (!shock_wal_append_durable(
            wal, regs, wal_path, in->seq_tick, in->cand_id, in->wit_id, cand_out.state_out)) {
        out->state_out      = SHOCK_GATE_KILL;
        out->reason_out     = SHOCK_RSN_EXT_OR_STATE;
        out->actuate_5v     = false;
        out->voltage_mv_out = 0u;
        out->kill_latched   = true;
        out->trap_latched   = regs->trap_latched_q;
        out->boot_verified  = regs->boot_verified_q;
        out->comp_streak    = regs->comp_streak_q;
        out->commit_count   = regs->commit_count_q;
        return false;
    }

    *regs = staged;
    *out  = cand_out;
    return true;
}

#endif /* SHOCK_HORIZON_WAL_H */
