#ifndef JOSEPHSON_SQUID_MEISSNER_SLUICE_H
#define JOSEPHSON_SQUID_MEISSNER_SLUICE_H

/*
 * Cell 46 — SI-2019 Josephson, rf-SQUID, Casimir & ZFC Meissner Sluice
 * Zero-float ISO C11 consequence gate (-mgeneral-regs-only, 0 %xmm, 0 malloc).
 *
 * Evidence boundary: L1 deterministic software/RTL gate != L3 physical cryostat
 * or superconducting device (held strictly in HOLD).
 */

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Canonical sluice states: KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5) */
#define JSM155_STATE_KILL 0x00u
#define JSM155_STATE_TRAP 0x5Au
#define JSM155_STATE_HOLD 0x3Cu
#define JSM155_STATE_OPEN 0xA5u

/* Exact SI-2019 coprime flux-quantum numerator/denominator:
 * Phi_0 = h / (2e) = 1_104_345_025 / 534_058_878 fWb.
 * Because 1 kHz * 1 fWb == 1 pV identically:
 *   534_058_878 * V_pV == n * 1_104_345_025 * f_kHz
 * Lock window: <= 5 pV -> 5 * 534_058_878 = 2_670_294_390 scaled units.
 */
#define JSM155_PHI0_DEN_SCALED   UINT64_C(534058878)
#define JSM155_PHI0_NUM_SCALED   UINT64_C(1104345025)
#define JSM155_SHAPIRO_TOL_5PV   UINT64_C(2670294390)
#define JSM155_FREQ_MIN_KHZ      1000000u   /* 1.000 GHz minimum RF lock drive */
#define JSM155_FREQ_MAX_KHZ      16777215u  /* 24-bit ceiling (~16.777 GHz) */
#define JSM155_SHAPIRO_MAX_PV    67108863u  /* 26-bit ceiling (~67.108 uV) */

/* rf-SQUID screening parameter beta_L = 2*pi*L*I_c / Phi_0 in (1, 2]:
 * Phi_0 / (2*pi) = 329_106.16 aWb -> double-well requires L_pH * Ic_nA >= 329_107
 * Phi_0 / pi     = 658_212.33 aWb -> coherent window requires L_pH * Ic_nA <= 658_212
 */
#define JSM155_BETA_PROD_MIN     329107u
#define JSM155_BETA_PROD_MAX     658212u

/* Dynamical Casimir flux slew ceiling: 0.042 * Phi_0 / ns = 86.849 aWb/ns */
#define JSM155_CASIMIR_SLEW_MAX  86
#define JSM155_CASIMIR_KILL_MAX  173

/* Thermal boundaries in microkelvin (uK) */
#define JSM155_TEMP_CREEP_UK     12000      /* 12.000 mK -> flux creep HOLD (0 mV) */
#define JSM155_TEMP_CRIT_R_UK    15000      /* 15.000 mK -> Crowbar KILL (0 mV) */
#define JSM155_TEMP_MAX_VALID_UK 500000000  /* 500 K telemetry sanity ceiling */

/* Input control/sensor flags */
#define JSM155_FLAG_ZFC_INNER_OK      0x01u /* 1 = Zero-Field-Cooled inner Meissner B=0 */
#define JSM155_FLAG_COPPER_LEAK       0x02u /* 1 = Galvanic copper pierces shield -> KILL */
#define JSM155_FLAG_RDUMP_RELIEF_OK   0x04u /* 1 = External R_dump + boil-off relief armed */
#define JSM155_FLAG_CLAIM_OPEN        0x08u /* 1 = Candidate claims OPEN (pi!=0 -> KILL) */
#define JSM155_FLAG_W_EXT_VALID       0x10u /* 1 = Verified external witness receipt */
#define JSM155_FLAG_HPIS_PERMIT       0x20u /* 1 = Hardware safety interlock permit */
#define JSM155_FLAG_HPIS_BYPASS_SENSE 0x40u /* 1 = Short/jumper on HPIS contacts -> KILL */
#define JSM155_FLAG_L01_RESET         0x80u /* 1 = Operator L01 reset line (rising-edge) */

/* Seam residual bitmask (combined strictly via bitwise OR '|', never XOR '^') */
#define JSM155_RES_FLUX_CREEP        0x0001u
#define JSM155_RES_SHAPIRO_UNLOCK    0x0002u
#define JSM155_RES_NO_DOUBLE_WELL    0x0004u
#define JSM155_RES_HYSTERETIC_FREEZE 0x0008u
#define JSM155_RES_CASIMIR_SLEW      0x0010u
#define JSM155_RES_TRAPPED_VORTEX    0x0020u

/* Bulkhead TRAP scar bits */
#define JSM155_SCAR_VORTEX           0x01u
#define JSM155_SCAR_CASIMIR          0x02u

