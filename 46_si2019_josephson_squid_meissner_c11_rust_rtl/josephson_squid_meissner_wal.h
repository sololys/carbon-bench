#ifndef JOSEPHSON_SQUID_MEISSNER_WAL_H
#define JOSEPHSON_SQUID_MEISSNER_WAL_H

/*
 * Cell 46 — Durable-First POSIX 0600 Hash-Chained WAL (0 float, 0 malloc)
 * Enforces: write -> fsync(fd) -> close(fd) -> fsync(dir_fd) -> close(dir_fd) -> RAM commit.
 * Any I/O or /dev/full failure cuts immediately to sticky KILL (0x00).
 */

#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "josephson_squid_meissner_sluice.h"

#define JSM155_WAL_RECORD_BYTES 64u

typedef struct {
    uint8_t  chain_head[32];
    uint32_t records_committed;
} jsm155_wal_t;

static inline uint32_t jsm155_rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static inline void jsm155_sha256_64b(const uint8_t msg[64], uint8_t digest[32]) {
    static const uint32_t k[64] = {
        0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
        0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
        0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
        0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
        0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
        0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
        0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
        0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
        0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
        0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
        0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
        0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
        0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
        0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
        0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
        0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
    };
    uint32_t h[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    uint8_t blocks[128];
    memset(blocks, 0, sizeof(blocks));
    memcpy(blocks, msg, 64u);
    blocks[64] = 0x80u;
    blocks[126] = 0x02u; /* 512 bits = 0x0200 */
    blocks[127] = 0x00u;

    for (uint32_t blk = 0u; blk < 2u; ++blk) {
        uint32_t w[64];
        const uint8_t *p = &blocks[blk * 64u];
        for (uint32_t i = 0u; i < 16u; ++i) {
            w[i] = ((uint32_t)p[i * 4u] << 24u) |
                   ((uint32_t)p[i * 4u + 1u] << 16u) |
                   ((uint32_t)p[i * 4u + 2u] << 8u) |
                   (uint32_t)p[i * 4u + 3u];
        }
        for (uint32_t i = 16u; i < 64u; ++i) {
            uint32_t s0 = jsm155_rotr32(w[i - 15u], 7u) ^ jsm155_rotr32(w[i - 15u], 18u) ^ (w[i - 15u] >> 3u);
            uint32_t s1 = jsm155_rotr32(w[i - 2u], 17u) ^ jsm155_rotr32(w[i - 2u], 19u) ^ (w[i - 2u] >> 10u);
            w[i] = w[i - 16u] + s0 + w[i - 7u] + s1;
        }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
        uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
        for (uint32_t i = 0u; i < 64u; ++i) {
            uint32_t s1 = jsm155_rotr32(e, 6u) ^ jsm155_rotr32(e, 11u) ^ jsm155_rotr32(e, 25u);
            uint32_t ch = (e & f) ^ ((~e) & g);
            uint32_t t1 = hh + s1 + ch + k[i] + w[i];
            uint32_t s0 = jsm155_rotr32(a, 2u) ^ jsm155_rotr32(a, 13u) ^ jsm155_rotr32(a, 22u);
            uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            uint32_t t2 = s0 + maj;
            hh = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d;
        h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }
    for (uint32_t i = 0u; i < 8u; ++i) {
        digest[i * 4u]      = (uint8_t)(h[i] >> 24u);
        digest[i * 4u + 1u] = (uint8_t)(h[i] >> 16u);
        digest[i * 4u + 2u] = (uint8_t)(h[i] >> 8u);
        digest[i * 4u + 3u] = (uint8_t)h[i];
    }
}

static inline void jsm155_put_le32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
    dst[2] = (uint8_t)((v >> 16u) & 0xFFu);
    dst[3] = (uint8_t)((v >> 24u) & 0xFFu);
}

static inline void jsm155_wal_init(jsm155_wal_t *wal) {
    memset(wal->chain_head, 0, sizeof(wal->chain_head));
    wal->records_committed = 0u;
}

static inline bool jsm155_wal_append_durable(
    jsm155_wal_t *wal,
    jsm155_ctx_t *ctx,
    jsm155_output_t *out,
    const char *wal_path,
    const char *dir_path,
    const jsm155_input_t *in
) {
    uint8_t payload[64];
    memset(payload, 0, sizeof(payload));
    memcpy(payload, wal->chain_head, 32u);
    jsm155_put_le32(&payload[32], in->seq_tick);
    jsm155_put_le32(&payload[36], (uint32_t)in->temp_uk);
    jsm155_put_le32(&payload[40], in->freq_khz);
    jsm155_put_le32(&payload[44], in->shapiro_pv);
    jsm155_put_le32(&payload[48], out->beta_prod);
    payload[52] = out->state;
    payload[53] = out->scar_mask;
    payload[54] = out->fault_code;
    payload[55] = in->flags;
    payload[56] = (uint8_t)(out->pi_comb & 0xFFu);
    payload[57] = (uint8_t)((out->pi_comb >> 8u) & 0xFFu);
    payload[58] = (uint8_t)(out->voltage_mv & 0xFFu);
    payload[59] = (uint8_t)((out->voltage_mv >> 8u) & 0xFFu);

    uint8_t next_digest[32];
    jsm155_sha256_64b(payload, next_digest);

    uint8_t record[JSM155_WAL_RECORD_BYTES];
    memcpy(record, payload, 32u);
    memcpy(&record[32], next_digest, 32u);

    int fd = open(wal_path, O_WRONLY | O_CREAT | O_APPEND, S_IRUSR | S_IWUSR);
    if (fd < 0) {
        ctx->state = JSM155_STATE_KILL;
        out->state = JSM155_STATE_KILL;
        out->voltage_mv = 0u;
        out->crowbar_active = 1u;
        return false;
    }

    size_t written = 0u;
    while (written < JSM155_WAL_RECORD_BYTES) {
        ssize_t n = write(fd, &record[written], JSM155_WAL_RECORD_BYTES - written);
        if (n <= 0) {
            (void)close(fd);
            ctx->state = JSM155_STATE_KILL;
            out->state = JSM155_STATE_KILL;
            out->voltage_mv = 0u;
            out->crowbar_active = 1u;
            return false;
        }
        written += (size_t)n;
    }

    if (fsync(fd) != 0) {
        (void)close(fd);
        ctx->state = JSM155_STATE_KILL;
        out->state = JSM155_STATE_KILL;
        out->voltage_mv = 0u;
        out->crowbar_active = 1u;
        return false;
    }
    if (close(fd) != 0) {
        ctx->state = JSM155_STATE_KILL;
        out->state = JSM155_STATE_KILL;
        out->voltage_mv = 0u;
        out->crowbar_active = 1u;
        return false;
    }

    int dir_fd = open(dir_path, O_RDONLY);
    if (dir_fd < 0) {
        ctx->state = JSM155_STATE_KILL;
        out->state = JSM155_STATE_KILL;
        out->voltage_mv = 0u;
        out->crowbar_active = 1u;
        return false;
    }
    if (fsync(dir_fd) != 0) {
        (void)close(dir_fd);
        ctx->state = JSM155_STATE_KILL;
        out->state = JSM155_STATE_KILL;
        out->voltage_mv = 0u;
        out->crowbar_active = 1u;
        return false;
    }
    if (close(dir_fd) != 0) {
        ctx->state = JSM155_STATE_KILL;
        out->state = JSM155_STATE_KILL;
        out->voltage_mv = 0u;
        out->crowbar_active = 1u;
        return false;
    }

    memcpy(wal->chain_head, next_digest, 32u);
    wal->records_committed += 1u;
    return true;
}

#endif /* JOSEPHSON_SQUID_MEISSNER_WAL_H */
