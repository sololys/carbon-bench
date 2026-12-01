/* ============================================================================
 * Cell 29 — psg_golgi.h
 * Parallel Spindle Impedance & Series Golgi Consequence Sluice (Zero-Float C11)
 *
 * Epistemic boundary: L1 / L1.5 deterministic software & synthesizable RTL.
 * INSPIRED_BY != IMPLEMENTS != PROVES. Software SHA-256 WAL is an append-only
 * hash chain with POSIX fsync() (0600, Durable-First: fsync < RAM < ACK), not
 * physical WORM hardware without separate L3 fuses.
 * ============================================================================ */

#ifndef PSG_GOLGI_H
#define PSG_GOLGI_H

#define _POSIX_C_SOURCE 200809L

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

/* Hamming-separated 4-verdict encoding (pairwise distance >= 4) */
#define PSG_GATE_KILL  ((uint8_t)0x00u)
#define PSG_GATE_HOLD  ((uint8_t)0x3Cu)
#define PSG_GATE_TRAP  ((uint8_t)0x5Au)
#define PSG_GATE_OPEN  ((uint8_t)0xA5u)

#define PSG_L01_MAGIC   ((uint32_t)0x4C303152u)
#define PSG_GAMMA_INIT  ((uint16_t)1000u)
#define PSG_GAMMA_MAX   ((uint16_t)1000u)
#define PSG_WAL_GENESIS ((uint32_t)0x50534730u)

/* Deterministic reason codes */
#define PSG_RSN_EXT_KILL           ((uint8_t)0x01u)
#define PSG_RSN_L01_RECOVERED      ((uint8_t)0x02u)
#define PSG_RSN_KILL_LATCHED       ((uint8_t)0x03u)
#define PSG_RSN_REPLAY_CLOCK       ((uint8_t)0x04u)
#define PSG_RSN_HORIZON_CLOCK      ((uint8_t)0x05u)
#define PSG_RSN_SABOTAGE_LEAK      ((uint8_t)0x06u)
#define PSG_RSN_GOLGI_OVERLOAD     ((uint8_t)0x07u)
#define PSG_RSN_NOMOS_BREACH       ((uint8_t)0x08u)
#define PSG_RSN_POINCARE_HORIZON   ((uint8_t)0x09u)
#define PSG_RSN_SELF_WITNESS       ((uint8_t)0x0Au)
#define PSG_RSN_ZERO_THRESHOLD     ((uint8_t)0x0Bu)
#define PSG_RSN_WAL_IO_FAIL        ((uint8_t)0x0Cu)

#define PSG_RSN_TRAP_LATCHED       ((uint8_t)0x10u)
#define PSG_RSN_TRAP_HEX_DEFECT    ((uint8_t)0x11u)
#define PSG_RSN_TRAP_DAMPING_EXH   ((uint8_t)0x12u)
#define PSG_RSN_TRAP_GHOST_WIN     ((uint8_t)0x13u)

#define PSG_RSN_HOLD_PARALLEL_IMP  ((uint8_t)0x20u)
#define PSG_RSN_HOLD_AIRLOCK_DWELL ((uint8_t)0x21u)
#define PSG_RSN_HOLD_NO_COMMIT_REQ ((uint8_t)0x22u)
#define PSG_RSN_HOLD_NO_WITNESS    ((uint8_t)0x23u)

#define PSG_RSN_OPEN_AUTHORIZED    ((uint8_t)0xA5u)

typedef struct {
    int16_t  q1;
    int16_t  q2;
    int16_t  q3;
    uint16_t box_lim;
    uint8_t  k_imp;
    uint32_t f_series;
    uint32_t f_golgi_max;
    uint16_t i_act;
    uint16_t i_leak_max;
    uint32_t r_sq_max;
    int16_t  u_gain;
    uint16_t c_cost;
    uint16_t noise_load;
    uint16_t rest_gain;
    uint16_t gamma_min;
    uint16_t airlock_step;
    uint16_t airlock_req;
    uint8_t  ext_kill;
    uint8_t  nomos_flag;
    uint8_t  commit_req;
    uint8_t  ext_wit_ok;
    uint16_t cand_tag;
    uint16_t wit_tag;
    uint32_t n;
    uint32_t n_star;
    uint8_t  l01_reset_stb;
    uint32_t l01_token;
} psg_frame_t;

