#ifndef DW3000_TDD_GUARD_WAL_H
#define DW3000_TDD_GUARD_WAL_H

/* ============================================================================
 * CARBON 150 — dw3000_tdd_guard_wal.h (Revidert v1.1)
 * Durable-First POSIX Witness WAL (0600, write + fsync + close + dir_fsync < RAM < ACK)
 * 36-byte little-endian vitnepost med BÅDE cand_id og wit_id + kjedet CRC-32.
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

#include "dw3000_tdd_guard_sluice.h"

#define DW150_WAL_MAGIC      0x44313530u /* "D150" */
#define DW150_WAL_RECORD_LEN 36u

typedef struct {
    uint32_t magic;
    uint32_t seq_tick;
    uint8_t  gate_state;
    uint8_t  tdd_dir;
    uint16_t voltage_mv;
    uint32_t net_flight_ticks;
    int64_t  r_ticks;
    uint32_t cand_id;
    uint32_t wit_id;
    uint32_t crc32_anchor;
} dw3000_tdd_wal_record_t;

static inline void d150_put_u16le(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
}

static inline void d150_put_u32le(uint8_t *dst, uint32_t v) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline void d150_put_u64le(uint8_t *dst, uint64_t v) {
    for (uint32_t i = 0u; i < 8u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline uint32_t d150_get_u32le(const uint8_t *src) {
    return (uint32_t)src[0]
         | ((uint32_t)src[1] << 8u)
         | ((uint32_t)src[2] << 16u)
         | ((uint32_t)src[3] << 24u);
}

static inline uint32_t d150_crc32_chain(uint32_t prev_head, const uint8_t *buf, uint32_t len) {
    uint8_t seed[4];
    d150_put_u32le(seed, prev_head);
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

static inline void dw3000_tdd_wal_serialize_36b(const dw3000_tdd_wal_record_t *rec, uint8_t out_buf[DW150_WAL_RECORD_LEN]) {
    d150_put_u32le(&out_buf[0], rec->magic);
    d150_put_u32le(&out_buf[4], rec->seq_tick);
    out_buf[8] = rec->gate_state;
    out_buf[9] = rec->tdd_dir;
    d150_put_u16le(&out_buf[10], rec->voltage_mv);
    d150_put_u32le(&out_buf[12], rec->net_flight_ticks);
    d150_put_u64le(&out_buf[16], (uint64_t)rec->r_ticks);
    d150_put_u32le(&out_buf[24], rec->cand_id);
    d150_put_u32le(&out_buf[28], rec->wit_id);
    d150_put_u32le(&out_buf[32], rec->crc32_anchor);
}

static inline bool dw3000_tdd_wal_sync_parent_dir(const char *wal_path) {
    char dir_buf[512];
    size_t plen = strlen(wal_path);
    if (plen == 0u || plen >= sizeof(dir_buf)) {
        return false;
    }
    memcpy(dir_buf, wal_path, plen + 1u);
    char *slash = strrchr(dir_buf, '/');
    const char *dir_path = ".";
    if (slash == dir_buf) {
        dir_buf[1] = (char)0;
        dir_path = dir_buf;
    } else if (slash != NULL) {
        *slash = (char)0;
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

static inline bool dw3000_tdd_wal_append_durable(
    const char *wal_path,
    const dw3000_tdd_wal_record_t *rec
) {
    if (!wal_path || !rec) {
        return false;
    }
    uint8_t raw[DW150_WAL_RECORD_LEN];
    dw3000_tdd_wal_serialize_36b(rec, raw);

    int fd = open(wal_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) {
        return false;
    }
    size_t written = 0u;
    while (written < sizeof(raw)) {
        ssize_t n = write(fd, &raw[written], sizeof(raw) - written);
        if (n < 0) {
            if (errno == EINTR) { continue; }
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
    if (!dw3000_tdd_wal_sync_parent_dir(wal_path)) {
        return false;
    }
    return true;
}

static inline bool dw3000_tdd_wal_verify_chain(const char *wal_path, uint32_t *out_records, uint32_t *out_head) {
    if (!wal_path) {
        return false;
    }
    int fd = open(wal_path, O_RDONLY);
    if (fd < 0) {
        return false;
    }
    uint32_t head  = DW150_WAL_MAGIC;
    uint32_t count = 0u;
    uint8_t  raw[DW150_WAL_RECORD_LEN];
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
        if (got != sizeof(raw) || d150_get_u32le(&raw[0]) != DW150_WAL_MAGIC) {
            (void)close(fd);
            return false;
        }
        uint32_t expected = d150_crc32_chain(head, raw, 32u);
        uint32_t stored   = d150_get_u32le(&raw[32]);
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

static inline uint8_t dw3000_tdd_step_durable(
    const char *wal_path,
    dw3000_tdd_ctx_t *ctx,
    const dw3000_tdd_in_t *in,
    dw3000_tdd_wal_record_t *rec_out
) {
    if (!ctx) {
        return DW150_GATE_KILL;
    }
    if (!wal_path || !in) {
        ctx->kill_latched     = true;
        ctx->lease_rem        = 0u;
        ctx->state            = DW150_GATE_KILL;
        ctx->tdd_dir          = TDD_DIR_NONE;
        ctx->net_flight_ticks = 0u;
        ctx->r_ticks          = 0;
        ctx->voltage_mv       = 0u;
        return DW150_GATE_KILL;
    }

    dw3000_tdd_ctx_t cand_ctx = *ctx;
    uint8_t cand_st = dw3000_tdd_step(&cand_ctx, in);

    dw3000_tdd_wal_record_t rec;
    rec.magic            = DW150_WAL_MAGIC;
    rec.seq_tick         = in->seq_tick;
    rec.gate_state       = cand_st;
    rec.tdd_dir          = cand_ctx.tdd_dir;
    rec.voltage_mv       = cand_ctx.voltage_mv;
    rec.net_flight_ticks = cand_ctx.net_flight_ticks;
    rec.r_ticks          = cand_ctx.r_ticks;
    rec.cand_id          = in->cand_id;
    rec.wit_id           = in->wit_id;
    rec.crc32_anchor     = 0u;

    uint8_t raw[DW150_WAL_RECORD_LEN];
    dw3000_tdd_wal_serialize_36b(&rec, raw);
    rec.crc32_anchor      = d150_crc32_chain(ctx->wal_crc_head, raw, 32u);
    cand_ctx.wal_crc_head = rec.crc32_anchor;

    if (!dw3000_tdd_wal_append_durable(wal_path, &rec)) {
        ctx->kill_latched     = true;
        ctx->lease_rem        = 0u;
        ctx->state            = DW150_GATE_KILL;
        ctx->tdd_dir          = TDD_DIR_NONE;
        ctx->net_flight_ticks = 0u;
        ctx->r_ticks          = 0;
        ctx->voltage_mv       = 0u;
        return DW150_GATE_KILL;
    }

    *ctx = cand_ctx;
    if (rec_out) {
        *rec_out = rec;
    }
    return cand_st;
}

#endif /* DW3000_TDD_GUARD_WAL_H */
