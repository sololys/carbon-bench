#ifndef RFEL_ASIB_PHASE_MIRROR_SLUICE_H
#define RFEL_ASIB_PHASE_MIRROR_SLUICE_H

/* ============================================================================
 * CARBON 149 — rfel_asib_phase_mirror_sluice.h
 * 45-graders sveis mellom R-FEL 50 kWh vandig Na2SO4-batteri (1 441 kg ASIB)
 * og 34-bits to-delt 2D (p, -e)-fasespeil (R^2 = I uten gjennomskyting):
 *   - K_T = [278 150, 308 150] mK (+5,000 .. +35,000 C; Glaubersalt vs varme)
 *   - K_V = [1 050, 1 720] mV     (lav-SoC vs 1 800 mV H2/O2 vannspalting)
 *   - Divisjons- og DSP-fri 64:1 kragenormalisering ((|e_V| << 6) mot |e_T|)
 *   - Candidate != Consequence: bms_dir_out (0x00..0x04) tvangstommes til 0x00
 *     i samme klokkesyklus ved KILL; 5 000 mV kontaktor kun i OPEN (0xA5).
 * ============================================================================ */

#include <stdint.h>
#include <stdbool.h>

#define RFEL149_GATE_KILL                ((uint8_t)0x00u)
#define RFEL149_GATE_HOLD                ((uint8_t)0x3Cu)
#define RFEL149_GATE_TRAP                ((uint8_t)0x5Au)
#define RFEL149_GATE_OPEN                ((uint8_t)0xA5u)

/* Kandidat-motstyringsdirektiver fra (p, -e)-fasespeilet (aldri direkte aktuering) */
#define BMS_DIR_NONE                     ((uint8_t)0x00u)
#define BMS_DIR_1_CHARGE_TAPER           ((uint8_t)0x01u) /* r_V < 0 (V_max > 1720 mV) */
#define BMS_DIR_2_SHED_LOAD              ((uint8_t)0x02u) /* r_V > 0 (V_min < 1050 mV) */
#define BMS_DIR_3_MIRABILITE_HEAT        ((uint8_t)0x03u) /* r_T > 0 (T_min < 278150 mK) */
#define BMS_DIR_4_ACTIVE_COOL            ((uint8_t)0x04u) /* r_T < 0 (T_max > 308150 mK) */

/* Eksakte fysiske SI-grenser i heltall (mK, mV, kPa_g, kg, Wh) */
#define RFEL149_TEMP_EUTECTIC_KILL_MK    272150  /* -1,000 C (eutektisk frys -1,2 C) */
#define RFEL149_TEMP_MIRABILITE_MIN_MK   278150  /* +5,000 C (Glaubersalt-grense)    */
#define RFEL149_TEMP_SAFE_MAX_MK         308150  /* +35,000 C                        */
#define RFEL149_TEMP_HARD_MAX_KILL_MK    313150  /* +40,000 C                        */

#define RFEL149_CELL_UNDERVOLT_KILL_MV   800
#define RFEL149_CELL_SAFE_MIN_MV         1050
#define RFEL149_CELL_SAFE_MAX_MV         1720
#define RFEL149_CELL_HER_KILL_MV         1800    /* Vandig H2/O2-vannspaltingstak    */
#define RFEL149_CELL_SPREAD_TRAP_MV      80

#define RFEL149_PRESSURE_KILL_KPAG       35u
#define RFEL149_BUS_RESIDUAL_WELD_MV     500u

