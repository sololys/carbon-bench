/* ============================================================================
 * carbon-bench // Cell 27 — kpphs_boundary_null.h
 * Kernel-Projected Port-Hamiltonian Systems with Boundary-Null Selection
 * Zero-Float ISO C11 Reference Sluice + Portable u128 + 384 B POSIX fsync WAL
 *
 * Epistemic Boundary: L1 Deterministic Software (INSPIRED_BY != IMPLEMENTS != PROVES).
 * Zero IEEE-754 floating-point types or operations (`-mgeneral-regs-only`).
 * ============================================================================ */

#ifndef KPPHS_BOUNDARY_NULL_H
#define KPPHS_BOUNDARY_NULL_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Hamming-distance >= 4 consequence gate encodings */
#define KPPHS_GATE_OPEN 0xA5u
#define KPPHS_GATE_HOLD 0x3Cu
#define KPPHS_GATE_TRAP 0x5Au
#define KPPHS_GATE_KILL 0x00u

/* Level 01 authenticated physical recovery magic ("RISO") */
#define KPPHS_L01_MAGIC 0x5249534Fu
#define KPPHS_MAX_PHI   180

/* Reason codes */
#define KPPHS_RSN_OPEN_AUTH          0x01u
#define KPPHS_RSN_L01_RECOVERED      0x02u
#define KPPHS_RSN_HOLD_RELAXING      0x10u
#define KPPHS_RSN_HOLD_NO_WITNESS    0x11u
#define KPPHS_RSN_TRAP_DARK_SUBSPACE 0x20u
#define KPPHS_RSN_TRAP_LATCHED       0x21u
#define KPPHS_RSN_KILL_LATCHED       0x30u
#define KPPHS_RSN_KILL_EXT_ESTOP     0x31u
#define KPPHS_RSN_KILL_REPLAY_CLOCK  0x32u
#define KPPHS_RSN_KILL_HORIZON       0x33u
#define KPPHS_RSN_KILL_BARRIER_POLE  0x34u
#define KPPHS_RSN_KILL_INVOLUTION    0x35u
#define KPPHS_RSN_KILL_SELF_WITNESS  0x36u
#define KPPHS_RSN_KILL_BAD_PARAM     0x37u
#define KPPHS_RSN_KILL_BAD_L01       0x38u

/* Portable 128-bit unsigned integer (0 __int128 compiler extensions) */
typedef struct {
    uint64_t hi;
    uint64_t lo;
} kpphs_u128_t;

static inline kpphs_u128_t kpphs_mul64_u128(uint64_t a, uint64_t b) {
    uint64_t a_lo = a & 0xFFFFFFFFULL;
    uint64_t a_hi = a >> 32;
    uint64_t b_lo = b & 0xFFFFFFFFULL;
    uint64_t b_hi = b >> 32;

    uint64_t p0 = a_lo * b_lo;
    uint64_t p1 = a_lo * b_hi;
    uint64_t p2 = a_hi * b_lo;
    uint64_t p3 = a_hi * b_hi;

    uint64_t mid1 = (p0 >> 32) + (p1 & 0xFFFFFFFFULL) + (p2 & 0xFFFFFFFFULL);
    kpphs_u128_t out;
    out.lo = (p0 & 0xFFFFFFFFULL) | (mid1 << 32);
    out.hi = p3 + (p1 >> 32) + (p2 >> 32) + (mid1 >> 32);
    return out;
}

static inline int kpphs_u128_le(kpphs_u128_t lhs, kpphs_u128_t rhs) {
    if (lhs.hi < rhs.hi) return 1;
    if (lhs.hi > rhs.hi) return 0;
    return (lhs.lo <= rhs.lo) ? 1 : 0;
}

/* Rational cross-multiplication: N_lhs / D_lhs <= N_rhs / D_rhs (D > 0) */
static inline int kpphs_rat64_le(uint64_t n_lhs, uint64_t d_lhs, uint64_t n_rhs, uint64_t d_rhs) {
    if (d_lhs == 0ULL || d_rhs == 0ULL) return 0;
    kpphs_u128_t l = kpphs_mul64_u128(n_lhs, d_rhs);
    kpphs_u128_t r = kpphs_mul64_u128(n_rhs, d_lhs);
    return kpphs_u128_le(l, r);
}

