#ifndef MAXWELL_PLAQUETTE_SLUICE_H
#define MAXWELL_PLAQUETTE_SLUICE_H

/* ============================================================================
 * CARBON 144 — maxwell_plaquette_sluice.h
 * Divisjonsfri Maxwell-Rute & Virvelpumpesluse (ISO C11, 0 float, 0 __int128)
 *
 * Eksakt 32 -> 33 -> 64 -> 65-bits registervekst:
 *   1. Giftvakt (INT32_MIN) + ekte ruteareal (dx >= dx_min > 0, dy >= dy_min > 0)
 *   2. 33-bits differanser: dX = sext33(x2) - sext33(x1), dY = sext33(y2) - sext33(y1)
 *   3. 64-bits produkter  : Px = dX * dx, Py = dY * dy (|P| <= 2^63 - 2^33 + 2 < INT64_MAX)
 *   4. 65-bits sirkulasjon: |Px - Py| <= tau_int uten two's-complement wraparound
 * ============================================================================ */

#include <stdbool.h>
#include <stdint.h>

#define MAXW_GATE_KILL  ((uint8_t)0x00u)
#define MAXW_GATE_HOLD  ((uint8_t)0x3Cu)
#define MAXW_GATE_TRAP  ((uint8_t)0x5Au)
#define MAXW_GATE_OPEN  ((uint8_t)0xA5u)

#define MAXW_RSN_BOOT_HOLD     ((uint8_t)0x00u)
#define MAXW_RSN_OPEN_EXACT    ((uint8_t)0x01u)
#define MAXW_RSN_L01_CLEARED   ((uint8_t)0x02u)
#define MAXW_RSN_IDLE_HOLD     ((uint8_t)0x03u)
#define MAXW_RSN_DEAD_FIELD    ((uint8_t)0x04u)
#define MAXW_RSN_BOOT_CAL_OK   ((uint8_t)0x05u)
#define MAXW_RSN_NO_WITNESS    ((uint8_t)0x06u)
#define MAXW_RSN_CURL_HOLD     ((uint8_t)0x07u)
#define MAXW_RSN_VORTEX_TRAP   ((uint8_t)0x08u)
#define MAXW_RSN_TICK_REPLAY   ((uint8_t)0x09u)
#define MAXW_RSN_TRAP_LATCHED  ((uint8_t)0x0Au)
#define MAXW_RSN_KILL_LATCHED  ((uint8_t)0x0Bu)
#define MAXW_RSN_EXT_OR_STATE  ((uint8_t)0x0Cu)
#define MAXW_RSN_CFG_OR_POISON ((uint8_t)0x0Du)
#define MAXW_RSN_ZERO_AREA     ((uint8_t)0x0Eu)

#define MAXW_L01_MAGIC         ((uint32_t)0x4D415835u) /* "MAX5" */
#define MAXW_POISON_I32_BITS   ((uint32_t)0x80000000u)
#define MAXW_POISON_I64_BITS   ((uint64_t)0x8000000000000000ULL)

typedef struct {
    bool     ext_kill_in;
    bool     l01_key_raw;
    uint32_t l01_token;
    bool     eval_valid;
    uint32_t seq_tick;
    int32_t  x1;  /* X(x, y) */
    int32_t  x2;  /* X(x, y + dy) */
    int32_t  y1;  /* Y(x, y) */
    int32_t  y2;  /* Y(x + dx, y) */
    int32_t  dx;  /* Steglengde langs x */
    int32_t  dy;  /* Steglengde langs y */
    uint32_t cand_id;
    uint32_t wit_id;
} maxwell_plaquette_in_t;

