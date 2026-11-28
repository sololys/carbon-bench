/* ============================================================================
 * cvtk_cpca_stack.h
 * CVTK_CPCA_B_AUTHORIZATION_STACK_v0_1 (CELL_18A)
 * 6-Layer Deterministic Authorization & Safety Projection Stack (ISO C11)
 *
 *   L0 : NLK     — Sparse 0xA5-anchored 3-round PRESENT S-box involution
 *   L1 : E-TOR   — Permille trust vs. irreversibility + CAPA load + age <= N*
 *   L2 : CVTK    — Gate-capture symmetry (Omega_1 == Omega_2) + Article 36 W_ext
 *   L3 : CPCA-B  — Exact floor/ceil Q4.12 barrier clamp (beta*u <= b_t<<12)
 *   L4 : HPIS    — Sub-cycle SB_DFFER async kill_n + 1/2 L I^2 snubber cooldown
 *   L5 : Witness — Append-only PRESENT-SPN WAL head (OPEN + witnessed L01_RESET)
 * ============================================================================ */

#ifndef CVTK_CPCA_STACK_H
#define CVTK_CPCA_STACK_H

#include <stdbool.h>
#include <stdint.h>

#define CCS_STACK_KILL      0x00u
#define CCS_STACK_HOLD      0x3Cu
#define CCS_STACK_TRAP      0x5Au
#define CCS_STACK_OPEN      0xA5u
#define CCS_GUARD_BYTE      0xA5u
#define CCS_PRESENT_SBOX64  0x21748FE3DA09B65CULL
#define CCS_WAL_GENESIS     0x811C9DC5u
#define CCS_COOLDOWN_STEPS  2u
#define CCS_Q_EPS           256   /* 0.0625 in Q4.12 */

typedef struct {
    /* L0: NLK */
    uint32_t s_anchor;             /* Must carry [7:0] == 0xA5 */
    uint32_t y_cand;               /* Must satisfy T_q(y_cand) == s_anchor */
    uint32_t q_key_pass1;
    uint32_t q_key_pass2;          /* Must equal q_key_pass1 (MASK_FROZEN) */

    /* L1: E-TOR & CAPA (exact integer permille 0..1000 + discrete cycle age) */
    int16_t  uncertainty_permille; /* e in [0..1000], g_e = max(0, 1000 - 2*e) */
    int16_t  irreversib_permille;  /* rho in [0..1000] */
    int16_t  capa_load_permille;   /* >1000: KILL, >=540: HOLD */
    uint32_t witness_age_cycles;   /* > tau_fresh_max => MEAS_STALE HOLD */

    /* L2: CVTK & Article 36 human mandate */
    bool     symmetry_peer_equal;  /* false => Omega_1 != Omega_2 KILL */
    bool     mandate_granted;      /* false => HOLD (Article 36 human control) */
    uint32_t action_id;
    uint32_t witness_id;           /* 0 => HOLD */

    /* L3: CPCA-B Q4.12 SISO safety projection */
    int16_t  u_nom;
    int16_t  u_lo;
    int16_t  u_hi;
    int16_t  g_t;                  /* Barrier state: safe iff g_t < 0 */
    int16_t  g_prev;
    int16_t  beta;
    int16_t  b_t;
    int16_t  tau_hold;
    int16_t  tau_kill;

    /* L4: HPIS fault / reset lines */
    bool     async_kill_n;
    bool     l01_kill_reset;
    bool     l01_trap_clear;
    bool     inject_rail_fault;
} ccs_frame_in_t;

typedef struct {
    uint32_t tau_fresh_max;
    uint32_t wal_head;
    uint32_t wal_count;
    uint8_t  cooldown_cnt;
    bool     async_kill_ok;
    bool     kill_latched;
    bool     trap_latched;
    bool     q_open_reg;
    int16_t  u_out_reg;
} ccs_stack_ctx_t;

