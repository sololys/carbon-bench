#ifndef DDB_GIBBS_DUHEM_MXENE_SLUICE_H
#define DDB_GIBBS_DUHEM_MXENE_SLUICE_H

/*
 * CARBON 154 — ddb_gibbs_duhem_mxene_sluice.h (v1.0)
 * Flyttallsfri DDB / Gibbs-Duhem, Na2SO4-H2O SLE (-1,20 / +32,38 C), MXene
 * anodisk TiO2-vern og Weisenberger-Schumpe N2/H2/NH3 (< 3 bar) konsekvenssluse:
 *   1. Na2SO4-H2O fasekonvolutt: eutektisk frysekutt (<= 272 150 mK = -1,000 C,
 *      over -1,200 C eutektikum), glaubersalt-forvarsel (< 278 150 mK = +5,000 C),
 *      peritektisk topp ved +32,380 C (305 530 mK) og retrograd thenarditt-felling
 *      over +40,000 C (3 400 -> 3 180 mmol/kg).
 *   2. Eksakt diskret Bjerrum / Gibbs-Duhem konsistensport for 2:1-elektrolytt:
 *      |2*(m_b*(phi_b - 1000) - m_a*(phi_a - 1000)) - (m_a + m_b)*(lg_b - lg_a)| <= gd_tol.
 *   3. MXene (Ti3C2Tx / Mo2TiC2Tx) katodisk potensialvindu [-900, +200] mV vs Ag/AgCl
 *      (> +450 mV -> irreversibel TiO2-anodisering -> KILL; pH < 2,00 / F- > 5 ppm -> KILL;
 *      avviser falskt krav om 0 Hz DC magnetisk skjerming uten mu-metall / ZFC-foring).
 *   4. Sub-3-bar (<= 300 kPa) Henry N2-loselighet med 36-trinns Q10 Weisenberger-Schumpe
 *      utsaltingstabell (57,1 % N2-tap ved 1,0 mol/kg Na2SO4) koblet til < 2 um GDE-menisk
 *      og P-POD sur/struvitt NH3-vasker (H_NH3 = 59 mol/(kg*bar) vs H_N2 = 0,64 mmol/(kg*bar)).
 *
 * Epistemisk skranke: L1 / L1.5 deterministisk programvare og RTL-simulering
 * (INSPIRED_BY != IMPLEMENTS != PROVES; append-only hash-kjede, ikke fysisk WORM).
 */

#include <stdbool.h>
#include <stdint.h>

enum {
    DDB154_GATE_KILL            = 0x00u,
    DDB154_GATE_HOLD            = 0x3Cu,
    DDB154_GATE_TRAP            = 0x5Au,
    DDB154_GATE_OPEN            = 0xA5u,

    DDB154_OUT_SAFE_HOLD        = 0x00u,
    DDB154_OUT_REALIZED         = 0x01u,
    DDB154_OUT_HW_INCONSISTENCY = 0x02u,
    DDB154_OUT_SHADOW_TRAP      = 0x03u,
    DDB154_OUT_KILLED           = 0x04u,

    DDB154_RES_MIRABILITE_COLD  = 0x0001u,
    DDB154_RES_PRECIPITATION    = 0x0002u,
    DDB154_RES_GIBBS_DUHEM      = 0x0004u,
    DDB154_RES_MXENE_WINDOW     = 0x0008u,
    DDB154_RES_DC_SHIELD_BLUFF  = 0x0010u,
    DDB154_RES_N2_SALTED_OUT    = 0x0020u,
    DDB154_RES_GDE_FLOOD_BLOW   = 0x0040u,
    DDB154_RES_NH3_VOLATILE     = 0x0080u,

    DDB154_TEMP_EUTECTIC_KILL_MK   = 272150u, /* -1,000 C (eutektikum -1,200 C) */
    DDB154_TEMP_MIRABILITE_HOLD_MK = 278150u, /* +5,000 C */
    DDB154_TEMP_PERITECTIC_MK      = 305530u, /* +32,380 C mirabilitt <-> thenarditt */
    DDB154_TEMP_RETROGRADE_MK      = 313150u, /* +40,000 C */
    DDB154_TEMP_HARD_MAX_KILL_MK   = 333150u, /* +60,000 C */

    DDB154_MAX_SUB3BAR_KPA         = 300u     /* 3,00 bar tak */
};

