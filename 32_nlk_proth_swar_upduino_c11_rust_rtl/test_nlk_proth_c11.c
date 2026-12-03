/* ============================================================================
 * CARBON 140 — test_nlk_proth_c11.c
 * 36-Vector Canonical Parity + 1M Barrett Edge Verification + Mode-0600
 * Durable-First (fsync < RAM < ACK) 256-Byte SHA-256 WAL + /dev/full Test
 * ============================================================================ */

#define _POSIX_C_SOURCE 200809L

#include "nlk_proth_swar.h"

#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* Compact self-contained pure-integer FIPS 180-4 SHA-256 (0 FP) */
static const uint32_t K_SHA256[64] = {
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

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static void sha256_block(uint32_t h[8], const uint8_t blk[64]) {
    uint32_t w[64];
    for (uint32_t i = 0u; i < 16u; ++i) {
        uint32_t j = i * 4u;
        w[i] = ((uint32_t)blk[j] << 24u) | ((uint32_t)blk[j + 1u] << 16u) |
               ((uint32_t)blk[j + 2u] << 8u) | (uint32_t)blk[j + 3u];
    }
    for (uint32_t i = 16u; i < 64u; ++i) {
        uint32_t s0 = rotr32(w[i - 15u], 7u) ^ rotr32(w[i - 15u], 18u) ^ (w[i - 15u] >> 3u);
        uint32_t s1 = rotr32(w[i - 2u], 17u) ^ rotr32(w[i - 2u], 19u) ^ (w[i - 2u] >> 10u);
        w[i] = w[i - 16u] + s0 + w[i - 7u] + s1;
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
    uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
    for (uint32_t i = 0u; i < 64u; ++i) {
        uint32_t s1  = rotr32(e, 6u) ^ rotr32(e, 11u) ^ rotr32(e, 25u);
        uint32_t ch  = (e & f) ^ ((~e) & g);
        uint32_t t1  = hh + s1 + ch + K_SHA256[i] + w[i];
        uint32_t s0  = rotr32(a, 2u) ^ rotr32(a, 13u) ^ rotr32(a, 22u);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2  = s0 + maj;
        hh = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d;
    h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
}

static void sha256_224b(const uint8_t msg[224], uint8_t digest[32]) {
    uint32_t h[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    sha256_block(h, msg + 0);
    sha256_block(h, msg + 64);
    sha256_block(h, msg + 128);
    uint8_t pad[64];
    memset(pad, 0, sizeof(pad));
    memcpy(pad, msg + 192, 32u);
    pad[32] = 0x80u;
    /* 224 bytes = 1792 bits = 0x0700 */
    pad[62] = 0x07u;
    pad[63] = 0x00u;
    sha256_block(h, pad);
    for (uint32_t i = 0u; i < 8u; ++i) {
        digest[i * 4u + 0u] = (uint8_t)(h[i] >> 24u);
        digest[i * 4u + 1u] = (uint8_t)(h[i] >> 16u);
        digest[i * 4u + 2u] = (uint8_t)(h[i] >> 8u);
        digest[i * 4u + 3u] = (uint8_t)(h[i]);
    }
}

static inline void put_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24u);
    p[1] = (uint8_t)(v >> 16u);
    p[2] = (uint8_t)(v >> 8u);
    p[3] = (uint8_t)(v);
}

static inline void put_be16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8u);
    p[1] = (uint8_t)(v);
}

/* Durable-First (fsync < RAM < ACK) 256B SHA-256 WAL append (mode 0600).
 * On I/O failure: sha256_head in RAM remains untouched, sluice cuts to KILL! */