typedef struct {
    bool     eval_valid;
    bool     ext_kill_in;
    bool     l01_key_raw;
    uint16_t bom_mass_sum_kg;     /* Eksakt sum av 6 BOM-poster (kanonisk 1 441 kg) */
    uint16_t declared_mass_kg;    /* Oppgitt totalmasse (>= bom_mass_sum_kg)        */
    uint32_t rated_energy_wh;     /* Merkekapasitet (kanonisk 50 000 Wh)            */
    uint8_t  claimed_wh_per_kg;   /* Påstått gravimetrisk tetthet (<= 34 Wh/kg)     */
    int32_t  temp_min_mk;
    int32_t  temp_max_mk;
    int32_t  v_cell_min_mv;
    int32_t  v_cell_max_mv;
    uint16_t pressure_kpag;
    bool     spill_tray_wet;
    bool     drain_valve_closed;
    bool     lid_bolts_torqued;
    bool     service_lockout_sw;
    bool     contactor_prev;
    uint16_t bus_measured_mv;
    bool     precharge_ready;
    bool     wal_synced;
    uint8_t  collar_trap_lim;     /* 1..255 rammer i krage før TRAP (0x5A)          */
    uint32_t seq_tick;
    uint32_t cand_id;
    uint32_t wit_id;
} rfel_mirror_in_t;

typedef struct {
    bool     kill_latched;
    bool     trap_latched;
    bool     boot_verified;
    bool     tick_seeded;
    bool     l01_s0;
    bool     l01_s1;
    bool     l01_prev;
    uint32_t last_tick;
    uint32_t wal_crc_head;
    uint8_t  collar_streak;
    uint8_t  state;
    uint8_t  bms_dir;
    int32_t  p_temp_mk;
    int64_t  r_temp_mk;
    int32_t  p_volt_mv;
    int64_t  r_volt_mv;
    uint16_t voltage_mv;
} rfel_mirror_ctx_t;

static inline bool r149_is_poison_i32(int32_t v) {
    return (v == INT32_MIN);
}

static inline int32_t r149_clamp_i32(int32_t x, int32_t lo, int32_t hi) {
    if (x < lo) { return lo; }
    if (x > hi) { return hi; }
    return x;
}

static inline uint64_t r149_abs_i64(int64_t v) {
    return (v < 0) ? ((uint64_t)(~(uint64_t)v) + 1ULL) : (uint64_t)v;
}

static inline void rfel_mirror_init(rfel_mirror_ctx_t *ctx) {
    if (!ctx) {
        return;
    }
    ctx->kill_latched  = false;
    ctx->trap_latched  = false;
    ctx->boot_verified = false;
    ctx->tick_seeded   = false;
    ctx->l01_s0        = false;
    ctx->l01_s1        = false;
    ctx->l01_prev      = false;
    ctx->last_tick     = 0u;
    ctx->wal_crc_head  = 0x52313439u;
    ctx->collar_streak = 0u;
    ctx->state         = RFEL149_GATE_HOLD;
    ctx->bms_dir       = BMS_DIR_NONE;
    ctx->p_temp_mk     = 0;
    ctx->r_temp_mk     = 0;
    ctx->p_volt_mv     = 0;
    ctx->r_volt_mv     = 0;
    ctx->voltage_mv    = 0u;
}

