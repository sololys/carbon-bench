#ifndef GF256_ZI_COUPLED_WAL_H
#define GF256_ZI_COUPLED_WAL_H

/* ============================================================================
 * CARBON 152 — gf256_zi_coupled_wal.h (v1.0)
 * Durable-First POSIX Witness WAL (0600, write + fsync + close + dir_fsync < RAM < ACK)
 * 36-byte little-endian vitnepost med gf_product, pi_residual, hold_state_q,
 * cand_id, wit_id og kjedet CRC-32 anker.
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

#include "gf256_zi_coupled_sluice.h"

#define GFZ152_WAL_MAGIC      0x47465A32u /* "GFZ2" */
#define GFZ152_WAL_RECORD_LEN 36u

typedef struct {
    uint32_t magic;
    uint32_t seq_tick;
    uint8_t  gate_state;
    uint8_t  dir_code;
    uint8_t  gf_product;
    uint8_t  rfm_beat;
    uint16_t voltage_mv;
    uint16_t pi_residual;
    int32_t  hold_state;
    uint32_t j_coupling;
    uint32_t cand_id;
    uint32_t wit_id;
    uint32_t crc32_anchor;
} gf256_zi_coupled_wal_record_t;

static inline void g152_put_u16le(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
}

static inline void g152_put_u32le(uint8_t *dst, uint32_t v) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline uint32_t g152_get_u32le(const uint8_t *src) {
    return (uint32_t)src[0]
         | ((uint32_t)src[1] << 8u)
         | ((uint32_t)src[2] << 16u)
         | ((uint32_t)src[3] << 24u);
}

static inline uint32_t g152_crc32_chain(uint32_t prev_head, const uint8_t *buf, uint32_t len) {
    uint8_t seed[4];
    g152_put_u32le(seed, prev_head);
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

static inline void gf256_zi_coupled_wal_serialize_36b(
    const gf256_zi_coupled_wal_record_t *rec,
    uint8_t out_buf[GFZ152_WAL_RECORD_LEN]
) {
    g152_put_u32le(&out_buf[0], rec->magic);
    g152_put_u32le(&out_buf[4], rec->seq_tick);
    out_buf[8]  = rec->gate_state;
    out_buf[9]  = rec->dir_code;
    out_buf[10] = rec->gf_product;
    out_buf[11] = rec->rfm_beat;
    g152_put_u16le(&out_buf[12], rec->voltage_mv);
    g152_put_u16le(&out_buf[14], rec->pi_residual);
    g152_put_u32le(&out_buf[16], (uint32_t)rec->hold_state);
    g152_put_u32le(&out_buf[20], rec->j_coupling);
    g152_put_u32le(&out_buf[24], rec->cand_id);
    g152_put_u32le(&out_buf[28], rec->wit_id);
    g152_put_u32le(&out_buf[32], rec->crc32_anchor);
}

static inline bool gf256_zi_coupled_wal_sync_parent_dir(const char *wal_path) {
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

static inline bool gf256_zi_coupled_wal_append_durable(
    const char *wal_path,
    const gf256_zi_coupled_wal_record_t *rec
) {
    if (!wal_path || !rec) {
        return false;
    }
    uint8_t raw[GFZ152_WAL_RECORD_LEN];
    gf256_zi_coupled_wal_serialize_36b(rec, raw);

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
    if (!gf256_zi_coupled_wal_sync_parent_dir(wal_path)) {
        return false;
    }
    return true;
}

static inline bool gf256_zi_coupled_wal_verify_chain(
    const char *wal_path,
    uint32_t *out_records,
    uint32_t *out_head
) {
    if (!wal_path) {
        return false;
    }
    int fd = open(wal_path, O_RDONLY);
    if (fd < 0) {
        return false;
    }
    uint32_t head  = GFZ152_WAL_MAGIC;
    uint32_t count = 0u;
    uint8_t  raw[GFZ152_WAL_RECORD_LEN];
    for (;;) {
        size_t got = 0u;
        while (got < sizeof(raw)) {
            ssize_t n = read(fd, &raw[got], sizeof(raw) - got);
            if (n < 0) {
                if (errno == EINTR) {
                    continue;
                }
                (void)close(fd);
                return false;
            }
            if (n == 0) {
                break;
            }
            got += (size_t)n;
        }
        if (got == 0u) {
            break;
        }
        if (got != sizeof(raw) || g152_get_u32le(&raw[0]) != GFZ152_WAL_MAGIC) {
            (void)close(fd);
            return false;
        }
        uint32_t expected = g152_crc32_chain(head, raw, 32u);
        uint32_t stored   = g152_get_u32le(&raw[32]);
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
    if (out_records) {
        *out_records = count;
    }
    if (out_head) {
        *out_head = head;
    }
    return true;
}

static inline uint8_t gf256_zi_coupled_step_durable(
    const char *wal_path,
    gf256_zi_coupled_ctx_t *ctx,
    const gf256_zi_coupled_in_t *in,
    gf256_zi_coupled_wal_record_t *rec_out
) {
    if (!ctx) {
        return GFZ152_GATE_KILL;
    }
    if (!wal_path || !in) {
        ctx->kill_latched = true;
        ctx->rfm_loaded   = false;
        ctx->lease_rem    = 0u;
        ctx->state        = GFZ152_GATE_KILL;
        ctx->dir_code     = GFZ152_DIR_NONE;
        ctx->gf_product   = 0u;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return GFZ152_GATE_KILL;
    }

    gf256_zi_coupled_in_t eff_in = *in;
    eff_in.wal_committed = true;

    gf256_zi_coupled_ctx_t cand_ctx = *ctx;
    uint8_t cand_st = gf256_zi_coupled_step(&cand_ctx, &eff_in);

    gf256_zi_coupled_wal_record_t rec;
    rec.magic        = GFZ152_WAL_MAGIC;
    rec.seq_tick     = eff_in.seq_tick;
    rec.gate_state   = cand_st;
    rec.dir_code     = cand_ctx.dir_code;
    rec.gf_product   = cand_ctx.gf_product;
    rec.rfm_beat     = eff_in.rfm_beat ? 1u : 0u;
    rec.voltage_mv   = cand_ctx.voltage_mv;
    rec.pi_residual  = cand_ctx.pi_residual;
    rec.hold_state   = cand_ctx.hold_state_q;
    rec.j_coupling   = eff_in.j_coupling;
    rec.cand_id      = eff_in.cand_id;
    rec.wit_id       = eff_in.wit_id;
    rec.crc32_anchor = 0u;

    uint8_t raw[GFZ152_WAL_RECORD_LEN];
    gf256_zi_coupled_wal_serialize_36b(&rec, raw);
    rec.crc32_anchor      = g152_crc32_chain(ctx->wal_crc_head, raw, 32u);
    cand_ctx.wal_crc_head = rec.crc32_anchor;

    if (!gf256_zi_coupled_wal_append_durable(wal_path, &rec)) {
        ctx->kill_latched = true;
        ctx->rfm_loaded   = false;
        ctx->lease_rem    = 0u;
        ctx->state        = GFZ152_GATE_KILL;
        ctx->dir_code     = GFZ152_DIR_NONE;
        ctx->gf_product   = 0u;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return GFZ152_GATE_KILL;
    }

    *ctx = cand_ctx;
    if (rec_out) {
        *rec_out = rec;
    }
    return cand_st;
}

#endif /* GF256_ZI_COUPLED_WAL_H */