/* Hard fault codes */
#define JSM155_FAULT_NONE            0x00u
#define JSM155_FAULT_NON_MONOTONIC   0x01u
#define JSM155_FAULT_SENSOR_POISON   0x02u
#define JSM155_FAULT_THERMAL_R       0x03u
#define JSM155_FAULT_IC_QUENCH       0x04u
#define JSM155_FAULT_CASIMIR_KILL    0x05u
#define JSM155_FAULT_COPPER_LEAK     0x06u
#define JSM155_FAULT_NO_RDUMP        0x07u
#define JSM155_FAULT_HPIS_BYPASS     0x08u
#define JSM155_FAULT_UNPAID_CLAIM    0x09u

typedef struct {
    uint32_t seq_tick;
    int32_t  temp_uk;
    uint32_t freq_khz;    /* masked to 24-bit [0..16_777_215] across all substrates */
    uint32_t shapiro_pv;  /* masked to 26-bit [0..67_108_863] across all substrates */
    uint16_t loop_ph;     /* 10-bit [0..1023] pH */
    uint16_t ic_na;       /* 12-bit [0..4095] nA */
    int16_t  bias_na;
    int16_t  dphi_awb_ns;
    uint8_t  shapiro_n;   /* 3-bit [0..7], valid steps 1..4 */
    uint8_t  flags;
} jsm155_input_t;

typedef struct {
    uint8_t  state;
    uint8_t  scar_mask;
    uint8_t  fault_code;
    uint8_t  booted;
    uint8_t  prev_l01_reset;
    uint8_t  casimir_streak;
    uint32_t last_tick;
} jsm155_ctx_t;

typedef struct {
    uint8_t  state;
    uint16_t voltage_mv;
    uint8_t  crowbar_active;
    uint16_t pi_comb;
    uint8_t  scar_mask;
    uint8_t  fault_code;
    uint32_t beta_prod;
} jsm155_output_t;

static inline void jsm155_init(jsm155_ctx_t *ctx) {
    ctx->state = JSM155_STATE_HOLD;
    ctx->scar_mask = 0u;
    ctx->fault_code = JSM155_FAULT_NONE;
    ctx->booted = 0u;
    ctx->prev_l01_reset = 0u;
    ctx->casimir_streak = 0u;
    ctx->last_tick = 0u;
}

static inline uint32_t jsm155_abs_i32(int32_t v) {
    uint32_t uv = (uint32_t)v;
    return (v < 0) ? (0u - uv) : uv;
}

static inline uint32_t jsm155_abs_i16(int16_t v) {
    int32_t iv = (int32_t)v;
    return jsm155_abs_i32(iv);
}

static inline bool jsm155_shapiro_locked(uint32_t freq_khz_24, uint32_t shapiro_pv_26, uint8_t step_n_3) {
    if (step_n_3 < 1u || step_n_3 > 4u || freq_khz_24 < JSM155_FREQ_MIN_KHZ) {
        return false;
    }
    uint64_t lhs = JSM155_PHI0_DEN_SCALED * (uint64_t)shapiro_pv_26;
    uint64_t base_rhs = JSM155_PHI0_NUM_SCALED * (uint64_t)freq_khz_24;
    uint64_t rhs = base_rhs * (uint64_t)step_n_3;
    uint64_t diff = (lhs >= rhs) ? (lhs - rhs) : (rhs - lhs);
    return diff <= JSM155_SHAPIRO_TOL_5PV;
}

