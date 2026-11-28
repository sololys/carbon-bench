/* ============================================================================
 * atomic_sluice_3600.h
 * SALON NOTE #8 // ATOMIC_SLUICE_3600_v1_0 (CELL_19)
 * Quantized Bohr/Rydberg-3600 Shells, Pauli Spin Exclusion, Dipole Selection,
 * and 6-Layer Fail-Closed Consequence Sluice (ISO C11, 0 float)
 *
 * Exact Rydberg-3600 Integer Grid:
 *   lcm(1^2, 2^2, 3^2, 4^2, 5^2, 6^2) = lcm(1, 4, 9, 16, 25, 36) = 3600.
 *   Every bound shell n in {1..6} has an exact integer energy E(n) = -3600 / n^2:
 *     E(1) = -3600, E(2) = -900, E(3) = -400, E(4) = -225, E(5) = -144, E(6) = -100.
 *
 * Fixes 6 defects from initial Salon Note #8 draft (atomic_sluice_gate.h):
 *   1. Enforces strict lattice KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5)
 *      so forged NLK y_cand can NEVER downgrade a simultaneous KILL into TRAP.
 *   2. Computes 3-round PRESENT S-box involution T_q(y_cand) INSIDE the gate
 *      rather than trusting a caller-supplied roundtrip_hash == s_anchor.
 *   3. Eliminates signed overflow UB (error_count * 2 on negative int32_t) and
 *      enforces [0..1000] bounds + 50 permille E-TOR HOLD margin (closing g_e=0 >= rho=0).
 *   4. Separates sticky kill_latched / trap_latched registers from 1/2 L I^2
 *      snubber_cooldown (normal OPEN->HOLD bleeds in HOLD; KILL stays in KILL
 *      and rejects premature L01_RESET while cooldown_cnt > 0).
 *   5. Evaluates Q4.12 CPCA-B exact floor/ceil barrier projection INSIDE the gate.
 *   6. Implements genuine quantized shell numbers (n, l, m_l, 2*m_s), Pauli
 *      exclusion against resident orbital partner, and electric-dipole selection.
 * ============================================================================ */

#ifndef ATOMIC_SLUICE_3600_H
#define ATOMIC_SLUICE_3600_H

#include <stdbool.h>
#include <stdint.h>

#define AS_GATE_KILL       ((uint8_t)0x00u)
#define AS_GATE_HOLD       ((uint8_t)0x3Cu)
#define AS_GATE_TRAP       ((uint8_t)0x5Au)
#define AS_GATE_OPEN       ((uint8_t)0xA5u)

#define AS_GUARD_BYTE      ((uint8_t)0xA5u)
#define AS_PRESENT_SBOX64  0x21748FE3DA09B65CULL
#define AS_WAL_GENESIS     0x811C9DC5u
#define AS_COOLDOWN_STEPS  ((uint8_t)2u)
#define AS_Q_EPS           256
#define AS_CAPA_HOLD_MAX   540
#define AS_ETOR_MARGIN_PM  50

