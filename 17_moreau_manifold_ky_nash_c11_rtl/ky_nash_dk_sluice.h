/* ============================================================================
 * ky_nash_dk_sluice.h
 * KY-Nash Game Pre-Evaluator + Omega_G + Dual-Rail DK-Flip-Flop + Witness WAL
 * Zero-Float, Zero-DSP, UB-Free ISO C11 Reference Model
 *
 * Closes 6 gaps from the raw chat sketch:
 *   1. Rejects negative cost injection (c_k, s_irr, r_w < 0 -> GATE_KILL)
 *      and prevents signed overflow UB (exact 36-bit wire + 64-bit host helper).
 *   2. Re-verifies u_net antiparallel inside Omega_G (tamper -> GATE_TRAP 0x5A).
 *   3. Enforces delta_k in [0, tau_open) for OPEN, [tau_open, tau_kill) for HOLD,
 *      and (< 0 or >= tau_kill) for sticky GATE_KILL (0x00).
 *   4. Enforces gate-capture symmetry (symmetry_peer_equal == false -> KILL).
 *   5. Implements true sub-cycle asynchronous active-low kill_n latch + dual-rail
 *      (d_cand ^ d_cand_n == 1) fault trap + witnessed Level-01 reset recovery.
 *   6. Seals only GATE_OPEN and witnessed L01_RESET into an append-only SPN WAL.
 * ============================================================================ */

#ifndef KY_NASH_DK_SLUICE_H
#define KY_NASH_DK_SLUICE_H

#include <limits.h>
#include <stdbool.h>
#include <stdint.h>

#define KND_GATE_KILL       0x00u
#define KND_GATE_HOLD       0x55u
#define KND_GATE_TRAP       0x5Au
#define KND_GATE_OPEN       0xA5u
#define KND_PRESENT_SBOX64  0x21748FE3DA09B65CULL
#define KND_WAL_GENESIS     0x811C9DC5u

typedef struct {
    int32_t  u_local;
    int32_t  c_structure;
    int32_t  s_irreversible;
    int32_t  r_witness;
    int64_t  u_net;           /* Signed 36-bit exact range [-2^35, 2^35-1] */
    uint32_t action_id;
    uint32_t witness_id;      /* 0 == missing W_ext */
    bool     in_action_space;
    bool     medium_intact;
    bool     uncertainty_high;
    bool     arith_valid;
} knd_game_cand_t;

typedef struct {
    int32_t  tau_open;
    int32_t  tau_kill;
    uint32_t wal_head;
    uint32_t wal_count;
    bool     async_kill_ok;   /* Drops to false asynchronously on async_kill_n=0 */
    bool     kill_latched;
    bool     trap_latched;
    bool     q_open_reg;
} knd_sluice_ctx_t;

typedef struct {
    uint8_t  verdict;         /* {0x00, 0x55, 0x5A, 0xA5} */
    uint8_t  dk_vec;          /* {kill_latched, q_open_n, q_open} in [2:0] */
    bool     q_open;
    bool     q_open_n;
    bool     kill_latched;
    bool     trap_latched;
    bool     wal_appended;
    int64_t  verified_u_net;
    uint32_t wal_head;
    uint32_t wal_count;
} knd_step_out_t;

/* Standalone UB-free 64-bit host payoff check (guards INT64_MIN underflow) */
static inline bool knd_compute_net64_exact(
    int64_t u_local,
    int64_t c_structure,
    int64_t s_irreversible,
    int64_t r_witness,
    int64_t *out_net
) {
    if (!out_net || c_structure < 0 || s_irreversible < 0 || r_witness < 0) {
        return false;
    }
    uint64_t uc = (uint64_t)c_structure;
    uint64_t us = (uint64_t)s_irreversible;
    uint64_t ur = (uint64_t)r_witness;
    if (uc + us > UINT64_MAX - ur) {
        return false;
    }
    uint64_t total_cost = uc + us + ur;
    const uint64_t max_neg_mag = (uint64_t)INT64_MAX + 1ULL;

    if (u_local >= 0) {
        uint64_t pos = (uint64_t)u_local;
        if (total_cost <= pos) {
            *out_net = (int64_t)(pos - total_cost);
            return true;
        }
        uint64_t mag = total_cost - pos;
        if (mag > max_neg_mag) {
            return false;
        }
        *out_net = (mag == max_neg_mag) ? INT64_MIN : -(int64_t)mag;
        return true;
    } else {
        uint64_t u_mag = 0ULL - (uint64_t)u_local;
        if (total_cost > max_neg_mag - u_mag) {
            return false;
        }
        uint64_t mag = u_mag + total_cost;
        *out_net = (mag == max_neg_mag) ? INT64_MIN : -(int64_t)mag;
        return true;
    }
}