static inline uint8_t rfel_mirror_step(
    rfel_mirror_ctx_t *ctx,
    const rfel_mirror_in_t *in
) {
    if (!ctx) {
        return RFEL149_GATE_KILL;
    }
    if (!in) {
        ctx->kill_latched = true;
        ctx->state        = RFEL149_GATE_KILL;
        ctx->bms_dir      = BMS_DIR_NONE;
        ctx->p_temp_mk    = 0;
        ctx->r_temp_mk    = 0;
        ctx->p_volt_mv    = 0;
        ctx->r_volt_mv    = 0;
        ctx->voltage_mv   = 0u;
        return RFEL149_GATE_KILL;
    }

    bool l01_rising = ctx->l01_s1 && !ctx->l01_prev;
    ctx->l01_prev   = ctx->l01_s1;
    ctx->l01_s1     = ctx->l01_s0;
    ctx->l01_s0     = in->l01_key_raw;

    bool poison = r149_is_poison_i32(in->temp_min_mk) ||
                  r149_is_poison_i32(in->temp_max_mk) ||
                  r149_is_poison_i32(in->v_cell_min_mv) ||
                  r149_is_poison_i32(in->v_cell_max_mv);

    uint32_t claimed_wh = (uint32_t)in->claimed_wh_per_kg * (uint32_t)in->bom_mass_sum_kg;
    bool bom_bad = (in->bom_mass_sum_kg == 0u) ||
                   (in->declared_mass_kg < in->bom_mass_sum_kg) ||
                   (in->rated_energy_wh == 0u) ||
                   (claimed_wh > in->rated_energy_wh);

    bool weld_bad = (!in->contactor_prev) && (in->bus_measured_mv > RFEL149_BUS_RESIDUAL_WELD_MV);
    bool gas_leak = (in->pressure_kpag > RFEL149_PRESSURE_KILL_KPAG) || in->spill_tray_wet;
    bool cfg_bad  = (in->collar_trap_lim == 0u);

    bool temp_kill = poison ||
                     (in->temp_min_mk > in->temp_max_mk) ||
                     (in->temp_min_mk <= RFEL149_TEMP_EUTECTIC_KILL_MK) ||
                     (in->temp_max_mk > RFEL149_TEMP_HARD_MAX_KILL_MK);

    bool volt_kill = poison ||
                     (in->v_cell_min_mv > in->v_cell_max_mv) ||
                     (in->v_cell_min_mv < RFEL149_CELL_UNDERVOLT_KILL_MV) ||
                     (in->v_cell_max_mv > RFEL149_CELL_HER_KILL_MV);

    /* 1. Ubetinget immediate_fault uavhengig av eval_valid: tømmer også bms_dir til 0x00! */
    bool immediate_fault = in->ext_kill_in || poison || bom_bad || weld_bad || gas_leak || cfg_bad || temp_kill || volt_kill;
    if (immediate_fault) {
        ctx->kill_latched = true;
        ctx->state        = RFEL149_GATE_KILL;
        ctx->bms_dir      = BMS_DIR_NONE;
        ctx->p_temp_mk    = 0;
        ctx->r_temp_mk    = 0;
        ctx->p_volt_mv    = 0;
        ctx->r_volt_mv    = 0;
        ctx->voltage_mv   = 0u;
        return RFEL149_GATE_KILL;
    }

    bool spread_trap  = ((in->v_cell_max_mv - in->v_cell_min_mv) > RFEL149_CELL_SPREAD_TRAP_MV);
    bool service_trap = (!in->service_lockout_sw) && (!in->drain_valve_closed || !in->lid_bolts_torqued);
    bool imm_trap     = spread_trap || service_trap;

    /* 2. Trip-free L01-reset: aktiv service-/sprednings-TRAP lar aldri trap_latched slippe! */
    if (l01_rising) {
        ctx->kill_latched  = false;
        ctx->trap_latched  = imm_trap;
        ctx->boot_verified = false;
        ctx->collar_streak = 0u;
        ctx->state         = imm_trap ? RFEL149_GATE_TRAP : RFEL149_GATE_HOLD;
        ctx->bms_dir       = BMS_DIR_NONE;
        ctx->p_temp_mk     = 0;
        ctx->r_temp_mk     = 0;
        ctx->p_volt_mv     = 0;
        ctx->r_volt_mv     = 0;
        ctx->voltage_mv    = 0u;
        return ctx->state;
    }

    if (ctx->kill_latched) {
        ctx->state      = RFEL149_GATE_KILL;
        ctx->bms_dir    = BMS_DIR_NONE;
        ctx->p_temp_mk  = 0;
        ctx->r_temp_mk  = 0;
        ctx->p_volt_mv  = 0;
        ctx->r_volt_mv  = 0;
        ctx->voltage_mv = 0u;
        return RFEL149_GATE_KILL;
    }

    if (imm_trap) {
        ctx->trap_latched = true;
    }

    if (!in->eval_valid) {
        if (ctx->trap_latched) {
            ctx->state      = RFEL149_GATE_TRAP;
            ctx->voltage_mv = 0u;
        } else {
            ctx->voltage_mv = (ctx->state == RFEL149_GATE_OPEN) ? 5000u : 0u;
        }
        return ctx->state;
    }

    /* 3. Eksakt 34-bits 2D (p, -e)-fasespeil over K_T x K_V */
    int32_t t_probe = (in->temp_min_mk < RFEL149_TEMP_MIRABILITE_MIN_MK)
                    ? in->temp_min_mk
                    : in->temp_max_mk;
    int32_t v_probe = (in->v_cell_min_mv < RFEL149_CELL_SAFE_MIN_MV)
                    ? in->v_cell_min_mv
                    : in->v_cell_max_mv;

    int32_t p_t = r149_clamp_i32(t_probe, RFEL149_TEMP_MIRABILITE_MIN_MK, RFEL149_TEMP_SAFE_MAX_MK);
    int32_t p_v = r149_clamp_i32(v_probe, RFEL149_CELL_SAFE_MIN_MV, RFEL149_CELL_SAFE_MAX_MV);

    int64_t e_t = (int64_t)t_probe - (int64_t)p_t;
    int64_t e_v = (int64_t)v_probe - (int64_t)p_v;
    int64_t r_t = -e_t;
    int64_t r_v = -e_v;

    uint64_t abs_et = r149_abs_i64(e_t);
    uint64_t abs_ev = r149_abs_i64(e_v);

    uint8_t dir = BMS_DIR_NONE;
    if (abs_et != 0u || abs_ev != 0u) {
        /* Eksakt 64:1 skift-normalisering (5 120 mK / 80 mV = 64 = 1 << 6, 0 DSP) */
        uint64_t scaled_ev = abs_ev << 6u;
        if (scaled_ev >= abs_et) {
            dir = (r_v < 0) ? BMS_DIR_1_CHARGE_TAPER : BMS_DIR_2_SHED_LOAD;
        } else {
            dir = (r_t > 0) ? BMS_DIR_3_MIRABILITE_HEAT : BMS_DIR_4_ACTIVE_COOL;
        }
    }

    ctx->p_temp_mk = p_t;
    ctx->r_temp_mk = r_t;
    ctx->p_volt_mv = p_v;
    ctx->r_volt_mv = r_v;
    ctx->bms_dir   = dir;

    if (ctx->tick_seeded && in->seq_tick <= ctx->last_tick) {
        ctx->trap_latched = true;
    }

    if (ctx->trap_latched) {
        ctx->state      = RFEL149_GATE_TRAP;
        ctx->voltage_mv = 0u;
        return RFEL149_GATE_TRAP;
    }
    ctx->last_tick   = in->seq_tick;
    ctx->tick_seeded = true;

    /* Utenfor K_T x K_V -> HOLD med aktivt (p, -e)-direktiv, eskalerer til TRAP ved vedvarende krage */
    if (dir != BMS_DIR_NONE) {
        if (ctx->collar_streak < UINT8_MAX) {
            ctx->collar_streak++;
        }
        if (ctx->collar_streak >= in->collar_trap_lim) {
            ctx->trap_latched = true;
            ctx->state        = RFEL149_GATE_TRAP;
        } else {
            ctx->state        = RFEL149_GATE_HOLD;
        }
        ctx->voltage_mv = 0u;
        return ctx->state;
    }

    ctx->collar_streak = 0u;

    if (!ctx->boot_verified) {
        ctx->boot_verified = true;
        ctx->state         = RFEL149_GATE_HOLD;
        ctx->voltage_mv    = 0u;
        return RFEL149_GATE_HOLD;
    }

    bool wit_ok = (in->cand_id != 0u) && (in->wit_id != 0u) && (in->wit_id != in->cand_id);
    if (in->service_lockout_sw || !in->precharge_ready || !in->wal_synced || !wit_ok) {
        ctx->state      = RFEL149_GATE_HOLD;
        ctx->voltage_mv = 0u;
        return RFEL149_GATE_HOLD;
    }

    ctx->state      = RFEL149_GATE_OPEN;
    ctx->voltage_mv = 5000u;
    return RFEL149_GATE_OPEN;
}

#endif /* RFEL_ASIB_PHASE_MIRROR_SLUICE_H */
