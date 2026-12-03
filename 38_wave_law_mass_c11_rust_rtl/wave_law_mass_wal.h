#ifndef WAVE_LAW_MASS_WAL_H
#define WAVE_LAW_MASS_WAL_H

/* ============================================================================
 * CARBON 147 — wave_law_mass_wal.h
 * Durable-First POSIX Witness WAL (0600, write + fsync + close < RAM < ACK, 0 malloc)
 * Eksakt 32-byte little-endian vitnepost med IEEE 802.3 CRC-32, katalog-fsync,
 * null dobbelt-close(fd), og transaksjonell /dev/full ENOSPC-kutt til KILL.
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

#include "wave_law_mass_sluice.h"

#define WAVE_WAL_MAGIC 0x57313437u /* "W147" */

typedef struct {
    uint32_t magic;       /* 0x57313437u ("W147") */
    uint32_t seq_tick;
    uint8_t  gate_state;
    uint8_t  m2_sign;
    uint16_t voltage_mv;
    uint32_t cand_id;
    uint32_t wit_id;
    uint64_t m2_mag;
    uint32_t crc32_anchor;
} wave_wal_record_t;

static inline void w147_put_u16le(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
}

static inline void w147_put_u32le(uint8_t *dst, uint32_t v) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline void w147_put_u64le(uint8_t *dst, uint64_t v) {
    for (uint32_t i = 0u; i < 8u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static inline uint32_t w147_get_u32le(const uint8_t *src) {
    return (uint32_t)src[0]
         | ((uint32_t)src[1] << 8u)
         | ((uint32_t)src[2] << 16u)
         | ((uint32_t)src[3] << 24u);
}

static inline uint32_t w147_crc32_chain(uint32_t prev_head, const uint8_t *buf, uint32_t len) {
    uint8_t seed[4];
    w147_put_u32le(seed, prev_head);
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

static inline void wave_wal_serialize_32b(const wave_wal_record_t *rec, uint8_t out_buf[32]) {
    w147_put_u32le(&out_buf[0], rec->magic);
    w147_put_u32le(&out_buf[4], rec->seq_tick);
    out_buf[8] = rec->gate_state;
    out_buf[9] = rec->m2_sign;
    w147_put_u16le(&out_buf[10], rec->voltage_mv);
    w147_put_u32le(&out_buf[12], rec->cand_id);
    w147_put_u32le(&out_buf[16], rec->wit_id);
    w147_put_u64le(&out_buf[20], rec->m2_mag);
    w147_put_u32le(&out_buf[28], rec->crc32_anchor);
}

static inline bool wave_wal_verify_chain(const char *wal_path, uint32_t *out_records, uint32_t *out_head) {
    if (!wal_path) {
        return false;
    }
    int fd = open(wal_path, O_RDONLY);
    if (fd < 0) {
        return false;
    }
    uint32_t head = WAVE_WAL_MAGIC;
    uint32_t count = 0u;
    uint8_t raw[32];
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
        if (w147_get_u32le(&raw[0]) != WAVE_WAL_MAGIC) {
            (void)close(fd);
            return false;
        }
        uint32_t expected = w147_crc32_chain(head, raw, 28u);
        uint32_t stored   = w147_get_u32le(&raw[28]);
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

static inline bool wave_wal_sync_parent_dir(const char *wal_path) {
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

static inline bool wave_wal_append_durable(
    const char *wal_path,
    const wave_wal_record_t *rec
) {
    if (!wal_path || !rec) {
        return false;
    }

    uint8_t raw[32];
    wave_wal_serialize_32b(rec, raw);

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
    if (!wave_wal_sync_parent_dir(wal_path)) {
        return false;
    }
    return true;
}

/* Transaksjonell Durable-First slusetrinn: fsync() FØR ctx i RAM oppdateres! */
static inline gate_state_t wave_sluice_step_durable(
    const char *wal_path,
    wave_ctx_t *ctx,
    const wave_sample_t *in,
    const wave_cfg_t *cfg,
    wave_wal_record_t *rec_out
) {
    if (!ctx) {
        return GATE_KILL;
    }
    if (!wal_path || !in || !cfg) {
        ctx->kill_latched = true;
        ctx->state        = GATE_KILL;
        ctx->m2_sign      = 0u;
        ctx->m2_mag       = 0u;
        ctx->voltage_mv   = 0u;
        return GATE_KILL;
    }

    wave_ctx_t candidate_ctx = *ctx;
    gate_state_t cand_state = wave_sluice_step(&candidate_ctx, in, cfg);

    wave_wal_record_t rec;
    rec.magic        = WAVE_WAL_MAGIC;
    rec.seq_tick     = in->seq_tick;
    rec.gate_state   = (uint8_t)cand_state;
    rec.m2_sign      = candidate_ctx.m2_sign;
    rec.voltage_mv   = candidate_ctx.voltage_mv;
    rec.cand_id      = in->cand_id;
    rec.wit_id       = in->wit_id;
    rec.m2_mag       = candidate_ctx.m2_mag;
    rec.crc32_anchor = 0u;

    uint8_t raw[32];
    wave_wal_serialize_32b(&rec, raw);
    rec.crc32_anchor = w147_crc32_chain(ctx->wal_crc_head, raw, 28u);
    candidate_ctx.wal_crc_head = rec.crc32_anchor;

    if (!wave_wal_append_durable(wal_path, &rec)) {
        /* /dev/full, ENOSPC eller EIO: last_tick, cut_streak og boot_verified i ctx
         * forblir urorte, mens utgangen kutter fail-closed til klebrig KILL (0 mV)! */
        ctx->kill_latched = true;
        ctx->state        = GATE_KILL;
        ctx->m2_sign      = 0u;
        ctx->m2_mag       = 0u;
        ctx->voltage_mv   = 0u;
        return GATE_KILL;
    }

    *ctx = candidate_ctx;
    if (rec_out) {
        *rec_out = rec;
    }
    return cand_state;
}

#endif /* WAVE_LAW_MASS_WAL_H */