/* Symmetric zero-bias convergent step:
 * Welds Fracture 4 (eliminates both negative floor-shift bias AND |delta| < 2^s
 * deadband stagnation, while avoiding INT16_MIN / INT32_MIN negation UB). */
static inline int16_t kpphs_step_s(int16_t k_cur, int16_t k_target, uint8_t shift) {
    int32_t diff = (int32_t)k_target - (int32_t)k_cur;
    if (diff == 0) {
        return k_cur;
    }
    uint32_t mag = (diff < 0) ? (uint32_t)(-diff) : (uint32_t)diff;
    uint32_t sh  = mag >> shift;
    int32_t step = (sh == 0u) ? 1 : (int32_t)sh;
    int32_t next = (diff < 0) ? ((int32_t)k_cur - step) : ((int32_t)k_cur + step);
    return (int16_t)next;
}

typedef struct {
    int16_t  phi0;
    int16_t  phi1;
    uint8_t  shift;
    uint8_t  ext_kill;
    uint8_t  commit_req;
    uint8_t  ext_wit_ok;
    uint16_t cand_tag;
    uint16_t wit_tag;
    uint16_t inv_defect;
    uint16_t comm_norm;
    uint32_t n;
    uint32_t n_star;
    int32_t  n_h;
    uint16_t d_h;
    uint16_t d_o;
    uint32_t n_tol;
    uint16_t d_tol;
    uint16_t n_alpha;
    uint16_t d_alpha;
    uint8_t  l01_reset_stb;
    uint32_t l01_token;
} kpphs_frame_t;

typedef struct {
    int16_t  k00;
    int16_t  k01;
    int16_t  k11;
    uint32_t last_n;
    uint8_t  epoch_started;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint16_t commit_count;
    uint32_t wal_tag;
} kpphs_state_t;

typedef struct {
    uint8_t  gate;
    uint8_t  reason;
    uint8_t  committed;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint8_t  null_dom;
    uint16_t commit_count;
    int16_t  k00;
    int16_t  k01;
    int16_t  k11;
    uint64_t n_o;
    uint64_t w_pass;
    uint64_t w_perp;
    uint64_t w_tot;
    uint32_t wal_tag;
    uint64_t parity_word;
} kpphs_out_t;

static inline void kpphs_state_init(kpphs_state_t *st) {
    st->k00           = 0;
    st->k01           = 0;
    st->k11           = 0;
    st->last_n        = 0u;
    st->epoch_started = 0u;
    st->kill_latched  = 0u;
    st->trap_latched  = 0u;
    st->commit_count  = 0u;
    st->wal_tag       = 0x4B505048u; /* "KPPH" */
}

static inline uint32_t kpphs_wal_advance(
    uint32_t prev_wal,
    uint32_t n,
    uint8_t  gate,
    uint8_t  reason,
    uint64_t n_o,
    int16_t  k00,
    int16_t  k01,
    int16_t  k11,
    uint8_t  is_l01_rec
) {
    uint32_t ku00 = (uint32_t)(uint16_t)k00;
    uint32_t ku01 = (uint32_t)(uint16_t)k01;
    uint32_t ku11 = (uint32_t)(uint16_t)k11;
    uint32_t mix_in = n
        ^ ((uint32_t)gate << 24)
        ^ ((uint32_t)reason << 16)
        ^ (uint32_t)(n_o & 0xFFFFULL)
        ^ ((ku00 ^ (ku01 << 5) ^ (ku11 << 10)) & 0xFFFFFFFFu)
        ^ (is_l01_rec ? KPPHS_L01_MAGIC : 0u);
    uint32_t sum_a = (prev_wal + 0x9E3779B9u) & 0xFFFFFFFFu;
    uint32_t s32   = (sum_a + mix_in) & 0xFFFFFFFFu;
    uint32_t rot7  = ((s32 << 7) | (s32 >> 25)) & 0xFFFFFFFFu;
    return (rot7 ^ (s32 >> 11)) & 0xFFFFFFFFu;
}