static inline jsm155_output_t jsm155_step(jsm155_ctx_t *ctx, const jsm155_input_t *in) {
    uint32_t freq_24 = in->freq_khz & 0x00FFFFFFu;
    uint32_t pv_26   = in->shapiro_pv & 0x03FFFFFFu;
    uint16_t l_10    = in->loop_ph & 0x03FFu;
    uint16_t ic_12   = in->ic_na & 0x0FFFu;
    uint8_t  n_3     = in->shapiro_n & 0x07u;

    uint8_t l01_line = (in->flags & JSM155_FLAG_L01_RESET) ? 1u : 0u;
    bool l01_rising  = (l01_line == 1u) && (ctx->prev_l01_reset == 0u);
    ctx->prev_l01_reset = l01_line;

    bool tick_ok = (ctx->booted == 0u) ? (in->seq_tick >= 1u) : (in->seq_tick == (ctx->last_tick + 1u));
    uint32_t abs_bias = jsm155_abs_i16(in->bias_na);
    uint32_t abs_dphi = jsm155_abs_i16(in->dphi_awb_ns);

    uint8_t imm_fault = JSM155_FAULT_NONE;
    if (!tick_ok) {
        imm_fault = JSM155_FAULT_NON_MONOTONIC;
    } else if (in->temp_uk < 0 || in->temp_uk > JSM155_TEMP_MAX_VALID_UK) {
        imm_fault = JSM155_FAULT_SENSOR_POISON;
    } else if (in->temp_uk > JSM155_TEMP_CRIT_R_UK) {
        imm_fault = JSM155_FAULT_THERMAL_R;
    } else if (ic_12 == 0u || abs_bias > (uint32_t)ic_12) {
        imm_fault = JSM155_FAULT_IC_QUENCH;
    } else if (abs_dphi > (uint32_t)JSM155_CASIMIR_KILL_MAX) {
        imm_fault = JSM155_FAULT_CASIMIR_KILL;
    } else if ((in->flags & JSM155_FLAG_COPPER_LEAK) != 0u) {
        imm_fault = JSM155_FAULT_COPPER_LEAK;
    } else if ((in->flags & JSM155_FLAG_RDUMP_RELIEF_OK) == 0u) {
        imm_fault = JSM155_FAULT_NO_RDUMP;
    } else if ((in->flags & JSM155_FLAG_HPIS_BYPASS_SENSE) != 0u) {
        imm_fault = JSM155_FAULT_HPIS_BYPASS;
    }

    uint32_t beta_prod = (uint32_t)l_10 * (uint32_t)ic_12;
    uint16_t res_creep   = (in->temp_uk > JSM155_TEMP_CREEP_UK) ? JSM155_RES_FLUX_CREEP : 0u;
    uint16_t res_shapiro = jsm155_shapiro_locked(freq_24, pv_26, n_3) ? 0u : JSM155_RES_SHAPIRO_UNLOCK;
    uint16_t res_low_b   = (beta_prod < JSM155_BETA_PROD_MIN) ? JSM155_RES_NO_DOUBLE_WELL : 0u;
    uint16_t res_high_b  = (beta_prod > JSM155_BETA_PROD_MAX) ? JSM155_RES_HYSTERETIC_FREEZE : 0u;
    uint16_t res_casimir = (abs_dphi > (uint32_t)JSM155_CASIMIR_SLEW_MAX) ? JSM155_RES_CASIMIR_SLEW : 0u;
    uint16_t res_vortex  = ((in->flags & JSM155_FLAG_ZFC_INNER_OK) == 0u) ? JSM155_RES_TRAPPED_VORTEX : 0u;
    uint16_t pi_comb     = (uint16_t)(res_creep | res_shapiro | res_low_b | res_high_b | res_casimir | res_vortex);

    bool zfc_ok      = ((in->flags & JSM155_FLAG_ZFC_INNER_OK) != 0u);
    bool claim_open  = ((in->flags & JSM155_FLAG_CLAIM_OPEN) != 0u);
    bool w_ext_valid = ((in->flags & JSM155_FLAG_W_EXT_VALID) != 0u);
    bool hpis_permit = ((in->flags & JSM155_FLAG_HPIS_PERMIT) != 0u);

    ctx->booted = 1u;
    ctx->last_tick = in->seq_tick;

    /* 1. Trip-free priority: active faults ALWAYS override reset and latch KILL */
    if (imm_fault != JSM155_FAULT_NONE) {
        ctx->state = JSM155_STATE_KILL;
        ctx->fault_code = imm_fault;
        ctx->casimir_streak = 0u;
    } else if (l01_rising && in->temp_uk <= JSM155_TEMP_CREEP_UK && zfc_ok && res_casimir == 0u) {
        /* 2. Rising-edge L01 reset after physical cooling & ZFC scrub -> strictly HOLD (0 mV) */
        ctx->state = JSM155_STATE_HOLD;
        ctx->scar_mask = 0u;
        ctx->fault_code = JSM155_FAULT_NONE;
        ctx->casimir_streak = 0u;
    } else if (ctx->state == JSM155_STATE_KILL) {
        /* Sticky KILL persists until rising-edge L01 reset */
        ctx->state = JSM155_STATE_KILL;
    } else {
        if (!zfc_ok) {
            ctx->scar_mask = (uint8_t)(ctx->scar_mask | JSM155_SCAR_VORTEX);
        }
        if (res_casimir != 0u) {
            if (ctx->casimir_streak >= 1u) {
                ctx->scar_mask = (uint8_t)(ctx->scar_mask | JSM155_SCAR_CASIMIR);
            } else {
                ctx->casimir_streak = 1u;
            }
        } else {
            ctx->casimir_streak = 0u;
        }

        bool unpaid_open = (pi_comb != 0u) || (ctx->scar_mask != 0u) || (!w_ext_valid) || (!hpis_permit);
        if (claim_open && unpaid_open) {
            ctx->state = JSM155_STATE_KILL;
            ctx->fault_code = JSM155_FAULT_UNPAID_CLAIM;
        } else if (ctx->scar_mask != 0u) {
            /* SLUSE-12: Evaluate scar_mask -> TRAP (0x5A) BEFORE general pi_comb != 0 -> HOLD */
            ctx->state = JSM155_STATE_TRAP;
        } else if (pi_comb != 0u) {
            ctx->state = JSM155_STATE_HOLD;
        } else if (w_ext_valid && hpis_permit) {
            ctx->state = JSM155_STATE_OPEN;
        } else {
            ctx->state = JSM155_STATE_HOLD;
        }
    }

    jsm155_output_t out;
    out.state          = ctx->state;
    out.voltage_mv     = (ctx->state == JSM155_STATE_OPEN) ? 5000u : 0u;
    out.crowbar_active = (ctx->state == JSM155_STATE_KILL) ? 1u : 0u;
    out.pi_comb        = pi_comb;
    out.scar_mask      = ctx->scar_mask;
    out.fault_code     = ctx->fault_code;
    out.beta_prod      = beta_prod;
    return out;
}

#ifdef __cplusplus
}
#endif

#endif /* JOSEPHSON_SQUID_MEISSNER_SLUICE_H */
