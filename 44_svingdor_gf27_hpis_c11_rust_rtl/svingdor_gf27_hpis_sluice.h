#ifndef SVINGDOR_GF27_HPIS_SLUICE_H
#define SVINGDOR_GF27_HPIS_SLUICE_H

/*
 * CARBON 153 — svingdor_gf27_hpis_sluice.h (v1.0)
 * Svingdora mellom Infranett (P), Fase-speil (Pi_K + HPIS) og Internett (NP):
 *   1. Full-rang 32-bit TGFSR klokke-generator B (det(B) == 1 mod 2) + x==0 vakt
 *      og ikke-lineaert Keccak-chi skall mot Berlekamp-Massey rekonstruksjon.
 *   2. Eksakt GF(3) <-> GF(27) = F_3[x]/(x^3 - x + 1) Frobenius 3-syklus (b1=b0^3,
 *      b2=b1^3) + Spor/Norm-trakt (Tr(b0), N(b0)) == (t_exp, n_exp).
 *   3. Intern idempotent fasespeil-refleksjon R_K(x) = 2*Pi_K(x) - x == x (R_K^2 = I_4)
 *      og Korollar 5 ortogonal skjevhetslås Pi_K(mu) == 0.
 *   4. Sylvester positiv-definit vakt (Lambda > 0, Sigma >= 0) + forventet kvadratisk
 *      energi tr(Lambda*Sigma) + mu^T*Lambda*mu <= q_max via 0-DSP skift-addisjon.
 *   5. 133 425 ps kausal lyskjegle, monoton 16-spors np_scar_mask (aldri TRAP -> HOLD
 *      nedgradering), enveis-lov og todelt HPIS (hpis_permit + hpis_bypass_sense).
 *
 * Epistemisk skranke: L1/L1.5 deterministisk programvare/RTL (INSPIRED_BY != IMPLEMENTS != PROVES).
 * Ingen krav om P = NP; arkitekturen bruker skillet mellom eksternt NP-forslag og O(1) P-kontroll.
 */

#include <stdbool.h>
#include <stdint.h>

enum {
    SVD153_GATE_KILL            = 0x00u,
    SVD153_GATE_HOLD            = 0x3Cu,
    SVD153_GATE_TRAP            = 0x5Au,
    SVD153_GATE_OPEN            = 0xA5u,

    SVD153_OUT_SAFE_HOLD        = 0x00u,
    SVD153_OUT_REALIZED         = 0x01u,
    SVD153_OUT_HW_INCONSISTENCY = 0x02u,
    SVD153_OUT_SHADOW_TRAP      = 0x03u,
    SVD153_OUT_KILLED           = 0x04u,
    SVD153_OUT_SABOTAGE_BYPASS  = 0x05u,

    SVD153_RES_EPOCH            = 0x0001u,
    SVD153_RES_FROB             = 0x0002u,
    SVD153_RES_TRACE            = 0x0004u,
    SVD153_RES_NORM             = 0x0008u,
    SVD153_RES_MIRROR           = 0x0010u,
    SVD153_RES_BIAS_NONORTH     = 0x0020u,
    SVD153_RES_QUAD_ENERGY      = 0x0040u,
    SVD153_RES_LIGHTCONE        = 0x0080u,

    SVD153_MAX_TOF_PS           = 133425u,
    SVD153_HARD_KILL_TOF_PS     = 266850u
};

#define SVD153_TGFSR_SEED 0xA53C9E37u

typedef struct {
    bool     eval_valid;
    bool     ext_kill_in;
    bool     l01_key_raw;
    bool     link_lock_ok;
    bool     diode_reverse_leak;
    bool     seed_override_en;
    bool     np_claim_direct_open;
    bool     p_authorize_open;
    bool     p_force_illegal_open;
    bool     require_orth_mu;
    bool     hpis_permit;
    bool     hpis_bypass_sense;
    bool     wal_committed;
    uint8_t  track_id;
    uint8_t  trap_lim;
    uint8_t  p_gf3_tr_exp;
    uint8_t  p_gf3_norm_exp;
    uint8_t  gf27_b0;
    uint8_t  gf27_b1;
    uint8_t  gf27_b2;
    uint16_t np_epoch_tag;
    uint16_t lease_cycles;
    int8_t   x0;
    int8_t   x1;
    int8_t   x2;
    int8_t   x3;
    int8_t   lam00;
    int8_t   lam01;
    int8_t   lam11;
    int8_t   sig00;
    int8_t   sig01;
    int8_t   sig11;
    int8_t   mu0;
    int8_t   mu1;
    uint32_t q_max;
    uint32_t tof_ps;
    uint32_t seed_override_val;
    uint32_t seq_tick;
    uint32_t cand_id;
    uint32_t wit_id;
} svingdor_gf27_hpis_in_t;