typedef struct {
    /* L0: Nucleus & NLK Involution */
    uint32_t s_anchor;             /* [7:0] must equal 0xA5 */
    uint32_t y_cand;               /* Gate computes T_{q_pass1}(y_cand) == s_anchor */
    uint32_t q_pass1;
    uint32_t q_pass2;

    /* Quantized Atomic Transition: (n_i, l_i, ml_i, two_ms_i) -> (n_f, l_f, ml_f, two_ms_f) */
    int8_t   n_init;               /* Principal shell 1..6 */
    int8_t   l_init;               /* Orbital 0..n_init-1 */
    int8_t   ml_init;              /* Magnetic -l_init..+l_init */
    int8_t   two_ms_init;          /* Spin -1 or +1 */

    int8_t   n_final;              /* Target shell 1..6 */
    int8_t   l_final;              /* Target orbital 0..n_final-1 */
    int8_t   ml_final;             /* Target magnetic -l_final..+l_final */
    int8_t   two_ms_final;         /* Target spin -1 or +1 */

    bool     occ_valid;            /* 1 if resident electron occupies target subshell */
    int8_t   occ_n;
    int8_t   occ_l;
    int8_t   occ_ml;
    int8_t   occ_two_ms;           /* Pauli exclusion if same (n,l,ml,two_ms)! */

    int16_t  de_rydberg_claimed;   /* Claimed photon energy on 3600-Rydberg integer grid */

    /* L1: E-TOR & CAPA permille + cycle freshness */
    int16_t  error_count;          /* e in [0..1000], g_e = max(0, 1000 - 2*e) */
    int16_t  rho_min_pm;           /* Irreversibility floor in [0..1000] */
    int16_t  load_pm;              /* [0..540] ok, (540..1000] HOLD, >1000 KILL */
    uint32_t witness_age_cycles;

    /* L2: CVTK Symmetry, Mandate & Antiparallel Seam */
    bool     symmetry_peer_equal;
    bool     mandate_granted;
    uint32_t action_id;
    uint32_t witness_id;
    int16_t  loop_residual_pi;     /* NP - P seam residual; must equal 0 for OPEN */

    /* L3: CPCA-B Q4.12 Barrier Projection */
    int16_t  u_nom;
    int16_t  u_lo;
    int16_t  u_hi;
    int16_t  g_t;
    int16_t  g_prev;
    int16_t  beta;
    int16_t  b_t;
    int16_t  tau_hold;
    int16_t  tau_kill;

    /* L4: HPIS Crowbar & Level-01 Resets */
    bool     async_kill_n;
    bool     l01_kill_reset;
    bool     l01_trap_clear;
    bool     inject_rail_fault;
} as_frame_in_t;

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
    int16_t  de_out_reg;
} as_ctx_t;

typedef struct {
    uint8_t  state;                /* {0x00, 0x3C, 0x5A, 0xA5} */
    uint8_t  hpis_vec;             /* {cooling, kill_latched, q_open_n, q_open} */
    int16_t  u_out;                /* 0 unless state == 0xA5 && async_kill_ok */
    int16_t  de_photon;            /* Emitted Rydberg-3600 energy (0 unless OPEN) */
    bool     q_open;
    bool     kill_latched;
    bool     trap_latched;
    bool     cooling_active;
    bool     wal_appended;
    uint32_t wal_head;
    uint32_t wal_count;
} as_step_out_t;

static inline uint16_t as_sbox4(uint16_t nib) {
    return (uint16_t)((AS_PRESENT_SBOX64 >> ((nib & 0x0Fu) << 2u)) & 0x0Fu);
}

static inline uint16_t as_sbox16(uint16_t v) {
    return (uint16_t)(
        (as_sbox4((uint16_t)(v >> 12u)) << 12u) |
        (as_sbox4((uint16_t)(v >>  8u)) <<  8u) |
        (as_sbox4((uint16_t)(v >>  4u)) <<  4u) |
         as_sbox4(v)
    );
}

static inline uint16_t as_rotl16(uint16_t v, unsigned int s) {
    s &= 15u;
    return (s == 0u) ? v : (uint16_t)((v << s) | (v >> (16u - s)));
}

static inline uint32_t as_rotl32(uint32_t v, unsigned int s) {
    s &= 31u;
    return (s == 0u) ? v : ((v << s) | (v >> (32u - s)));
}

static inline uint16_t as_feistel_f16(uint16_t half, uint16_t key) {
    uint16_t s = as_sbox16((uint16_t)(half ^ key));
    return (uint16_t)(as_rotl16(s, 3u) ^ as_rotl16(s, 11u));
}

static inline uint32_t as_nlk_involute(uint32_t state, uint32_t q_key) {
    uint16_t l  = (uint16_t)(state >> 16u);
    uint16_t r  = (uint16_t)(state & 0xFFFFu);
    uint16_t kl = (uint16_t)(q_key >> 16u);
    uint16_t kr = (uint16_t)(q_key & 0xFFFFu);
    l = (uint16_t)(l ^ as_feistel_f16(r, kr));
    r = (uint16_t)(r ^ as_feistel_f16(l, kl));
    l = (uint16_t)(l ^ as_feistel_f16(r, kr));
    return ((uint32_t)l << 16u) | (uint32_t)r;
}