typedef struct {
    int32_t  dx_min;          /* Minste tillatte dx (> 0) */
    int32_t  dy_min;          /* Minste tillatte dy (> 0) */
    int32_t  f_min_active;    /* Minste aktive hjørnekraft (> 0 mot død sensor) */
    int64_t  tau_int;         /* Maks tillatt sirkulasjonsavvik (>= 0; 0 = eksakt potensial) */
    uint8_t  curl_trap_limit; /* Antall virvelrammer før klebrig TRAP (1..255) */
} maxwell_plaquette_cfg_t;

typedef struct {
    uint8_t  state_q;
    uint8_t  reason_q;
    bool     kill_latched_q;
    bool     trap_latched_q;
    bool     boot_verified_q;
    uint8_t  curl_streak_q;
    uint16_t commit_count_q;
    uint32_t last_tick_q;
    bool     l01_s1_q;
    bool     l01_s2_q;
    bool     l01_prev_q;
} maxwell_plaquette_regs_t;

typedef struct {
    uint8_t  state_out;
    uint8_t  reason_out;
    bool     actuate_5v;
    uint16_t voltage_mv_out;
    bool     kill_latched;
    bool     trap_latched;
    bool     boot_verified;
    uint8_t  curl_streak;
    uint16_t commit_count;
} maxwell_plaquette_out_t;

static inline void maxwell_plaquette_por_init(maxwell_plaquette_regs_t *r) {
    if (!r) {
        return;
    }
    r->state_q         = MAXW_GATE_HOLD;
    r->reason_q        = MAXW_RSN_BOOT_HOLD;
    r->kill_latched_q  = false;
    r->trap_latched_q  = false;
    r->boot_verified_q = false;
    r->curl_streak_q   = 0u;
    r->commit_count_q  = 0u;
    r->last_tick_q     = 0u;
    r->l01_s1_q        = false;
    r->l01_s2_q        = false;
    r->l01_prev_q      = false;
}

static inline bool maxwell_state_valid(uint8_t st) {
    return (st == MAXW_GATE_KILL) || (st == MAXW_GATE_HOLD) ||
           (st == MAXW_GATE_TRAP) || (st == MAXW_GATE_OPEN);
}

static inline bool maxwell_is_poison_i32(int32_t v) {
    return ((uint32_t)v == MAXW_POISON_I32_BITS);
}

static inline uint32_t maxwell_abs_nonpoison_i32(int32_t v) {
    uint32_t u = (uint32_t)v;
    return (v < 0) ? (0u - u) : u;
}

/* Steg 4: Eksakt 65-bits |px - py| <= tau_int uten __int128 eller UB.
 * Siden |px|, |py| <= (2^32 - 2)*(2^31 - 1) = 2^63 - 2^33 + 2 < INT64_MAX,
 * er -py garantert fri for INT64_MIN-overflyt. */
static inline int64_t maxwell_u64_to_i64(uint64_t u) {
    return (u <= 0x7FFFFFFFFFFFFFFFULL) ? (int64_t)u : (-1 - (int64_t)(~u));
}

static inline bool maxwell_curl_within_tau(int64_t px, int64_t py, int64_t tau_int) {
    uint64_t ua = (uint64_t)px;
    uint64_t ub = (uint64_t)(-py);
    uint64_t diff_lo = ua + ub;
    uint64_t same_sign_ovf = ((ua ^ ~ub) & (ua ^ diff_lo)) >> 63;
    if (same_sign_ovf != 0u || diff_lo == MAXW_POISON_I64_BITS) {
        return false;
    }
    int64_t d_maxwell = maxwell_u64_to_i64(diff_lo);
    return (d_maxwell <= tau_int) && (d_maxwell >= -tau_int);
}