static int nlk_wal_append_durable(const char *path,
                                  uint8_t sha256_head[32],
                                  nlk_proth_state_t *s,
                                  const nlk_proth_in_t *in) {
    uint8_t rec[256];
    memset(rec, 0, sizeof(rec));
    memcpy(rec, "NLKP140\x01", 8u);
    memcpy(rec + 8u, sha256_head, 32u);
    put_be32(rec + 40u, in->seq_num);
    put_be32(rec + 44u, in->bf_u_in);
    put_be32(rec + 48u, in->bf_v_in);
    put_be32(rec + 52u, in->bf_w_in);
    put_be32(rec + 56u, s->bf_u_out);
    put_be32(rec + 60u, s->bf_v_out);
    put_be32(rec + 64u, s->y_out);
    put_be32(rec + 68u, s->wal_tag);
    put_be16(rec + 72u, in->wit_tag);
    put_be16(rec + 74u, in->cand_tag);
    put_be16(rec + 76u, s->u_act_mv);
    put_be16(rec + 78u, s->commit_count);
    rec[80] = s->gate;
    rec[81] = s->reason;
    rec[82] = in->probe_idx;
    rec[83] = in->gap_mode;

    uint8_t next_digest[32];
    sha256_224b(rec, next_digest);
    memcpy(rec + 224u, next_digest, 32u);

    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, (mode_t)0600);
    if (fd < 0) {
        goto io_fail;
    }
    struct stat st_fd;
    int is_reg = 0;
    if (fstat(fd, &st_fd) == 0 && S_ISREG(st_fd.st_mode)) {
        is_reg = 1;
        if (fchmod(fd, (mode_t)0600) != 0) {
            (void)close(fd);
            goto io_fail;
        }
    }
    size_t off = 0u;
    while (off < sizeof(rec)) {
        ssize_t nw = write(fd, rec + off, sizeof(rec) - off);
        if (nw < 0) {
            if (errno == EINTR) {
                continue;
            }
            (void)close(fd);
            goto io_fail;
        }
        if (nw == 0) {
            (void)close(fd);
            goto io_fail;
        }
        off += (size_t)nw;
    }
    if (fsync(fd) != 0) {
        (void)close(fd);
        goto io_fail;
    }
    if (close(fd) != 0) {
        goto io_fail;
    }
    if (is_reg != 0) {
        /* Sync parent directory entry so new WAL file survives power loss */
        const char *slash = strrchr(path, '/');
        char dir_buf[512];
        if (slash != NULL && (size_t)(slash - path) < sizeof(dir_buf)) {
            size_t dlen = (slash == path) ? 1u : (size_t)(slash - path);
            memcpy(dir_buf, path, dlen);
            dir_buf[dlen] = '\0';
        } else {
            memcpy(dir_buf, ".", 2u);
        }
        int dfd = open(dir_buf, O_RDONLY);
        if (dfd < 0) {
            goto io_fail;
        }
        if (fsync(dfd) != 0) {
            (void)close(dfd);
            goto io_fail;
        }
        (void)close(dfd);
    }

    /* Durable commit confirmed -> ONLY NOW advance RAM head */
    memcpy(sha256_head, next_digest, 32u);
    return 0;

io_fail:
    s->kill_latched    = 1u;
    s->monitor_coupled = 0u;
    s->actuator_v_en   = 0u;
    s->u_act_mv        = 0u;
    s->y_out           = 0u;
    s->gate            = NLK_GATE_KILL;
    s->reason          = NLK_RSN_KILL_FIELD_PAD;
    return -1;
}

/* Exact primes < 256 packed in four 64-bit words (verified against sieve at startup) */
static const uint64_t PRIMES_W0 = 0x28208A20A08A28ACULL;
static const uint64_t PRIMES_W1 = 0x800228A202088288ULL;
static const uint64_t PRIMES_W2 = 0x8028208820A00A08ULL;
static const uint64_t PRIMES_W3 = 0x08028228800800A2ULL;

static int verify_prime_words256(void) {
    const uint64_t words[4] = { PRIMES_W0, PRIMES_W1, PRIMES_W2, PRIMES_W3 };
    for (uint32_t n = 0u; n < 256u; ++n) {
        uint32_t is_p = (n >= 2u) ? 1u : 0u;
        for (uint32_t d = 2u; d * d <= n; ++d) {
            if ((n % d) == 0u) {
                is_p = 0u;
                break;
            }
        }
        uint32_t bit = (uint32_t)((words[n >> 6u] >> (n & 63u)) & 1ULL);
        if (bit != is_p) {
            return -1;
        }
    }
    return 0;
}

