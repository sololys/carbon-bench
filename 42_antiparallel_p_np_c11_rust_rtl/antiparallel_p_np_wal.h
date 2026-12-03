#ifndef ANTIPARALLEL_P_NP_WAL_H
#define ANTIPARALLEL_P_NP_WAL_H

/* ============================================================================
 * CARBON 151 — antiparallel_p_np_wal.h (v1.0)
 * Durable-First POSIX Witness WAL (0600, write + fsync + close + dir_fsync < RAM < ACK)
 * 40-byte little-endian vitnepost med pi_residual, np_scar_mask, cand_id, wit_id
 * og kjedet CRC-32 anker.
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

#include "antiparallel_p_np_sluice.h"

#define PNP151_WAL_MAGIC      0x504E5031u /* "PNP1" */
#define PNP151_WAL_RECORD_LEN 40u

typedef struct {
    uint32_t magic;
    uint32_t seq_tick;
    uint8_t  gate_state;
    uint8_t  pnp_dir;
    uint16_t voltage_mv;
    uint16_t np_scar_mask;
    uint16_t np_slot_pad;
    uint32_t pi_residual;
    uint32_t np_w_post;
    uint32_t p_mirror_stamp;
    uint32_t cand_id;
    uint32_t wit_id;
    uint32_t crc32_anchor;
} antiparallel_p_np_wal_record_t;

static inline void p151_put_u16le(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
}

static inline void p151_put_u32le(uint8_t *dst, uint32_t v) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline uint32_t p151_get_u32le(const uint8_t *src) {
    return (uint32_t)src[0]
         | ((uint32_t)src[1] << 8u)
         | ((uint32_t)src[2] << 16u)
         | ((uint32_t)src[3] << 24u);
}

static inline uint32_t p151_crc32_chain(uint32_t prev_head, const uint8_t *buf, uint32_t len) {
    uint8_t seed[4];
    p151_put_u32le(seed, prev_head);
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

static inline void antiparallel_p_np_wal_serialize_40b(
    const antiparallel_p_np_wal_record_t *rec,
    uint8_t out_buf[PNP151_WAL_RECORD_LEN]
) {
    p151_put_u32le(&out_buf[0], rec->magic);
    p151_put_u32le(&out_buf[4], rec->seq_tick);
    out_buf[8] = rec->gate_state;
    out_buf[9] = rec->pnp_dir;
    p151_put_u16le(&out_buf[10], rec->voltage_mv);
    p151_put_u16le(&out_buf[12], rec->np_scar_mask);
    p151_put_u16le(&out_buf[14], rec->np_slot_pad);
    p151_put_u32le(&out_buf[16], rec->pi_residual);
    p151_put_u32le(&out_buf[20], rec->np_w_post);
    p151_put_u32le(&out_buf[24], rec->p_mirror_stamp);
    p151_put_u32le(&out_buf[28], rec->cand_id);
    p151_put_u32le(&out_buf[32], rec->wit_id);
    p151_put_u32le(&out_buf[36], rec->crc32_anchor);
}

static inline bool antiparallel_p_np_wal_sync_parent_dir(const char *wal_path) {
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

static inline bool antiparallel_p_np_wal_append_durable(
    const char *wal_path,
    const antiparallel_p_np_wal_record_t *rec
) {
    if (!wal_path || !rec) {
        return false;
    }
    uint8_t raw[PNP151_WAL_RECORD_LEN];
    antiparallel_p_np_wal_serialize_40b(rec, raw);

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
    if (!antiparallel_p_np_wal_sync_parent_dir(wal_path)) {
        return false;
    }
    return true;
}

static inline bool antiparallel_p_np_wal_verify_chain(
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
    uint32_t head  = PNP151_WAL_MAGIC;
    uint32_t count = 0u;
    uint8_t  raw[PNP151_WAL_RECORD_LEN];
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
        if (got != sizeof(raw) || p151_get_u32le(&raw[0]) != PNP151_WAL_MAGIC) {
            (void)close(fd);
            return false;
        }
        uint32_t expected = p151_crc32_chain(head, raw, 36u);
        uint32_t stored   = p151_get_u32le(&raw[36]);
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

static inline uint8_t antiparallel_p_np_step_durable(
    const char *wal_path,
    antiparallel_p_np_ctx_t *ctx,
    const antiparallel_p_np_in_t *in,
    antiparallel_p_np_wal_record_t *rec_out
) {
    if (!ctx) {
        return PNP151_GATE_KILL;
    }
    if (!wal_path || !in) {
        ctx->kill_latched = true;
        ctx->lease_rem    = 0u;
        ctx->state        = PNP151_GATE_KILL;
        ctx->pnp_dir      = PNP_DIR_NONE;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return PNP151_GATE_KILL;
    }

    antiparallel_p_np_in_t eff_in = *in;
    eff_in.wal_committed = true;

    antiparallel_p_np_ctx_t cand_ctx = *ctx;
    uint8_t cand_st = antiparallel_p_np_step(&cand_ctx, &eff_in);

    antiparallel_p_np_wal_record_t rec;
    rec.magic          = PNP151_WAL_MAGIC;
    rec.seq_tick       = eff_in.seq_tick;
    rec.gate_state     = cand_st;
    rec.pnp_dir        = cand_ctx.pnp_dir;
    rec.voltage_mv     = cand_ctx.voltage_mv;
    rec.np_scar_mask   = cand_ctx.np_scar_mask;
    rec.np_slot_pad    = (uint16_t)eff_in.np_slot_id;
    rec.pi_residual    = cand_ctx.pi_residual;
    rec.np_w_post      = eff_in.np_w_post;
    rec.p_mirror_stamp = eff_in.p_mirror_stamp;
    rec.cand_id        = eff_in.cand_id;
    rec.wit_id         = eff_in.wit_id;
    rec.crc32_anchor   = 0u;

    uint8_t raw[PNP151_WAL_RECORD_LEN];
    antiparallel_p_np_wal_serialize_40b(&rec, raw);
    rec.crc32_anchor      = p151_crc32_chain(ctx->wal_crc_head, raw, 36u);
    cand_ctx.wal_crc_head = rec.crc32_anchor;

    if (!antiparallel_p_np_wal_append_durable(wal_path, &rec)) {
        ctx->kill_latched = true;
        ctx->lease_rem    = 0u;
        ctx->state        = PNP151_GATE_KILL;
        ctx->pnp_dir      = PNP_DIR_NONE;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return PNP151_GATE_KILL;
    }

    *ctx = cand_ctx;
    if (rec_out) {
        *rec_out = rec;
    }
    return cand_st;
}

#endif /* ANTIPARALLEL_P_NP_WAL_H */