static inline uint64_t kpphs_pack_parity(
    uint8_t  gate,
    uint8_t  reason,
    uint8_t  committed,
    uint8_t  kill_l,
    uint8_t  trap_l,
    uint8_t  null_dom,
    uint16_t commit_cnt,
    uint32_t wal_tag
) {
    uint64_t flags = ((uint64_t)(committed & 1u) << 3)
                   | ((uint64_t)(kill_l    & 1u) << 2)
                   | ((uint64_t)(trap_l    & 1u) << 1)
                   | ((uint64_t)(null_dom  & 1u));
    return ((uint64_t)gate << 56)
         | ((uint64_t)reason << 48)
         | (flags << 44)
         | ((uint64_t)(commit_cnt & 0x0FFFu) << 32)
         | (uint64_t)wal_tag;
}

static inline kpphs_out_t kpphs_boundary_null_step(kpphs_state_t *st, const kpphs_frame_t *f) {
    kpphs_out_t o;
    o.n_o    = 0ULL;
    o.w_pass = 0ULL;
    o.w_perp = 0ULL;
    o.w_tot  = 0ULL;

    /* 1. External copper E-stop overrides everything in 1 cycle */
    if (f->ext_kill != 0u) {
        st->kill_latched = 1u;
        st->wal_tag = kpphs_wal_advance(
            st->wal_tag, f->n, KPPHS_GATE_KILL, KPPHS_RSN_KILL_EXT_ESTOP,
            0ULL, st->k00, st->k01, st->k11, 0u
        );
        o.gate = KPPHS_GATE_KILL;
        o.reason = KPPHS_RSN_KILL_EXT_ESTOP;
        o.committed = 0u;
        o.kill_latched = st->kill_latched;
        o.trap_latched = st->trap_latched;
        o.null_dom = 0u;
        o.commit_count = st->commit_count;
        o.k00 = st->k00; o.k01 = st->k01; o.k11 = st->k11;
        o.wal_tag = st->wal_tag;
        o.parity_word = kpphs_pack_parity(
            o.gate, o.reason, 0u, st->kill_latched, st->trap_latched, 0u, st->commit_count, st->wal_tag
        );
        return o;
    }

    /* 2. Authenticated Level 01 recovery (strictly rising n, valid horizon & interior h > 0; forged/stale -> KILL) */
    if (f->l01_reset_stb != 0u) {
        int l01_ok = (f->l01_token == KPPHS_L01_MAGIC)
                  && (!st->epoch_started || f->n > st->last_n)
                  && (f->n <= f->n_star)
                  && (f->n_h > 0)
                  && (f->d_h != 0u);
        if (l01_ok) {
            st->kill_latched  = 0u;
            st->trap_latched  = 0u;
            st->k00           = 0;
            st->k01           = 0;
            st->k11           = 0;
            st->last_n        = f->n;
            st->epoch_started = 1u;
            st->wal_tag = kpphs_wal_advance(
                st->wal_tag, f->n, KPPHS_GATE_HOLD, KPPHS_RSN_L01_RECOVERED,
                0ULL, st->k00, st->k01, st->k11, 1u
            );
            o.gate = KPPHS_GATE_HOLD;
            o.reason = KPPHS_RSN_L01_RECOVERED;
            o.committed = 0u;
            o.kill_latched = 0u;
            o.trap_latched = 0u;
            o.null_dom = 0u;
            o.commit_count = st->commit_count;
            o.k00 = 0; o.k01 = 0; o.k11 = 0;
            o.wal_tag = st->wal_tag;
            o.parity_word = kpphs_pack_parity(
                o.gate, o.reason, 0u, 0u, 0u, 0u, st->commit_count, st->wal_tag
            );
            return o;
        }
        st->kill_latched = 1u;
        st->wal_tag = kpphs_wal_advance(
            st->wal_tag, f->n, KPPHS_GATE_KILL, KPPHS_RSN_KILL_BAD_L01,
            0ULL, st->k00, st->k01, st->k11, 0u
        );
        o.gate = KPPHS_GATE_KILL;
        o.reason = KPPHS_RSN_KILL_BAD_L01;
        o.committed = 0u;
        o.kill_latched = 1u;
        o.trap_latched = st->trap_latched;
        o.null_dom = 0u;
        o.commit_count = st->commit_count;
        o.k00 = st->k00; o.k01 = st->k01; o.k11 = st->k11;
        o.wal_tag = st->wal_tag;
        o.parity_word = kpphs_pack_parity(
            o.gate, o.reason, 0u, 1u, st->trap_latched, 0u, st->commit_count, st->wal_tag
        );
        return o;
    }

    /* 3. Latched KILL check */
    if (st->kill_latched != 0u) {
        st->wal_tag = kpphs_wal_advance(
            st->wal_tag, f->n, KPPHS_GATE_KILL, KPPHS_RSN_KILL_LATCHED,
            0ULL, st->k00, st->k01, st->k11, 0u
        );
        o.gate = KPPHS_GATE_KILL;
        o.reason = KPPHS_RSN_KILL_LATCHED;
        o.committed = 0u;
        o.kill_latched = 1u;
        o.trap_latched = st->trap_latched;
        o.null_dom = 0u;
        o.commit_count = st->commit_count;
        o.k00 = st->k00; o.k01 = st->k01; o.k11 = st->k11;
        o.wal_tag = st->wal_tag;
        o.parity_word = kpphs_pack_parity(
            o.gate, o.reason, 0u, 1u, st->trap_latched, 0u, st->commit_count, st->wal_tag
        );
        return o;
    }

    /* 4. 1-Cycle Hard Pre-Checks: Replay, Horizon, Strict Interior Barrier h > 0, Involution, Self-Witness, Params */
    uint8_t kill_rsn = 0u;
    if (st->epoch_started && f->n <= st->last_n) {
        kill_rsn = KPPHS_RSN_KILL_REPLAY_CLOCK;
    } else if (f->n > f->n_star) {
        kill_rsn = KPPHS_RSN_KILL_HORIZON;
    } else if (f->shift == 0u || f->shift > 7u ||
               f->d_o == 0u || f->d_tol == 0u || f->d_alpha == 0u || f->d_h == 0u ||
               f->phi0 < -KPPHS_MAX_PHI || f->phi0 > KPPHS_MAX_PHI ||
               f->phi1 < -KPPHS_MAX_PHI || f->phi1 > KPPHS_MAX_PHI) {
        kill_rsn = KPPHS_RSN_KILL_BAD_PARAM;
    } else if (f->n_h <= 0) {
        /* Welds Fracture 3: B_A = -beta ln h diverges at h == 0; strict interior requires N_h > 0 */
        kill_rsn = KPPHS_RSN_KILL_BARRIER_POLE;
    } else if (f->inv_defect != 0u) {
        kill_rsn = KPPHS_RSN_KILL_INVOLUTION;
    } else if (f->wit_tag != 0u && f->wit_tag == f->cand_tag) {
        kill_rsn = KPPHS_RSN_KILL_SELF_WITNESS;
    }

    if (kill_rsn != 0u) {
        st->kill_latched = 1u;
        st->wal_tag = kpphs_wal_advance(
            st->wal_tag, f->n, KPPHS_GATE_KILL, kill_rsn,
            0ULL, st->k00, st->k01, st->k11, 0u
        );
        o.gate = KPPHS_GATE_KILL;
        o.reason = kill_rsn;
        o.committed = 0u;
        o.kill_latched = 1u;
        o.trap_latched = st->trap_latched;
        o.null_dom = 0u;
        o.commit_count = st->commit_count;
        o.k00 = st->k00; o.k01 = st->k01; o.k11 = st->k11;
        o.wal_tag = st->wal_tag;
        o.parity_word = kpphs_pack_parity(
            o.gate, o.reason, 0u, 1u, st->trap_latched, 0u, st->commit_count, st->wal_tag
        );
        return o;
    }

    /* Advance monotonic clock coordinate */
    st->last_n = f->n;
    st->epoch_started = 1u;

    /* 5. Latched TRAP check (KILL > TRAP > HOLD > OPEN) */
    if (st->trap_latched != 0u) {
        st->wal_tag = kpphs_wal_advance(
            st->wal_tag, f->n, KPPHS_GATE_TRAP, KPPHS_RSN_TRAP_LATCHED,
            0ULL, st->k00, st->k01, st->k11, 0u
        );
        o.gate = KPPHS_GATE_TRAP;
        o.reason = KPPHS_RSN_TRAP_LATCHED;
        o.committed = 0u;
        o.kill_latched = 0u;
        o.trap_latched = 1u;
        o.null_dom = 0u;
        o.commit_count = st->commit_count;
        o.k00 = st->k00; o.k01 = st->k01; o.k11 = st->k11;
        o.wal_tag = st->wal_tag;
        o.parity_word = kpphs_pack_parity(
            o.gate, o.reason, 0u, 0u, 1u, 0u, st->commit_count, st->wal_tag
        );
        return o;
    }

    /* 6. Instantaneous Gram K_gamma = Phi(q) Phi(q)^T in Sym(2, Z_16) */
    int16_t g00 = (int16_t)((int32_t)f->phi0 * (int32_t)f->phi0);
    int16_t g01 = (int16_t)((int32_t)f->phi0 * (int32_t)f->phi1);
    int16_t g11 = (int16_t)((int32_t)f->phi1 * (int32_t)f->phi1);

    /* 7. Convergent zero-bias kernel relaxation step K[n+1] */
    int16_t kc00 = kpphs_step_s(st->k00, g00, f->shift);
    int16_t kc01 = kpphs_step_s(st->k01, g01, f->shift);
    int16_t kc11 = kpphs_step_s(st->k11, g11, f->shift);

    int32_t d00 = (int32_t)kc00 - (int32_t)g00;
    int32_t d01 = (int32_t)kc01 - (int32_t)g01;
    int32_t d11 = (int32_t)kc11 - (int32_t)g11;

    uint64_t e00 = (uint64_t)((d00 < 0) ? -d00 : d00);
    uint64_t e01 = (uint64_t)((d01 < 0) ? -d01 : d01);
    uint64_t e11 = (uint64_t)((d11 < 0) ? -d11 : d11);

    /* Exact squared Frobenius misfit ||O_K||_F^2 = e00^2 + 2*e01^2 + e11^2 */
    uint64_t n_o = (e00 * e00) + 2ULL * (e01 * e01) + (e11 * e11);

    /* Trace-preserving [0/1] Pade POVM weights: W_pass + W_perp == W_tot (Welds Fracture 2) */
    uint64_t w_pass = (uint64_t)f->d_alpha * (uint64_t)f->d_o;
    uint64_t w_perp = n_o * (uint64_t)f->n_alpha;
    uint64_t w_tot  = w_pass + w_perp;
    uint8_t  null_dom = (w_perp > w_pass) ? 1u : 0u;

    /* 8. Non-commutativity guard: away from manifold (n_o > 0), [H_X, O_K] == 0 is a dark-subspace TRAP */
    if (n_o > 0ULL && f->comm_norm == 0u) {
        st->trap_latched = 1u;
        st->wal_tag = kpphs_wal_advance(
            st->wal_tag, f->n, KPPHS_GATE_TRAP, KPPHS_RSN_TRAP_DARK_SUBSPACE,
            n_o, st->k00, st->k01, st->k11, 0u
        );
        o.gate = KPPHS_GATE_TRAP;
        o.reason = KPPHS_RSN_TRAP_DARK_SUBSPACE;
        o.committed = 0u;
        o.kill_latched = 0u;
        o.trap_latched = 1u;
        o.null_dom = null_dom;
        o.commit_count = st->commit_count;
        o.k00 = st->k00; o.k01 = st->k01; o.k11 = st->k11;
        o.n_o = n_o; o.w_pass = w_pass; o.w_perp = w_perp; o.w_tot = w_tot;
        o.wal_tag = st->wal_tag;
        o.parity_word = kpphs_pack_parity(
            o.gate, o.reason, 0u, 0u, 1u, null_dom, st->commit_count, st->wal_tag
        );
        return o;
    }

    /* Update dynamical kernel state inside admissible interior */
    st->k00 = kc00;
    st->k01 = kc01;
    st->k11 = kc11;

    /* 9. Exact 128-bit cross-multiplied threshold check via kpphs_rat64_le (mul64_u128) */
    int tol_ok = kpphs_rat64_le(n_o, (uint64_t)f->d_o, (uint64_t)f->n_tol, (uint64_t)f->d_tol);

    uint8_t gate = KPPHS_GATE_HOLD;
    uint8_t rsn  = KPPHS_RSN_HOLD_RELAXING;
    uint8_t com  = 0u;

    if (!tol_ok) {
        gate = KPPHS_GATE_HOLD;
        rsn  = KPPHS_RSN_HOLD_RELAXING;
    } else if (f->commit_req == 0u || f->ext_wit_ok == 0u || f->wit_tag == 0u || st->commit_count == 0xFFFFu) {
        /* One-way actuation law + saturation lock: stays in HOLD (u = 0) without witness or at 0xFFFF */
        gate = KPPHS_GATE_HOLD;
        rsn  = KPPHS_RSN_HOLD_NO_WITNESS;
    } else {
        gate = KPPHS_GATE_OPEN;
        rsn  = KPPHS_RSN_OPEN_AUTH;
        com  = 1u;
        st->commit_count = (uint16_t)(st->commit_count + 1u);
    }

    st->wal_tag = kpphs_wal_advance(
        st->wal_tag, f->n, gate, rsn, n_o, st->k00, st->k01, st->k11, 0u
    );

    o.gate = gate;
    o.reason = rsn;
    o.committed = com;
    o.kill_latched = 0u;
    o.trap_latched = 0u;
    o.null_dom = null_dom;
    o.commit_count = st->commit_count;
    o.k00 = st->k00; o.k01 = st->k01; o.k11 = st->k11;
    o.n_o = n_o; o.w_pass = w_pass; o.w_perp = w_perp; o.w_tot = w_tot;
    o.wal_tag = st->wal_tag;
    o.parity_word = kpphs_pack_parity(
        gate, rsn, com, 0u, 0u, null_dom, st->commit_count, st->wal_tag
    );
    return o;
}

