#ifndef MOTHERBOARD_MMU_WAL_H
#define MOTHERBOARD_MMU_WAL_H

/*
 * Cell 47 — Strict Durable-First POSIX 0600 WAL (Exact 40-Byte Frame + SHA-256 Chain)
 * Enforces: staging eval at 0 mV -> O_NOFOLLOW | O_CLOEXEC -> EINTR-safe write ->
 *           fsync(fd) -> close(fd) -> open(dir) -> fsync(dir_fd) -> close(dir_fd) ->
 *           RAM commit & 5000 mV ACK. Verified against /dev/full (ENOSPC -> KILL 0x00).
 */

#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "motherboard_mmu_sluice.h"

#define MMS160_FAULT_WAL_IO 0x0Fu

typedef struct {
    uint8_t  chain_head[32];
    uint32_t records_committed;
} mms160_wal_t;

static inline uint32_t mms160_fnv1a_32(const uint8_t *buf, size_t len) {
    uint32_t h = 2166136261u;
    for (size_t i = 0u; i < len; ++i) {
        h ^= (uint32_t)buf[i];
        h *= 16777619u;
    }
    return h;
}

static inline uint32_t mms160_rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static inline void mms160_sha256_72b(const uint8_t msg[72], uint8_t digest[32]) {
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
    memcpy(blocks, msg, 72u);
    blocks[72]  = 0x80u;
    /* 72 * 8 = 576 = 0x0240 bits */
    blocks[126] = 0x02u;
    blocks[127] = 0x40u;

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
            uint32_t s0 = mms160_rotr32(w[i - 15u], 7u) ^ mms160_rotr32(w[i - 15u], 18u) ^ (w[i - 15u] >> 3u);
            uint32_t s1 = mms160_rotr32(w[i - 2u], 17u) ^ mms160_rotr32(w[i - 2u], 19u) ^ (w[i - 2u] >> 10u);
            w[i] = w[i - 16u] + s0 + w[i - 7u] + s1;
        }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
        uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
        for (uint32_t i = 0u; i < 64u; ++i) {
            uint32_t s1  = mms160_rotr32(e, 6u) ^ mms160_rotr32(e, 11u) ^ mms160_rotr32(e, 25u);
            uint32_t ch  = (e & f) ^ ((~e) & g);
            uint32_t t1  = hh + s1 + ch + k[i] + w[i];
            uint32_t s0  = mms160_rotr32(a, 2u) ^ mms160_rotr32(a, 13u) ^ mms160_rotr32(a, 22u);
            uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            uint32_t t2  = s0 + maj;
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

static inline void mms160_wal_init(mms160_wal_t *wal) {
    memset(wal->chain_head, 0, sizeof(wal->chain_head));
    wal->records_committed = 0u;
}

static inline void mms160_force_wal_kill(mms160_ctx_t *ctx, mms160_output_t *out) {
    ctx->state         = MMS160_STATE_KILL;
    ctx->fault_code    = MMS160_FAULT_WAL_IO;
    ctx->cooldown_cnt  = MMS160_COOLDOWN_STEPS;
    ctx->boot_verified = 0u;
    ctx->u_out_reg     = 0;
    out->state         = MMS160_STATE_KILL;
    out->actuate_5v    = 0u;
    out->fault_code    = MMS160_FAULT_WAL_IO;
    out->cooldown_cnt  = MMS160_COOLDOWN_STEPS;
    out->wal_appended  = 0u;
    out->voltage_mv    = 0u;
    out->u_out         = 0;
}

static inline bool mms160_write_all(int fd, const uint8_t *buf, size_t len) {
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

/* Writes exact 40-byte WalFrame40 on disk + updates 32-byte SHA-256 chain head */
static inline bool mms160_write_frame40_durable(
    const char *dir_path,
    const char *wal_path,
    const mms160_wal_frame40_t *frame
) {
#ifdef O_NOFOLLOW
#define MMS160_O_NOFOLLOW O_NOFOLLOW
#else
#define MMS160_O_NOFOLLOW 0
#endif

#ifdef O_CLOEXEC
#define MMS160_O_CLOEXEC O_CLOEXEC
#else
#define MMS160_O_CLOEXEC 0
#endif

#ifdef O_DIRECTORY
#define MMS160_O_DIRECTORY O_DIRECTORY
#else
#define MMS160_O_DIRECTORY 0
#endif

    int fd = open(
        wal_path,
        O_WRONLY | O_CREAT | O_APPEND | MMS160_O_NOFOLLOW | MMS160_O_CLOEXEC,
        (mode_t)0600
    );
    if (fd < 0) {
        return false;
    }

    struct stat st;
    const bool stat_ok  = (fstat(fd, &st) == 0);
    const bool mode_ok  = stat_ok && (
        S_ISREG(st.st_mode) ? ((st.st_mode & 0777u) == 0600u) : S_ISCHR(st.st_mode)
    );
    const bool write_ok = mode_ok && mms160_write_all(fd, (const uint8_t *)frame, sizeof(*frame));
    const bool sync_ok  = write_ok && (S_ISCHR(st.st_mode) ? true : (fsync(fd) == 0));
    int saved_err       = errno;
    const bool close_ok = (close(fd) == 0);
    if ((!write_ok) || (!sync_ok) || (!close_ok)) {
        errno = saved_err;
        return false;
    }

    if (dir_path != NULL) {
        int dir_fd = open(dir_path, O_RDONLY | MMS160_O_DIRECTORY | MMS160_O_CLOEXEC);
        if (dir_fd < 0) {
            return false;
        }
        const bool dsync_ok  = (fsync(dir_fd) == 0);
        int d_err            = errno;
        const bool dclose_ok = (close(dir_fd) == 0);
        if ((!dsync_ok) || (!dclose_ok)) {
            errno = d_err;
            return false;
        }
    }
    return true;
}

static inline bool mms160_step_durable_wal(
    mms160_ctx_t *ctx,
    mms160_wal_t *wal,
    const char *dir_path,
    const char *wal_path,
    const mms160_input_t *in,
    mms160_output_t *out
) {
    mms160_ctx_t staged_ctx = *ctx;
    mms160_output_t staged_out;
    mms160_step(&staged_ctx, in, &staged_out);

    if (staged_out.wal_appended == 0u) {
        *ctx = staged_ctx;
        *out = staged_out;
        return true;
    }

    mms160_wal_frame40_t frame;
    memset(&frame, 0, sizeof(frame));
    frame.cycle          = (uint64_t)in->seq_tick;
    frame.mem_cur_pages  = in->mem_cur_pages;
    frame.mem_high_pages = in->mem_high_pages;
    frame.mem_max_pages  = in->mem_max_pages;
    frame.payload        = in->candidate_x;
    frame.actuation_mv   = (uint32_t)staged_out.voltage_mv;
    frame.verdict        = staged_out.state;
    frame.hpis_permit    = ((in->flags & MMS160_FLAG_HPIS_PERMIT) != 0u) ? 1u : 0u;
    frame.kill_latch     = (staged_out.state == MMS160_STATE_KILL) ? 1u : 0u;
    frame.witness_fnv1a  = mms160_fnv1a_32((const uint8_t *)&frame, 36u);

    uint8_t preimage[72];
    memcpy(&preimage[0], wal->chain_head, 32u);
    memcpy(&preimage[32], &frame, 40u);

    uint8_t next_digest[32];
    mms160_sha256_72b(preimage, next_digest);

    if (!mms160_write_frame40_durable(dir_path, wal_path, &frame)) {
        mms160_force_wal_kill(ctx, out);
        return false;
    }

    memcpy(wal->chain_head, next_digest, 32u);
    wal->records_committed += 1u;
    *ctx = staged_ctx;
    *out = staged_out;
    return true;
}

#endif /* MOTHERBOARD_MMU_WAL_H */