static inline maxwell_plaquette_out_t maxwell_plaquette_step(
    maxwell_plaquette_regs_t *r,
    const maxwell_plaquette_in_t *in,
    const maxwell_plaquette_cfg_t *cfg
) {
    maxwell_plaquette_out_t out = {
        MAXW_GATE_KILL, MAXW_RSN_CFG_OR_POISON, false, 0u, true, false, false, 0u, 0u
    };
    if (!r || !in || !cfg) {
        return out;
    }

    bool l01_rise = r->l01_s2_q && (!r->l01_prev_q);
    bool next_s1 = in->l01_key_raw;
    bool next_s2 = r->l01_s1_q;
    bool next_prev = r->l01_s2_q;

    bool corrupt = !maxwell_state_valid(r->state_q);

    bool cfg_poison = maxwell_is_poison_i32(cfg->dx_min) ||
                      maxwell_is_poison_i32(cfg->dy_min) ||
                      maxwell_is_poison_i32(cfg->f_min_active) ||
                      ((uint64_t)cfg->tau_int == MAXW_POISON_I64_BITS);

    bool cfg_bad = cfg_poison || (cfg->dx_min <= 0) || (cfg->dy_min <= 0) ||
                   (cfg->f_min_active <= 0) || (cfg->tau_int < 0) ||
                   (cfg->curl_trap_limit == 0u);
    if (!cfg_bad) {
        int64_t min_arm_x = (int64_t)cfg->f_min_active * (int64_t)cfg->dx_min;
        int64_t min_arm_y = (int64_t)cfg->f_min_active * (int64_t)cfg->dy_min;
        if (cfg->tau_int >= min_arm_x || cfg->tau_int >= min_arm_y) {
            cfg_bad = true;
        }
    }

    bool poison = maxwell_is_poison_i32(in->x1) || maxwell_is_poison_i32(in->x2) ||
                  maxwell_is_poison_i32(in->y1) || maxwell_is_poison_i32(in->y2) ||
                  maxwell_is_poison_i32(in->dx) || maxwell_is_poison_i32(in->dy);

    bool area_fail = (!cfg_bad && !poison) &&
                     ((in->dx < cfg->dx_min) || (in->dy < cfg->dy_min));

    uint32_t max_f = 0u;
    bool curl_fail = false;
    if (in->eval_valid && !cfg_bad && !poison && !area_fail) {
        uint32_t mx1 = maxwell_abs_nonpoison_i32(in->x1);
        uint32_t mx2 = maxwell_abs_nonpoison_i32(in->x2);
        uint32_t my1 = maxwell_abs_nonpoison_i32(in->y1);
        uint32_t my2 = maxwell_abs_nonpoison_i32(in->y2);
        max_f = (mx1 > mx2) ? mx1 : mx2;
        if (my1 > max_f) { max_f = my1; }
        if (my2 > max_f) { max_f = my2; }

        /* Steg 2 (32 -> 33 bit) og Steg 3 (33 x 32 -> 64 bit uten overflyt) */
        int64_t delta_x_f = (int64_t)in->x2 - (int64_t)in->x1;
        int64_t delta_y_f = (int64_t)in->y2 - (int64_t)in->y1;
        int64_t prod_x    = delta_x_f * (int64_t)in->dx;
        int64_t prod_y    = delta_y_f * (int64_t)in->dy;

        /* Steg 4 (64 -> 65 bit eksakt sirkulasjonssjekk) */
        if (!maxwell_curl_within_tau(prod_x, prod_y, cfg->tau_int)) {
            curl_fail = true;
        }
    }

    bool immediate_fault = in->ext_kill_in || corrupt || cfg_bad || poison || area_fail;
    bool tick_ok = (in->seq_tick > r->last_tick_q);
    bool l01_auth = l01_rise && (in->l01_token == MAXW_L01_MAGIC) && tick_ok && (!immediate_fault);

    if (immediate_fault) {
        r->kill_latched_q = true;
        r->state_q = MAXW_GATE_KILL;
        r->reason_q = (in->ext_kill_in || corrupt) ? MAXW_RSN_EXT_OR_STATE
                      : ((cfg_bad || poison) ? MAXW_RSN_CFG_OR_POISON : MAXW_RSN_ZERO_AREA);
    } else if (r->kill_latched_q || r->trap_latched_q) {
        bool was_kill = r->kill_latched_q;
        if (l01_auth && !in->eval_valid) {
            r->kill_latched_q  = false;
            r->trap_latched_q  = false;
            r->boot_verified_q = false;
            r->curl_streak_q   = 0u;
            r->last_tick_q     = in->seq_tick;
            r->state_q         = MAXW_GATE_HOLD;
            r->reason_q        = MAXW_RSN_L01_CLEARED;
        } else {
            r->state_q  = was_kill ? MAXW_GATE_KILL : MAXW_GATE_TRAP;
            r->reason_q = was_kill ? MAXW_RSN_KILL_LATCHED : MAXW_RSN_TRAP_LATCHED;
        }
    } else if (!in->eval_valid) {
        r->state_q  = MAXW_GATE_HOLD;
        r->reason_q = MAXW_RSN_IDLE_HOLD;
    } else if (!tick_ok) {
        r->trap_latched_q = true;
        r->state_q        = MAXW_GATE_TRAP;
        r->reason_q       = MAXW_RSN_TICK_REPLAY;
    } else if (curl_fail) {
        uint8_t next_s = (r->curl_streak_q == 255u) ? 255u : (uint8_t)(r->curl_streak_q + 1u);
        r->curl_streak_q = next_s;
        r->last_tick_q   = in->seq_tick;
        if (next_s >= cfg->curl_trap_limit) {
            r->trap_latched_q = true;
            r->state_q        = MAXW_GATE_TRAP;
            r->reason_q       = MAXW_RSN_VORTEX_TRAP;
        } else {
            r->state_q  = MAXW_GATE_HOLD;
            r->reason_q = MAXW_RSN_CURL_HOLD;
        }
    } else if (max_f < (uint32_t)cfg->f_min_active) {
        /* Dodt felt {0,0,0,0} bevarer curl_streak_q uendret (ingen hvitvasking!) */
        r->last_tick_q = in->seq_tick;
        r->state_q     = MAXW_GATE_HOLD;
        r->reason_q    = MAXW_RSN_DEAD_FIELD;
    } else {
        r->curl_streak_q = 0u;
        r->last_tick_q   = in->seq_tick;
        if (!r->boot_verified_q) {
            r->boot_verified_q = true;
            r->state_q         = MAXW_GATE_HOLD;
            r->reason_q        = MAXW_RSN_BOOT_CAL_OK;
        } else if (in->wit_id == 0u || in->cand_id == 0u || in->wit_id == in->cand_id) {
            r->state_q  = MAXW_GATE_HOLD;
            r->reason_q = MAXW_RSN_NO_WITNESS;
        } else {
            r->state_q  = MAXW_GATE_OPEN;
            r->reason_q = MAXW_RSN_OPEN_EXACT;
            if (r->commit_count_q < 0xFFFFu) {
                r->commit_count_q = (uint16_t)(r->commit_count_q + 1u);
            }
        }
    }

    r->l01_s1_q   = next_s1;
    r->l01_s2_q   = next_s2;
    r->l01_prev_q = next_prev;

    bool is_kill_comb = immediate_fault || r->kill_latched_q || (r->state_q == MAXW_GATE_KILL);
    bool live_ok = (r->state_q == MAXW_GATE_OPEN) && (!is_kill_comb) &&
                   maxwell_state_valid(r->state_q);
    out.state_out      = r->state_q;
    out.reason_out     = r->reason_q;
    out.actuate_5v     = live_ok;
    out.voltage_mv_out = live_ok ? 5000u : 0u;
    out.kill_latched   = r->kill_latched_q;
    out.trap_latched   = r->trap_latched_q;
    out.boot_verified  = r->boot_verified_q;
    out.curl_streak    = r->curl_streak_q;
    out.commit_count   = r->commit_count_q;
    return out;
}

#endif /* MAXWELL_PLAQUETTE_SLUICE_H */