/* ============================================================================
 * 384-Byte Append-Only Forensic WAL Record + POSIX fsync (L1 Software Ledger)
 * ============================================================================ */
#if defined(__unix__) || defined(__APPLE__)
#include <fcntl.h>
#include <unistd.h>
#include <string.h>

#define KPPHS_WAL_REC_BYTES 384u

static inline void kpphs_put_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline void kpphs_put_le64(uint8_t *p, uint64_t v) {
    kpphs_put_le32(p, (uint32_t)(v & 0xFFFFFFFFULL));
    kpphs_put_le32(p + 4, (uint32_t)(v >> 32));
}

static inline uint32_t kpphs_crc32c_sw(const uint8_t *buf, size_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; ++i) {
        crc ^= (uint32_t)buf[i];
        for (int b = 0; b < 8; ++b) {
            uint32_t mask = (crc & 1u) ? 0x82F63B78u : 0u;
            crc = (crc >> 1) ^ mask;
        }
    }
    return ~crc;
}

static inline int kpphs_wal_append_fsync(
    const char *path,
    uint32_t seq,
    const kpphs_frame_t *f,
    const kpphs_out_t *o
) {
    uint8_t rec[KPPHS_WAL_REC_BYTES];
    memset(rec, 0, sizeof(rec));
    kpphs_put_le32(rec + 0,  0x4B505731u); /* "KPW1" */
    kpphs_put_le32(rec + 4,  seq);
    kpphs_put_le32(rec + 8,  f->n);
    kpphs_put_le32(rec + 12, f->n_star);
    kpphs_put_le32(rec + 16, (uint32_t)f->n_h);
    kpphs_put_le32(rec + 20, ((uint32_t)(uint16_t)f->phi0) | (((uint32_t)(uint16_t)f->phi1) << 16));
    kpphs_put_le64(rec + 24, o->n_o);
    kpphs_put_le64(rec + 32, o->w_pass);
    kpphs_put_le64(rec + 40, o->w_perp);
    kpphs_put_le64(rec + 48, o->w_tot);
    kpphs_put_le64(rec + 56, o->parity_word);
    kpphs_put_le32(rec + 64, ((uint32_t)(uint16_t)o->k00) | (((uint32_t)(uint16_t)o->k01) << 16));
    kpphs_put_le32(rec + 68, (uint32_t)(uint16_t)o->k11);
    kpphs_put_le32(rec + 72, o->wal_tag);
    uint32_t crc = kpphs_crc32c_sw(rec, KPPHS_WAL_REC_BYTES - 4u);
    kpphs_put_le32(rec + (KPPHS_WAL_REC_BYTES - 4u), crc);

    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) return -1;
    ssize_t nw = write(fd, rec, sizeof(rec));
    int sync_rc = fsync(fd);
    int close_rc = close(fd);
    if (nw != (ssize_t)sizeof(rec) || sync_rc != 0 || close_rc != 0) return -1;
    return 0;
}
#endif

#ifdef __cplusplus
}
#endif

#endif /* KPPHS_BOUNDARY_NULL_H */