typedef struct {
    uint8_t  verdict;      /* {0x00, 0x3C, 0x5A, 0xA5} */
    uint8_t  hpis_vec;     /* {cooling, kill_latched, q_open_n, q_open} */
    int16_t  u_out;        /* 0 unless verdict == 0xA5 && async_kill_ok */
    bool     q_open;
    bool     kill_latched;
    bool     trap_latched;
    bool     cooling_active;
    bool     wal_appended;
    uint32_t wal_head;
    uint32_t wal_count;
} ccs_step_out_t;

static inline uint16_t ccs_sbox4(uint16_t nib) {
    return (uint16_t)((CCS_PRESENT_SBOX64 >> ((nib & 0x0Fu) << 2u)) & 0x0Fu);
}

static inline uint16_t ccs_sbox16(uint16_t v) {
    return (uint16_t)(
        (ccs_sbox4((uint16_t)(v >> 12u)) << 12u) |
        (ccs_sbox4((uint16_t)(v >>  8u)) <<  8u) |
        (ccs_sbox4((uint16_t)(v >>  4u)) <<  4u) |
         ccs_sbox4(v)
    );
}

static inline uint16_t ccs_rotl16(uint16_t v, unsigned int s) {
    s &= 15u;
    return (s == 0u) ? v : (uint16_t)((v << s) | (v >> (16u - s)));
}

static inline uint32_t ccs_rotl32(uint32_t v, unsigned int s) {
    s &= 31u;
    return (s == 0u) ? v : ((v << s) | (v >> (32u - s)));
}

static inline uint16_t ccs_feistel_f16(uint16_t half, uint16_t key) {
    uint16_t s = ccs_sbox16((uint16_t)(half ^ key));
    return (uint16_t)(ccs_rotl16(s, 3u) ^ ccs_rotl16(s, 11u));
}

/* L0 NLK self-inverse mapping: ccs_nlk_involute(ccs_nlk_involute(s, q), q) == s */
static inline uint32_t ccs_nlk_involute(uint32_t state, uint32_t q_key) {
    uint16_t l  = (uint16_t)(state >> 16u);
    uint16_t r  = (uint16_t)(state & 0xFFFFu);
    uint16_t kl = (uint16_t)(q_key >> 16u);
    uint16_t kr = (uint16_t)(q_key & 0xFFFFu);

    l = (uint16_t)(l ^ ccs_feistel_f16(r, kr));
    r = (uint16_t)(r ^ ccs_feistel_f16(l, kl));
    l = (uint16_t)(l ^ ccs_feistel_f16(r, kr));
    return ((uint32_t)l << 16u) | (uint32_t)r;
}

static inline uint32_t ccs_perm32(uint32_t w) {
    uint32_t p = ((uint32_t)ccs_sbox16((uint16_t)(w >> 16u)) << 16u) |
                  (uint32_t)ccs_sbox16((uint16_t)(w & 0xFFFFu));
    return p ^ ccs_rotl32(p, 7u) ^ ccs_rotl32(p, 19u);
}

static inline uint32_t ccs_wal_advance(
    uint32_t prev_head,
    uint32_t action_id,
    uint32_t witness_id,
    uint8_t  verdict,
    int16_t  u_applied
) {
    uint32_t w0 = prev_head ^ action_id ^ 0x9E3779B9u;
    uint32_t w1 = witness_id ^ (((uint32_t)verdict << 24u) | ((uint32_t)(uint16_t)u_applied));
    return ccs_perm32(w0) ^ ccs_rotl32(ccs_perm32(w1), 11u);
}

