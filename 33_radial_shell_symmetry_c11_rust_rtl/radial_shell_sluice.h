#ifndef RADIAL_SHELL_SLUICE_H
#define RADIAL_SHELL_SLUICE_H

/* ============================================================================
 * CARBON 142 — radial_shell_sluice.h
 * Herdet 3D Radialt Fasespeil & Skallsymmetri-sluse (ISO C11, 0 float, 0 __int128)
 *
 * Seks laaste sluselover:
 *   1. Kun usignert venstreskift (uint64_t << shift_bits) + eksakt toerkomplement
 *   2. 0-syklus kombinatorisk kutt pa alle utganger ved immediate_fault
 *   3. Ubetinget trip-free L01-reset (ext_kill_in, INT64_MIN, cfg_bad og xi-gulv
 *      blokkerer reset selv ved eval_valid == 0; retur alltid til oppstarts-HOLD)
 *   4. Klebrig TRAP + dod-sensor {0,0,0} hvitvasker aldri asym_streak
 *   5. Durable-First WAL (fsync < RAM < ACK, se radial_shell_wal.h)
 *   6. 5-veis XOR == 0 over INT64_MIN, INT64_MAX, -INT64_MAX, {0,0,0} og wraparound
 * ============================================================================ */

#include <stdbool.h>
#include <stdint.h>

#define SHELL_GATE_KILL  ((uint8_t)0x00u)
#define SHELL_GATE_HOLD  ((uint8_t)0x3Cu)
#define SHELL_GATE_TRAP  ((uint8_t)0x5Au)
#define SHELL_GATE_OPEN  ((uint8_t)0xA5u)

#define SHELL_RSN_BOOT_HOLD      ((uint8_t)0x00u)
#define SHELL_RSN_OPEN_VERIFIED  ((uint8_t)0x01u)
#define SHELL_RSN_L01_CLEARED    ((uint8_t)0x02u)
#define SHELL_RSN_IDLE_HOLD      ((uint8_t)0x03u)
#define SHELL_RSN_DEAD_SENSOR    ((uint8_t)0x04u)
#define SHELL_RSN_BOOT_CAL_OK    ((uint8_t)0x05u)
#define SHELL_RSN_NO_WITNESS     ((uint8_t)0x06u)
#define SHELL_RSN_ASYM_HOLD      ((uint8_t)0x07u)
#define SHELL_RSN_ASYM_TRAP      ((uint8_t)0x08u)
#define SHELL_RSN_TICK_REPLAY    ((uint8_t)0x09u)
#define SHELL_RSN_TRAP_LATCHED   ((uint8_t)0x0Au)
#define SHELL_RSN_KILL_LATCHED   ((uint8_t)0x0Bu)
#define SHELL_RSN_EXT_OR_CORRUPT ((uint8_t)0x0Cu)
#define SHELL_RSN_CFG_OR_POISON  ((uint8_t)0x0Du)
#define SHELL_RSN_FLOOR_OR_SCALE ((uint8_t)0x0Eu)

#define SHELL_L01_MAGIC          ((uint32_t)0x52414435u) /* "RAD5" */
#define SHELL_POISON_I64_BITS    ((uint64_t)0x8000000000000000ULL)
#define SHELL_MAX_I64_BITS       ((uint64_t)0x7FFFFFFFFFFFFFFFULL)

typedef struct {
    bool     ext_kill_in;
    bool     l01_key_raw;
    uint32_t l01_token;
    bool     eval_valid;
    uint32_t seq_tick;
    int64_t  xi;
    int64_t  f_pos[3];
    int64_t  f_neg[3];
    uint32_t cand_id;
    uint32_t wit_id;
} radial_shell_in_t;

typedef struct {
    int64_t  xi_min;
    int64_t  xi_max;
    int64_t  pi_tol;
    int64_t  f_min_active;
    uint8_t  radial_shift_k;  /* 0..31 -> skalerer ytre f_pos med 4^k = << (2*k), inkl. j >= 16 */
    uint8_t  asym_trap_limit; /* 1..255 -> antall skjeve rammer for TRAP (0x5A) */
} radial_shell_cfg_t;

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
} radial_shell_regs_t;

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
} radial_shell_out_t;

