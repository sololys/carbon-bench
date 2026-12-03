#ifndef OMEGA_RM13_HEXAD_WAL_H
#define OMEGA_RM13_HEXAD_WAL_H

/* ============================================================================
 * CARBON 148 — omega_rm13_hexad_wal.h
 * Durable-First POSIX Witness WAL (0600, write + fsync + close < RAM < ACK, 0 malloc)
 * 24-byte little-endian vitnepost med alle 6 RM(1,3)-kanaler + IEEE 802.3 CRC-32,
 * katalog-fsync, null dobbelt-close(fd), og /dev/full ENOSPC-kutt til KILL.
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

#include "omega_rm13_hexad_arbiter.h"

#define HEXAD_WAL_MAGIC 0x48313438u /* "H148" */

typedef struct {
    uint32_t magic;
    uint32_t seq_tick;
    uint8_t  ch_states[6];
    uint8_t  gate_state;
    uint8_t  fault_mask;
    uint16_t voltage_mv;
    uint16_t flags;
    uint32_t crc32_anchor;
} hexad_wal_record_t;

static inline void h148_put_u16le(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
}

static inline void h148_put_u32le(uint8_t *dst, uint32_t v) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline uint32_t h148_get_u32le(const uint8_t *src) {
    return (uint32_t)src[0]
         | ((uint32_t)src[1] << 8u)
         | ((uint32_t)src[2] << 16u)
         | ((uint32_t)src[3] << 24u);
}

static inline uint32_t h148_crc32_chain(uint32_t prev_head, const uint8_t *buf, uint32_t len) {
    uint8_t seed[4];
    h148_put_u32le(seed, prev_head);
    uint32_t crc = 0xFFFFFFFFu;
    for (uint32_t i = 0u; i < 4u; ++i) {
        crc ^= (uint32_t)seed[i];
        for (uint32_t b = 0u; b < 8u; ++b) {
            uint32_t mask = (crc & 1u) ? 0xEDB88320u : 0u;
            crc = (crc >> 1u) ^ mask;
        }
    }
    for (uint32_t i = 0u; i < len; ++i) {
        crc ^= (uint32_t)buf[i];
        for (uint32_t b = 0u; b < 8u; ++b) {
            uint32_t mask = (crc & 1u) ? 0xEDB88320u : 0u;
            crc = (crc >> 1u) ^ mask;
        }
    }
    return ~crc;
}

static inline void hexad_wal_serialize_24b(const hexad_wal_record_t *rec, uint8_t out_buf[24]) {
    h148_put_u32le(&out_buf[0], rec->magic);
    h148_put_u32le(&out_buf[4], rec->seq_tick);
    for (uint32_t i = 0u; i < 6u; ++i) {
        out_buf[8u + i] = rec->ch_states[i];
    }
    out_buf[14] = rec->gate_state;
    out_buf[15] = rec->fault_mask;
    h148_put_u16le(&out_buf[16], rec->voltage_mv);
    h148_put_u16le(&out_buf[18], rec->flags);
    h148_put_u32le(&out_buf[20], rec->crc32_anchor);
}

static inline bool hexad_wal_verify_chain(const char *wal_path, uint32_t *out_records, uint32_t *out_head) {
    if (!wal_path) {
        return false;
    }
    int fd = open(wal_path, O_RDONLY);
    if (fd < 0) {
        return false;
    }
    uint32_t head = HEXAD_WAL_MAGIC;
    uint32_t count = 0u;
    uint8_t raw[24];
    for (;;) {
        size_t got = 0u;
        while (got < sizeof(raw)) {
            ssize_t n = read(fd, &raw[got], sizeof(raw) - got);
            if (n < 0) {
                if (errno == EINTR) { continue; }
                (void)close(fd);
                return false;
            }
            if (n == 0) { break; }
            got += (size_t)n;
        }
        if (got == 0u) {
            break;
        }
        if (got != sizeof(raw)) {
            (void)close(fd);
            return false;
        }
        if (h148_get_u32le(&raw[0]) != HEXAD_WAL_MAGIC) {
            (void)close(fd);
            return false;
        }
        uint32_t expected = h148_crc32_chain(head, raw, 20u);
        uint32_t stored   = h148_get_u32le(&raw[20]);
        if (expected != stored) {
            (void)close(fd);
            return false;
        }
        head = stored;
        count++;
    }
    if (close(fd) != 0) {
        return false;
    }
    if (out_records) { *out_records = count; }
    if (out_head)    { *out_head    = head;  }
    return true;
}

