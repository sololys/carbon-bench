#ifndef RADIAL_LIFO_SLUICE_H
#define RADIAL_LIFO_SLUICE_H

/* ============================================================================
 * CARBON 142 — radial_lifo_sluice.h
 * 1-Kanals Palindromisk LIFO + 4-Slags Klokke-som-Koordinat Radialt Fasespeil
 * Stabeldybde M <= 24 skall (inkl. j >= 16), kun usignert venstreskift i C11,
 * 0-syklus kombinatorisk kutt ved immediate_fault, partallsnodesjekk (0, 2)
 * og karantene (TRAP) ved ufullfort sveip til OP_IDLE.
 * ============================================================================ */

#include <stdbool.h>
#include <stdint.h>

#include "radial_shell_sluice.h"

#define LIFO_MAX_SHELLS  24u

#define LIFO_OP_IDLE     0u
#define LIFO_OP_PUSH_IN  1u
#define LIFO_OP_HINGE    2u
#define LIFO_OP_POP_OUT  3u

typedef struct {
    bool     ext_kill_in;
    bool     l01_key_raw;
    uint32_t l01_token;
    uint8_t  op_mode;
    uint8_t  phase_tag_in;
    uint32_t seq_tick;
    int64_t  theta_sample;
    uint32_t cand_id;
    uint32_t wit_id;
} radial_lifo_in_t;

typedef struct {
    int64_t  c0_bound;
    int64_t  pi_tol;
    int64_t  f_min_peak;
} radial_lifo_cfg_t;

typedef struct {
    int64_t  stack_mem[LIFO_MAX_SHELLS];
    uint8_t  sp_q;
    uint8_t  hinge_depth_q;
    bool     hinge_locked_q;
    bool     peak_seen_q;
    uint8_t  phase_expect_q;
    uint8_t  state_q;
    uint8_t  reason_q;
    bool     kill_latched_q;
    bool     trap_latched_q;
    bool     boot_verified_q;
    uint16_t commit_count_q;
    uint32_t last_tick_q;
    bool     l01_s1_q;
    bool     l01_s2_q;
    bool     l01_prev_q;
} radial_lifo_regs_t;

typedef struct {
    uint8_t  state_out;
    uint8_t  reason_out;
    bool     actuate_5v;
    uint16_t voltage_mv_out;
    uint8_t  sp_out;
    bool     kill_latched;
    bool     trap_latched;
    uint16_t commit_count;
} radial_lifo_out_t;

static inline void radial_lifo_por_init(radial_lifo_regs_t *r) {
    if (!r) {
        return;
    }
    for (uint32_t i = 0u; i < LIFO_MAX_SHELLS; ++i) {
        r->stack_mem[i] = 0;
    }
    r->sp_q            = 0u;
    r->hinge_depth_q   = 0u;
    r->hinge_locked_q  = false;
    r->peak_seen_q     = false;
    r->phase_expect_q  = 0u;
    r->state_q         = SHELL_GATE_HOLD;
    r->reason_q        = SHELL_RSN_BOOT_HOLD;
    r->kill_latched_q  = false;
    r->trap_latched_q  = false;
    r->boot_verified_q = false;
    r->commit_count_q  = 0u;
    r->last_tick_q     = 0u;
    r->l01_s1_q        = false;
    r->l01_s2_q        = false;
    r->l01_prev_q      = false;
}

static inline bool radial_lifo_shift_safe(int64_t v, uint8_t j_shell, int64_t *shifted_out) {
    if (radial_shell_is_poison(v) || j_shell == 0u || j_shell > 31u) {
        return false;
    }
    uint8_t s = (uint8_t)(j_shell * 2u);
    uint64_t uv = (uint64_t)v;
    uint64_t sh_u = uv << s;
    if (sh_u == SHELL_POISON_I64_BITS) {
        return false;
    }
    uint64_t sign_fill = ((sh_u >> 63) != 0u) ? (UINT64_MAX << (64u - s)) : 0ULL;
    uint64_t roundtrip_u = (sh_u >> s) | sign_fill;
    if (roundtrip_u != uv) {
        return false;
    }
    *shifted_out = radial_shell_u64_to_i64(sh_u);
    return true;
}