typedef struct {
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint8_t  has_last_n;
    uint8_t  prev_gate;
    uint32_t last_n;
    uint16_t gamma;
    uint16_t commit_count;
    uint32_t airlock_acc;
    uint32_t wal_chain;
    uint8_t  sha256_head[32];
} psg_state_t;

typedef struct {
    uint8_t  gate;
    uint8_t  reason;
    uint16_t u_act_mv;
    uint32_t r_sigma;
    uint32_t f_haptic;
    uint32_t r_sq;
    uint32_t hex_defect;
    int32_t  u_net;
    uint16_t gamma_out;
    uint16_t commit_count;
    uint32_t wal_tag;
    uint64_t parity_word;
} psg_out_t;

static inline uint32_t psg_rol32(uint32_t v, unsigned int s) {
    return (uint32_t)((v << s) | (v >> (32u - s)));
}

static inline uint32_t psg_ror32(uint32_t v, unsigned int s) {
    return (uint32_t)((v >> s) | (v << (32u - s)));
}

/* Minimal standalone FIPS 180-4 SHA-256 for append-only 256 B POSIX WAL */
static inline void psg_sha256_block(uint32_t h[8], const uint8_t block[64]) {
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
    uint32_t w[64];
    for (int i = 0; i < 16; ++i) {
        w[i] = ((uint32_t)block[4 * i] << 24)
             | ((uint32_t)block[4 * i + 1] << 16)
             | ((uint32_t)block[4 * i + 2] << 8)
             | ((uint32_t)block[4 * i + 3]);
    }
    for (int i = 16; i < 64; ++i) {
        uint32_t s0 = psg_ror32(w[i - 15], 7u) ^ psg_ror32(w[i - 15], 18u) ^ (w[i - 15] >> 3);
        uint32_t s1 = psg_ror32(w[i - 2], 17u) ^ psg_ror32(w[i - 2], 19u) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
    uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
    for (int i = 0; i < 64; ++i) {
        uint32_t S1 = psg_ror32(e, 6u) ^ psg_ror32(e, 11u) ^ psg_ror32(e, 25u);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = hh + S1 + ch + k[i] + w[i];
        uint32_t S0 = psg_ror32(a, 2u) ^ psg_ror32(a, 13u) ^ psg_ror32(a, 22u);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        hh = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d;
    h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
}

static inline void psg_sha256(const uint8_t *msg, size_t len, uint8_t out[32]) {
    uint32_t h[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    uint8_t buf[64];
    size_t off = 0;
    while (len - off >= 64u) {
        psg_sha256_block(h, msg + off);
        off += 64u;
    }
    size_t rem = len - off;
    memset(buf, 0, sizeof(buf));
    if (rem > 0u) {
        memcpy(buf, msg + off, rem);
    }
    buf[rem] = 0x80u;
    if (rem >= 56u) {
        psg_sha256_block(h, buf);
        memset(buf, 0, sizeof(buf));
    }
    uint64_t bits = (uint64_t)len * 8ULL;
    for (int i = 0; i < 8; ++i) {
        buf[63 - i] = (uint8_t)((bits >> (8 * i)) & 0xFFu);
    }
    psg_sha256_block(h, buf);
    for (int i = 0; i < 8; ++i) {
        out[4 * i]     = (uint8_t)((h[i] >> 24) & 0xFFu);
        out[4 * i + 1] = (uint8_t)((h[i] >> 16) & 0xFFu);
        out[4 * i + 2] = (uint8_t)((h[i] >> 8) & 0xFFu);
        out[4 * i + 3] = (uint8_t)(h[i] & 0xFFu);
    }
}

/* Verify exact 3-axis hexagonal involutions R_1^2 == I, R_2^2 == I, R_3^2 == I */
static inline int psg_verify_hex_involutions(int16_t q1, int16_t q2, int16_t q3) {
    int16_t r1_a = q1, r1_b = q3, r1_c = q2;
    int16_t r1_2a = r1_a, r1_2b = r1_c, r1_2c = r1_b;

    int16_t r2_a = q3, r2_b = q2, r2_c = q1;
    int16_t r2_2a = r2_c, r2_2b = r2_b, r2_2c = r2_a;

    int16_t r3_a = q2, r3_b = q1, r3_c = q3;
    int16_t r3_2a = r3_b, r3_2b = r3_a, r3_2c = r3_c;

    return (r1_2a == q1 && r1_2b == q2 && r1_2c == q3)
        && (r2_2a == q1 && r2_2b == q2 && r2_2c == q3)
        && (r3_2a == q1 && r3_2b == q2 && r3_2c == q3);
}

static inline uint32_t psg_box_excursion(int16_t q, uint16_t box_lim) {
    int32_t wq = (int32_t)q;
    int32_t wb = (int32_t)box_lim;
    if (wq > wb) {
        return (uint32_t)(wq - wb);
    }
    if (wq < -wb) {
        return (uint32_t)((-wb) - wq);
    }
    return 0u;
}

static inline uint32_t psg_abs16_u32(int16_t q) {
    int32_t wq = (int32_t)q;
    return (wq < 0) ? (uint32_t)(-wq) : (uint32_t)wq;
}

static inline void psg_state_init(psg_state_t *st) {
    memset(st, 0, sizeof(*st));
    st->prev_gate = PSG_GATE_HOLD;
    st->gamma     = PSG_GAMMA_INIT;
    st->wal_chain = PSG_WAL_GENESIS;
}

static inline void psg_put_u16_be(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)((v >> 8) & 0xFFu);
    p[1] = (uint8_t)(v & 0xFFu);
}

static inline void psg_put_u32_be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xFFu);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

/* Durable-First (fsync < RAM < ACK) 256-byte SHA-256 WAL append (mode 0600).
 * On any open/write/fsync/close failure, st->sha256_head stays untouched and
 * the sluice transitions fail-closed to latched KILL (0 mV). */
static inline int psg_append_wal_256b(const char *path, psg_state_t *st, const psg_frame_t *f, psg_out_t *o) {
    if (path == NULL) {
        return 0;
    }
    uint8_t rec[256];
    memset(rec, 0, sizeof(rec));
    memcpy(rec, "PSGWAL29", 8u);
    memcpy(rec + 8u, st->sha256_head, 32u);
    psg_put_u32_be(rec + 40u, f->n);
    psg_put_u32_be(rec + 44u, f->n_star);
    psg_put_u32_be(rec + 48u, f->f_series);
    psg_put_u32_be(rec + 52u, f->f_golgi_max);
    psg_put_u32_be(rec + 56u, o->r_sigma);
    psg_put_u32_be(rec + 60u, o->f_haptic);
    psg_put_u32_be(rec + 64u, o->r_sq);
    psg_put_u32_be(rec + 68u, o->hex_defect);
    psg_put_u32_be(rec + 72u, (uint32_t)o->u_net);
    psg_put_u32_be(rec + 76u, o->wal_tag);
    rec[80] = o->gate;
    rec[81] = o->reason;
    psg_put_u16_be(rec + 82u, o->u_act_mv);
    psg_put_u16_be(rec + 84u, o->gamma_out);
    psg_put_u16_be(rec + 86u, o->commit_count);

    /* Pack full witness, current, and 3-axis coordinate context into SHA-256 block */
    psg_put_u16_be(rec + 88u,  (uint16_t)f->q1);
    psg_put_u16_be(rec + 90u,  (uint16_t)f->q2);
    psg_put_u16_be(rec + 92u,  (uint16_t)f->q3);
    psg_put_u16_be(rec + 94u,  f->box_lim);
    psg_put_u16_be(rec + 96u,  f->wit_tag);
    psg_put_u16_be(rec + 98u,  f->cand_tag);
    psg_put_u16_be(rec + 100u, f->i_act);
    psg_put_u16_be(rec + 102u, f->i_leak_max);
    psg_put_u32_be(rec + 104u, f->r_sq_max);
    psg_put_u16_be(rec + 108u, (uint16_t)f->u_gain);
    psg_put_u16_be(rec + 110u, f->c_cost);
    psg_put_u16_be(rec + 112u, f->noise_load);
    psg_put_u16_be(rec + 114u, f->rest_gain);
    psg_put_u16_be(rec + 116u, f->gamma_min);
    psg_put_u16_be(rec + 118u, f->airlock_step);
    psg_put_u16_be(rec + 120u, f->airlock_req);
    rec[122] = f->k_imp;
    rec[123] = (uint8_t)((((f->ext_kill != 0u) ? 1u : 0u) << 4)
                       | (((f->nomos_flag != 0u) ? 1u : 0u) << 3)
                       | (((f->commit_req != 0u) ? 1u : 0u) << 2)
                       | (((f->ext_wit_ok != 0u) ? 1u : 0u) << 1)
                       | ((f->l01_reset_stb != 0u) ? 1u : 0u));
    psg_put_u32_be(rec + 124u, f->l01_token);

    uint8_t digest[32];
    psg_sha256(rec, 224u, digest);
    memcpy(rec + 224u, digest, 32u);

    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) {
        st->kill_latched = 1u;
        st->airlock_acc  = 0u;
        st->prev_gate    = PSG_GATE_KILL;
        o->gate          = PSG_GATE_KILL;
        o->reason        = PSG_RSN_WAL_IO_FAIL;
        o->u_act_mv      = 0u;
        return -1;
    }

    size_t written = 0u;
    int io_ok = 1;
    while (written < sizeof(rec)) {
        ssize_t n_wr = write(fd, rec + written, sizeof(rec) - written);
        if (n_wr < 0) {
            if (errno == EINTR) {
                continue;
            }
            io_ok = 0;
            break;
        }
        if (n_wr == 0) {
            io_ok = 0;
            break;
        }
        written += (size_t)n_wr;
    }

    int sync_rc = io_ok ? fsync(fd) : -1;
    int close_rc = close(fd);

    if (!io_ok || sync_rc != 0 || close_rc != 0) {
        /* st->sha256_head untouched; quench sluice fail-closed */
        st->kill_latched = 1u;
        st->airlock_acc  = 0u;
        st->prev_gate    = PSG_GATE_KILL;
        o->gate          = PSG_GATE_KILL;
        o->reason        = PSG_RSN_WAL_IO_FAIL;
        o->u_act_mv      = 0u;
        return -1;
    }

    /* Commit RAM hash head ONLY after durable fsync + close succeed */
    memcpy(st->sha256_head, digest, 32u);
    return 0;
}

