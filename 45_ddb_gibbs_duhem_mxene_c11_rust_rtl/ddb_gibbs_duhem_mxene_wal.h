#ifndef DDB_GIBBS_DUHEM_MXENE_WAL_H
#define DDB_GIBBS_DUHEM_MXENE_WAL_H

/*
 * CARBON 154 — ddb_gibbs_duhem_mxene_wal.h (v1.0)
 * Durable-First (fsync < RAM < ACK) 40-byte CRC-32-kjedet vitnelogg (modus 0600).
 * Programvare-kjeder er append-only hash-kjeder, ikke fysiske WORM-medier.
 */

#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "ddb_gibbs_duhem_mxene_sluice.h"

enum {
    DDB154_WAL_RECORD_BYTES = 40u,
    DDB154_WAL_MAGIC        = 0x44444234u /* "DDB4" */
};

static inline uint32_t ddb154_crc32_ieee(const uint8_t *buf, size_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0u; i < len; ++i) {
        crc ^= (uint32_t)buf[i];
        for (unsigned int b = 0u; b < 8u; ++b) {
            uint32_t mask = (uint32_t)-(int32_t)(crc & 1u);
            crc = (crc >> 1u) ^ (0xEDB88320u & mask);
        }
    }
    return ~crc;
}

static inline void ddb154_put_le16(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
}

static inline void ddb154_put_le32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
    dst[2] = (uint8_t)((v >> 16u) & 0xFFu);
    dst[3] = (uint8_t)((v >> 24u) & 0xFFu);
}

static inline uint32_t ddb154_get_le32(const uint8_t *src) {
    return ((uint32_t)src[0]) |
           (((uint32_t)src[1]) << 8u) |
           (((uint32_t)src[2]) << 16u) |
           (((uint32_t)src[3]) << 24u);
}

static inline bool ddb154_write_all(int fd, const uint8_t *buf, size_t len) {
    size_t off = 0u;
    while (off < len) {
        ssize_t n = write(fd, buf + off, len - off);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            return false;
        }
        if (n == 0) {
            return false;
        }
        off += (size_t)n;
    }
    return true;
}

static inline bool ddb154_wal_append_durable(
    const char *wal_path,
    const char *dir_path,
    uint32_t *io_prev_crc,
    uint32_t seq_tick,
    uint32_t cand_id,
    uint32_t wit_id,
    uint32_t gd_residual,
    uint32_t n2_scaled_lhs,
    uint16_t m_sat_mmol,
    uint16_t chem_scar_mask,
    uint16_t pi_residual,
    uint8_t verdict,
    uint8_t outcome
) {
    if ((!wal_path) || (!dir_path) || (!io_prev_crc)) {
        return false;
    }
    uint8_t rec[DDB154_WAL_RECORD_BYTES];
    ddb154_put_le32(&rec[0], (uint32_t)DDB154_WAL_MAGIC);
    ddb154_put_le32(&rec[4], *io_prev_crc);
    ddb154_put_le32(&rec[8], seq_tick);
    ddb154_put_le32(&rec[12], cand_id);
    ddb154_put_le32(&rec[16], wit_id);
    ddb154_put_le32(&rec[20], gd_residual ^ n2_scaled_lhs);
    ddb154_put_le16(&rec[24], m_sat_mmol);
    ddb154_put_le16(&rec[26], chem_scar_mask);
    ddb154_put_le16(&rec[28], pi_residual);
    rec[30] = verdict;
    rec[31] = outcome;
    ddb154_put_le32(&rec[32], n2_scaled_lhs);
    uint32_t crc = ddb154_crc32_ieee(rec, 36u);
    ddb154_put_le32(&rec[36], crc);

    int fd = open(wal_path, O_WRONLY | O_CREAT | O_APPEND, (mode_t)0600);
    if (fd < 0) {
        return false;
    }
    (void)fchmod(fd, (mode_t)0600);
    bool ok = ddb154_write_all(fd, rec, DDB154_WAL_RECORD_BYTES);
    if (ok && (fsync(fd) != 0)) {
        ok = false;
    }
    if (close(fd) != 0) {
        ok = false;
    }
    if (!ok) {
        return false;
    }

    int dfd = open(dir_path, O_RDONLY);
    if (dfd < 0) {
        return false;
    }
    bool dir_ok = (fsync(dfd) == 0);
    (void)close(dfd);
    if (!dir_ok) {
        return false;
    }

    *io_prev_crc = crc;
    return true;
}

static inline bool ddb154_wal_verify_chain(const char *wal_path, size_t *out_records, uint32_t *out_head_crc) {
    if ((!wal_path) || (!out_records) || (!out_head_crc)) {
        return false;
    }
    int fd = open(wal_path, O_RDONLY);
    if (fd < 0) {
        return false;
    }
    uint32_t prev = 0u;
    size_t count = 0u;
    uint8_t rec[DDB154_WAL_RECORD_BYTES];
    for (;;) {
        ssize_t n = read(fd, rec, DDB154_WAL_RECORD_BYTES);
        if (n == 0) {
            break;
        }
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            (void)close(fd);
            return false;
        }
        if ((size_t)n != DDB154_WAL_RECORD_BYTES) {
            (void)close(fd);
            return false;
        }
        if (ddb154_get_le32(&rec[0]) != (uint32_t)DDB154_WAL_MAGIC) {
            (void)close(fd);
            return false;
        }
        if (ddb154_get_le32(&rec[4]) != prev) {
            (void)close(fd);
            return false;
        }
        uint32_t expected_crc = ddb154_crc32_ieee(rec, 36u);
        uint32_t stored_crc   = ddb154_get_le32(&rec[36]);
        if (expected_crc != stored_crc) {
            (void)close(fd);
            return false;
        }
        prev = stored_crc;
        count += 1u;
    }
    (void)close(fd);
    *out_records  = count;
    *out_head_crc = prev;
    return true;
}

#endif /* DDB_GIBBS_DUHEM_MXENE_WAL_H */