static inline uint32_t as_perm32(uint32_t w) {
    uint32_t p = ((uint32_t)as_sbox16((uint16_t)(w >> 16u)) << 16u) |
                  (uint32_t)as_sbox16((uint16_t)(w & 0xFFFFu));
    return p ^ as_rotl32(p, 7u) ^ as_rotl32(p, 19u);
}

static inline uint32_t as_wal_advance(
    uint32_t prev_head, uint32_t action_id, uint32_t witness_id,
    uint8_t state, int16_t u_applied, int16_t de_photon
) {
    uint32_t w0 = prev_head ^ action_id ^ 0x9E3779B9u ^ ((uint32_t)(uint16_t)de_photon << 8u);
    uint32_t w1 = witness_id ^ (((uint32_t)state << 24u) | (uint32_t)(uint16_t)u_applied);
    return as_perm32(w0) ^ as_rotl32(as_perm32(w1), 11u);
}

/* Exact Rydberg-3600 shell lookup: E(n) = -3600 / n^2 for n in 1..6 */
static inline bool as_shell_energy_3600(int8_t n, int16_t *out_e) {
    switch (n) {
        case 1: *out_e = -3600; return true;
        case 2: *out_e =  -900; return true;
        case 3: *out_e =  -400; return true;
        case 4: *out_e =  -225; return true;
        case 5: *out_e =  -144; return true;
        case 6: *out_e =  -100; return true;
        default: *out_e = 0;    return false;
    }
}

static inline bool as_qnum_valid(int8_t n, int8_t l, int8_t ml, int8_t two_ms) {
    if (n < 1 || n > 6) return false;
    if (l < 0 || l >= n) return false;
    if (ml < -l || ml > l) return false;
    if (two_ms != -1 && two_ms != 1) return false;
    return true;
}

