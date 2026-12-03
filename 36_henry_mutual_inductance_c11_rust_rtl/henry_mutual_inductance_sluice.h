#ifndef HENRY_MUTUAL_INDUCTANCE_SLUICE_H
#define HENRY_MUTUAL_INDUCTANCE_SLUICE_H

/* ============================================================================
 * CARBON 145 — henry_mutual_inductance_sluice.h
 * Joseph Henry Galvanisk Gjensidig-Induktans- & Kjernemetningssluse (ISO C11)
 *
 * Eksakt SI-heltallsidentitet uten skalering, flyttall eller divisjon:
 *   1 nWb = 1 mV * 1 us = 1 uH * 1 mA
 *
 * Fire fysiske Henry-lover i slusen:
 *   1. Galvanisk 0 Hz DC-sperre : |di1| < di_min || |di2| < di_min -> HOLD (0 mV)
 *   2. Kjernemetning (dPhi/di)  : |i| > i_sat_max eller |dphi11| < L_kill * |di1|
 *                                 (eller motrettet fluks) -> klebrig KILL (0x00);
 *                                 L_kill*|di1| <= |dphi11| < L_warn*|di1| -> HOLD/TRAP
 *   3. Resiprositet (M12 == M21): |dphi21 * di2 - dphi12 * di1| <= tau_rec
 *                                 + |dphi21| >= M_min*|di1|, |dphi12| >= M_min*|di2|
 *   4. 1/2 * L * I^2 snubberlås : L01-reset krever utladet spole (|i1|,|i2| <= i_bleed_max)
 * ============================================================================ */

#include <stdbool.h>
#include <stdint.h>

#define HENRY_GATE_KILL  ((uint8_t)0x00u)
#define HENRY_GATE_HOLD  ((uint8_t)0x3Cu)
#define HENRY_GATE_TRAP  ((uint8_t)0x5Au)
#define HENRY_GATE_OPEN  ((uint8_t)0xA5u)

#define HENRY_RSN_BOOT_HOLD      ((uint8_t)0x00u)
#define HENRY_RSN_OPEN_COUPLED   ((uint8_t)0x01u)
#define HENRY_RSN_L01_CLEARED    ((uint8_t)0x02u)
#define HENRY_RSN_IDLE_HOLD      ((uint8_t)0x03u)
#define HENRY_RSN_QUIET_DC_BLOCK ((uint8_t)0x04u)
#define HENRY_RSN_BOOT_CAL_OK    ((uint8_t)0x05u)
#define HENRY_RSN_NO_WITNESS     ((uint8_t)0x06u)
#define HENRY_RSN_KNEE_OR_ASYM_H ((uint8_t)0x07u)
#define HENRY_RSN_TAMPER_TRAP    ((uint8_t)0x08u)
#define HENRY_RSN_TICK_REPLAY    ((uint8_t)0x09u)
#define HENRY_RSN_TRAP_LATCHED   ((uint8_t)0x0Au)
#define HENRY_RSN_KILL_LATCHED   ((uint8_t)0x0Bu)
#define HENRY_RSN_EXT_OR_STATE   ((uint8_t)0x0Cu)
#define HENRY_RSN_CFG_OR_POISON  ((uint8_t)0x0Du)
#define HENRY_RSN_CORE_SAT_KILL  ((uint8_t)0x0Eu)

#define HENRY_L01_MAGIC          ((uint32_t)0x48454E35u) /* "HEN5" */
#define HENRY_POISON_I32_BITS    ((uint32_t)0x80000000u)
#define HENRY_POISON_I64_BITS    ((uint64_t)0x8000000000000000ULL)

typedef struct {
    bool     ext_kill_in;
    bool     l01_key_raw;
    uint32_t l01_token;
    bool     eval_valid;
    uint32_t seq_tick;
    int32_t  i1_ma;       /* Momentan primærstrøm (mA) */
    int32_t  i2_ma;       /* Momentan sekundærstrøm (mA) */
    int32_t  di1_ma;      /* Strømsprang i primærspole (mA) */
    int32_t  di2_ma;      /* Prøvestrømsprang i sekundærspole (mA) */
    int32_t  dphi11_nwb;  /* Selvindusert flukssprang i primærspole (nWb = mV*us) */
    int32_t  dphi21_nwb;  /* Gjensidig flukssprang i spole 2 fra di1 (nWb) */
    int32_t  dphi12_nwb;  /* Gjensidig flukssprang i spole 1 fra di2 (nWb) */
    uint32_t cand_id;
    uint32_t wit_id;
} henry_bridge_in_t;

