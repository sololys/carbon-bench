#ifndef SHOCK_HORIZON_SLUICE_H
#define SHOCK_HORIZON_SLUICE_H

/* ============================================================================
 * CARBON 143 — shock_horizon_sluice.h
 * Divisjonsfri, flyttallsfri Sjokkhorisont- & Gradienteksplosjonssluse (ISO C11)
 *
 * Eksakt 3-trinns tallinjedekning over 4-punkts bolgeprofil c[0..3] (3 nabogap):
 *   La dc_i = c[i] - c[i+1], J_1 = dx - dc_i, J_K = dx - K * dc_i, J_min in [1, dx]:
 *   1. KILL (0x00) : J_1 <= 0  <=>  dc_i >= dx (overkjoring pa ett slag)
 *   2. HOLD -> TRAP: J_1 > 0 && J_K < J_min (inkl. J_K <= 0)
 *                    <=> 0 < dc_i < dx && K * dc_i > (dx - J_min)
 *   3. OPEN (0xA5) : J_1 > 0 && J_K >= J_min (inkl. all fortynning dc_i <= 0)
 *                    når oppstarts-HOLD, aktivt signal og eksternt vitne holder.
 * ============================================================================ */

#include <stdbool.h>
#include <stdint.h>

#define SHOCK_GATE_KILL  ((uint8_t)0x00u)
#define SHOCK_GATE_HOLD  ((uint8_t)0x3Cu)
#define SHOCK_GATE_TRAP  ((uint8_t)0x5Au)
#define SHOCK_GATE_OPEN  ((uint8_t)0xA5u)

#define SHOCK_RSN_BOOT_HOLD     ((uint8_t)0x00u)
#define SHOCK_RSN_OPEN_CLEAR    ((uint8_t)0x01u)
#define SHOCK_RSN_L01_CLEARED   ((uint8_t)0x02u)
#define SHOCK_RSN_IDLE_HOLD     ((uint8_t)0x03u)
#define SHOCK_RSN_DEAD_LINE     ((uint8_t)0x04u)
#define SHOCK_RSN_BOOT_CAL_OK   ((uint8_t)0x05u)
#define SHOCK_RSN_NO_WITNESS    ((uint8_t)0x06u)
#define SHOCK_RSN_HORIZON_HOLD  ((uint8_t)0x07u)
#define SHOCK_RSN_HORIZON_TRAP  ((uint8_t)0x08u)
#define SHOCK_RSN_TICK_REPLAY   ((uint8_t)0x09u)
#define SHOCK_RSN_TRAP_LATCHED  ((uint8_t)0x0Au)
#define SHOCK_RSN_KILL_LATCHED  ((uint8_t)0x0Bu)
#define SHOCK_RSN_EXT_OR_STATE  ((uint8_t)0x0Cu)
#define SHOCK_RSN_CFG_OR_POISON ((uint8_t)0x0Du)
#define SHOCK_RSN_SHOCK_1BEAT   ((uint8_t)0x0Eu)

#define SHOCK_L01_MAGIC         ((uint32_t)0x53484B35u) /* "SHK5" */
#define SHOCK_POISON_I64_BITS   ((uint64_t)0x8000000000000000ULL)

typedef struct {
    bool     ext_kill_in;
    bool     l01_key_raw;
    uint32_t l01_token;
    bool     eval_valid;
    uint32_t seq_tick;
    int64_t  c_prof[4];   /* Fart c(u_0)..c(u_3) fra bakkant til front */
    uint32_t cand_id;
    uint32_t wit_id;
} shock_horizon_in_t;

typedef struct {
    int64_t  delta_x;         /* Gitteravstand dx > 0 */
    int64_t  j_min;           /* Minste horisontklaring i [1, delta_x] */
    int64_t  c_min_active;    /* Minste aktive bolgefart (> 0 mot dod linje) */
    uint8_t  k_horizon;       /* Forvarselsvindu K i [1, 255] klokkeslag */
    uint8_t  comp_trap_limit; /* Antall sammenpressings-rammer for TRAP (1..255) */
} shock_horizon_cfg_t;

typedef struct {
    uint8_t  state_q;
    uint8_t  reason_q;
    bool     kill_latched_q;
    bool     trap_latched_q;
    bool     boot_verified_q;
    uint8_t  comp_streak_q;
    uint16_t commit_count_q;
    uint32_t last_tick_q;
    bool     l01_s1_q;
    bool     l01_s2_q;
    bool     l01_prev_q;
} shock_horizon_regs_t;