static inline bool hexad_wal_sync_parent_dir(const char *wal_path) {
    char dir_buf[512];
    size_t plen = strlen(wal_path);
    if (plen == 0u || plen >= sizeof(dir_buf)) {
        return false;
    }
    memcpy(dir_buf, wal_path, plen + 1u);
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

static inline bool hexad_wal_append_durable(
    const char *wal_path,
    const hexad_wal_record_t *rec
) {
    if (!wal_path || !rec) {
        return false;
    }

    uint8_t raw[24];
    hexad_wal_serialize_24b(rec, raw);

    int fd = open(wal_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) {
        return false;
    }

    size_t written = 0u;
    while (written < sizeof(raw)) {
        ssize_t n = write(fd, &raw[written], sizeof(raw) - written);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            (void)close(fd);
            return false;
        }
        if (n == 0) {
            (void)close(fd);
            return false;
        }
        written += (size_t)n;
    }

    if (fsync(fd) != 0) {
        (void)close(fd);
        return false;
    }
    if (close(fd) != 0) {
        return false;
    }
    if (!hexad_wal_sync_parent_dir(wal_path)) {
        return false;
    }
    return true;
}

static inline rm13_gate_t hexad_arbiter_step_durable(
    const char *wal_path,
    hexad_ctx_t *ctx,
    const hexad_sample_t *in,
    hexad_wal_record_t *rec_out
) {
    if (!ctx) {
        return RM13_GATE_KILL;
    }
    if (!wal_path || !in) {
        ctx->kill_latched = true;
        ctx->fault_mask   = 0x80u;
        ctx->state        = RM13_GATE_KILL;
        ctx->voltage_mv   = 0u;
        return RM13_GATE_KILL;
    }

    hexad_ctx_t cand_ctx = *ctx;
    rm13_gate_t cand_st  = hexad_arbiter_step(&cand_ctx, in);

    hexad_wal_record_t rec;
    rec.magic      = HEXAD_WAL_MAGIC;
    rec.seq_tick   = in->seq_tick;
    for (uint32_t i = 0u; i < 6u; ++i) {
        rec.ch_states[i] = in->ch_states[i];
    }
    rec.gate_state   = (uint8_t)cand_st;
    rec.fault_mask   = cand_ctx.fault_mask;
    rec.voltage_mv   = cand_ctx.voltage_mv;
    rec.flags        = (uint16_t)((in->wit_valid ? 1u : 0u) | ((in->eval_valid ? 1u : 0u) << 1u));
    rec.crc32_anchor = 0u;

    uint8_t raw[24];
    hexad_wal_serialize_24b(&rec, raw);
    rec.crc32_anchor = h148_crc32_chain(ctx->wal_crc_head, raw, 20u);
    cand_ctx.wal_crc_head = rec.crc32_anchor;

    if (!hexad_wal_append_durable(wal_path, &rec)) {
        ctx->kill_latched = true;
        ctx->fault_mask  |= 0x80u;
        ctx->state        = RM13_GATE_KILL;
        ctx->voltage_mv   = 0u;
        return RM13_GATE_KILL;
    }

    *ctx = cand_ctx;
    if (rec_out) {
        *rec_out = rec;
    }
    return cand_st;
}

#endif /* OMEGA_RM13_HEXAD_WAL_H */