static nlk_proth_in_t make_nominal(uint32_t u, uint32_t v, uint32_t w,
                                   uint8_t probe_idx, uint8_t gap_mode,
                                   uint32_t seq) {
    nlk_proth_in_t in;
    memset(&in, 0, sizeof(in));
    in.gap_mode  = gap_mode;
    in.bf_u_in   = u;
    in.bf_v_in   = v;
    in.bf_w_in   = w;
    nlk_proth_butterfly(u, v, w, &in.cand_bf_u, &in.cand_bf_v);
    in.a_bits[0] = PRIMES_W0;
    in.a_bits[1] = PRIMES_W1;
    in.b_bits[0] = PRIMES_W0;
    in.b_bits[1] = PRIMES_W1;
    if (gap_mode != 0u) {
        in.a_bits[2] = PRIMES_W2;
        in.a_bits[3] = PRIMES_W3;
        in.b_bits[2] = PRIMES_W2;
        in.b_bits[3] = PRIMES_W3;
    }
    in.probe_idx    = probe_idx;
    uint32_t c      = nlk_swar_eval256(in.a_bits, in.b_bits, probe_idx, gap_mode);
    in.ntt_conv_val = c;
    in.y_cand_conv  = c;
    in.seq_num      = seq;
    in.meas_en      = 1u;
    in.meas_stale   = 0u;
    in.e_err        = 2u;
    in.sigma_ref    = 10u;
    in.hash_valid   = 1u;
    in.wal_ready    = 1u;
    in.l2_profile   = 1u;
    in.hw_verified  = 1u;
    in.ext_wit_ok   = 1u;
    in.cand_tag     = 0x0140u;
    in.wit_tag      = 0xBEEFu;
    return in;
}

static void print_vec(uint32_t idx, const nlk_proth_state_t *s) {
    uint64_t pw = nlk_proth_parity_word(s);
    printf("VEC %02u: %016" PRIX64 ":0x%02X:0x%02X:%u:%u:%09u:%09u\n",
           idx, pw, s->gate, s->reason, s->u_act_mv, s->y_out, s->bf_u_out, s->bf_v_out);
}

static int verify_barrett_1m(void) {
    /* Exhaustive corner grid + deterministic LCG sweep over [0, p-1]^2 */
    const uint32_t corners[10] = {
        0u, 1u, 2u, 3u, 65535u, 65536u,
        NLK_PROTH_W8, NLK_PROTH_P / 2u, NLK_PROTH_P - 2u, NLK_PROTH_P - 1u
    };
    for (uint32_t i = 0u; i < 10u; ++i) {
        for (uint32_t j = 0u; j < 10u; ++j) {
            uint32_t got = nlk_proth_mul_barrett(corners[i], corners[j]);
            uint32_t exp = (uint32_t)(((uint64_t)corners[i] * (uint64_t)corners[j]) % (uint64_t)NLK_PROTH_P);
            if (got != exp) {
                return -1;
            }
        }
    }
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    for (uint32_t k = 0u; k < 1000000u; ++k) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        uint32_t a = (uint32_t)(rng >> 32u) % NLK_PROTH_P;
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        uint32_t b = (uint32_t)(rng >> 32u) % NLK_PROTH_P;
        uint32_t got = nlk_proth_mul_barrett(a, b);
        uint32_t exp = (uint32_t)(((uint64_t)a * (uint64_t)b) % (uint64_t)NLK_PROTH_P);
        if (got != exp) {
            return -2;
        }
    }
    return 0;
}

