#ifndef DW3000_TDD_GUARD_SLUICE_H
#define DW3000_TDD_GUARD_SLUICE_H

/* ============================================================================
 * CARBON 150 — dw3000_tdd_guard_sluice.h (Revidert v1.1)
 * To-sidig 63,8976 GHz UWB-lyskjegle + 3GPP TS 38.101 5G NR TDD-tidslukevakt:
 *   - 40-bits modulo-tidsstempel (rx40 - tx40) & 0xFFFFFFFFFF (15,65 ps/tick)
 *   - Kausal nedre grense: raw_rtt < 19 169 280 (300,000 us) eller net_flight == 0 -> KILL
 *   - Streng TDD G-stillhet: pa_tx_en kun tillatt i TDD_PHASE_DL_TX (aldri i GUARD_G/UL_RX)
 *   - Monoton leietidsteller (lease_cycles -> lease_rem) trekker OPEN til HOLD ved radiosillhet
 *   - Ingen hvitvasking av guard_streak via DL_TX / GUARD_G mellomsykluser
 * ============================================================================ */

#include <stdint.h>
#include <stdbool.h>

#define DW150_GATE_KILL                ((uint8_t)0x00u)
#define DW150_GATE_HOLD                ((uint8_t)0x3Cu)
#define DW150_GATE_TRAP                ((uint8_t)0x5Au)
#define DW150_GATE_OPEN                ((uint8_t)0xA5u)

#define TDD_PHASE_DL_TX                ((uint8_t)0u)
#define TDD_PHASE_GUARD_G              ((uint8_t)1u)
#define TDD_PHASE_UL_RX                ((uint8_t)2u)

#define TDD_DIR_NONE                   ((uint8_t)0x00u)
#define TDD_DIR_1_EXTEND_GUARD         ((uint8_t)0x01u)
#define TDD_DIR_2_STANDOFF_HOLD        ((uint8_t)0x02u)
#define TDD_DIR_3_RANGE_TAPER          ((uint8_t)0x03u)
#define TDD_DIR_4_WAIT_UL_SLOT         ((uint8_t)0x04u)

#define DW150_TICK_MASK40              UINT64_C(0x000000FFFFFFFFFF)
#define DW150_T_TURNAROUND_TICKS       UINT64_C(19169280)
#define DW150_CAL_1M_STANDOFF_TICKS    426u
#define DW150_NOM_20M_MAX_TICKS        8525u
#define DW150_HARD_40M_KILL_TICKS      17050u
#define DW150_ACLR_KILL_DB             30u
#define DW150_ACLR_SAFE_MIN_DB         45u

typedef struct {
    bool     eval_valid;
    bool     ext_kill_in;
    bool     l01_key_raw;
    uint8_t  tdd_phase;
    bool     pa_tx_en;
    bool     lna_rx_en;
    bool     carrier_lock_ok;
    bool     sts_quality_ok;
    uint8_t  aclr_db;
    uint64_t t_tx_ticks;
    uint64_t t_rx_ticks;
    uint32_t tdd_guard_ticks;
    uint16_t tr_switch_ticks;
    uint32_t min_standoff_ticks;
    uint32_t max_flight_ticks;
    uint32_t hard_kill_flight_ticks;
    uint16_t lease_cycles;            /* > 0 sykluser før OPEN utløper til HOLD */
    uint8_t  guard_trap_lim;
    uint32_t seq_tick;
    uint32_t cand_id;
    uint32_t wit_id;
} dw3000_tdd_in_t;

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
    uint16_t lease_rem;
    uint8_t  guard_streak;
    uint8_t  state;
    uint8_t  tdd_dir;
    uint32_t net_flight_ticks;
    int64_t  r_ticks;
    uint16_t voltage_mv;
} dw3000_tdd_ctx_t;

static inline void dw3000_tdd_init(dw3000_tdd_ctx_t *ctx) {
    if (!ctx) {
        return;
    }
    ctx->kill_latched     = false;
    ctx->trap_latched     = false;
    ctx->boot_verified    = false;
    ctx->tick_seeded      = false;
    ctx->l01_s0           = false;
    ctx->l01_s1           = false;
    ctx->l01_prev         = false;
    ctx->last_tick        = 0u;
    ctx->wal_crc_head     = 0x44313530u;
    ctx->lease_rem        = 0u;
    ctx->guard_streak     = 0u;
    ctx->state            = DW150_GATE_HOLD;
    ctx->tdd_dir          = TDD_DIR_NONE;
    ctx->net_flight_ticks = 0u;
    ctx->r_ticks          = 0;
    ctx->voltage_mv       = 0u;
}