typedef struct {
    int32_t  i_sat_max_ma;    /* Hard strømgrense før kjernemetning (> 0) */
    int32_t  i_bleed_max_ma;  /* Maks reststrøm før L01-reset tillates (>= 0, < i_sat_max) */
    int32_t  di_min_ma;       /* Minste AC-sprang (> 0; stenger 0 Hz DC ute i HOLD) */
    int32_t  l_kill_uh;       /* Kritisk minste dPhi11/di1 (uH) før metnings-KILL (> 0) */
    int32_t  l_warn_uh;       /* B-H-kne-varsel for dPhi11/di1 (> l_kill_uh) */
    int32_t  m_min_uh;        /* Minste krevde galvaniske kobling M (uH, > 0) */
    int64_t  tau_rec;         /* Maks avvik |dphi21*di2 - dphi12*di1| (>= 0) */
    uint8_t  asym_trap_limit; /* Antall kne-/asymmetri-rammer før TRAP (1..255) */
} henry_bridge_cfg_t;

typedef struct {
    uint8_t  state_q;
    uint8_t  reason_q;
    bool     kill_latched_q;
    bool     trap_latched_q;
    bool     boot_verified_q;
    uint8_t  asym_streak_q;
    uint16_t commit_count_q;
    uint32_t last_tick_q;
    bool     l01_s1_q;
    bool     l01_s2_q;
    bool     l01_prev_q;
} henry_bridge_regs_t;

typedef struct {
    uint8_t  state_out;
    uint8_t  reason_out;
    bool     actuate_5v;
    uint16_t voltage_mv_out;
    bool     kill_latched;
    bool     trap_latched;
    bool     boot_verified;
    uint8_t  asym_streak;
    uint16_t commit_count;
} henry_bridge_out_t;

static inline void henry_bridge_por_init(henry_bridge_regs_t *r) {
    if (!r) {
        return;
    }
    r->state_q         = HENRY_GATE_HOLD;
    r->reason_q        = HENRY_RSN_BOOT_HOLD;
    r->kill_latched_q  = false;
    r->trap_latched_q  = false;
    r->boot_verified_q = false;
    r->asym_streak_q   = 0u;
    r->commit_count_q  = 0u;
    r->last_tick_q     = 0u;
    r->l01_s1_q        = false;
    r->l01_s2_q        = false;
    r->l01_prev_q      = false;
}

static inline bool henry_state_valid(uint8_t st) {
    return (st == HENRY_GATE_KILL) || (st == HENRY_GATE_HOLD) ||
           (st == HENRY_GATE_TRAP) || (st == HENRY_GATE_OPEN);
}

static inline bool henry_is_poison_i32(int32_t v) {
    return ((uint32_t)v == HENRY_POISON_I32_BITS);
}

static inline uint32_t henry_abs_nonpoison_i32(int32_t v) {
    uint32_t u = (uint32_t)v;
    return (v < 0) ? (0u - u) : u;
}