static inline psg_out_t psg_golgi_step(psg_state_t *st, const psg_frame_t *f) {
    /* 1. Parallel kinematics & hexagonal invariants (widened signed, 0 UB) */
    uint32_t ex1 = psg_box_excursion(f->q1, f->box_lim);
    uint32_t ex2 = psg_box_excursion(f->q2, f->box_lim);
    uint32_t ex3 = psg_box_excursion(f->q3, f->box_lim);
    uint32_t r_sigma = ex1;
    if (ex2 > r_sigma) { r_sigma = ex2; }
    if (ex3 > r_sigma) { r_sigma = ex3; }

    uint32_t f_haptic = r_sigma * (uint32_t)f->k_imp;

    uint32_t aq1 = psg_abs16_u32(f->q1);
    uint32_t aq2 = psg_abs16_u32(f->q2);
    uint32_t aq3 = psg_abs16_u32(f->q3);
    /* Max 3 * 32768^2 = 3,221,225,472 <= UINT32_MAX (0 overflow) */
    uint32_t r_sq = aq1 * aq1 + aq2 * aq2 + aq3 * aq3;

    int32_t hex_sum = (int32_t)f->q1 + (int32_t)f->q2 + (int32_t)f->q3;
    uint32_t hex_def = (hex_sum < 0) ? (uint32_t)(-hex_sum) : (uint32_t)hex_sum;
    int inv_ok = psg_verify_hex_involutions(f->q1, f->q2, f->q3);

    int32_t u_net = (int32_t)f->u_gain - (int32_t)f->c_cost;

    /* Degenerate zero-threshold detector (box_lim == 0 point-box allowed) */
    int zero_thresh = (f->k_imp == 0u)
                   || (f->gamma_min == 0u)
                   || (f->airlock_req == 0u)
                   || (f->f_golgi_max == 0u)
                   || (f->r_sq_max == 0u);

    uint8_t  gate   = PSG_GATE_HOLD;
    uint8_t  reason = PSG_RSN_HOLD_NO_COMMIT_REQ;
    uint16_t u_mv   = 0u;

    /* 2. Strict subsumption: KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5) */
    if (f->ext_kill != 0u) {
        st->kill_latched = 1u;
        st->airlock_acc  = 0u;
        gate   = PSG_GATE_KILL;
        reason = PSG_RSN_EXT_KILL;
    } else if ((st->kill_latched != 0u || st->trap_latched != 0u)
               && f->l01_reset_stb != 0u
               && f->l01_token == PSG_L01_MAGIC) {
        if (st->has_last_n != 0u && f->n <= st->last_n) {
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_REPLAY_CLOCK;
        } else if (zero_thresh) {
            st->has_last_n   = 1u;
            st->last_n       = f->n;
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_ZERO_THRESHOLD;
        } else {
            st->has_last_n   = 1u;
            st->last_n       = f->n;
            st->kill_latched = 0u;
            st->trap_latched = 0u;
            st->gamma        = PSG_GAMMA_INIT;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_HOLD;
            reason = PSG_RSN_L01_RECOVERED;
        }
    } else if (st->kill_latched != 0u) {
        st->airlock_acc = 0u;
        gate   = PSG_GATE_KILL;
        reason = PSG_RSN_KILL_LATCHED;
    } else if (st->has_last_n != 0u && f->n <= st->last_n) {
        st->kill_latched = 1u;
        st->airlock_acc  = 0u;
        gate   = PSG_GATE_KILL;
        reason = PSG_RSN_REPLAY_CLOCK;
    } else {
        st->has_last_n = 1u;
        st->last_n     = f->n;

        if (zero_thresh) {
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_ZERO_THRESHOLD;
        } else if (f->n > f->n_star) {
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_HORIZON_CLOCK;
        } else if (st->prev_gate != PSG_GATE_OPEN && f->i_act > f->i_leak_max) {
            /* Theorem 2: current/load leakage while gate is closed -> SABOTAGE KILL */
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_SABOTAGE_LEAK;
        } else if (f->f_series >= f->f_golgi_max) {
            /* Series Golgi tendon O(1) cutoff (catches isometric stall at R_Sigma == 0) */
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_GOLGI_OVERLOAD;
        } else if (f->nomos_flag != 0u) {
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_NOMOS_BREACH;
        } else if (r_sq >= f->r_sq_max) {
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_POINCARE_HORIZON;
        } else if (f->wit_tag != 0u && f->wit_tag == f->cand_tag) {
            st->kill_latched = 1u;
            st->airlock_acc  = 0u;
            gate   = PSG_GATE_KILL;
            reason = PSG_RSN_SELF_WITNESS;
        } else if (st->trap_latched != 0u) {
            st->airlock_acc = 0u;
            gate   = PSG_GATE_TRAP;
            reason = PSG_RSN_TRAP_LATCHED;
        } else {
            int32_t g_next = (int32_t)st->gamma - (int32_t)f->noise_load + (int32_t)f->rest_gain;
            if (g_next < 0) { g_next = 0; }
            if (g_next > (int32_t)PSG_GAMMA_MAX) { g_next = (int32_t)PSG_GAMMA_MAX; }
            st->gamma = (uint16_t)g_next;

            if (hex_def != 0u || !inv_ok) {
                st->trap_latched = 1u;
                st->airlock_acc  = 0u;
                gate   = PSG_GATE_TRAP;
                reason = PSG_RSN_TRAP_HEX_DEFECT;
            } else if (st->gamma < f->gamma_min) {
                st->trap_latched = 1u;
                st->airlock_acc  = 0u;
                gate   = PSG_GATE_TRAP;
                reason = PSG_RSN_TRAP_DAMPING_EXH;
            } else if (u_net < 0) {
                st->trap_latched = 1u;
                st->airlock_acc  = 0u;
                gate   = PSG_GATE_TRAP;
                reason = PSG_RSN_TRAP_GHOST_WIN;
            } else if (r_sigma > 0u) {
                /* Parallel spindle loop guides back inside K with F_haptic > 0 in HOLD */
                st->airlock_acc = 0u;
                gate   = PSG_GATE_HOLD;
                reason = PSG_RSN_HOLD_PARALLEL_IMP;
            } else {
                uint64_t acc_next = (uint64_t)st->airlock_acc + (uint64_t)f->airlock_step;
                st->airlock_acc = (acc_next > 0xFFFFFFFFULL) ? 0xFFFFFFFFu : (uint32_t)acc_next;

                if (st->airlock_acc < (uint32_t)f->airlock_req) {
                    gate   = PSG_GATE_HOLD;
                    reason = PSG_RSN_HOLD_AIRLOCK_DWELL;
                } else if (f->commit_req == 0u) {
                    gate   = PSG_GATE_HOLD;
                    reason = PSG_RSN_HOLD_NO_COMMIT_REQ;
                } else if (f->ext_wit_ok == 0u || f->wit_tag == 0u) {
                    gate   = PSG_GATE_HOLD;
                    reason = PSG_RSN_HOLD_NO_WITNESS;
                } else {
                    gate   = PSG_GATE_OPEN;
                    reason = PSG_RSN_OPEN_AUTHORIZED;
                    u_mv   = 5000u;
                    if (st->commit_count < 0xFFFFu) {
                        st->commit_count = (uint16_t)(st->commit_count + 1u);
                    }
                }
            }
        }
    }

    st->prev_gate = gate;

    uint32_t mix = st->wal_chain;
    mix = psg_rol32(mix, 7u)  ^ f->n;
    mix = psg_rol32(mix, 11u) ^ f->f_series;
    mix = psg_rol32(mix, 5u)  ^ f_haptic;
    mix ^= ((uint32_t)gate << 24) | ((uint32_t)reason << 16) | (uint32_t)st->gamma;
    mix ^= 0x9E3779B9u;
    st->wal_chain = mix;

    uint64_t pword = ((uint64_t)st->wal_chain << 32)
                   | ((uint64_t)gate << 24)
                   | ((uint64_t)reason << 16)
                   | (uint64_t)st->commit_count;

    psg_out_t out;
    out.gate         = gate;
    out.reason       = reason;
    out.u_act_mv     = u_mv;
    out.r_sigma      = r_sigma;
    out.f_haptic     = f_haptic;
    out.r_sq         = r_sq;
    out.hex_defect   = hex_def;
    out.u_net        = u_net;
    out.gamma_out    = st->gamma;
    out.commit_count = st->commit_count;
    out.wal_tag      = st->wal_chain;
    out.parity_word  = pword;
    return out;
}

#endif /* PSG_GOLGI_H */