typedef struct {
    bool     kill_latched;
    bool     sabotage_latched;
    bool     p_trap_latched;
    bool     boot_verified;
    bool     tick_seeded;
    bool     l01_s0;
    bool     l01_s1;
    bool     l01_prev;
    uint32_t tgfsr_q;
    uint32_t last_tick;
    uint32_t wal_crc_head;
    uint32_t quad_energy;
    uint16_t np_scar_mask;
    uint16_t epoch_tag;
    uint16_t pi_residual;
    uint16_t lease_rem;
    uint16_t voltage_mv;
    uint8_t  np_fail_streak;
    uint8_t  state;
    uint8_t  outcome;
} svingdor_gf27_hpis_ctx_t;

static inline uint16_t svd153_rotl16(uint16_t v, unsigned int s) {
    return (uint16_t)((uint16_t)(v << s) | (uint16_t)(v >> (16u - s)));
}

static inline uint16_t svd153_chi16_shell(uint16_t v) {
    uint16_t r1 = svd153_rotl16(v, 1u);
    uint16_t r2 = svd153_rotl16(v, 2u);
    return (uint16_t)(v ^ (uint16_t)((uint16_t)(~r1) & r2) ^ 0x9E37u);
}

static inline uint16_t svd153_epoch_tag_from_state(uint32_t s) {
    uint16_t lo = (uint16_t)(s & 0xFFFFu);
    uint16_t hi = (uint16_t)((s >> 16u) & 0xFFFFu);
    return svd153_chi16_shell((uint16_t)(lo ^ hi));
}

/* Full-rang 32-bit TGFSR over GF(2): det(B) == 1 (mod 2), 0xB8 har MSB=1 */
static inline uint32_t svd153_step_tgfsr_b32(uint32_t s) {
    uint32_t w0  = s & 0xFFu;
    uint32_t w1  = (s >> 8u) & 0xFFu;
    uint32_t w2  = (s >> 16u) & 0xFFu;
    uint32_t w3  = (s >> 24u) & 0xFFu;
    uint32_t tw  = (w3 >> 1u) ^ (((w3 & 1u) != 0u) ? 0xB8u : 0x00u);
    uint32_t nw0 = (w2 ^ tw) & 0xFFu;
    return (w2 << 24u) | (w1 << 16u) | (w0 << 8u) | nw0;
}

static inline uint8_t svd153_mod3_u8(uint8_t v) {
    uint8_t r = v;
    if (r >= 24u) { r = (uint8_t)(r - 24u); }
    if (r >= 12u) { r = (uint8_t)(r - 12u); }
    if (r >= 6u)  { r = (uint8_t)(r - 6u);  }
    if (r >= 3u)  { r = (uint8_t)(r - 3u);  }
    return r;
}

static inline bool svd153_gf27_valid(uint8_t p) {
    return ((p & 0xC0u) == 0u) && ((p & 3u) < 3u) && (((p >> 2u) & 3u) < 3u) && (((p >> 4u) & 3u) < 3u);
}

static inline uint8_t svd153_gf27_pack(uint8_t a0, uint8_t a1, uint8_t a2) {
    return (uint8_t)(((a2 & 3u) << 4u) | ((a1 & 3u) << 2u) | (a0 & 3u));
}

static inline uint8_t svd153_gf27_add(uint8_t x, uint8_t y) {
    uint8_t a0 = svd153_mod3_u8((uint8_t)((x & 3u) + (y & 3u)));
    uint8_t a1 = svd153_mod3_u8((uint8_t)(((x >> 2u) & 3u) + ((y >> 2u) & 3u)));
    uint8_t a2 = svd153_mod3_u8((uint8_t)(((x >> 4u) & 3u) + ((y >> 4u) & 3u)));
    return svd153_gf27_pack(a0, a1, a2);
}