int main(int argc, char **argv) {
    if (verify_prime_words256() != 0 || verify_barrett_1m() != 0) {
        fprintf(stderr, "Prime sieve or Barrett 1M verification failed\n");
        return 1;
    }

    const char *wal_path = (argc > 1) ? argv[1] : NULL;
    uint8_t wal_head[32];
    memset(wal_head, 0x42, sizeof(wal_head));

    nlk_proth_state_t s;
    nlk_proth_init(&s);
    nlk_proth_in_t in;

    /* V01: Mandatory startup calibration HOLD on first clean frame (0 mV, unlocks boot_verified) */
    in = make_nominal(NLK_PROTH_P - 1u, NLK_PROTH_P - 1u, NLK_PROTH_P - 1u, 30u, 0u, 1u);
    nlk_proth_step(&s, &in); print_vec(1u, &s);

    /* V02: Barrett max-edge (p-1)*(p-1) wrap + Goldbach 30 (6 pairs) -> OPEN 5000 mV */
    in = make_nominal(NLK_PROTH_P - 1u, NLK_PROTH_P - 1u, NLK_PROTH_P - 1u, 30u, 0u, 2u);
    nlk_proth_step(&s, &in); print_vec(2u, &s);
    if (wal_path != NULL && nlk_wal_append_durable(wal_path, wal_head, &s, &in) != 0) return 2;

    /* V03: SWAR word-boundary rem==63 (probe_idx=63: 2+61=63 -> 2 pairs) -> OPEN */
    in = make_nominal(123456789u, 876543210u, NLK_PROTH_W8, 63u, 0u, 3u);
    nlk_proth_step(&s, &in); print_vec(3u, &s);
    if (wal_path != NULL && nlk_wal_append_durable(wal_path, wal_head, &s, &in) != 0) return 2;

    /* V04: SWAR cross-word boundary rem==63 across word 1->0 (probe_idx=127 -> 0 pairs) -> OPEN */
    in = make_nominal(555555555u, 777777777u, NLK_PROTH_P - 2u, 127u, 0u, 4u);
    nlk_proth_step(&s, &in); print_vec(4u, &s);

    /* V05: SWAR upper-half overlap Goldbach 128 (6 pairs) -> OPEN */
    in = make_nominal(0u, NLK_PROTH_P - 1u, NLK_PROTH_W8, 128u, 0u, 5u);
    nlk_proth_step(&s, &in); print_vec(5u, &s);

    /* V06: Prime-gap mode (gap_mode=1, Twins d=2 in <256 -> 17 pairs) -> OPEN */
    in = make_nominal(314159265u, 271828182u, NLK_PROTH_W8, 2u, 1u, 6u);
    nlk_proth_step(&s, &in); print_vec(6u, &s);

    /* V07: Prime-gap mode (gap_mode=1, Sexy primes d=6 in <256 -> 29 pairs) -> OPEN */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 6u, 1u, 7u);
    nlk_proth_step(&s, &in); print_vec(7u, &s);

    /* V08: Zero-padding breach in Goldbach mode (a_bits[2] != 0) -> KILL */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 8u);
    in.a_bits[2] = 1ULL;
    nlk_proth_step(&s, &in); print_vec(8u, &s);

    /* V09: Sticky KILL blocks valid step -> KILL */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 9u);
    nlk_proth_step(&s, &in); print_vec(9u, &s);

    /* V10: Warm reset preserves sticky KILL & seq_prev -> KILL */
    nlk_proth_warm_reset(&s);
    print_vec(10u, &s);

    /* V11: L01 reset denied when selftest_ok == 0 -> KILL */
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 0u; in.seq_num = 10u;
    nlk_proth_step(&s, &in); print_vec(11u, &s);

    /* V12: Held-high L01 strobe (no rising edge!) denied even with selftest_ok=1 -> KILL */
    in.selftest_ok = 1u; in.seq_num = 11u;
    nlk_proth_step(&s, &in); print_vec(12u, &s);

    /* V13: Release L01 strobe low (re-arms edge detector, still KILL) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 11u);
    nlk_proth_step(&s, &in); print_vec(13u, &s);

    /* V14: L01 rising edge denied on replay seq_num <= seq_prev (seq=7 <= 7) -> KILL */
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 7u;
    nlk_proth_step(&s, &in); print_vec(14u, &s);

    /* V15: Drop strobe via nominal (still KILL), then valid rising-edge L01 reset (seq=12 > 7) -> HOLD */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 11u);
    nlk_proth_step(&s, &in);
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 12u;
    nlk_proth_step(&s, &in); print_vec(15u, &s);

    /* V16: Non-canonical field element (bf_u_in == PROTH_P) -> KILL */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 13u);
    in.bf_u_in = NLK_PROTH_P;
    nlk_proth_step(&s, &in); print_vec(16u, &s);

    /* V17: Valid L01 reset + Butterfly sabotage (cand_bf_v ^= 1) -> KILL */
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 14u;
    nlk_proth_step(&s, &in);
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 15u);
    in.cand_bf_v ^= 1u;
    nlk_proth_step(&s, &in); print_vec(17u, &s);

    /* V18: Valid L01 reset + SWAR vs NTT mismatch (ntt_conv_val + 1) -> KILL */
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 16u;
    nlk_proth_step(&s, &in);
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 17u);
    in.ntt_conv_val += 1u;
    nlk_proth_step(&s, &in); print_vec(18u, &s);

    /* V19: Valid L01 reset + Landauer floor -1 rJ violation (3 bits -> 7956917 rJ) -> KILL */
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 18u;
    nlk_proth_step(&s, &in);
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 19u);
    in.bits_erased = 3u;
    in.q_diss_rj   = 3ULL * (uint64_t)NLK_LANDAUER_RJ_PER_BIT - 1ULL;
    nlk_proth_step(&s, &in); print_vec(19u, &s);

    /* V20: Valid L01 reset + Degenerate zero threshold (meas_en=1, sigma_ref=0) -> KILL */
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 20u;
    nlk_proth_step(&s, &in);
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 21u);
    in.meas_en = 1u; in.sigma_ref = 0u;
    nlk_proth_step(&s, &in); print_vec(20u, &s);

    /* V21: Trip-free active ext_kill overrides valid L01 reset -> KILL */
    memset(&in, 0, sizeof(in));
    in.ext_kill = 1u; in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 22u;
    nlk_proth_step(&s, &in); print_vec(21u, &s);

    /* V22: Release strobe, valid L01 reset (seq=23), calibration frame (seq=24) -> HOLD (0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 22u);
    nlk_proth_step(&s, &in);
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 23u;
    nlk_proth_step(&s, &in);
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 24u);
    nlk_proth_step(&s, &in); print_vec(22u, &s);

    /* V23: Exact Landauer floor (3 bits = 7956918 rJ) + Verified L2 -> OPEN (5000 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 25u);
    in.bits_erased = 3u;
    in.q_diss_rj   = 3ULL * (uint64_t)NLK_LANDAUER_RJ_PER_BIT;
    nlk_proth_step(&s, &in); print_vec(23u, &s);
    if (wal_path != NULL && nlk_wal_append_durable(wal_path, wal_head, &s, &in) != 0) return 2;

    /* V24: Free-witness attack (wit_tag == cand_tag) -> HOLD (0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 26u);
    in.wit_tag = in.cand_tag;
    nlk_proth_step(&s, &in); print_vec(24u, &s);

    /* V25: Zero-witness attack (wit_tag == 0) -> HOLD (0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 26u);
    in.wit_tag = 0u;
    nlk_proth_step(&s, &in); print_vec(25u, &s);

    /* V26: Unverified hardware in L2 profile -> HOLD (0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 26u);
    in.hw_verified = 0u;
    nlk_proth_step(&s, &in); print_vec(26u, &s);

    /* V27: WAL not ready -> HOLD (0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 26u);
    in.wal_ready = 0u;
    nlk_proth_step(&s, &in); print_vec(27u, &s);

    /* V28: Rational lower knife-edge (10*e == 9*sigma) -> HOLD (0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 26u);
    in.e_err = 9u; in.sigma_ref = 10u;
    nlk_proth_step(&s, &in); print_vec(28u, &s);

    /* V29: Crash window between commit and observe -> TRAP (0x5A, 0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 26u);
    in.crash_inject = 1u;
    nlk_proth_step(&s, &in); print_vec(29u, &s);

    /* V30: Sticky TRAP blocks valid step -> TRAP (0x5A, 0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 27u);
    nlk_proth_step(&s, &in); print_vec(30u, &s);

    /* V31: Rational upper breach (10*e > 15*sigma) escalates TRAP -> KILL (0x00) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 28u);
    in.e_err = 15001u; in.sigma_ref = 10000u;
    nlk_proth_step(&s, &in); print_vec(31u, &s);

    /* V32: Valid L01 reset + Calibration + Primorial Goldbach 210 (<128 primes -> 8 pairs) -> OPEN */
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 29u;
    nlk_proth_step(&s, &in);
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 30u);
    nlk_proth_step(&s, &in);
    in = make_nominal(42u, 137u, NLK_PROTH_W8, 210u, 0u, 31u);
    /* For 210 = p1 + p2, p2 can reach 207 (> 127), so use gap_mode=0 with <128 primes:
     * primes <= 127 summing to 210: (83,127),(97,113),(101,109),(103,107) & reverses = 8 pairs! */
    nlk_proth_step(&s, &in); print_vec(32u, &s);
    if (wal_path != NULL && nlk_wal_append_durable(wal_path, wal_head, &s, &in) != 0) return 2;

    /* V33: Blind L2 actuation (l2_profile=1, meas_en=0) rejected -> HOLD (0 mV) */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 32u);
    in.meas_en = 0u;
    nlk_proth_step(&s, &in); print_vec(33u, &s);

    /* V34: 37-bit upper-bit sigma_ref (0x10000000, e_err=0x01000000: 10*e < 9*sigma) -> OPEN */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 32u);
    in.e_err = 0x01000000u; in.sigma_ref = 0x10000000u;
    nlk_proth_step(&s, &in); print_vec(34u, &s);

    /* V35: 37-bit upper-bit breach (sigma_ref=0x10000000, e_err=0x18000001: 10*e > 15*sigma) -> KILL */
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 33u);
    in.e_err = 0x18000001u; in.sigma_ref = 0x10000000u;
    nlk_proth_step(&s, &in); print_vec(35u, &s);

    /* V36: Valid L01 reset + Max 30-bit out-of-field 0x3FFFFFFF (>= PROTH_P) -> KILL */
    memset(&in, 0, sizeof(in));
    in.l01_reset_stb = 1u; in.l01_token = NLK_L01_TOKEN_MAGIC; in.selftest_ok = 1u; in.seq_num = 34u;
    nlk_proth_step(&s, &in);
    in = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 35u);
    in.bf_u_in = 0x3FFFFFFFu; in.bf_v_in = 0x3FFFFFFFu; in.bf_w_in = 0x3FFFFFFFu;
    nlk_proth_step(&s, &in); print_vec(36u, &s);

    /* Hostile UINT32_MAX sanity check in C11 (zero UB) */
    {
        nlk_proth_state_t s_max;
        nlk_proth_init(&s_max);
        nlk_proth_in_t in_max = make_nominal(10u, 20u, NLK_PROTH_W8, 30u, 0u, 1u);
        in_max.bf_u_in = 0xFFFFFFFFu;
        in_max.bf_v_in = 0xFFFFFFFFu;
        in_max.bf_w_in = 0xFFFFFFFFu;
        nlk_proth_step(&s_max, &in_max);
        if (s_max.gate != NLK_GATE_KILL || s_max.kill_latched != 1u || s_max.u_act_mv != 0u) {
            return 4;
        }
    }

    /* Test /dev/full ENOSPC fail-closed WAL behavior on a scratch copy */
    if (wal_path != NULL && access("/dev/full", W_OK) == 0) {
        nlk_proth_state_t s_full = s;
        uint8_t head_before[32];
        uint8_t head_try[32];
        memcpy(head_before, wal_head, 32u);
        memcpy(head_try, wal_head, 32u);
        int rc = nlk_wal_append_durable("/dev/full", head_try, &s_full, &in);
        if (rc == 0 || memcmp(head_before, head_try, 32u) != 0 ||
            s_full.gate != NLK_GATE_KILL || s_full.kill_latched != 1u || s_full.u_act_mv != 0u) {
            fprintf(stderr, "ENOSPC /dev/full Durable-First invariant violated!\n");
            return 3;
        }
    }

    return 0;
}