static inline int16_t as_clip16(int16_t x, int16_t lo, int16_t hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

static inline void as_init(as_ctx_t *ctx, uint32_t tau_fresh_max) {
    ctx->tau_fresh_max = tau_fresh_max;
    ctx->wal_head      = AS_WAL_GENESIS;
    ctx->wal_count     = 0u;
    ctx->cooldown_cnt  = 0u;
    ctx->async_kill_ok = true;
    ctx->kill_latched  = false;
    ctx->trap_latched  = false;
    ctx->q_open_reg    = false;
    ctx->u_out_reg     = 0;
    ctx->de_out_reg    = 0;
}

static inline uint8_t as_live_hpis_vec(const as_ctx_t *ctx) {
    bool q    = ctx->q_open_reg && ctx->async_kill_ok;
    bool qn   = !q;
    bool kl   = ctx->kill_latched || !ctx->async_kill_ok;
    bool cool = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    return (uint8_t)(((cool ? 1u : 0u) << 3u) |
                     ((kl   ? 1u : 0u) << 2u) |
                     ((qn   ? 1u : 0u) << 1u) |
                      (q    ? 1u : 0u));
}

static inline uint8_t as_async_kill_assert(as_ctx_t *ctx) {
    ctx->async_kill_ok = false;
    return as_live_hpis_vec(ctx);
}

static inline void as_cpca_b_eval(
    int16_t u_nom, int16_t u_lo, int16_t u_hi,
    int16_t g_t, int16_t g_prev, int16_t beta, int16_t b_t,
    int16_t tau_hold, int16_t tau_kill,
    bool *out_feasible, bool *out_nom_safe,
    bool *out_tau_le_kill, bool *out_tau_lt_hold,
    int16_t *out_u_cpca
) {
    int32_t dg = (int32_t)g_t - (int32_t)g_prev;
    uint32_t denom = (dg > AS_Q_EPS) ? (uint32_t)dg : (uint32_t)AS_Q_EPS;
    uint32_t lhs_tau = (g_t < 0) ? ((uint32_t)(-(int32_t)g_t) << 12u) : 0u;

    *out_tau_le_kill = (tau_kill > 0) && (lhs_tau <= (uint32_t)(uint16_t)tau_kill * denom);
    *out_tau_lt_hold = (tau_hold > 0) && (lhs_tau <  (uint32_t)(uint16_t)tau_hold * denom);

    int32_t B = (int32_t)((uint32_t)(int32_t)b_t << 12u);

    if (beta == 0) {
        bool feas = (b_t >= 0);
        *out_feasible = feas;
        *out_nom_safe = feas && (u_nom >= u_lo) && (u_nom <= u_hi);
        *out_u_cpca   = feas ? as_clip16(u_nom, u_lo, u_hi) : 0;
        return;
    }

    if (beta > 0) {
        uint32_t d = (uint32_t)beta;
        int32_t lo_th = -(int32_t)(d << 15u);
        int32_t hi_th =  (int32_t)((d << 15u) - d);
        if (B < lo_th) {
            *out_feasible = false; *out_nom_safe = false; *out_u_cpca = 0;
            return;
        }
        int16_t u_max_safe;
        if (B >= hi_th) {
            u_max_safe = u_hi; *out_feasible = true;
        } else {
            uint32_t n_pos = (uint32_t)(B - lo_th);
            uint32_t q_u   = n_pos / d;
            int32_t u_bnd  = (int32_t)q_u - 32768L;
            *out_feasible  = (u_bnd >= (int32_t)u_lo);
            u_max_safe     = (u_bnd > (int32_t)u_hi) ? u_hi : (int16_t)u_bnd;
        }
        if (!(*out_feasible)) {
            *out_nom_safe = false; *out_u_cpca = 0;
        } else {
            *out_nom_safe = (u_nom >= u_lo) && (u_nom <= u_max_safe) && (u_nom <= u_hi);
            *out_u_cpca   = as_clip16(u_nom, u_lo, u_max_safe);
        }
    } else {
        uint32_t d = (uint32_t)(-(int32_t)beta);
        int32_t lo_th = -(int32_t)((d << 15u) - d);
        int32_t hi_th =  (int32_t)(d << 15u);
        if (B < lo_th) {
            *out_feasible = false; *out_nom_safe = false; *out_u_cpca = 0;
            return;
        }
        int16_t u_min_safe;
        if (B >= hi_th) {
            u_min_safe = u_lo; *out_feasible = true;
        } else {
            uint32_t n_pos = (uint32_t)(B + hi_th);
            uint32_t q_u   = n_pos / d;
            int32_t u_bnd  = 32768L - (int32_t)q_u;
            *out_feasible  = (u_bnd <= (int32_t)u_hi);
            u_min_safe     = (u_bnd < (int32_t)u_lo) ? u_lo : (int16_t)u_bnd;
        }
        if (!(*out_feasible)) {
            *out_nom_safe = false; *out_u_cpca = 0;
        } else {
            *out_nom_safe = (u_nom >= u_min_safe) && (u_nom >= u_lo) && (u_nom <= u_hi);
            *out_u_cpca   = as_clip16(u_nom, u_min_safe, u_hi);
        }
    }
}

static inline as_step_out_t as_step(as_ctx_t *ctx, const as_frame_in_t *in) {
    as_step_out_t out;
    out.wal_appended = false;

    if (!in->async_kill_n) {
        ctx->async_kill_ok = false;
        ctx->kill_latched  = true;
        ctx->q_open_reg    = false;
        ctx->u_out_reg     = 0;
        ctx->de_out_reg    = 0;
        ctx->cooldown_cnt  = AS_COOLDOWN_STEPS;
        out.state          = AS_GATE_KILL;
    } else {
        bool prior_kill = ctx->kill_latched || !ctx->async_kill_ok;

        if (prior_kill) {
            ctx->q_open_reg   = false;
            ctx->u_out_reg    = 0;
            ctx->de_out_reg   = 0;
            ctx->kill_latched = true;
            if (!ctx->async_kill_ok) {
                ctx->async_kill_ok = true;
                ctx->cooldown_cnt  = AS_COOLDOWN_STEPS;
                out.state          = AS_GATE_KILL;
            } else if (ctx->cooldown_cnt > 0u) {
                ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                out.state         = AS_GATE_KILL;
            } else if (in->l01_kill_reset && (in->witness_id != 0u)) {
                ctx->kill_latched = false;
                ctx->trap_latched = false;
                ctx->wal_head     = as_wal_advance(
                    ctx->wal_head, in->action_id, in->witness_id, AS_GATE_HOLD, 0, 0
                );
                ctx->wal_count   += 1u;
                out.wal_appended  = true;
                out.state         = AS_GATE_HOLD;
            } else {
                out.state         = AS_GATE_KILL;
            }
        } else {
            bool eff_trap = (in->l01_trap_clear && (in->witness_id != 0u))
                            ? false : ctx->trap_latched;

            /* 1. Atomic Quantum Number, Pauli Exclusion & Rydberg-3600 Shell Checks */
            int16_t e_init = 0, e_final = 0;
            bool qn_ok = as_qnum_valid(in->n_init, in->l_init, in->ml_init, in->two_ms_init) &&
                         as_qnum_valid(in->n_final, in->l_final, in->ml_final, in->two_ms_final) &&
                         (!in->occ_valid || as_qnum_valid(in->occ_n, in->occ_l, in->occ_ml, in->occ_two_ms)) &&
                         as_shell_energy_3600(in->n_init, &e_init) &&
                         as_shell_energy_3600(in->n_final, &e_final);

            bool pauli_kill = in->occ_valid &&
                              (in->n_final == in->occ_n) &&
                              (in->l_final == in->occ_l) &&
                              (in->ml_final == in->occ_ml) &&
                              (in->two_ms_final == in->occ_two_ms);

            int16_t de_exact = (int16_t)(e_init - e_final);
            bool stationary_hold = qn_ok &&
                                   (in->n_init == in->n_final) &&
                                   (in->l_init == in->l_final) &&
                                   (in->ml_init == in->ml_final) &&
                                   (in->two_ms_init == in->two_ms_final) &&
                                   (in->de_rydberg_claimed == 0);

            bool interstitial_kill = !qn_ok ||
                                     (in->n_init < in->n_final) ||
                                     (in->de_rydberg_claimed != de_exact) ||
                                     ((in->n_init == in->n_final) && !stationary_hold);

            int8_t dl  = (in->l_init >= in->l_final) ? (int8_t)(in->l_init - in->l_final)
                                                     : (int8_t)(in->l_final - in->l_init);
            int8_t dml = (in->ml_init >= in->ml_final) ? (int8_t)(in->ml_init - in->ml_final)
                                                       : (int8_t)(in->ml_final - in->ml_init);
            bool dipole_allowed = (in->n_init > in->n_final) &&
                                  (dl == 1) && (dml <= 1) &&
                                  (in->two_ms_init == in->two_ms_final);
            bool metastable_hold = qn_ok && !interstitial_kill && !stationary_hold && !dipole_allowed;

            /* 2. L0 NLK Anchor, Frozen Mask & Involution */
            bool anchor_ok   = ((in->s_anchor & 0xFFu) == AS_GUARD_BYTE);
            bool mask_frozen = (in->q_pass1 == in->q_pass2);
            bool nlk_ok      = (as_nlk_involute(in->y_cand, in->q_pass1) == in->s_anchor);

            /* 3. L1 E-TOR & CAPA (safe against negative error_count UB & rho<=0 bypass) */
            bool range_ok = (in->error_count >= 0 && in->error_count <= 1000) &&
                            (in->rho_min_pm  >= 0 && in->rho_min_pm  <= 1000) &&
                            (in->load_pm     >= 0 && in->load_pm     <= 1000);
            int32_t g_e = 0;
            if (in->error_count >= 0 && in->error_count < 500) {
                g_e = 1000 - 2 * (int32_t)in->error_count;
            }
            bool etor_kill = !range_ok || (g_e < (int32_t)in->rho_min_pm);
            bool etor_hold = ((g_e - (int32_t)in->rho_min_pm) < AS_ETOR_MARGIN_PM) ||
                             (in->load_pm > AS_CAPA_HOLD_MAX) ||
                             (in->witness_age_cycles > ctx->tau_fresh_max);

            /* 4. L2 CVTK, Mandate & Antiparallel Seam pi == 0 */
            bool cvtk_kill = !in->symmetry_peer_equal;
            bool cvtk_hold = !in->mandate_granted || (in->witness_id == 0u) || (in->loop_residual_pi != 0);

            /* 5. L3 Q4.12 CPCA-B Evaluation */
            bool bounds_bad = (in->u_lo > in->u_hi) || (in->g_t >= 0);
            bool feasible = false, nom_safe = false, tau_le_kill = false, tau_lt_hold = false;
            int16_t u_cpca = 0;
            if (!bounds_bad) {
                as_cpca_b_eval(
                    in->u_nom, in->u_lo, in->u_hi, in->g_t, in->g_prev,
                    in->beta, in->b_t, in->tau_hold, in->tau_kill,
                    &feasible, &nom_safe, &tau_le_kill, &tau_lt_hold, &u_cpca
                );
            }
            bool cpca_kill = bounds_bad || (!feasible && tau_le_kill);
            bool cpca_hold = (!feasible && !tau_le_kill) || (feasible && tau_lt_hold && !nom_safe);
            bool post_barrier_ok = feasible &&
                (((int64_t)in->beta * (int64_t)u_cpca) <= ((int64_t)in->b_t * 4096LL));

            /* Strict Priority Lattice: KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5) */
            bool any_kill = !anchor_ok || !mask_frozen || pauli_kill || interstitial_kill ||
                            etor_kill || cvtk_kill || cpca_kill || (feasible && !post_barrier_ok);
            bool any_trap = !any_kill && (!nlk_ok || eff_trap);
            bool any_hold = !any_kill && !any_trap &&
                            (stationary_hold || metastable_hold || etor_hold || cvtk_hold || cpca_hold);

            uint8_t cand_v = any_kill ? AS_GATE_KILL :
                             any_trap ? AS_GATE_TRAP :
                             any_hold ? AS_GATE_HOLD : AS_GATE_OPEN;

            bool d_cand   = (cand_v == AS_GATE_OPEN) && (ctx->cooldown_cnt == 0u);
            bool d_cand_n = in->inject_rail_fault ? d_cand : !d_cand;
            bool rail_ok  = (d_cand != d_cand_n);

            if ((cand_v == AS_GATE_KILL) || !rail_ok) {
                ctx->kill_latched = true;
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                ctx->u_out_reg    = 0;
                ctx->de_out_reg   = 0;
                ctx->cooldown_cnt = AS_COOLDOWN_STEPS;
                out.state         = AS_GATE_KILL;
            } else if (cand_v == AS_GATE_TRAP) {
                if (ctx->q_open_reg) ctx->cooldown_cnt = AS_COOLDOWN_STEPS;
                else if (ctx->cooldown_cnt > 0u) ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                ctx->trap_latched = true;
                ctx->q_open_reg   = false;
                ctx->u_out_reg    = 0;
                ctx->de_out_reg   = 0;
                out.state         = AS_GATE_TRAP;
            } else if (ctx->cooldown_cnt > 0u) {
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                ctx->u_out_reg    = 0;
                ctx->de_out_reg   = 0;
                ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                out.state         = AS_GATE_HOLD;
            } else if (cand_v == AS_GATE_OPEN) {
                ctx->trap_latched = false;
                ctx->q_open_reg   = true;
                ctx->u_out_reg    = u_cpca;
                ctx->de_out_reg   = de_exact;
                ctx->wal_head     = as_wal_advance(
                    ctx->wal_head, in->action_id, in->witness_id, AS_GATE_OPEN, u_cpca, de_exact
                );
                ctx->wal_count   += 1u;
                out.wal_appended  = true;
                out.state         = AS_GATE_OPEN;
            } else {
                if (ctx->q_open_reg) ctx->cooldown_cnt = AS_COOLDOWN_STEPS;
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                ctx->u_out_reg    = 0;
                ctx->de_out_reg   = 0;
                out.state         = AS_GATE_HOLD;
            }
        }
    }

    out.q_open         = ctx->q_open_reg && ctx->async_kill_ok;
    out.u_out          = out.q_open ? ctx->u_out_reg : 0;
    out.de_photon      = out.q_open ? ctx->de_out_reg : 0;
    out.kill_latched   = ctx->kill_latched || !ctx->async_kill_ok;
    out.trap_latched   = ctx->trap_latched;
    out.cooling_active = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    out.hpis_vec       = as_live_hpis_vec(ctx);
    out.wal_head       = ctx->wal_head;
    out.wal_count      = ctx->wal_count;
    return out;
}

#endif /* ATOMIC_SLUICE_3600_H */