/* Frobenius b -> b^3 i F_3[x]/(x^3 - x + 1): ren lineær tritsum uten multiplikasjon */
static inline uint8_t svd153_gf27_frob3(uint8_t x) {
    uint8_t a0 = (uint8_t)(x & 3u);
    uint8_t a1 = (uint8_t)((x >> 2u) & 3u);
    uint8_t a2 = (uint8_t)((x >> 4u) & 3u);
    uint8_t r0 = svd153_mod3_u8((uint8_t)(a0 + (uint8_t)(2u * a1) + a2));
    uint8_t r1 = svd153_mod3_u8((uint8_t)(a1 + a2));
    return svd153_gf27_pack(r0, r1, a2);
}

static inline uint8_t svd153_gf27_mul(uint8_t x, uint8_t y) {
    uint8_t a0 = (uint8_t)(x & 3u);
    uint8_t a1 = (uint8_t)((x >> 2u) & 3u);
    uint8_t a2 = (uint8_t)((x >> 4u) & 3u);
    uint8_t b0 = (uint8_t)(y & 3u);
    uint8_t b1 = (uint8_t)((y >> 2u) & 3u);
    uint8_t b2 = (uint8_t)((y >> 4u) & 3u);

    uint8_t c0 = (uint8_t)(a0 * b0);
    uint8_t c1 = (uint8_t)(a0 * b1 + a1 * b0);
    uint8_t c2 = (uint8_t)(a0 * b2 + a1 * b1 + a2 * b0);
    uint8_t c3 = (uint8_t)(a1 * b2 + a2 * b1);
    uint8_t c4 = (uint8_t)(a2 * b2);

    uint8_t r0 = svd153_mod3_u8((uint8_t)(c0 + (uint8_t)(2u * c3)));
    uint8_t r1 = svd153_mod3_u8((uint8_t)(c1 + c3 + (uint8_t)(2u * c4)));
    uint8_t r2 = svd153_mod3_u8((uint8_t)(c2 + c4));
    return svd153_gf27_pack(r0, r1, r2);
}

/* 8-runders skift-addisjons-multiplikator for int8_t i [-127, 127] (0 DSP) */
static inline int32_t svd153_mul_i8(int8_t a, int8_t b) {
    bool     neg = ((a < 0) != (b < 0));
    uint32_t ua  = (a < 0) ? (uint32_t)(-(int32_t)a) : (uint32_t)(int32_t)a;
    uint32_t ub  = (b < 0) ? (uint32_t)(-(int32_t)b) : (uint32_t)(int32_t)b;
    uint32_t acc = 0u;
    for (unsigned int k = 0u; k < 8u; ++k) {
        if (((ub >> k) & 1u) != 0u) {
            acc += (ua << k);
        }
    }
    return neg ? -(int32_t)acc : (int32_t)acc;
}

static inline bool svd153_out_i5(int8_t v) {
    return (v < -15) || (v > 15);
}

static inline bool svd153_rail_clipped(const svingdor_gf27_hpis_in_t *in) {
    const int8_t rmin = (int8_t)(-127 - 1);
    return (in->x0 == rmin) || (in->x1 == rmin) || (in->x2 == rmin) || (in->x3 == rmin) ||
           svd153_out_i5(in->lam00) || svd153_out_i5(in->lam01) || svd153_out_i5(in->lam11) ||
           svd153_out_i5(in->sig00) || svd153_out_i5(in->sig01) || svd153_out_i5(in->sig11) ||
           svd153_out_i5(in->mu0) || svd153_out_i5(in->mu1);
}