static inline henry_bridge_out_t henry_bridge_step(
    henry_bridge_regs_t *r,
    const henry_bridge_in_t *in,
    const henry_bridge_cfg_t *cfg
) {
    henry_bridge_out_t out = {
        HENRY_GATE_KILL, HENRY_RSN_CFG_OR_POISON, false, 0u, true, false, false, 0u, 0u
    };
    if (!r || !in || !cfg) {
        return out;
    }

    bool l01_rise = r->l01_s2_q && (!r->l01_prev_q);
    bool next_s1 = in->l01_key_raw;
    bool next_s2 = r->l01_s1_q;
    bool next_prev = r->l01_s2_q;

    bool corrupt = !henry_state_valid(r->state_q);
    bool cfg_poison = henry_is_poison_i32(cfg->i_sat_max_ma) ||
                      henry_is_poison_i32(cfg->i_bleed_max_ma) ||
                      henry_is_poison_i32(cfg->di_min_ma) ||
                      henry_is_poison_i32(cfg->l_kill_uh) ||
                      henry_is_poison_i32(cfg->l_warn_uh) ||
                      henry_is_poison_i32(cfg->m_min_uh) ||
                      ((uint64_t)cfg->tau_rec == HENRY_POISON_I64_BITS);

    bool cfg_bad = cfg_poison || (cfg->i_sat_max_ma <= 0) ||
                   (cfg->i_bleed_max_ma < 0) || (cfg->i_bleed_max_ma >= cfg->i_sat_max_ma) ||
                   (cfg->di_min_ma <= 0) || (cfg->l_kill_uh <= 0) ||
                   (cfg->l_warn_uh <= cfg->l_kill_uh) || (cfg->m_min_uh <= 0) ||
                   (cfg->tau_rec < 0) || (cfg->tau_rec == 0x7FFFFFFFFFFFFFFFLL) ||
                   (cfg->asym_trap_limit == 0u);
    if (!cfg_bad) {
        uint64_t mr = (uint64_t)(uint32_t)cfg->m_min_uh * (uint64_t)(uint32_t)cfg->di_min_ma;
        uint64_t dmin = (uint64_t)(uint32_t)cfg->di_min_ma;
        uint64_t arm_lo = (mr & 0xFFFFFFFFULL) * dmin;
        uint64_t arm_hi = (mr >> 32) * dmin + (arm_lo >> 32);
        if ((arm_hi >> 32) == 0u) {
            uint64_t min_rec_arm = (arm_hi << 32) | (arm_lo & 0xFFFFFFFFULL);
            if ((uint64_t)cfg->tau_rec >= min_rec_arm) {
                cfg_bad = true;
            }
        }
    }

    bool in_poison = henry_is_poison_i32(in->i1_ma) || henry_is_poison_i32(in->i2_ma) ||
                     henry_is_poison_i32(in->di1_ma) || henry_is_poison_i32(in->di2_ma) ||
                     henry_is_poison_i32(in->dphi11_nwb) ||
                     henry_is_poison_i32(in->dphi21_nwb) ||
                     henry_is_poison_i32(in->dphi12_nwb);

    uint32_t abs_i1 = (!in_poison) ? henry_abs_nonpoison_i32(in->i1_ma) : 0u;
    uint32_t abs_i2 = (!in_poison) ? henry_abs_nonpoison_i32(in->i2_ma) : 0u;
    uint32_t abs_di1 = (!in_poison) ? henry_abs_nonpoison_i32(in->di1_ma) : 0u;
    uint32_t abs_di2 = (!in_poison) ? henry_abs_nonpoison_i32(in->di2_ma) : 0u;
    uint32_t abs_p11 = (!in_poison) ? henry_abs_nonpoison_i32(in->dphi11_nwb) : 0u;
    uint32_t abs_p21 = (!in_poison) ? henry_abs_nonpoison_i32(in->dphi21_nwb) : 0u;
    uint32_t abs_p12 = (!in_poison) ? henry_abs_nonpoison_i32(in->dphi12_nwb) : 0u;

    bool coil_cooled = (!in_poison && !cfg_bad) &&
                       (abs_i1 <= (uint32_t)cfg->i_bleed_max_ma) &&
                       (abs_i2 <= (uint32_t)cfg->i_bleed_max_ma);

    bool overcurrent = (!cfg_bad && !in_poison) &&
                       ((abs_i1 > (uint32_t)cfg->i_sat_max_ma) ||
                        (abs_i2 > (uint32_t)cfg->i_sat_max_ma));
    bool dc_quiet = (!cfg_bad && !in_poison) &&
                    ((abs_di1 < (uint32_t)cfg->di_min_ma) ||
                     (abs_di2 < (uint32_t)cfg->di_min_ma));

    bool sat_kill = false;
    bool knee_or_asym = false;
    if (!cfg_bad && !in_poison && !overcurrent && !dc_quiet) {
        bool sign_mismatch = ((in->di1_ma > 0) && (in->dphi11_nwb <= 0)) ||
                             ((in->di1_ma < 0) && (in->dphi11_nwb >= 0));
        uint64_t kill_floor = (uint64_t)(uint32_t)cfg->l_kill_uh * (uint64_t)abs_di1;
        uint64_t warn_floor = (uint64_t)(uint32_t)cfg->l_warn_uh * (uint64_t)abs_di1;

        if (sign_mismatch || ((uint64_t)abs_p11 < kill_floor)) {
            sat_kill = true;
        } else if (in->eval_valid) {
            uint64_t m_req_21 = (uint64_t)(uint32_t)cfg->m_min_uh * (uint64_t)abs_di1;
            uint64_t m_req_12 = (uint64_t)(uint32_t)cfg->m_min_uh * (uint64_t)abs_di2;
            /* |p21 - p12| <= 2*(2^31 - 1)^2 = 2^63 - 2^33 + 2 < INT64_MAX: 0 overflyt! */
            int64_t p21 = (int64_t)in->dphi21_nwb * (int64_t)in->di2_ma;
            int64_t p12 = (int64_t)in->dphi12_nwb * (int64_t)in->di1_ma;
            int64_t d_henry = p21 - p12;

            if (((uint64_t)abs_p11 < warn_floor) ||
                ((uint64_t)abs_p21 < m_req_21) ||
                ((uint64_t)abs_p12 < m_req_12) ||
                (d_henry > cfg->tau_rec) || (d_henry < -cfg->tau_rec)) {
                knee_or_asym = true;
            }
        }
    }

    bool immediate_fault = in->ext_kill_in || corrupt || cfg_bad || in_poison || overcurrent || sat_kill;
    bool tick_ok = (in->seq_tick > r->last_tick_q);
    bool l01_auth = l01_rise && (in->l01_token == HENRY_L01_MAGIC) && tick_ok && coil_cooled && (!immediate_fault);

    if (immediate_fault) {
        r->kill_latched_q = true;
        r->state_q = HENRY_GATE_KILL;
        r->reason_q = (in->ext_kill_in || corrupt) ? HENRY_RSN_EXT_OR_STATE
                      : ((cfg_bad || in_poison) ? HENRY_RSN_CFG_OR_POISON : HENRY_RSN_CORE_SAT_KILL);
    } else if (r->kill_latched_q || r->trap_latched_q) {
        bool was_kill = r->kill_latched_q;
        if (l01_auth && !in->eval_valid) {
            r->kill_latched_q  = false;
            r->trap_latched_q  = false;
            r->boot_verified_q = false;
            r->asym_streak_q   = 0u;
            r->last_tick_q     = in->seq_tick;
            r->state_q         = HENRY_GATE_HOLD;
            r->reason_q        = HENRY_RSN_L01_CLEARED;
        } else {
            r->state_q  = was_kill ? HENRY_GATE_KILL : HENRY_GATE_TRAP;
            r->reason_q = was_kill ? HENRY_RSN_KILL_LATCHED : HENRY_RSN_TRAP_LATCHED;
        }
    } else if (!in->eval_valid) {
        r->state_q  = HENRY_GATE_HOLD;
        r->reason_q = HENRY_RSN_IDLE_HOLD;
    } else if (!tick_ok) {
        r->trap_latched_q = true;
        r->state_q        = HENRY_GATE_TRAP;
        r->reason_q       = HENRY_RSN_TICK_REPLAY;
    } else if (dc_quiet) {
        r->last_tick_q = in->seq_tick;
        r->state_q     = HENRY_GATE_HOLD;
        r->reason_q    = HENRY_RSN_QUIET_DC_BLOCK;
    } else if (knee_or_asym) {
        uint8_t next_s = (r->asym_streak_q == 255u) ? 255u : (uint8_t)(r->asym_streak_q + 1u);
        r->asym_streak_q = next_s;
        r->last_tick_q   = in->seq_tick;
        if (next_s >= cfg->asym_trap_limit) {
            r->trap_latched_q = true;
            r->state_q        = HENRY_GATE_TRAP;
            r->reason_q       = HENRY_RSN_TAMPER_TRAP;
        } else {
            r->state_q  = HENRY_GATE_HOLD;
            r->reason_q = HENRY_RSN_KNEE_OR_ASYM_H;
        }
    } else {
        r->asym_streak_q = 0u;
        r->last_tick_q   = in->seq_tick;
        if (!r->boot_verified_q) {
            r->boot_verified_q = true;
            r->state_q         = HENRY_GATE_HOLD;
            r->reason_q        = HENRY_RSN_BOOT_CAL_OK;
        } else if (in->wit_id == 0u || in->cand_id == 0u || in->wit_id == in->cand_id) {
            r->state_q  = HENRY_GATE_HOLD;
            r->reason_q = HENRY_RSN_NO_WITNESS;
        } else {
            r->state_q  = HENRY_GATE_OPEN;
            r->reason_q = HENRY_RSN_OPEN_COUPLED;
            if (r->commit_count_q < 0xFFFFu) {
                r->commit_count_q = (uint16_t)(r->commit_count_q + 1u);
            }
        }
    }

    r->l01_s1_q   = next_s1;
    r->l01_s2_q   = next_s2;
    r->l01_prev_q = next_prev;

    bool is_kill_comb = immediate_fault || r->kill_latched_q || (r->state_q == HENRY_GATE_KILL);
    bool live_ok = (r->state_q == HENRY_GATE_OPEN) && (!is_kill_comb) &&
                   henry_state_valid(r->state_q);
    out.state_out      = r->state_q;
    out.reason_out     = r->reason_q;
    out.actuate_5v     = live_ok;
    out.voltage_mv_out = live_ok ? 5000u : 0u;
    out.kill_latched   = r->kill_latched_q;
    out.trap_latched   = r->trap_latched_q;
    out.boot_verified  = r->boot_verified_q;
    out.asym_streak    = r->asym_streak_q;
    out.commit_count   = r->commit_count_q;
    return out;
}

#endif /* HENRY_MUTUAL_INDUCTANCE_SLUICE_H */