static inline uint8_t dw3000_tdd_step(
    dw3000_tdd_ctx_t *ctx,
    const dw3000_tdd_in_t *in
) {
    if (!ctx) {
        return DW150_GATE_KILL;
    }
    if (!in) {
        ctx->kill_latched     = true;
        ctx->lease_rem        = 0u;
        ctx->state            = DW150_GATE_KILL;
        ctx->tdd_dir          = TDD_DIR_NONE;
        ctx->net_flight_ticks = 0u;
        ctx->r_ticks          = 0;
        ctx->voltage_mv       = 0u;
        return DW150_GATE_KILL;
    }

    bool l01_rising = ctx->l01_s1 && !ctx->l01_prev;
    ctx->l01_prev   = ctx->l01_s1;
    ctx->l01_s1     = ctx->l01_s0;
    ctx->l01_s0     = in->l01_key_raw;

    /* 1. Streng TDD-duplekslov: PA er KUN lov i DL_TX (aldri i GUARD_G eller UL_RX!),
     *    og LNA er ALDRI lov samtidig med PA eller under DL_TX! */
    bool duplex_bleed = (in->pa_tx_en && in->lna_rx_en) ||
                        (in->pa_tx_en && (in->tdd_phase != TDD_PHASE_DL_TX)) ||
                        (in->lna_rx_en && (in->tdd_phase == TDD_PHASE_DL_TX)) ||
                        (in->tdd_phase > TDD_PHASE_UL_RX);

    bool spec_kill = (!in->carrier_lock_ok) || (in->aclr_db < DW150_ACLR_KILL_DB);

    uint64_t min_guard_req = (uint64_t)in->tr_switch_ticks + (uint64_t)in->min_standoff_ticks;
    bool cfg_bad = ((uint64_t)in->tdd_guard_ticks < min_guard_req) ||
                   (in->min_standoff_ticks == 0u) ||
                   (in->max_flight_ticks < in->min_standoff_ticks) ||
                   (in->hard_kill_flight_ticks <= in->max_flight_ticks) ||
                   (in->lease_cycles == 0u) ||
                   (in->guard_trap_lim == 0u);

    uint64_t tx40      = in->t_tx_ticks & DW150_TICK_MASK40;
    uint64_t rx40      = in->t_rx_ticks & DW150_TICK_MASK40;
    uint64_t raw_rtt   = (rx40 - tx40) & DW150_TICK_MASK40;
    bool     underflow = (raw_rtt < DW150_T_TURNAROUND_TICKS);
    uint64_t net40     = underflow ? UINT64_C(0) : ((raw_rtt - DW150_T_TURNAROUND_TICKS) & DW150_TICK_MASK40);
    bool     tof_kill  = underflow || (net40 == UINT64_C(0)) || (net40 > (uint64_t)in->hard_kill_flight_ticks);

    bool immediate_fault = in->ext_kill_in || duplex_bleed || spec_kill || cfg_bad || (in->eval_valid && tof_kill);
    if (immediate_fault) {
        ctx->kill_latched     = true;
        ctx->lease_rem        = 0u;
        ctx->state            = DW150_GATE_KILL;
        ctx->tdd_dir          = TDD_DIR_NONE;
        ctx->net_flight_ticks = 0u;
        ctx->r_ticks          = 0;
        ctx->voltage_mv       = 0u;
        return DW150_GATE_KILL;
    }

    bool aclr_trap = (in->aclr_db >= DW150_ACLR_KILL_DB) && (in->aclr_db < DW150_ACLR_SAFE_MIN_DB);
    bool sts_trap  = in->eval_valid && (!in->sts_quality_ok);
    bool imm_trap  = aclr_trap || sts_trap;

    if (l01_rising) {
        ctx->kill_latched     = false;
        ctx->trap_latched     = imm_trap;
        ctx->boot_verified    = false;
        ctx->lease_rem        = 0u;
        ctx->guard_streak     = 0u;
        ctx->state            = imm_trap ? DW150_GATE_TRAP : DW150_GATE_HOLD;
        ctx->tdd_dir          = TDD_DIR_NONE;
        ctx->net_flight_ticks = 0u;
        ctx->r_ticks          = 0;
        ctx->voltage_mv       = 0u;
        return ctx->state;
    }

    if (ctx->kill_latched) {
        ctx->lease_rem        = 0u;
        ctx->state            = DW150_GATE_KILL;
        ctx->tdd_dir          = TDD_DIR_NONE;
        ctx->net_flight_ticks = 0u;
        ctx->r_ticks          = 0;
        ctx->voltage_mv       = 0u;
        return DW150_GATE_KILL;
    }

    if (imm_trap) {
        ctx->trap_latched = true;
    }

    /* Mellom målerammer: tell ned monoton leietidsteller slik at kabelkutt/jamming faller til HOLD! */
    if (!in->eval_valid) {
        if (ctx->trap_latched) {
            ctx->lease_rem  = 0u;
            ctx->state      = DW150_GATE_TRAP;
            ctx->voltage_mv = 0u;
        } else if (ctx->state == DW150_GATE_OPEN) {
            if (ctx->lease_rem <= 1u) {
                ctx->lease_rem  = 0u;
                ctx->state      = DW150_GATE_HOLD;
                ctx->voltage_mv = 0u;
            } else {
                ctx->lease_rem--;
                ctx->voltage_mv = 5000u;
            }
        } else {
            ctx->lease_rem  = 0u;
            ctx->voltage_mv = 0u;
        }
        return ctx->state;
    }

    uint32_t net32            = (uint32_t)net40;
    uint32_t guard_air_budget = in->tdd_guard_ticks - (uint32_t)in->tr_switch_ticks;
    uint32_t eff_max          = (guard_air_budget < in->max_flight_ticks) ? guard_air_budget : in->max_flight_ticks;

    bool under_min = (net32 < in->min_standoff_ticks);
    bool over_eff  = (!under_min) && (net32 > eff_max);
    bool over_g    = (net32 > guard_air_budget);

    int64_t r_val = 0;
    uint8_t dir   = TDD_DIR_NONE;

    if (under_min) {
        r_val = (int64_t)(in->min_standoff_ticks - net32);
        dir   = TDD_DIR_2_STANDOFF_HOLD;
    } else if (over_eff) {
        r_val = -(int64_t)(net32 - eff_max);
        dir   = over_g ? TDD_DIR_1_EXTEND_GUARD : TDD_DIR_3_RANGE_TAPER;
    } else if (in->tdd_phase != TDD_PHASE_UL_RX) {
        r_val = 0;
        dir   = TDD_DIR_4_WAIT_UL_SLOT;
    }

    ctx->net_flight_ticks = net32;
    ctx->r_ticks          = r_val;
    ctx->tdd_dir          = dir;

    if (ctx->tick_seeded && in->seq_tick <= ctx->last_tick) {
        ctx->trap_latched = true;
    }

    if (ctx->trap_latched) {
        ctx->lease_rem  = 0u;
        ctx->state      = DW150_GATE_TRAP;
        ctx->voltage_mv = 0u;
        return DW150_GATE_TRAP;
    }
    ctx->last_tick   = in->seq_tick;
    ctx->tick_seeded = true;

    if (under_min || over_eff) {
        if (ctx->guard_streak < UINT8_MAX) {
            ctx->guard_streak++;
        }
        if (ctx->guard_streak >= in->guard_trap_lim) {
            ctx->trap_latched = true;
            ctx->state        = DW150_GATE_TRAP;
        } else {
            ctx->state        = DW150_GATE_HOLD;
        }
        ctx->lease_rem  = 0u;
        ctx->voltage_mv = 0u;
        return ctx->state;
    }

    /* Ikke-UL_RX (DL_TX / GUARD_G) parkerer i HOLD UTEN å hvitvaske guard_streak! */
    if (in->tdd_phase != TDD_PHASE_UL_RX) {
        ctx->lease_rem  = 0u;
        ctx->state      = DW150_GATE_HOLD;
        ctx->voltage_mv = 0u;
        return DW150_GATE_HOLD;
    }

    ctx->guard_streak = 0u;

    if (!ctx->boot_verified) {
        ctx->boot_verified = true;
        ctx->lease_rem     = 0u;
        ctx->state         = DW150_GATE_HOLD;
        ctx->voltage_mv    = 0u;
        return DW150_GATE_HOLD;
    }

    bool wit_ok = (in->cand_id != 0u) && (in->wit_id != 0u) && (in->wit_id != in->cand_id);
    if (!wit_ok) {
        ctx->lease_rem  = 0u;
        ctx->state      = DW150_GATE_HOLD;
        ctx->voltage_mv = 0u;
        return DW150_GATE_HOLD;
    }

    ctx->lease_rem  = in->lease_cycles;
    ctx->state      = DW150_GATE_OPEN;
    ctx->voltage_mv = 5000u;
    return DW150_GATE_OPEN;
}

#endif /* DW3000_TDD_GUARD_SLUICE_H */