static inline uint16_t knd_sbox4(uint16_t nib) {
    return (uint16_t)((KND_PRESENT_SBOX64 >> ((nib & 0x0Fu) << 2u)) & 0x0Fu);
}

static inline uint16_t knd_sbox16(uint16_t v) {
    return (uint16_t)(
        (knd_sbox4((uint16_t)(v >> 12u)) << 12u) |
        (knd_sbox4((uint16_t)(v >>  8u)) <<  8u) |
        (knd_sbox4((uint16_t)(v >>  4u)) <<  4u) |
         knd_sbox4(v)
    );
}

static inline uint32_t knd_rotl32(uint32_t v, unsigned int s) {
    s &= 31u;
    return (s == 0u) ? v : ((v << s) | (v >> (32u - s)));
}

static inline uint32_t knd_perm32(uint32_t w) {
    uint32_t p = ((uint32_t)knd_sbox16((uint16_t)(w >> 16u)) << 16u) |
                  (uint32_t)knd_sbox16((uint16_t)(w & 0xFFFFu));
    return p ^ knd_rotl32(p, 7u) ^ knd_rotl32(p, 19u);
}

static inline uint32_t knd_wal_advance(
    uint32_t prev_head,
    uint32_t action_id,
    uint32_t witness_id,
    uint8_t  tag_byte,
    uint32_t low24_net
) {
    uint32_t w0 = prev_head ^ action_id ^ 0x9E3779B9u;
    uint32_t w1 = witness_id ^ (((uint32_t)tag_byte << 24u) | (low24_net & 0x00FFFFFFu));
    return knd_perm32(w0) ^ knd_rotl32(knd_perm32(w1), 11u);
}

static inline void knd_sluice_init(knd_sluice_ctx_t *ctx, int32_t tau_open, int32_t tau_kill) {
    ctx->tau_open      = tau_open;
    ctx->tau_kill      = tau_kill;
    ctx->wal_head      = KND_WAL_GENESIS;
    ctx->wal_count     = 0u;
    ctx->async_kill_ok = true;
    ctx->kill_latched  = false;
    ctx->trap_latched  = false;
    ctx->q_open_reg    = false;
}

static inline uint8_t knd_live_dk_vec(const knd_sluice_ctx_t *ctx) {
    bool q  = ctx->q_open_reg && ctx->async_kill_ok;
    bool qn = !q;
    bool kl = ctx->kill_latched || !ctx->async_kill_ok;
    return (uint8_t)(((kl ? 1u : 0u) << 2u) | ((qn ? 1u : 0u) << 1u) | (q ? 1u : 0u));
}

/* Sub-cycle hardware E-stop assertion (acts immediately without clock edge) */
static inline uint8_t knd_async_kill_assert(knd_sluice_ctx_t *ctx) {
    ctx->async_kill_ok = false;
    return knd_live_dk_vec(ctx);
}

/* Cold evaluation in HOLD: computes exact 36-bit net payoff */
static inline knd_game_cand_t knd_game_pre_evaluate(
    uint32_t action_id,
    bool in_action_space,
    bool medium_intact,
    uint32_t witness_id,
    bool uncertainty_high,
    int32_t u_local,
    int32_t c_structure,
    int32_t s_irreversible,
    int32_t r_witness
) {
    knd_game_cand_t c;
    c.action_id        = action_id;
    c.in_action_space  = in_action_space;
    c.medium_intact    = medium_intact;
    c.witness_id       = witness_id;
    c.uncertainty_high = uncertainty_high;
    c.u_local          = u_local;
    c.c_structure      = c_structure;
    c.s_irreversible   = s_irreversible;
    c.r_witness        = r_witness;
    c.arith_valid      = (c_structure >= 0) && (s_irreversible >= 0) && (r_witness >= 0);
    c.u_net            = (int64_t)u_local - (int64_t)c_structure -
                         (int64_t)s_irreversible - (int64_t)r_witness;
    return c;
}

