#ifndef SVINGDOR_GF27_HPIS_WAL_H
#define SVINGDOR_GF27_HPIS_WAL_H

/*
 * CARBON 153 — svingdor_gf27_hpis_wal.h (v1.0)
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

#include "svingdor_gf27_hpis_sluice.h"

enum {
    SVD153_WAL_RECORD_BYTES = 40u,
    SVD153_WAL_MAGIC        = 0x53564433u /* "SVD3" */
};

static inline uint32_t svd153_crc32_ieee(const uint8_t *buf, size_t len) {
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

static inline void svd153_put_le16(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
}

static inline void svd153_put_le32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
    dst[2] = (uint8_t)((v >> 16u) & 0xFFu);
    dst[3] = (uint8_t)((v >> 24u) & 0xFFu);
}

static inline uint32_t svd153_get_le32(const uint8_t *src) {
    return ((uint32_t)src[0]) |
           (((uint32_t)src[1]) << 8u) |
           (((uint32_t)src[2]) << 16u) |
           (((uint32_t)src[3]) << 24u);
}

static inline bool svd153_write_all(int fd, const uint8_t *buf, size_t len) {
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

static inline bool svd153_wal_append_durable(
    const char *wal_path,
    const char *dir_path,
    uint32_t *io_prev_crc,
    uint32_t seq_tick,
    uint32_t cand_id,
    uint32_t wit_id,
    uint32_t quad_energy,
    uint16_t epoch_tag,
    uint16_t np_scar_mask,
    uint16_t pi_residual,
    uint8_t verdict,
    uint8_t outcome
) {
    if ((!wal_path) || (!dir_path) || (!io_prev_crc)) {
        return false;
    }
    uint8_t rec[SVD153_WAL_RECORD_BYTES];
    svd153_put_le32(&rec[0], (uint32_t)SVD153_WAL_MAGIC);
    svd153_put_le32(&rec[4], *io_prev_crc);
    svd153_put_le32(&rec[8], seq_tick);
    svd153_put_le32(&rec[12], cand_id);
    svd153_put_le32(&rec[16], wit_id);
    svd153_put_le32(&rec[20], quad_energy);
    svd153_put_le16(&rec[24], epoch_tag);
    svd153_put_le16(&rec[26], np_scar_mask);
    svd153_put_le16(&rec[28], pi_residual);
    rec[30] = verdict;
    rec[31] = outcome;
    svd153_put_le32(&rec[32], 0u);
    uint32_t crc = svd153_crc32_ieee(rec, 36u);
    svd153_put_le32(&rec[36], crc);

    int fd = open(wal_path, O_WRONLY | O_CREAT | O_APPEND, (mode_t)0600);
    if (fd < 0) {
        return false;
    }
    (void)fchmod(fd, (mode_t)0600);
    bool ok = svd153_write_all(fd, rec, sizeof(rec));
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
    if (dfd >= 0) {
        if (fsync(dfd) != 0) {
            (void)close(dfd);
            return false;
        }
        (void)close(dfd);
    }
    *io_prev_crc = crc;
    return true;
}

static inline bool svd153_wal_verify_chain(const char *wal_path, size_t *out_count) {
    if (!wal_path) {
        return false;
    }
    int fd = open(wal_path, O_RDONLY);
    if (fd < 0) {
        return false;
    }
    uint32_t prev_crc  = (uint32_t)SVD153_WAL_MAGIC;
    uint32_t prev_tick = 0u;
    size_t   count     = 0u;
    uint8_t  rec[SVD153_WAL_RECORD_BYTES];

    for (;;) {
        ssize_t n = read(fd, rec, sizeof(rec));
        if (n == 0) {
            break;
        }
        if (n != (ssize_t)sizeof(rec)) {
            (void)close(fd);
            return false;
        }
        if (svd153_get_le32(&rec[0]) != (uint32_t)SVD153_WAL_MAGIC) {
            (void)close(fd);
            return false;
        }
        if (svd153_get_le32(&rec[4]) != prev_crc) {
            (void)close(fd);
            return false;
        }
        uint32_t tick = svd153_get_le32(&rec[8]);
        if ((count > 0u) && (tick <= prev_tick)) {
            (void)close(fd);
            return false;
        }
        uint32_t exp_crc = svd153_crc32_ieee(rec, 36u);
        if (svd153_get_le32(&rec[36]) != exp_crc) {
            (void)close(fd);
            return false;
        }
        prev_crc  = exp_crc;
        prev_tick = tick;
        ++count;
    }
    (void)close(fd);
    if (out_count) {
        *out_count = count;
    }
    return true;
}

#endif /* SVINGDOR_GF27_HPIS_WAL_H */