typedef struct {
    bool     eval_valid;
    bool     ext_kill_in;
    bool     l01_key_raw;
    bool     anaerobic_ok;
    bool     gde_meniscus_ok;
    bool     nh3_scrubber_ok;
    bool     claim_dc_mag_shield;
    bool     has_mumetal_or_zfc_liner;
    bool     claim_direct_open;
    bool     authorize_open;
    bool     force_illegal_open;
    bool     hpis_permit;
    bool     wal_committed;
    uint8_t  channel_id;
    uint8_t  trap_lim;
    uint8_t  m_a_deci;
    uint8_t  m_b_deci;
    uint8_t  m_salt_deci;
    uint8_t  free_fluoride_ppm;
    uint8_t  gde_overpressure_kpa;
    uint16_t na2so4_mmol_kg;
    uint16_t phi_a_pm;
    uint16_t phi_b_pm;
    uint16_t gd_tol;
    uint16_t p_n2_kpa;
    uint16_t c_n2_min_umol;
    uint16_t ph_centi;
    uint16_t lease_cycles;
    int16_t  ln_gam_a_milli;
    int16_t  ln_gam_b_milli;
    int16_t  mxene_pot_mv_agcl;
    uint32_t temp_mk;
    uint32_t seq_tick;
    uint32_t cand_id;
    uint32_t wit_id;
} ddb_gd_mxene_in_t;

typedef struct {
    bool     kill_latched;
    bool     p_trap_latched;
    bool     boot_verified;
    bool     tick_seeded;
    bool     l01_s0;
    bool     l01_s1;
    bool     l01_prev;
    uint32_t last_tick;
    uint32_t gd_residual;
    uint32_t n2_scaled_lhs;
    uint16_t m_sat_mmol;
    uint16_t chem_scar_mask;
    uint16_t pi_residual;
    uint16_t lease_rem;
    uint16_t voltage_mv;
    uint8_t  fail_streak;
    uint8_t  state;
    uint8_t  outcome;
} ddb_gd_mxene_ctx_t;

static inline uint16_t ddb154_salting_q10(uint8_t m_deci) {
    static const uint16_t LUT[36] = { 1024u, 941u, 864u, 794u, 730u, 670u, 616u, 566u, 520u, 478u, 439u, 403u, 371u, 340u, 313u, 287u, 264u, 243u, 223u, 205u, 188u, 173u, 159u, 146u, 134u, 123u, 113u, 104u, 96u, 88u, 81u, 74u, 68u, 63u, 57u, 53u };
    return (m_deci <= 35u) ? LUT[m_deci] : 53u;
}

static inline uint16_t ddb154_na2so4_msat_mmol(uint32_t temp_mk) {
    if (temp_mk < 278150u) { return 330u;  }
    if (temp_mk < 283150u) { return 450u;  }
    if (temp_mk < 288150u) { return 640u;  }
    if (temp_mk < 293150u) { return 925u;  }
    if (temp_mk < 298150u) { return 1370u; }
    if (temp_mk < 303150u) { return 1970u; }
    if (temp_mk < 305530u) { return 2870u; }
    if (temp_mk <= 313150u) { return 3400u; }
    return 3180u; /* Retrograd thenarditt over +40,000 C */
}

static inline void ddb_gd_mxene_init(ddb_gd_mxene_ctx_t *ctx) {
    if (!ctx) { return; }
    ctx->kill_latched   = false;
    ctx->p_trap_latched = false;
    ctx->boot_verified  = false;
    ctx->tick_seeded    = false;
    ctx->l01_s0         = false;
    ctx->l01_s1         = false;
    ctx->l01_prev       = false;
    ctx->last_tick      = 0u;
    ctx->gd_residual    = 0u;
    ctx->n2_scaled_lhs  = 0u;
    ctx->m_sat_mmol     = 0u;
    ctx->chem_scar_mask = 0u;
    ctx->pi_residual    = 0u;
    ctx->lease_rem      = 0u;
    ctx->voltage_mv     = 0u;
    ctx->fail_streak    = 0u;
    ctx->state          = (uint8_t)DDB154_GATE_HOLD;
    ctx->outcome        = (uint8_t)DDB154_OUT_SAFE_HOLD;
}