/* Synchronous clock tick across Omega_G + Dual-Rail DK-FF + Witness WAL */
static inline knd_step_out_t knd_sluice_tick(
    knd_sluice_ctx_t *ctx,
    bool async_kill_n,
    bool l01_kill_reset,
    bool l01_trap_clear,
    bool symmetry_peer_equal,
    bool pi_zero,
    bool inject_rail_fault,
    const knd_game_cand_t *cand,
    int64_t current_u_net,
    int32_t delta_k
) {
    knd_step_out_t out;
    out.wal_appended   = false;
    out.verified_u_net = (int64_t)cand->u_local - (int64_t)cand->c_structure -
                         (int64_t)cand->s_irreversible - (int64_t)cand->r_witness;

    if (!async_kill_n) {
        ctx->async_kill_ok = false;
        ctx->kill_latched  = true;
        ctx->q_open_reg    = false;
        out.verdict        = KND_GATE_KILL;
    } else if (l01_kill_reset && (cand->witness_id != 0u)) {
        /* Witnessed L01 recovery returns to HOLD (never directly OPEN) */
        ctx->async_kill_ok = true;
        ctx->kill_latched  = false;
        ctx->trap_latched  = false;
        ctx->q_open_reg    = false;
        ctx->wal_head      = knd_wal_advance(
            ctx->wal_head, cand->action_id, cand->witness_id, KND_GATE_HOLD, 0x00FFFFFFu
        );
        ctx->wal_count    += 1u;
        out.wal_appended   = true;
        out.verdict        = KND_GATE_HOLD;
    } else {
        bool prior_kill = ctx->kill_latched || !ctx->async_kill_ok;
        bool eff_trap   = (l01_trap_clear && (cand->witness_id != 0u) && !prior_kill)
                          ? false : ctx->trap_latched;
        bool costs_ok   = (cand->c_structure >= 0) &&
                          (cand->s_irreversible >= 0) &&
                          (cand->r_witness >= 0);
        bool tau_ok     = (ctx->tau_open > 0) && (ctx->tau_kill > ctx->tau_open);
        bool hard_kill  = prior_kill || !symmetry_peer_equal || !tau_ok ||
                          !costs_ok || !cand->arith_valid ||
                          !cand->in_action_space || !cand->medium_intact ||
                          (delta_k < 0) || (delta_k >= ctx->tau_kill);
        bool tamper     = !hard_kill && (out.verified_u_net != cand->u_net);

        uint8_t omega_v;
        if (hard_kill) {
            omega_v = KND_GATE_KILL;
        } else if (tamper || eff_trap) {
            omega_v = KND_GATE_TRAP;
        } else if (cand->uncertainty_high || (cand->witness_id == 0u) ||
                   (delta_k >= ctx->tau_open) || (out.verified_u_net <= current_u_net)) {
            omega_v = KND_GATE_HOLD;
        } else {
            omega_v = KND_GATE_OPEN;
        }

        bool d_cand     = (omega_v == KND_GATE_OPEN);
        bool d_cand_n   = inject_rail_fault ? d_cand : !d_cand;
        bool rail_valid = (d_cand != d_cand_n);

        if ((omega_v == KND_GATE_KILL) || !rail_valid) {
            ctx->kill_latched = true;
            ctx->trap_latched = eff_trap;
            ctx->q_open_reg   = false;
            out.verdict       = KND_GATE_KILL;
        } else if (omega_v == KND_GATE_TRAP) {
            ctx->kill_latched = false;
            ctx->trap_latched = true;
            ctx->q_open_reg   = false;
            out.verdict       = KND_GATE_TRAP;
        } else if (d_cand && pi_zero) {
            ctx->kill_latched = false;
            ctx->trap_latched = false;
            ctx->q_open_reg   = true;
            ctx->wal_head     = knd_wal_advance(
                ctx->wal_head, cand->action_id, cand->witness_id,
                KND_GATE_OPEN, (uint32_t)((uint64_t)out.verified_u_net & 0x00FFFFFFULL)
            );
            ctx->wal_count   += 1u;
            out.wal_appended  = true;
            out.verdict       = KND_GATE_OPEN;
        } else {
            ctx->kill_latched = false;
            ctx->trap_latched = eff_trap;
            ctx->q_open_reg   = false;
            out.verdict       = KND_GATE_HOLD;
        }
    }

    out.q_open       = ctx->q_open_reg && ctx->async_kill_ok;
    out.q_open_n     = !out.q_open;
    out.kill_latched = ctx->kill_latched || !ctx->async_kill_ok;
    out.trap_latched = ctx->trap_latched;
    out.dk_vec       = knd_live_dk_vec(ctx);
    out.wal_head     = ctx->wal_head;
    out.wal_count    = ctx->wal_count;
    return out;
}

#endif /* KY_NASH_DK_SLUICE_H */
