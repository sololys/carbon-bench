#ifndef RFEL_ASIB_PHASE_MIRROR_WAL_H
#define RFEL_ASIB_PHASE_MIRROR_WAL_H

/* ============================================================================
 * CARBON 149 — rfel_asib_phase_mirror_wal.h
 * Durable-First POSIX Witness WAL (0600, write + fsync + close < RAM < ACK, 0 malloc)
 * 40-byte little-endian vitnepost med 2D (p, r)-speilkoordinater + IEEE CRC-32.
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

#include "rfel_asib_phase_mirror_sluice.h"

#define RFEL149_WAL_MAGIC 0x52313439u /* "R149" */

typedef struct {
    uint32_t magic;
    uint32_t seq_tick;
    uint8_t  gate_state;
    uint8_t  bms_dir;
    uint16_t voltage_mv;
    int32_t  p_temp_mk;
    int64_t  r_temp_mk;
    int32_t  p_volt_mv;
    int64_t  r_volt_mv;
    uint32_t crc32_anchor;
} rfel_mirror_wal_record_t;

static inline void r149_put_u16le(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
}

static inline void r149_put_u32le(uint8_t *dst, uint32_t v) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline void r149_put_u64le(uint8_t *dst, uint64_t v) {
    for (uint32_t i = 0u; i < 8u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline uint32_t r149_get_u32le(const uint8_t *src) {
    return (uint32_t)src[0]
         | ((uint32_t)src[1] << 8u)
         | ((uint32_t)src[2] << 16u)
         | ((uint32_t)src[3] << 24u);
}

static inline uint32_t r149_crc32_chain(uint32_t prev_head, const uint8_t *buf, uint32_t len) {
    uint8_t seed[4];
    r149_put_u32le(seed, prev_head);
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

static inline void rfel_wal_serialize_40b(const rfel_mirror_wal_record_t *rec, uint8_t out_buf[40]) {
    r149_put_u32le(&out_buf[0], rec->magic);
    r149_put_u32le(&out_buf[4], rec->seq_tick);
    out_buf[8] = rec->gate_state;
    out_buf[9] = rec->bms_dir;
    r149_put_u16le(&out_buf[10], rec->voltage_mv);
    r149_put_u32le(&out_buf[12], (uint32_t)rec->p_temp_mk);
    r149_put_u64le(&out_buf[16], (uint64_t)rec->r_temp_mk);
    r149_put_u32le(&out_buf[24], (uint32_t)rec->p_volt_mv);
    r149_put_u64le(&out_buf[28], (uint64_t)rec->r_volt_mv);
    r149_put_u32le(&out_buf[36], rec->crc32_anchor);
}

static inline bool rfel_wal_verify_chain(const char *wal_path, uint32_t *out_records, uint32_t *out_head) {
    if (!wal_path) {
        return false;
    }
    int fd = open(wal_path, O_RDONLY);
    if (fd < 0) {
        return false;
    }
    uint32_t head = RFEL149_WAL_MAGIC;
    uint32_t count = 0u;
    uint8_t raw[40];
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
        if (r149_get_u32le(&raw[0]) != RFEL149_WAL_MAGIC) {
            (void)close(fd);
            return false;
        }
        uint32_t expected = r149_crc32_chain(head, raw, 36u);
        uint32_t stored   = r149_get_u32le(&raw[36]);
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

static inline bool rfel_wal_sync_parent_dir(const char *wal_path) {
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

static inline bool rfel_wal_append_durable(
    const char *wal_path,
    const rfel_mirror_wal_record_t *rec
) {
    if (!wal_path || !rec) {
        return false;
    }

    uint8_t raw[40];
    rfel_wal_serialize_40b(rec, raw);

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
    if (!rfel_wal_sync_parent_dir(wal_path)) {
        return false;
    }
    return true;
}

static inline uint8_t rfel_mirror_step_durable(
    const char *wal_path,
    rfel_mirror_ctx_t *ctx,
    const rfel_mirror_in_t *in,
    rfel_mirror_wal_record_t *rec_out
) {
    if (!ctx) {
        return RFEL149_GATE_KILL;
    }
    if (!wal_path || !in) {
        ctx->kill_latched = true;
        ctx->state        = RFEL149_GATE_KILL;
        ctx->bms_dir      = BMS_DIR_NONE;
        ctx->voltage_mv   = 0u;
        return RFEL149_GATE_KILL;
    }

    rfel_mirror_ctx_t cand_ctx = *ctx;
    uint8_t cand_st = rfel_mirror_step(&cand_ctx, in);

    rfel_mirror_wal_record_t rec;
    rec.magic        = RFEL149_WAL_MAGIC;
    rec.seq_tick     = in->seq_tick;
    rec.gate_state   = cand_st;
    rec.bms_dir      = cand_ctx.bms_dir;
    rec.voltage_mv   = cand_ctx.voltage_mv;
    rec.p_temp_mk    = cand_ctx.p_temp_mk;
    rec.r_temp_mk    = cand_ctx.r_temp_mk;
    rec.p_volt_mv    = cand_ctx.p_volt_mv;
    rec.r_volt_mv    = cand_ctx.r_volt_mv;
    rec.crc32_anchor = 0u;

    uint8_t raw[40];
    rfel_wal_serialize_40b(&rec, raw);
    rec.crc32_anchor = r149_crc32_chain(ctx->wal_crc_head, raw, 36u);
    cand_ctx.wal_crc_head = rec.crc32_anchor;

    if (!rfel_wal_append_durable(wal_path, &rec)) {
        ctx->kill_latched = true;
        ctx->state        = RFEL149_GATE_KILL;
        ctx->bms_dir      = BMS_DIR_NONE;
        ctx->p_temp_mk    = 0;
        ctx->r_temp_mk    = 0;
        ctx->p_volt_mv    = 0;
        ctx->r_volt_mv    = 0;
        ctx->voltage_mv   = 0u;
        return RFEL149_GATE_KILL;
    }

    *ctx = cand_ctx;
    if (rec_out) {
        *rec_out = rec;
    }
    return cand_st;
}

#endif /* RFEL_ASIB_PHASE_MIRROR_WAL_H */