static inline bool svd153_sylvester_and_quad(
    const svingdor_gf27_hpis_in_t *in,
    uint32_t *out_quad_energy
) {
    if (svd153_rail_clipped(in)) {
        *out_quad_energy = 0u;
        return false;
    }
    int32_t det_lam = svd153_mul_i8(in->lam00, in->lam11) - svd153_mul_i8(in->lam01, in->lam01);
    int32_t det_sig = svd153_mul_i8(in->sig00, in->sig11) - svd153_mul_i8(in->sig01, in->sig01);
    bool    lam_pd  = (in->lam00 > 0) && (det_lam > 0);
    bool    sig_psd = (in->sig00 >= 0) && (in->sig11 >= 0) && (det_sig >= 0);
    if ((!lam_pd) || (!sig_psd)) {
        *out_quad_energy = 0u;
        return false;
    }

    int32_t tr_ls = svd153_mul_i8(in->lam00, in->sig00)
                  + (2 * svd153_mul_i8(in->lam01, in->sig01))
                  + svd153_mul_i8(in->lam11, in->sig11);

    int32_t m00   = svd153_mul_i8(in->mu0, in->mu0);
    int32_t m01   = svd153_mul_i8(in->mu0, in->mu1);
    int32_t m11   = svd153_mul_i8(in->mu1, in->mu1);
    int32_t mu_q  = ((int32_t)in->lam00 * m00)
                  + (2 * (int32_t)in->lam01 * m01)
                  + ((int32_t)in->lam11 * m11);

    int32_t tot = tr_ls + mu_q;
    *out_quad_energy = (tot > 0) ? (uint32_t)tot : 0u;
    return true;
}

static inline uint16_t svd153_compute_pi(
    const svingdor_gf27_hpis_in_t *in,
    uint16_t exp_epoch_tag,
    uint32_t quad_energy
) {
    uint16_t res_epoch = (in->np_epoch_tag != exp_epoch_tag) ? (uint16_t)SVD153_RES_EPOCH : 0u;

    bool     trits_ok  = svd153_gf27_valid(in->gf27_b0) &&
                         svd153_gf27_valid(in->gf27_b1) &&
                         svd153_gf27_valid(in->gf27_b2);
    bool     is_split  = ((in->gf27_b0 >> 2u) & 0x0Fu) != 0u;
    bool     frob_ok   = trits_ok && is_split &&
                         (in->gf27_b1 == svd153_gf27_frob3(in->gf27_b0)) &&
                         (in->gf27_b2 == svd153_gf27_frob3(in->gf27_b1));
    uint16_t res_frob  = (!frob_ok) ? (uint16_t)SVD153_RES_FROB : 0u;

    uint8_t  tr_el     = trits_ok ? svd153_gf27_add(svd153_gf27_add(in->gf27_b0, in->gf27_b1), in->gf27_b2) : 0x3Fu;
    uint8_t  nm_el     = trits_ok ? svd153_gf27_mul(svd153_gf27_mul(in->gf27_b0, in->gf27_b1), in->gf27_b2) : 0x3Fu;
    bool     tr_ok     = trits_ok && ((tr_el >> 2u) == 0u) && ((tr_el & 3u) == in->p_gf3_tr_exp);
    bool     nm_ok     = trits_ok && ((nm_el >> 2u) == 0u) && ((nm_el & 3u) == in->p_gf3_norm_exp);
    uint16_t res_tr    = (!tr_ok) ? (uint16_t)SVD153_RES_TRACE : 0u;
    uint16_t res_nm    = (!nm_ok) ? (uint16_t)SVD153_RES_NORM : 0u;

    bool     mir_ok    = (in->x0 == in->x1) && (((int32_t)in->x2 + (int32_t)in->x3) == 0);
    uint16_t res_mir   = (!mir_ok) ? (uint16_t)SVD153_RES_MIRROR : 0u;

    bool     orth_bad  = in->require_orth_mu && (((int32_t)in->mu0 + (int32_t)in->mu1) != 0);
    uint16_t res_bias  = orth_bad ? (uint16_t)SVD153_RES_BIAS_NONORTH : 0u;

    uint16_t res_quad  = (quad_energy > in->q_max) ? (uint16_t)SVD153_RES_QUAD_ENERGY : 0u;
    uint16_t res_cone  = (in->tof_ps > (uint32_t)SVD153_MAX_TOF_PS) ? (uint16_t)SVD153_RES_LIGHTCONE : 0u;

    return (uint16_t)(res_epoch | res_frob | res_tr | res_nm | res_mir | res_bias | res_quad | res_cone);
}