static inline radial_lifo_out_t radial_lifo_step(
    radial_lifo_regs_t *r,
    const radial_lifo_in_t *in,
    const radial_lifo_cfg_t *cfg
) {
    radial_lifo_out_t out = {SHELL_GATE_KILL, SHELL_RSN_CFG_OR_POISON, false, 0u, 0u, true, false, 0u};
    if (!r || !in || !cfg) {
        return out;
    }

    bool l01_rise = r->l01_s2_q && (!r->l01_prev_q);
    bool next_s1 = in->l01_key_raw;
    bool next_s2 = r->l01_s1_q;
    bool next_prev = r->l01_s2_q;

    bool active_op = (in->op_mode != LIFO_OP_IDLE);
    bool corrupt = !radial_shell_state_valid(r->state_q) || (in->op_mode > LIFO_OP_POP_OUT);
    bool cfg_poison = radial_shell_is_poison(cfg->c0_bound) ||
                      radial_shell_is_poison(cfg->pi_tol) ||
                      radial_shell_is_poison(cfg->f_min_peak);
    bool cfg_bad = cfg_poison || (cfg->c0_bound <= 0) || (cfg->pi_tol < 0) ||
                   (cfg->f_min_peak <= 0) || (cfg->pi_tol >= cfg->f_min_peak);
    bool poison = radial_shell_is_poison(in->theta_sample);

    uint64_t sample_mag = (!poison) ? radial_shell_abs_nonpoison(in->theta_sample) : 0u;
    bool bound_exceed = (!cfg_bad) && (!poison) && (sample_mag > (uint64_t)cfg->c0_bound);
    bool stack_ovf = (in->op_mode == LIFO_OP_PUSH_IN) && (r->sp_q >= LIFO_MAX_SHELLS);

    uint8_t j_shell = (r->hinge_depth_q >= r->sp_q && r->sp_q > 0u)
                          ? (uint8_t)((r->hinge_depth_q - r->sp_q) + 1u)
                          : 1u;
    int64_t theta_ut_shifted = 0;
    bool pop_shift_ovf = false;
    if (in->op_mode == LIFO_OP_POP_OUT && r->hinge_locked_q && r->sp_q > 0u && !poison && !cfg_bad) {
        if (!radial_lifo_shift_safe(in->theta_sample, j_shell, &theta_ut_shifted)) {
            pop_shift_ovf = true;
        } else if (radial_shell_abs_nonpoison(theta_ut_shifted) > (uint64_t)cfg->c0_bound) {
            pop_shift_ovf = true;
        }
    }

    bool immediate_fault = in->ext_kill_in || corrupt || cfg_bad || poison ||
                           bound_exceed || stack_ovf || pop_shift_ovf;
    bool tick_ok = (in->seq_tick > r->last_tick_q);
    bool l01_auth = l01_rise && (in->l01_token == SHELL_L01_MAGIC) && tick_ok && (!immediate_fault);

    if (immediate_fault) {
        r->kill_latched_q = true;
        r->state_q = SHELL_GATE_KILL;
        r->reason_q = (in->ext_kill_in || corrupt) ? SHELL_RSN_EXT_OR_CORRUPT
                      : ((cfg_bad || poison) ? SHELL_RSN_CFG_OR_POISON : SHELL_RSN_FLOOR_OR_SCALE);
    } else if (r->kill_latched_q || r->trap_latched_q) {
        bool was_kill = r->kill_latched_q;
        if (l01_auth && !active_op) {
            r->kill_latched_q  = false;
            r->trap_latched_q  = false;
            r->boot_verified_q = false;
            r->sp_q            = 0u;
            r->hinge_depth_q   = 0u;
            r->hinge_locked_q  = false;
            r->peak_seen_q     = false;
            r->phase_expect_q  = 0u;
            r->last_tick_q     = in->seq_tick;
            r->state_q         = SHELL_GATE_HOLD;
            r->reason_q        = SHELL_RSN_L01_CLEARED;
        } else {
            r->state_q  = was_kill ? SHELL_GATE_KILL : SHELL_GATE_TRAP;
            r->reason_q = was_kill ? SHELL_RSN_KILL_LATCHED : SHELL_RSN_TRAP_LATCHED;
        }
    } else if (!active_op) {
        if (r->sp_q != 0u || r->hinge_locked_q) {
            /* Ufullfort skanning avbrutt til IDLE -> karantene i TRAP og nullstill stakkpekere */
            r->sp_q           = 0u;
            r->hinge_depth_q  = 0u;
            r->hinge_locked_q = false;
            r->peak_seen_q    = false;
            r->phase_expect_q = 0u;
            r->trap_latched_q = true;
            r->state_q        = SHELL_GATE_TRAP;
            r->reason_q       = SHELL_RSN_ASYM_TRAP;
        } else {
            r->state_q  = SHELL_GATE_HOLD;
            r->reason_q = SHELL_RSN_IDLE_HOLD;
        }
    } else if (!tick_ok || ((in->phase_tag_in & 3u) != (r->phase_expect_q & 3u))) {
        r->trap_latched_q = true;
        r->state_q        = SHELL_GATE_TRAP;
        r->reason_q       = SHELL_RSN_TICK_REPLAY;
    } else if (in->op_mode == LIFO_OP_PUSH_IN) {
        bool even_node_bad = ((in->phase_tag_in & 1u) == 0u) && (sample_mag > (uint64_t)cfg->pi_tol);
        if (r->hinge_locked_q || even_node_bad) {
            r->trap_latched_q = true;
            r->state_q        = SHELL_GATE_TRAP;
            r->reason_q       = SHELL_RSN_ASYM_TRAP;
        } else {
            r->stack_mem[r->sp_q] = in->theta_sample;
            r->sp_q               = (uint8_t)(r->sp_q + 1u);
            r->phase_expect_q     = (uint8_t)((r->phase_expect_q + 1u) & 3u);
            r->last_tick_q        = in->seq_tick;
            if (sample_mag >= (uint64_t)cfg->f_min_peak) {
                r->peak_seen_q = true;
            }
            r->state_q  = SHELL_GATE_HOLD;
            r->reason_q = SHELL_RSN_IDLE_HOLD;
        }
    } else if (in->op_mode == LIFO_OP_HINGE) {
        if (r->sp_q == 0u || r->hinge_locked_q || sample_mag > (uint64_t)cfg->pi_tol) {
            r->trap_latched_q = true;
            r->state_q        = SHELL_GATE_TRAP;
            r->reason_q       = SHELL_RSN_ASYM_TRAP;
        } else {
            r->hinge_locked_q = true;
            r->hinge_depth_q  = r->sp_q;
            r->phase_expect_q = (uint8_t)((r->phase_expect_q + 1u) & 3u);
            r->last_tick_q    = in->seq_tick;
            r->state_q        = SHELL_GATE_HOLD;
            r->reason_q       = SHELL_RSN_IDLE_HOLD;
        }
    } else {
        if (!r->hinge_locked_q || r->sp_q == 0u) {
            r->trap_latched_q = true;
            r->state_q        = SHELL_GATE_TRAP;
            r->reason_q       = SHELL_RSN_ASYM_TRAP;
        } else {
            uint8_t top_idx = (uint8_t)(r->sp_q - 1u);
            int64_t theta_inn = r->stack_mem[top_idx];
            r->sp_q           = top_idx;
            r->phase_expect_q = (uint8_t)((r->phase_expect_q + 1u) & 3u);
            r->last_tick_q    = in->seq_tick;

            if (!radial_shell_sum_within_tol(theta_ut_shifted, theta_inn, cfg->pi_tol)) {
                r->trap_latched_q = true;
                r->state_q        = SHELL_GATE_TRAP;
                r->reason_q       = SHELL_RSN_ASYM_TRAP;
            } else if (top_idx > 0u) {
                r->state_q  = SHELL_GATE_HOLD;
                r->reason_q = SHELL_RSN_IDLE_HOLD;
            } else {
                bool had_peak = r->peak_seen_q;
                r->hinge_locked_q = false;
                r->hinge_depth_q  = 0u;
                r->peak_seen_q    = false;
                r->phase_expect_q = 0u;

                if (!had_peak) {
                    r->state_q  = SHELL_GATE_HOLD;
                    r->reason_q = SHELL_RSN_DEAD_SENSOR;
                } else if (!r->boot_verified_q) {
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
    out.sp_out         = r->sp_q;
    out.kill_latched   = r->kill_latched_q;
    out.trap_latched   = r->trap_latched_q;
    out.commit_count   = r->commit_count_q;
    return out;
}

#endif /* RADIAL_LIFO_SLUICE_H */