typedef struct {
    uint8_t  state_out;
    uint8_t  reason_out;
    bool     actuate_5v;
    uint16_t voltage_mv_out;
    bool     kill_latched;
    bool     trap_latched;
    bool     boot_verified;
    uint8_t  comp_streak;
    uint16_t commit_count;
} shock_horizon_out_t;

static inline void shock_horizon_por_init(shock_horizon_regs_t *r) {
    if (!r) {
        return;
    }
    r->state_q         = SHOCK_GATE_HOLD;
    r->reason_q        = SHOCK_RSN_BOOT_HOLD;
    r->kill_latched_q  = false;
    r->trap_latched_q  = false;
    r->boot_verified_q = false;
    r->comp_streak_q   = 0u;
    r->commit_count_q  = 0u;
    r->last_tick_q     = 0u;
    r->l01_s1_q        = false;
    r->l01_s2_q        = false;
    r->l01_prev_q      = false;
}

static inline bool shock_state_valid(uint8_t st) {
    return (st == SHOCK_GATE_KILL) || (st == SHOCK_GATE_HOLD) ||
           (st == SHOCK_GATE_TRAP) || (st == SHOCK_GATE_OPEN);
}

static inline bool shock_is_poison(int64_t v) {
    return ((uint64_t)v == SHOCK_POISON_I64_BITS);
}

static inline uint64_t shock_abs_nonpoison(int64_t v) {
    uint64_t u = (uint64_t)v;
    return (v < 0) ? (0ULL - u) : u;
}

/* Eksakt 72-bits (k * dc) > margin_cap i ren uint64_t uten __int128 eller divisjon */
static inline bool shock_k_dc_exceeds_margin(uint64_t dc, uint8_t k_h, uint64_t margin_cap) {
    uint64_t lo = (dc & 0xFFFFFFFFULL) * (uint64_t)k_h;
    uint64_t hi = (dc >> 32) * (uint64_t)k_h + (lo >> 32);
    if ((hi >> 32) != 0u) {
        return true;
    }
    uint64_t prod64 = (hi << 32) | (lo & 0xFFFFFFFFULL);
    return (prod64 > margin_cap);
}