static inline void radial_shell_por_init(radial_shell_regs_t *r) {
    if (!r) {
        return;
    }
    r->state_q         = SHELL_GATE_HOLD;
    r->reason_q        = SHELL_RSN_BOOT_HOLD;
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

static inline bool radial_shell_state_valid(uint8_t st) {
    return (st == SHELL_GATE_KILL) || (st == SHELL_GATE_HOLD) ||
           (st == SHELL_GATE_TRAP) || (st == SHELL_GATE_OPEN);
}

static inline bool radial_shell_is_poison(int64_t v) {
    return ((uint64_t)v == SHELL_POISON_I64_BITS);
}

static inline uint64_t radial_shell_abs_nonpoison(int64_t v) {
    uint64_t u = (uint64_t)v;
    return (v < 0) ? (0ULL - u) : u;
}

/* Eksakt, UB-fri konvertering fra uint64_t til toerkomplement int64_t i ISO C11 */
static inline int64_t radial_shell_u64_to_i64(uint64_t u) {
    return (u <= SHELL_MAX_I64_BITS) ? (int64_t)u : (-1 - (int64_t)(~u));
}

/* Eksakt 65-bits |a + b| <= tol uten GNU __int128 eller signert C-overflyt */
static inline bool radial_shell_sum_within_tol(int64_t a, int64_t b, int64_t tol) {
    uint64_t ua = (uint64_t)a;
    uint64_t ub = (uint64_t)b;
    uint64_t sum_lo = ua + ub;
    uint64_t same_sign_ovf = ((ua ^ ~ub) & (ua ^ sum_lo)) >> 63;
    if (same_sign_ovf != 0u || sum_lo == SHELL_POISON_I64_BITS) {
        return false;
    }
    int64_t pi = radial_shell_u64_to_i64(sum_lo);
    return (pi <= tol) && (pi >= -tol);
}

static inline radial_shell_out_t radial_shell_step(
    radial_shell_regs_t *r,
    const radial_shell_in_t *in,
    const radial_shell_cfg_t *cfg
) {
    radial_shell_out_t out = {
        SHELL_GATE_KILL, SHELL_RSN_CFG_OR_POISON, false, 0u, true, false, false, 0u, 0u
    };
    if (!r || !in || !cfg) {
        return out;
    }

    bool l01_rise = r->l01_s2_q && (!r->l01_prev_q);
    bool next_s1 = in->l01_key_raw;
    bool next_s2 = r->l01_s1_q;
    bool next_prev = r->l01_s2_q;

    bool corrupt_state = !radial_shell_state_valid(r->state_q);
    bool cfg_poison = radial_shell_is_poison(cfg->xi_min) ||
                      radial_shell_is_poison(cfg->xi_max) ||
                      radial_shell_is_poison(cfg->pi_tol) ||
                      radial_shell_is_poison(cfg->f_min_active);
    bool cfg_bad = cfg_poison || (cfg->xi_min <= 0) || (cfg->xi_max < cfg->xi_min) ||
                   (cfg->pi_tol < 0) || (cfg->f_min_active <= 0) ||
                   (cfg->pi_tol >= cfg->f_min_active) ||
                   (cfg->radial_shift_k > 31u) || (cfg->asym_trap_limit == 0u);

    bool poison_hit = radial_shell_is_poison(in->xi);
    for (int j = 0; j < 3; ++j) {
        if (radial_shell_is_poison(in->f_pos[j]) || radial_shell_is_poison(in->f_neg[j])) {
            poison_hit = true;
        }
    }

    uint8_t shift_bits = (uint8_t)((cfg->radial_shift_k <= 31u) ? (cfg->radial_shift_k * 2u) : 0u);
    uint64_t scale_cap = SHELL_MAX_I64_BITS >> shift_bits;
    bool scale_ovf = false;
    int64_t f_pos_scaled[3] = {0, 0, 0};
    uint64_t max_mag = 0u;

    if (!poison_hit && !cfg_bad) {
        for (int j = 0; j < 3; ++j) {
            uint64_t mag_p = radial_shell_abs_nonpoison(in->f_pos[j]);
            uint64_t mag_n = radial_shell_abs_nonpoison(in->f_neg[j]);
            if (mag_p > scale_cap) {
                scale_ovf = true;
            } else {
                uint64_t raw_u = (uint64_t)in->f_pos[j];
                uint64_t shifted_u = raw_u << shift_bits;
                f_pos_scaled[j] = radial_shell_u64_to_i64(shifted_u);
                uint64_t mag_ps = mag_p << shift_bits;
                if (mag_ps > max_mag) {
                    max_mag = mag_ps;
                }
            }
            if (mag_n > max_mag) {
                max_mag = mag_n;
            }
        }
    }

    /* Ubetinget immediate_fault: aktiv fysisk feil / gift / gulvbrudd kutter alltid < 1 syklus
     * og blokkerer enhver L01-reset selv ved eval_valid == 0 (trip-free KILL > RESET). */
    bool floor_fail = (!cfg_bad && !poison_hit) &&
                      ((in->xi < cfg->xi_min) || (in->xi > cfg->xi_max) || scale_ovf);
    bool immediate_fault = in->ext_kill_in || corrupt_state || cfg_bad || poison_hit || floor_fail;

    bool sym_fail = false;
    if (in->eval_valid && !immediate_fault) {
        for (int j = 0; j < 3; ++j) {
            if (!radial_shell_sum_within_tol(f_pos_scaled[j], in->f_neg[j], cfg->pi_tol)) {
                sym_fail = true;
            }
        }
    }

    bool tick_ok = (in->seq_tick > r->last_tick_q);
    bool l01_auth = l01_rise && (in->l01_token == SHELL_L01_MAGIC) && tick_ok && (!immediate_fault);

    if (immediate_fault) {
        r->kill_latched_q = true;
        r->state_q = SHELL_GATE_KILL;
        if (in->ext_kill_in || corrupt_state) {
            r->reason_q = SHELL_RSN_EXT_OR_CORRUPT;
        } else if (cfg_bad || poison_hit) {
            r->reason_q = SHELL_RSN_CFG_OR_POISON;
        } else {
            r->reason_q = SHELL_RSN_FLOOR_OR_SCALE;
        }
    } else if (r->kill_latched_q || r->trap_latched_q) {
        bool was_kill = r->kill_latched_q;
        if (l01_auth && !in->eval_valid) {
            r->kill_latched_q  = false;
            r->trap_latched_q  = false;
            r->boot_verified_q = false;
            r->asym_streak_q   = 0u;
            r->last_tick_q     = in->seq_tick;
            r->state_q         = SHELL_GATE_HOLD;
            r->reason_q        = SHELL_RSN_L01_CLEARED;
        } else {
            r->state_q  = was_kill ? SHELL_GATE_KILL : SHELL_GATE_TRAP;
            r->reason_q = was_kill ? SHELL_RSN_KILL_LATCHED : SHELL_RSN_TRAP_LATCHED;
        }
    } else if (!in->eval_valid) {
        r->state_q  = SHELL_GATE_HOLD;
        r->reason_q = SHELL_RSN_IDLE_HOLD;
    } else if (!tick_ok) {
        r->trap_latched_q = true;
        r->state_q        = SHELL_GATE_TRAP;
        r->reason_q       = SHELL_RSN_TICK_REPLAY;
    } else if (sym_fail) {
        uint8_t next_s = (r->asym_streak_q == 255u) ? 255u : (uint8_t)(r->asym_streak_q + 1u);
        r->asym_streak_q = next_s;
        r->last_tick_q   = in->seq_tick;
        if (next_s >= cfg->asym_trap_limit) {
            r->trap_latched_q = true;
            r->state_q        = SHELL_GATE_TRAP;
            r->reason_q       = SHELL_RSN_ASYM_TRAP;
        } else {
            r->state_q  = SHELL_GATE_HOLD;
            r->reason_q = SHELL_RSN_ASYM_HOLD;
        }
    } else if (max_mag < (uint64_t)cfg->f_min_active) {
        /* Dod sensor {0, 0, 0} bevarer asym_streak_q uendret (ingen hvitvasking mot TRAP!) */
        r->last_tick_q = in->seq_tick;
        r->state_q     = SHELL_GATE_HOLD;
        r->reason_q    = SHELL_RSN_DEAD_SENSOR;
    } else {
        r->asym_streak_q = 0u;
        r->last_tick_q   = in->seq_tick;
        if (!r->boot_verified_q) {
            r->boot_verified_q = true;
            r->state_q         = SHELL_GATE_HOLD;
            r->reason_q        = SHELL_RSN_BOOT_CAL_OK;
        } else if (in->wit_id == 0u || in->cand_id == 0u || in->wit_id == in->cand_id) {
            r->state_q  = SHELL_GATE_HOLD;
            r->reason_q = SHELL_RSN_NO_WITNESS;
        } else {
            r->state_q  = SHELL_GATE_OPEN;
            r->reason_q = SHELL_RSN_OPEN_VERIFIED;
            if (r->commit_count_q < 0xFFFFu) {
                r->commit_count_q = (uint16_t)(r->commit_count_q + 1u);
            }
        }
    }

    r->l01_s1_q   = next_s1;
    r->l01_s2_q   = next_s2;
    r->l01_prev_q = next_prev;

    bool is_kill_comb = immediate_fault || r->kill_latched_q || (r->state_q == SHELL_GATE_KILL);
    bool live_ok = (r->state_q == SHELL_GATE_OPEN) && (!is_kill_comb) &&
                   radial_shell_state_valid(r->state_q);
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

#endif /* RADIAL_SHELL_SLUICE_H */