static inline int16_t ccs_clip16(int16_t x, int16_t lo, int16_t hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

static inline void ccs_stack_init(ccs_stack_ctx_t *ctx, uint32_t tau_fresh_max) {
    ctx->tau_fresh_max = tau_fresh_max;
    ctx->wal_head      = CCS_WAL_GENESIS;
    ctx->wal_count     = 0u;
    ctx->cooldown_cnt  = 0u;
    ctx->async_kill_ok = true;
    ctx->kill_latched  = false;
    ctx->trap_latched  = false;
    ctx->q_open_reg    = false;
    ctx->u_out_reg     = 0;
}

static inline uint8_t ccs_live_hpis_vec(const ccs_stack_ctx_t *ctx) {
    bool q    = ctx->q_open_reg && ctx->async_kill_ok;
    bool qn   = !q;
    bool kl   = ctx->kill_latched || !ctx->async_kill_ok;
    bool cool = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    return (uint8_t)(((cool ? 1u : 0u) << 3u) |
                     ((kl   ? 1u : 0u) << 2u) |
                     ((qn   ? 1u : 0u) << 1u) |
                      (q    ? 1u : 0u));
}

static inline uint8_t ccs_async_kill_assert(ccs_stack_ctx_t *ctx) {
    ctx->async_kill_ok = false;
    return ccs_live_hpis_vec(ctx);
}

/* Exact L3 CPCA-B SISO projection (fixes floor/ceil & beta==0 & division-free tau_R) */
static inline void ccs_cpca_b_eval(
    int16_t u_nom, int16_t u_lo, int16_t u_hi,
    int16_t g_t, int16_t g_prev, int16_t beta, int16_t b_t,
    int16_t tau_hold, int16_t tau_kill,
    bool *out_feasible, bool *out_nom_safe,
    bool *out_tau_le_kill, bool *out_tau_lt_hold,
    int16_t *out_u_cpca
) {
    int32_t dg = (int32_t)g_t - (int32_t)g_prev;
    uint32_t denom = (dg > CCS_Q_EPS) ? (uint32_t)dg : (uint32_t)CCS_Q_EPS;
    uint32_t lhs_tau = (g_t < 0) ? ((uint32_t)(-(int32_t)g_t) << 12u) : 0u;

    *out_tau_le_kill = (tau_kill > 0) && (lhs_tau <= (uint32_t)(uint16_t)tau_kill * denom);
    *out_tau_lt_hold = (tau_hold > 0) && (lhs_tau <  (uint32_t)(uint16_t)tau_hold * denom);

    int32_t B = (int32_t)((uint32_t)(int32_t)b_t << 12u);

    if (beta == 0) {
        bool feas = (b_t >= 0);
        *out_feasible = feas;
        *out_nom_safe = feas && (u_nom >= u_lo) && (u_nom <= u_hi);
        *out_u_cpca   = feas ? ccs_clip16(u_nom, u_lo, u_hi) : 0;
        return;
    }

    if (beta > 0) {
        uint32_t d = (uint32_t)beta;
        int32_t lo_th = -(int32_t)(d << 15u);
        int32_t hi_th =  (int32_t)((d << 15u) - d);
        if (B < lo_th) {
            *out_feasible = false;
            *out_nom_safe = false;
            *out_u_cpca   = 0;
            return;
        }
        int16_t u_max_safe;
        if (B >= hi_th) {
            u_max_safe = u_hi;
            *out_feasible = true;
        } else {
            uint32_t n_pos = (uint32_t)(B - lo_th);
            uint32_t q_u   = n_pos / d;
            int32_t u_bnd  = (int32_t)q_u - 32768;
            *out_feasible  = (u_bnd >= (int32_t)u_lo);
            u_max_safe     = (u_bnd > (int32_t)u_hi) ? u_hi : (int16_t)u_bnd;
        }
        if (!(*out_feasible)) {
            *out_nom_safe = false;
            *out_u_cpca   = 0;
        } else {
            *out_nom_safe = (u_nom >= u_lo) && (u_nom <= u_max_safe) && (u_nom <= u_hi);
            *out_u_cpca   = ccs_clip16(u_nom, u_lo, u_max_safe);
        }
    } else {
        uint32_t d = (uint32_t)(-(int32_t)beta);
        int32_t lo_th = -(int32_t)((d << 15u) - d);
        int32_t hi_th =  (int32_t)(d << 15u);
        if (B < lo_th) {
            *out_feasible = false;
            *out_nom_safe = false;
            *out_u_cpca   = 0;
            return;
        }
        int16_t u_min_safe;
        if (B >= hi_th) {
            u_min_safe = u_lo;
            *out_feasible = true;
        } else {
            uint32_t n_pos = (uint32_t)(B + hi_th);
            uint32_t q_u   = n_pos / d;
            int32_t u_bnd  = 32768 - (int32_t)q_u;
            *out_feasible  = (u_bnd <= (int32_t)u_hi);
            u_min_safe     = (u_bnd < (int32_t)u_lo) ? u_lo : (int16_t)u_bnd;
        }
        if (!(*out_feasible)) {
            *out_nom_safe = false;
            *out_u_cpca   = 0;
        } else {
            *out_nom_safe = (u_nom >= u_min_safe) && (u_nom >= u_lo) && (u_nom <= u_hi);
            *out_u_cpca   = ccs_clip16(u_nom, u_min_safe, u_hi);
        }
    }
}

static inline ccs_step_out_t ccs_stack_step(ccs_stack_ctx_t *ctx, const ccs_frame_in_t *in) {
    ccs_step_out_t out;
    out.wal_appended = false;

    if (!in->async_kill_n) {
        ctx->async_kill_ok = false;
        ctx->kill_latched  = true;
        ctx->q_open_reg    = false;
        ctx->u_out_reg     = 0;
        ctx->cooldown_cnt  = CCS_COOLDOWN_STEPS;
        out.verdict        = CCS_STACK_KILL;
    } else {
        bool prior_kill = ctx->kill_latched || !ctx->async_kill_ok;

        if (prior_kill) {
            ctx->q_open_reg   = false;
            ctx->u_out_reg    = 0;
            ctx->kill_latched = true;
            if (!ctx->async_kill_ok) {
                /* First sync frame after a mid-cycle async_kill glitch loads snubber */
                ctx->async_kill_ok = true;
                ctx->cooldown_cnt  = CCS_COOLDOWN_STEPS;
                out.verdict        = CCS_STACK_KILL;
            } else if (ctx->cooldown_cnt > 0u) {
                /* Snubber still hot: reject early L01 reset while bleeding 1/2 L I^2 */
                ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                out.verdict        = CCS_STACK_KILL;
            } else if (in->l01_kill_reset && (in->witness_id != 0u)) {
                /* Cold coil + witnessed L01 reset -> return to HOLD & seal epoch */
                ctx->kill_latched = false;
                ctx->trap_latched = false;
                ctx->wal_head     = ccs_wal_advance(
                    ctx->wal_head, in->action_id, in->witness_id, CCS_STACK_HOLD, 0
                );
                ctx->wal_count   += 1u;
                out.wal_appended  = true;
                out.verdict       = CCS_STACK_HOLD;
            } else {
                out.verdict       = CCS_STACK_KILL;
            }
        } else {
            bool eff_trap = (in->l01_trap_clear && (in->witness_id != 0u))
                            ? false : ctx->trap_latched;

            /* L0: NLK checks */
            bool anchor_ok   = ((in->s_anchor & 0xFFu) == CCS_GUARD_BYTE);
            bool mask_frozen = (in->q_key_pass1 == in->q_key_pass2);
            bool nlk_ok      = (ccs_nlk_involute(in->y_cand, in->q_key_pass1) == in->s_anchor);

            /* L1: E-TOR & CAPA checks */
            bool range_ok = (in->uncertainty_permille >= 0 && in->uncertainty_permille <= 1000) &&
                            (in->irreversib_permille  >= 0 && in->irreversib_permille  <= 1000) &&
                            (in->capa_load_permille   >= 0);
            int32_t g_e   = 1000 - 2 * (int32_t)in->uncertainty_permille;
            if (g_e < 0) g_e = 0;

            bool capa_kill = !range_ok || (in->capa_load_permille > 1000);
            bool etor_kill = (g_e < (int32_t)in->irreversib_permille);
            bool capa_hold = (in->capa_load_permille >= 540);
            bool etor_hold = ((g_e - (int32_t)in->irreversib_permille) < 50) ||
                             (in->witness_age_cycles > ctx->tau_fresh_max);

            /* L2: CVTK & Article 36 checks */
            bool cvtk_kill = !in->symmetry_peer_equal;
            bool cvtk_hold = !in->mandate_granted || (in->witness_id == 0u);

            /* L3: CPCA-B evaluation */
            bool bounds_bad = (in->u_lo > in->u_hi) || (in->g_t >= 0);
            bool feasible = false, nom_safe = false, tau_le_kill = false, tau_lt_hold = false;
            int16_t u_cpca = 0;
            if (!bounds_bad) {
                ccs_cpca_b_eval(
                    in->u_nom, in->u_lo, in->u_hi, in->g_t, in->g_prev,
                    in->beta, in->b_t, in->tau_hold, in->tau_kill,
                    &feasible, &nom_safe, &tau_le_kill, &tau_lt_hold, &u_cpca
                );
            }
            bool cpca_kill = bounds_bad || (!feasible && tau_le_kill);
            bool cpca_hold = (!feasible && !tau_le_kill) || (feasible && tau_lt_hold && !nom_safe);

            /* Antiparallel post-clamp barrier verification */
            bool post_barrier_ok = feasible &&
                (((int64_t)in->beta * (int64_t)u_cpca) <= ((int64_t)in->b_t * 4096LL));

            bool any_kill = !anchor_ok || !mask_frozen || capa_kill || etor_kill ||
                            cvtk_kill || cpca_kill || (feasible && !post_barrier_ok);
            bool any_trap = !any_kill && (!nlk_ok || eff_trap);
            bool any_hold = !any_kill && !any_trap && (capa_hold || etor_hold || cvtk_hold || cpca_hold);

            uint8_t cand_v = any_kill ? CCS_STACK_KILL :
                             any_trap ? CCS_STACK_TRAP :
                             any_hold ? CCS_STACK_HOLD : CCS_STACK_OPEN;

            bool d_cand   = (cand_v == CCS_STACK_OPEN) && (ctx->cooldown_cnt == 0u);
            bool d_cand_n = in->inject_rail_fault ? d_cand : !d_cand;
            bool rail_ok  = (d_cand != d_cand_n);

            if ((cand_v == CCS_STACK_KILL) || !rail_ok) {
                ctx->kill_latched = true;
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                ctx->u_out_reg    = 0;
                ctx->cooldown_cnt = CCS_COOLDOWN_STEPS;
                out.verdict       = CCS_STACK_KILL;
            } else if (cand_v == CCS_STACK_TRAP) {
                if (ctx->q_open_reg) ctx->cooldown_cnt = CCS_COOLDOWN_STEPS;
                else if (ctx->cooldown_cnt > 0u) ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                ctx->trap_latched = true;
                ctx->q_open_reg   = false;
                ctx->u_out_reg    = 0;
                out.verdict       = CCS_STACK_TRAP;
            } else if (ctx->cooldown_cnt > 0u) {
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                ctx->u_out_reg    = 0;
                ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                out.verdict       = CCS_STACK_HOLD;
            } else if (cand_v == CCS_STACK_OPEN) {
                ctx->trap_latched = false;
                ctx->q_open_reg   = true;
                ctx->u_out_reg    = u_cpca;
                ctx->wal_head     = ccs_wal_advance(
                    ctx->wal_head, in->action_id, in->witness_id, CCS_STACK_OPEN, u_cpca
                );
                ctx->wal_count   += 1u;
                out.wal_appended  = true;
                out.verdict       = CCS_STACK_OPEN;
            } else {
                if (ctx->q_open_reg) {
                    ctx->cooldown_cnt = CCS_COOLDOWN_STEPS;
                }
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                ctx->u_out_reg    = 0;
                out.verdict       = CCS_STACK_HOLD;
            }
        }
    }

    out.q_open         = ctx->q_open_reg && ctx->async_kill_ok;
    out.u_out          = out.q_open ? ctx->u_out_reg : 0;
    out.kill_latched   = ctx->kill_latched || !ctx->async_kill_ok;
    out.trap_latched   = ctx->trap_latched;
    out.cooling_active = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    out.hpis_vec       = ccs_live_hpis_vec(ctx);
    out.wal_head       = ctx->wal_head;
    out.wal_count      = ctx->wal_count;
    return out;
}

#endif /* CVTK_CPCA_STACK_H */