static inline void svingdor_gf27_hpis_init(svingdor_gf27_hpis_ctx_t *ctx) {
    if (!ctx) {
        return;
    }
    ctx->kill_latched     = false;
    ctx->sabotage_latched = false;
    ctx->p_trap_latched   = false;
    ctx->boot_verified    = false;
    ctx->tick_seeded      = false;
    ctx->l01_s0           = false;
    ctx->l01_s1           = false;
    ctx->l01_prev         = false;
    ctx->tgfsr_q          = SVD153_TGFSR_SEED;
    ctx->last_tick        = 0u;
    ctx->wal_crc_head     = 0x53564433u; /* "SVD3" */
    ctx->quad_energy      = 0u;
    ctx->np_scar_mask     = 0u;
    ctx->epoch_tag        = svd153_epoch_tag_from_state(SVD153_TGFSR_SEED);
    ctx->pi_residual      = 0u;
    ctx->lease_rem        = 0u;
    ctx->voltage_mv       = 0u;
    ctx->np_fail_streak   = 0u;
    ctx->state            = SVD153_GATE_HOLD;
    ctx->outcome          = SVD153_OUT_SAFE_HOLD;
}

static inline uint8_t svingdor_gf27_hpis_kill_now(svingdor_gf27_hpis_ctx_t *ctx, bool sabotage) {
    ctx->kill_latched = true;
    if (sabotage) {
        ctx->sabotage_latched = true;
    }
    ctx->lease_rem   = 0u;
    ctx->quad_energy = 0u;
    ctx->pi_residual = 0u;
    ctx->epoch_tag   = 0u;
    ctx->voltage_mv  = 0u;
    ctx->state       = SVD153_GATE_KILL;
    ctx->outcome     = ctx->sabotage_latched ? SVD153_OUT_SABOTAGE_BYPASS : SVD153_OUT_KILLED;
    return SVD153_GATE_KILL;
}