static inline shock_horizon_out_t shock_horizon_step(
    shock_horizon_regs_t *r,
    const shock_horizon_in_t *in,
    const shock_horizon_cfg_t *cfg
) {
    shock_horizon_out_t out = {
        SHOCK_GATE_KILL, SHOCK_RSN_CFG_OR_POISON, false, 0u, true, false, false, 0u, 0u
    };
    if (!r || !in || !cfg) {
        return out;
    }

    bool l01_rise = r->l01_s2_q && (!r->l01_prev_q);
    bool next_s1 = in->l01_key_raw;
    bool next_s2 = r->l01_s1_q;
    bool next_prev = r->l01_s2_q;

    bool corrupt = !shock_state_valid(r->state_q);
    bool cfg_poison = shock_is_poison(cfg->delta_x) ||
                      shock_is_poison(cfg->j_min) ||
                      shock_is_poison(cfg->c_min_active);
    bool cfg_bad = cfg_poison || (cfg->delta_x <= 0) || (cfg->j_min < 1) ||
                   (cfg->j_min > cfg->delta_x) || (cfg->c_min_active <= 0) ||
                   (cfg->k_horizon == 0u) || (cfg->comp_trap_limit == 0u);

    bool poison = false;
    uint64_t max_c_mag = 0u;
    for (int i = 0; i < 4; ++i) {
        if (shock_is_poison(in->c_prof[i])) {
            poison = true;
        } else {
            uint64_t m = shock_abs_nonpoison(in->c_prof[i]);
            if (m > max_c_mag) {
                max_c_mag = m;
            }
        }
    }

    bool shock_1beat = false;
    bool horizon_warn = false;
    if (!cfg_bad && !poison) {
        uint64_t dx_u = (uint64_t)cfg->delta_x;
        uint64_t margin_cap = dx_u - (uint64_t)cfg->j_min;
        for (int i = 0; i < 3; ++i) {
            if (in->c_prof[i] > in->c_prof[i + 1]) {
                uint64_t dc = (uint64_t)in->c_prof[i] - (uint64_t)in->c_prof[i + 1];
                if (dc >= dx_u) {
                    shock_1beat = true;
                } else if (in->eval_valid && shock_k_dc_exceeds_margin(dc, cfg->k_horizon, margin_cap)) {
                    horizon_warn = true;
                }
            }
        }
    }

    /* Ubetinget immediate_fault: kutter utgang i <1 syklus og blokkerer L01 under aktiv feil */
    bool immediate_fault = in->ext_kill_in || corrupt || cfg_bad || poison || shock_1beat;
    bool tick_ok = (in->seq_tick > r->last_tick_q);
    bool l01_auth = l01_rise && (in->l01_token == SHOCK_L01_MAGIC) && tick_ok && (!immediate_fault);

    if (immediate_fault) {
        r->kill_latched_q = true;
        r->state_q = SHOCK_GATE_KILL;
        r->reason_q = (in->ext_kill_in || corrupt) ? SHOCK_RSN_EXT_OR_STATE
                      : ((cfg_bad || poison) ? SHOCK_RSN_CFG_OR_POISON : SHOCK_RSN_SHOCK_1BEAT);
    } else if (r->kill_latched_q || r->trap_latched_q) {
        bool was_kill = r->kill_latched_q;
        if (l01_auth && !in->eval_valid) {
            r->kill_latched_q  = false;
            r->trap_latched_q  = false;
            r->boot_verified_q = false;
            r->comp_streak_q   = 0u;
            r->last_tick_q     = in->seq_tick;
            r->state_q         = SHOCK_GATE_HOLD;
            r->reason_q        = SHOCK_RSN_L01_CLEARED;
        } else {
            r->state_q  = was_kill ? SHOCK_GATE_KILL : SHOCK_GATE_TRAP;
            r->reason_q = was_kill ? SHOCK_RSN_KILL_LATCHED : SHOCK_RSN_TRAP_LATCHED;
        }
    } else if (!in->eval_valid) {
        r->state_q  = SHOCK_GATE_HOLD;
        r->reason_q = SHOCK_RSN_IDLE_HOLD;
    } else if (!tick_ok) {
        r->trap_latched_q = true;
        r->state_q        = SHOCK_GATE_TRAP;
        r->reason_q       = SHOCK_RSN_TICK_REPLAY;
    } else if (horizon_warn) {
        uint8_t next_s = (r->comp_streak_q == 255u) ? 255u : (uint8_t)(r->comp_streak_q + 1u);
        r->comp_streak_q = next_s;
        r->last_tick_q   = in->seq_tick;
        if (next_s >= cfg->comp_trap_limit) {
            r->trap_latched_q = true;
            r->state_q        = SHOCK_GATE_TRAP;
            r->reason_q       = SHOCK_RSN_HORIZON_TRAP;
        } else {
            r->state_q  = SHOCK_GATE_HOLD;
            r->reason_q = SHOCK_RSN_HORIZON_HOLD;
        }
    } else if (max_c_mag < (uint64_t)cfg->c_min_active) {
        /* Dod linje {0,0,0,0} hvitvasker aldri comp_streak_q mot TRAP */
        r->last_tick_q = in->seq_tick;
        r->state_q     = SHOCK_GATE_HOLD;
        r->reason_q    = SHOCK_RSN_DEAD_LINE;
    } else {
        r->comp_streak_q = 0u;
        r->last_tick_q   = in->seq_tick;
        if (!r->boot_verified_q) {
            r->boot_verified_q = true;
            r->state_q         = SHOCK_GATE_HOLD;
            r->reason_q        = SHOCK_RSN_BOOT_CAL_OK;
        } else if (in->wit_id == 0u || in->cand_id == 0u || in->wit_id == in->cand_id) {
            r->state_q  = SHOCK_GATE_HOLD;
            r->reason_q = SHOCK_RSN_NO_WITNESS;
        } else {
            r->state_q  = SHOCK_GATE_OPEN;
            r->reason_q = SHOCK_RSN_OPEN_CLEAR;
            if (r->commit_count_q < 0xFFFFu) {
                r->commit_count_q = (uint16_t)(r->commit_count_q + 1u);
            }
        }
    }

    r->l01_s1_q   = next_s1;
    r->l01_s2_q   = next_s2;
    r->l01_prev_q = next_prev;

    bool is_kill_comb = immediate_fault || r->kill_latched_q || (r->state_q == SHOCK_GATE_KILL);
    bool live_ok = (r->state_q == SHOCK_GATE_OPEN) && (!is_kill_comb) &&
                   shock_state_valid(r->state_q);
    out.state_out      = r->state_q;
    out.reason_out     = r->reason_q;
    out.actuate_5v     = live_ok;
    out.voltage_mv_out = live_ok ? 5000u : 0u;
    out.kill_latched   = r->kill_latched_q;
    out.trap_latched   = r->trap_latched_q;
    out.boot_verified  = r->boot_verified_q;
    out.comp_streak    = r->comp_streak_q;
    out.commit_count   = r->commit_count_q;
    return out;
}

#endif /* SHOCK_HORIZON_SLUICE_H */