static inline uint8_t ddb_gd_mxene_kill_now(ddb_gd_mxene_ctx_t *ctx) {
    ctx->kill_latched  = true;
    ctx->lease_rem     = 0u;
    ctx->gd_residual   = 0u;
    ctx->n2_scaled_lhs = 0u;
    ctx->m_sat_mmol    = 0u;
    ctx->pi_residual   = 0u;
    ctx->voltage_mv    = 0u;
    ctx->state         = (uint8_t)DDB154_GATE_KILL;
    ctx->outcome       = (uint8_t)DDB154_OUT_KILLED;
    return (uint8_t)DDB154_GATE_KILL;
}

static inline uint8_t ddb_gd_mxene_step(ddb_gd_mxene_ctx_t *ctx, const ddb_gd_mxene_in_t *in) {
    if ((!ctx) || (!in)) {
        return (uint8_t)DDB154_GATE_KILL;
    }

    bool l01_rising = ctx->l01_s1 && (!ctx->l01_prev);
    ctx->l01_prev   = ctx->l01_s1;
    ctx->l01_s1     = ctx->l01_s0;
    ctx->l01_s0     = in->l01_key_raw;

    uint32_t salt_lo = ((uint32_t)in->m_salt_deci << 6u) + ((uint32_t)in->m_salt_deci << 5u) + ((uint32_t)in->m_salt_deci << 2u);
    uint32_t salt_hi = salt_lo + 100u;

    bool cfg_bad = (in->trap_lim == 0u) ||
                   (in->lease_cycles == 0u) ||
                   (in->gd_tol == 0u) ||
                   (in->c_n2_min_umol == 0u) ||
                   (in->na2so4_mmol_kg == 0u) ||
                   (in->na2so4_mmol_kg > 5000u) ||
                   (in->m_a_deci == 0u) || (in->m_a_deci > 35u) ||
                   (in->m_b_deci == 0u) || (in->m_b_deci > 35u) ||
                   (in->m_a_deci >= in->m_b_deci) ||
                   (in->m_salt_deci > 35u) ||
                   ((uint32_t)in->na2so4_mmol_kg < salt_lo) ||
                   ((uint32_t)in->na2so4_mmol_kg >= salt_hi);

    bool env_hard_kill = (in->temp_mk <= DDB154_TEMP_EUTECTIC_KILL_MK) ||
                         (in->temp_mk > DDB154_TEMP_HARD_MAX_KILL_MK) ||
                         (in->p_n2_kpa == 0u) || (in->p_n2_kpa > DDB154_MAX_SUB3BAR_KPA) ||
                         (in->ph_centi < 200u) || (in->ph_centi > 1200u) ||
                         (in->free_fluoride_ppm > 5u) ||
                         (in->mxene_pot_mv_agcl < -1100) || (in->mxene_pot_mv_agcl > 450) ||
                         (in->phi_a_pm < 400u) || (in->phi_a_pm > 1500u) ||
                         (in->phi_b_pm < 400u) || (in->phi_b_pm > 1500u) ||
                         (in->ln_gam_a_milli < -3000) || (in->ln_gam_a_milli > 500) ||
                         (in->ln_gam_b_milli < -3000) || (in->ln_gam_b_milli > 500);

    bool async_hw_fault = in->ext_kill_in || (!in->anaerobic_ok) || cfg_bad || env_hard_kill;
    if (async_hw_fault) {
        return ddb_gd_mxene_kill_now(ctx);
    }

    uint16_t m_sat = ddb154_na2so4_msat_mmol(in->temp_mk);
    uint16_t s_q10 = ddb154_salting_q10(in->m_salt_deci);

    int32_t dphi_a = (int32_t)in->phi_a_pm - 1000;
    int32_t dphi_b = (int32_t)in->phi_b_pm - 1000;
    int32_t gd_lhs = 2 * (((int32_t)in->m_b_deci * dphi_b) - ((int32_t)in->m_a_deci * dphi_a));
    int32_t gd_rhs = ((int32_t)in->m_a_deci + (int32_t)in->m_b_deci) * ((int32_t)in->ln_gam_b_milli - (int32_t)in->ln_gam_a_milli);
    int32_t gd_diff = gd_lhs - gd_rhs;
    uint32_t gd_abs = (gd_diff < 0) ? (uint32_t)(-gd_diff) : (uint32_t)gd_diff;

    uint32_t n2_lhs = (((uint32_t)in->p_n2_kpa) * ((uint32_t)s_q10)) << 5u;
    uint32_t n2_rhs = (((uint32_t)in->c_n2_min_umol) << 12u) + (((uint32_t)in->c_n2_min_umol) << 10u);

    bool gde_pressure_ok = (in->gde_overpressure_kpa >= 5u) && (in->gde_overpressure_kpa <= 25u);
    bool gde_rescue      = in->gde_meniscus_ok && gde_pressure_ok && (in->p_n2_kpa >= 100u);
    bool n2_starved      = (n2_lhs < n2_rhs) && (!gde_rescue);

    uint16_t pi_comb =
        ((in->temp_mk < DDB154_TEMP_MIRABILITE_HOLD_MK) ? (uint16_t)DDB154_RES_MIRABILITE_COLD : 0u) |
        ((in->na2so4_mmol_kg > m_sat) ? (uint16_t)DDB154_RES_PRECIPITATION : 0u) |
        ((gd_abs > (uint32_t)in->gd_tol) ? (uint16_t)DDB154_RES_GIBBS_DUHEM : 0u) |
        (((in->mxene_pot_mv_agcl < -900) || (in->mxene_pot_mv_agcl > 200)) ? (uint16_t)DDB154_RES_MXENE_WINDOW : 0u) |
        ((in->claim_dc_mag_shield && (!in->has_mumetal_or_zfc_liner)) ? (uint16_t)DDB154_RES_DC_SHIELD_BLUFF : 0u) |
        (n2_starved ? (uint16_t)DDB154_RES_N2_SALTED_OUT : 0u) |
        ((in->gde_meniscus_ok && (!gde_pressure_ok)) ? (uint16_t)DDB154_RES_GDE_FLOOD_BLOW : 0u) |
        (((!in->nh3_scrubber_ok) || (in->ph_centi > 900u) || (in->ph_centi < 550u)) ? (uint16_t)DDB154_RES_NH3_VOLATILE : 0u);

    uint16_t chan_bit = (uint16_t)(1u << (in->channel_id & 0x0Fu));
    bool wit_ok       = in->wal_committed && (in->cand_id != 0u) && (in->wit_id != 0u) && (in->wit_id != in->cand_id);
    bool illegal_open = in->eval_valid && in->force_illegal_open &&
                        ((pi_comb != 0u) || (!in->wal_committed) || ((ctx->chem_scar_mask & chan_bit) != 0u));

    if (illegal_open) {
        return ddb_gd_mxene_kill_now(ctx);
    }

    if (l01_rising) {
        ctx->kill_latched   = false;
        ctx->p_trap_latched = false;
        ctx->boot_verified  = false;
        ctx->gd_residual    = 0u;
        ctx->n2_scaled_lhs  = 0u;
        ctx->m_sat_mmol     = 0u;
        ctx->pi_residual    = 0u;
        ctx->lease_rem      = 0u;
        ctx->voltage_mv     = 0u;
        ctx->fail_streak    = 0u;
        ctx->state          = (uint8_t)DDB154_GATE_HOLD;
        ctx->outcome        = (uint8_t)DDB154_OUT_SAFE_HOLD;
        return (uint8_t)DDB154_GATE_HOLD;
    }

    if (ctx->kill_latched) {
        return ddb_gd_mxene_kill_now(ctx);
    }

    if (!in->eval_valid) {
        ctx->gd_residual   = 0u;
        ctx->n2_scaled_lhs = 0u;
        ctx->m_sat_mmol    = 0u;
        ctx->pi_residual   = 0u;
        if (ctx->p_trap_latched) {
            ctx->lease_rem  = 0u;
            ctx->voltage_mv = 0u;
            ctx->state      = (uint8_t)DDB154_GATE_TRAP;
            ctx->outcome    = (uint8_t)DDB154_OUT_SHADOW_TRAP;
        } else if (ctx->state == (uint8_t)DDB154_GATE_OPEN) {
            if (!in->hpis_permit) {
                ctx->lease_rem  = 0u;
                ctx->voltage_mv = 0u;
                ctx->outcome    = (uint8_t)DDB154_OUT_HW_INCONSISTENCY;
            } else if (ctx->lease_rem <= 1u) {
                ctx->lease_rem  = 0u;
                ctx->voltage_mv = 0u;
                ctx->state      = (uint8_t)DDB154_GATE_HOLD;
                ctx->outcome    = (uint8_t)DDB154_OUT_SAFE_HOLD;
            } else {
                ctx->lease_rem -= 1u;
                ctx->voltage_mv = 5000u;
                ctx->outcome    = (uint8_t)DDB154_OUT_REALIZED;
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
        ctx->lease_rem      = 0u;
        ctx->gd_residual    = 0u;
        ctx->n2_scaled_lhs  = 0u;
        ctx->m_sat_mmol     = 0u;
        ctx->pi_residual    = 0u;
        ctx->voltage_mv     = 0u;
        ctx->state          = (uint8_t)DDB154_GATE_TRAP;
        ctx->outcome        = (uint8_t)DDB154_OUT_SHADOW_TRAP;
        return (uint8_t)DDB154_GATE_TRAP;
    }

    ctx->last_tick   = in->seq_tick;
    ctx->tick_seeded = true;

    if ((ctx->chem_scar_mask & chan_bit) != 0u) {
        ctx->lease_rem     = 0u;
        ctx->gd_residual   = gd_abs;
        ctx->n2_scaled_lhs = n2_lhs;
        ctx->m_sat_mmol    = m_sat;
        ctx->pi_residual   = pi_comb;
        ctx->voltage_mv    = 0u;
        ctx->state         = (uint8_t)DDB154_GATE_TRAP;
        ctx->outcome       = (uint8_t)DDB154_OUT_SHADOW_TRAP;
        return (uint8_t)DDB154_GATE_TRAP;
    }

    uint8_t next_fail = (ctx->fail_streak < 255u) ? (uint8_t)(ctx->fail_streak + 1u) : 255u;
    if (in->claim_direct_open || ((pi_comb != 0u) && (next_fail >= in->trap_lim))) {
        ctx->chem_scar_mask = (uint16_t)(ctx->chem_scar_mask | chan_bit);
        ctx->fail_streak    = 0u;
        ctx->lease_rem      = 0u;
        ctx->gd_residual    = gd_abs;
        ctx->n2_scaled_lhs  = n2_lhs;
        ctx->m_sat_mmol     = m_sat;
        ctx->pi_residual    = pi_comb;
        ctx->voltage_mv     = 0u;
        ctx->state          = (uint8_t)DDB154_GATE_TRAP;
        ctx->outcome        = (uint8_t)DDB154_OUT_SHADOW_TRAP;
        return (uint8_t)DDB154_GATE_TRAP;
    }

    if (pi_comb != 0u) {
        ctx->fail_streak   = next_fail;
        ctx->lease_rem     = 0u;
        ctx->gd_residual   = gd_abs;
        ctx->n2_scaled_lhs = n2_lhs;
        ctx->m_sat_mmol    = m_sat;
        ctx->pi_residual   = pi_comb;
        ctx->voltage_mv    = 0u;
        ctx->state         = (uint8_t)DDB154_GATE_HOLD;
        ctx->outcome       = (uint8_t)DDB154_OUT_SAFE_HOLD;
        return (uint8_t)DDB154_GATE_HOLD;
    }

    ctx->fail_streak = 0u;
    if ((!ctx->boot_verified) || (!in->authorize_open) || (!wit_ok)) {
        ctx->boot_verified = true;
        ctx->lease_rem     = 0u;
        ctx->gd_residual   = gd_abs;
        ctx->n2_scaled_lhs = n2_lhs;
        ctx->m_sat_mmol    = m_sat;
        ctx->pi_residual   = 0u;
        ctx->voltage_mv    = 0u;
        ctx->state         = (uint8_t)DDB154_GATE_HOLD;
        ctx->outcome       = (uint8_t)DDB154_OUT_SAFE_HOLD;
        return (uint8_t)DDB154_GATE_HOLD;
    }

    ctx->gd_residual   = gd_abs;
    ctx->n2_scaled_lhs = n2_lhs;
    ctx->m_sat_mmol    = m_sat;
    ctx->pi_residual   = 0u;
    ctx->state         = (uint8_t)DDB154_GATE_OPEN;
    if (in->hpis_permit) {
        ctx->lease_rem  = in->lease_cycles;
        ctx->voltage_mv = 5000u;
        ctx->outcome    = (uint8_t)DDB154_OUT_REALIZED;
    } else {
        ctx->lease_rem  = 0u;
        ctx->voltage_mv = 0u;
        ctx->outcome    = (uint8_t)DDB154_OUT_HW_INCONSISTENCY;
    }
    return (uint8_t)DDB154_GATE_OPEN;
}

#endif /* DDB_GIBBS_DUHEM_MXENE_SLUICE_H */