static inline uint8_t svingdor_gf27_hpis_step(
    svingdor_gf27_hpis_ctx_t *ctx,
    const svingdor_gf27_hpis_in_t *in
) {
    if (!ctx) {
        return SVD153_GATE_KILL;
    }
    if (!in) {
        return svingdor_gf27_hpis_kill_now(ctx, false);
    }

    bool l01_rising = ctx->l01_s1 && (!ctx->l01_prev);
    ctx->l01_prev   = ctx->l01_s1;
    ctx->l01_s1     = ctx->l01_s0;
    ctx->l01_s0     = in->l01_key_raw;

    bool cfg_bad = (in->q_max == 0u) || (in->lease_cycles == 0u) || (in->trap_lim == 0u) ||
                   (in->p_gf3_tr_exp >= 3u) || (in->p_gf3_norm_exp == 0u) || (in->p_gf3_norm_exp >= 3u);
    bool async_sabotage = in->hpis_bypass_sense && (!in->hpis_permit);
    bool async_hw_fault = in->ext_kill_in || (!in->link_lock_ok) || in->diode_reverse_leak || cfg_bad || async_sabotage;

    if (async_hw_fault) {
        return svingdor_gf27_hpis_kill_now(ctx, async_sabotage);
    }

    uint32_t tgfsr_eff = in->seed_override_en ? in->seed_override_val : ctx->tgfsr_q;
    if (tgfsr_eff == 0u) {
        return svingdor_gf27_hpis_kill_now(ctx, false);
    }

    uint16_t exp_tag     = svd153_epoch_tag_from_state(tgfsr_eff);
    uint32_t quad_e      = 0u;
    bool     sylv_ok     = svd153_sylvester_and_quad(in, &quad_e);
    bool     clipped     = svd153_rail_clipped(in);
    bool     tof_kill    = in->eval_valid && ((in->tof_ps == 0u) || (in->tof_ps > (uint32_t)SVD153_HARD_KILL_TOF_PS));
    uint16_t track_bit   = (uint16_t)(1u << (in->track_id & 0x0Fu));
    uint16_t pi_comb     = svd153_compute_pi(in, exp_tag, quad_e);
    bool     wit_ok      = in->wal_committed && (in->cand_id != 0u) && (in->wit_id != 0u) && (in->wit_id != in->cand_id);
    bool     illegal_p   = in->eval_valid && in->p_force_illegal_open &&
                           ((pi_comb != 0u) || (!in->wal_committed) || ((ctx->np_scar_mask & track_bit) != 0u));

    if (in->eval_valid && (clipped || (!sylv_ok) || tof_kill || illegal_p)) {
        return svingdor_gf27_hpis_kill_now(ctx, false);
    }

    if (l01_rising) {
        if (in->hpis_bypass_sense) {
            return svingdor_gf27_hpis_kill_now(ctx, true);
        }
        ctx->kill_latched     = false;
        ctx->sabotage_latched = false;
        ctx->p_trap_latched   = false;
        ctx->boot_verified    = false;
        ctx->tgfsr_q          = SVD153_TGFSR_SEED;
        ctx->quad_energy      = 0u;
        ctx->pi_residual      = 0u;
        ctx->epoch_tag        = svd153_epoch_tag_from_state(SVD153_TGFSR_SEED);
        ctx->lease_rem        = 0u;
        ctx->voltage_mv       = 0u;
        ctx->np_fail_streak   = 0u;
        ctx->state            = SVD153_GATE_HOLD;
        ctx->outcome          = SVD153_OUT_SAFE_HOLD;
        return SVD153_GATE_HOLD;
    }

    if (ctx->kill_latched) {
        return svingdor_gf27_hpis_kill_now(ctx, in->hpis_bypass_sense);
    }

    if (!in->eval_valid) {
        bool idle_open_realized = (!ctx->p_trap_latched) && (ctx->state == SVD153_GATE_OPEN) &&
                                  in->hpis_permit && (ctx->lease_rem > 1u);
        if (in->hpis_bypass_sense && (!idle_open_realized)) {
            return svingdor_gf27_hpis_kill_now(ctx, true);
        }
        ctx->tgfsr_q     = tgfsr_eff;
        ctx->epoch_tag   = exp_tag;
        ctx->quad_energy = 0u;
        ctx->pi_residual = 0u;
        if (ctx->p_trap_latched) {
            ctx->lease_rem  = 0u;
            ctx->voltage_mv = 0u;
            ctx->state      = SVD153_GATE_TRAP;
            ctx->outcome    = SVD153_OUT_SHADOW_TRAP;
        } else if (ctx->state == SVD153_GATE_OPEN) {
            if (!in->hpis_permit) {
                ctx->lease_rem  = 0u;
                ctx->voltage_mv = 0u;
                ctx->outcome    = SVD153_OUT_HW_INCONSISTENCY;
            } else if (ctx->lease_rem <= 1u) {
                ctx->lease_rem  = 0u;
                ctx->voltage_mv = 0u;
                ctx->state      = SVD153_GATE_HOLD;
                ctx->outcome    = SVD153_OUT_SAFE_HOLD;
            } else {
                ctx->lease_rem  = (uint16_t)(ctx->lease_rem - 1u);
                ctx->voltage_mv = 5000u;
                ctx->outcome    = SVD153_OUT_REALIZED;
            }
        } else {
            ctx->lease_rem  = 0u;
            ctx->voltage_mv = 0u;
        }
        return ctx->state;
    }

    bool tick_replay = ctx->tick_seeded && (in->seq_tick <= ctx->last_tick);
    if (ctx->p_trap_latched || tick_replay) {
        ctx->p_trap_latched = true;
        if (in->hpis_bypass_sense) {
            return svingdor_gf27_hpis_kill_now(ctx, true);
        }
        ctx->tgfsr_q     = tgfsr_eff;
        ctx->epoch_tag   = exp_tag;
        ctx->lease_rem   = 0u;
        ctx->quad_energy = 0u;
        ctx->pi_residual = 0u;
        ctx->voltage_mv  = 0u;
        ctx->state       = SVD153_GATE_TRAP;
        ctx->outcome     = SVD153_OUT_SHADOW_TRAP;
        return SVD153_GATE_TRAP;
    }

    ctx->last_tick   = in->seq_tick;
    ctx->tick_seeded = true;

    /* Monoton sporkarantene (Brudd #2B sveiset: sjekkes FOR pi_comb slik at TRAP aldri hvitvaskes til HOLD!) */
    if ((ctx->np_scar_mask & track_bit) != 0u) {
        if (in->hpis_bypass_sense) {
            return svingdor_gf27_hpis_kill_now(ctx, true);
        }
        ctx->tgfsr_q     = tgfsr_eff;
        ctx->epoch_tag   = exp_tag;
        ctx->lease_rem   = 0u;
        ctx->quad_energy = quad_e;
        ctx->pi_residual = pi_comb;
        ctx->voltage_mv  = 0u;
        ctx->state       = SVD153_GATE_TRAP;
        ctx->outcome     = SVD153_OUT_SHADOW_TRAP;
        return SVD153_GATE_TRAP;
    }

    uint8_t next_fail = (ctx->np_fail_streak < 255u) ? (uint8_t)(ctx->np_fail_streak + 1u) : 255u;
    if (in->np_claim_direct_open || ((pi_comb != 0u) && (next_fail >= in->trap_lim))) {
        ctx->np_scar_mask  |= track_bit;
        ctx->np_fail_streak = 0u;
        if (in->hpis_bypass_sense) {
            return svingdor_gf27_hpis_kill_now(ctx, true);
        }
        ctx->tgfsr_q     = tgfsr_eff;
        ctx->epoch_tag   = exp_tag;
        ctx->lease_rem   = 0u;
        ctx->quad_energy = quad_e;
        ctx->pi_residual = pi_comb;
        ctx->voltage_mv  = 0u;
        ctx->state       = SVD153_GATE_TRAP;
        ctx->outcome     = SVD153_OUT_SHADOW_TRAP;
        return SVD153_GATE_TRAP;
    }

    if (pi_comb != 0u) {
        ctx->np_fail_streak = next_fail;
        if (in->hpis_bypass_sense) {
            return svingdor_gf27_hpis_kill_now(ctx, true);
        }
        ctx->tgfsr_q     = tgfsr_eff;
        ctx->epoch_tag   = exp_tag;
        ctx->lease_rem   = 0u;
        ctx->quad_energy = quad_e;
        ctx->pi_residual = pi_comb;
        ctx->voltage_mv  = 0u;
        ctx->state       = SVD153_GATE_HOLD;
        ctx->outcome     = SVD153_OUT_SAFE_HOLD;
        return SVD153_GATE_HOLD;
    }

    /* Gyldig gjennomgang av trakten (pi_comb == 0): rull TGFSR B frem til neste klokke-epoke */
    uint32_t next_tgfsr   = svd153_step_tgfsr_b32(tgfsr_eff);
    uint16_t next_exp_tag = svd153_epoch_tag_from_state(next_tgfsr);
    ctx->np_fail_streak   = 0u;

    if ((!ctx->boot_verified) || (!in->p_authorize_open) || (!wit_ok)) {
        if (!ctx->boot_verified) {
            ctx->boot_verified = true;
        }
        if (in->hpis_bypass_sense) {
            return svingdor_gf27_hpis_kill_now(ctx, true);
        }
        ctx->tgfsr_q     = next_tgfsr;
        ctx->epoch_tag   = next_exp_tag;
        ctx->lease_rem   = 0u;
        ctx->quad_energy = quad_e;
        ctx->pi_residual = 0u;
        ctx->voltage_mv  = 0u;
        ctx->state       = SVD153_GATE_HOLD;
        ctx->outcome     = SVD153_OUT_SAFE_HOLD;
        return SVD153_GATE_HOLD;
    }

    ctx->tgfsr_q     = next_tgfsr;
    ctx->epoch_tag   = next_exp_tag;
    ctx->quad_energy = quad_e;
    ctx->pi_residual = 0u;
    ctx->state       = SVD153_GATE_OPEN;
    if (in->hpis_permit) {
        ctx->lease_rem  = in->lease_cycles;
        ctx->voltage_mv = 5000u;
        ctx->outcome    = SVD153_OUT_REALIZED;
    } else {
        ctx->lease_rem  = 0u;
        ctx->voltage_mv = 0u;
        ctx->outcome    = SVD153_OUT_HW_INCONSISTENCY;
    }
    return SVD153_GATE_OPEN;
}

#endif /* SVINGDOR_GF27_HPIS_SLUICE_H */
