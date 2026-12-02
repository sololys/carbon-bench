/*
 * kora_uwb_cir_chain_gate_ref.c
 *
 * Cycle-exact ISO C11 (0-float, strict -pedantic, UBSan+ASan clean) reference
 * model for kora_uwb_cir_chain_gate.sv (Row 535, v1.1):
 *   - Discrete 4-link state chain x_0 -> x_1 -> x_2 -> x_3 -> x_4 = C
 *     with 4 <= popcount32(x_i ^ x_{i-1}) <= 16, bijective 3xKeccak-chi5+Feistel
 *     local transition law, DW3000 15.65 ps causal-diamond check, 128-cycle
 *     inter-step watchdog (-> TRAP 0x5A), and shortcut x_0 -> C -> KILL (0x00).
 *   - Time-multiplexed 6x SB_MAC16 pipeline (pipe_step 0..9) over M = 16 signed
 *     16-bit CIR taps with 37-bit signed P_re/P_im, 36-bit unsigned E_h,
 *     Anti-Rosetta Cauchy-Schwarz upper-bound guard (|P_re|^2 + |P_im|^2 > E_h*E_ref
 *     -> KILL 0x00), and exact 80-bit unsigned cross-multiplied room lock:
 *       ((|P_re|^2 + |P_im|^2) << 8) >= p * (E_h * E_ref)
 *     plus E_min <= E_h <= E_max saturation/cable guard (-> TRAP 0x5A).
 *   - Sequential MB85RS64V SPI-FRAM commit gate: rejects stuck-high
 *     wal_commit_done == 1 at arming (-> KILL 0x00) and requires rising edge
 *     in S_WAIT_WAL before asserting GATE_OPEN 0xA5.
 *
 * Epistemic boundary: INSPIRED_BY != IMPLEMENTS != PROVES.
 */

#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define GATE_KILL 0x00u
#define GATE_HOLD 0x3Cu
#define GATE_TRAP 0x5Au
#define GATE_OPEN 0xA5u

#define S_IDLE         0u
#define S_CHAIN        1u
#define S_CIR_TAPS     2u
#define S_CAUCHY_PIPE  3u
#define S_WAIT_WAL     4u
#define S_OPEN_ACTIVE  5u
#define S_TRAP_LATCHED 6u
#define S_KILL_LATCHED 7u

#define L01_MAGIC             0x5249534Fu
#define MAX_CHAIN_WAIT_CYCLES 128u
#define MAX_TAP_WAIT_CYCLES   64u
#define MAX_WAL_WAIT_CYCLES   240u
#define MAX_OPEN_LEASE_CYCLES 64u

typedef struct {
    uint64_t lo;
    uint16_t hi;
} u80_t;

static u80_t u80_zero(void) {
    u80_t z = {0u, 0u};
    return z;
}

static u80_t u80_from_u64(uint64_t v) {
    u80_t r;
    r.lo = v;
    r.hi = 0u;
    return r;
}

static u80_t u80_shl(u80_t a, unsigned int sh) {
    u80_t r = {0u, 0u};
    if (sh == 0u) {
        return a;
    }
    if (sh < 64u) {
        r.lo = a.lo << sh;
        r.hi = (uint16_t)(((uint64_t)a.hi << sh) | (a.lo >> (64u - sh)));
    } else if (sh < 80u) {
        r.lo = 0u;
        r.hi = (uint16_t)(a.lo << (sh - 64u));
    }
    return r;
}

static u80_t u80_add(u80_t a, u80_t b) {
    u80_t r;
    r.lo = a.lo + b.lo;
    uint16_t carry = (r.lo < a.lo) ? 1u : 0u;
    r.hi = (uint16_t)(a.hi + b.hi + carry);
    return r;
}

static bool u80_ge(u80_t a, u80_t b) {
    if (a.hi != b.hi) {
        return a.hi > b.hi;
    }
    return a.lo >= b.lo;
}

static bool u80_gt(u80_t a, u80_t b) {
    if (a.hi != b.hi) {
        return a.hi > b.hi;
    }
    return a.lo > b.lo;
}

static uint8_t chi5_lane(uint8_t v) {
    uint8_t b0 = (uint8_t)(((v >> 0u) & 1u) ^ (((~(v >> 1u)) & 1u) & ((v >> 2u) & 1u)));
    uint8_t b1 = (uint8_t)(((v >> 1u) & 1u) ^ (((~(v >> 2u)) & 1u) & ((v >> 3u) & 1u)));
    uint8_t b2 = (uint8_t)(((v >> 2u) & 1u) ^ (((~(v >> 3u)) & 1u) & ((v >> 4u) & 1u)));
    uint8_t b3 = (uint8_t)(((v >> 3u) & 1u) ^ (((~(v >> 4u)) & 1u) & ((v >> 0u) & 1u)));
    uint8_t b4 = (uint8_t)(((v >> 4u) & 1u) ^ (((~(v >> 0u)) & 1u) & ((v >> 1u) & 1u)));
    return (uint8_t)(b0 | (b1 << 1u) | (b2 << 2u) | (b3 << 3u) | (b4 << 4u));
}

static uint16_t chi16_bij(uint16_t u) {
    uint8_t l0 = chi5_lane((uint8_t)(u & 0x1Fu));
    uint8_t l1 = chi5_lane((uint8_t)((u >> 5u) & 0x1Fu));
    uint8_t l2 = chi5_lane((uint8_t)((u >> 10u) & 0x1Fu));
    uint16_t b15 = (uint16_t)(((u >> 15u) & 1u) ^ (((~l0) & 1u) & (l1 & 1u)));
    return (uint16_t)((uint16_t)l0 | ((uint16_t)l1 << 5u) | ((uint16_t)l2 << 10u) | (b15 << 15u));
}

static uint8_t popcount32_u(uint32_t d) {
    uint8_t c = 0u;
    for (unsigned int i = 0u; i < 32u; ++i) {
        c = (uint8_t)(c + ((d >> i) & 1u));
    }
    return c;
}

static int64_t sext37(int64_t v) {
    uint64_t u = (uint64_t)v & 0x1FFFFFFFFFULL;
    if ((u & (1ULL << 36u)) != 0ULL) {
        return (int64_t)(u | ~0x1FFFFFFFFFULL);
    }
    return (int64_t)u;
}

static uint64_t abs_pre36(int64_t v37) {
    uint64_t u37 = (uint64_t)v37 & 0x1FFFFFFFFFULL;
    if ((u37 & (1ULL << 36u)) != 0ULL) {
        u37 = (0ULL - u37) & 0x1FFFFFFFFFULL;
    }
    return u37 & 0xFFFFFFFFFULL;
}

static u80_t mask72(u80_t x) {
    x.hi = (uint16_t)(x.hi & 0x00FFu);
    return x;
}

static u80_t sq_even_from_rp(const int32_t r[6]) {
    u80_t u0 = u80_from_u64((uint64_t)((uint32_t)r[0] & 0xFFFFFFu));
    u80_t u2 = u80_from_u64((uint64_t)((uint32_t)r[2] & 0xFFFFFFu));
    u80_t u5 = u80_from_u64((uint64_t)((uint32_t)r[5] & 0xFFFFFFu));
    return mask72(u80_add(u80_add(u0, u80_shl(u2, 24u)), u80_shl(u5, 48u)));
}

static u80_t sq_odd_from_rp(const int32_t r[6]) {
    u80_t u1 = u80_from_u64((uint64_t)((uint32_t)r[1] & 0xFFFFFFu));
    u80_t u3 = u80_from_u64((uint64_t)((uint32_t)r[3] & 0xFFFFFFu));
    u80_t u4 = u80_from_u64((uint64_t)((uint32_t)r[4] & 0xFFFFFFu));
    u80_t cat_odd = u80_add(u80_shl(u1, 13u), u80_shl(u4, 37u));
    return mask72(u80_add(cat_odd, u80_shl(u3, 25u)));
}

static u80_t scale80_disjoint(const int32_t r[6]) {
    u80_t acc = u80_zero();
    for (unsigned int j = 0u; j < 6u; ++j) {
        u80_t term = u80_from_u64((uint64_t)((uint32_t)r[j] & 0xFFFFFu));
        acc = u80_add(acc, u80_shl(term, 12u * j));
    }
    return acc;
}

static uint16_t limb12_of_u80(u80_t x, unsigned int j) {
    unsigned int sh = 12u * j;
    if (sh == 0u) {
        return (uint16_t)(x.lo & 0xFFFu);
    }
    if (sh < 64u) {
        uint64_t v = (x.lo >> sh) | ((uint64_t)x.hi << (64u - sh));
        return (uint16_t)(v & 0xFFFu);
    }
    return (uint16_t)((x.hi >> (sh - 64u)) & 0xFFFu);
}

typedef struct {
    uint8_t  verdict;
    uint8_t  fsm_state;
    uint8_t  chain_idx;
    uint8_t  tap_idx;
    bool     wal_commit_req;
    bool     cauchy_pass;
    int64_t  p_re_out;
    int64_t  p_im_out;
    uint64_t e_h_out;
    u80_t    lhs_80_out;
    u80_t    rhs_80_out;
    uint16_t commit_epoch;
    uint8_t  trap_count;
    uint8_t  kill_count;

    uint32_t last_tick;
    bool     tick_seen;
    bool     prev_l01_reset;
    bool     prev_wal_done;
    uint32_t x_prev;
    uint32_t w_target_c;
    uint32_t w_dt_min;
    uint32_t w_dt_max;
    uint64_t w_e_ref;
    uint64_t w_e_min;
    uint64_t w_e_max;
    uint16_t w_rho_p;

    int16_t  w_ci, w_cq, w_ri, w_rq;
    bool     tap_d1, tap_d2;
    uint8_t  acc_cnt;
    uint8_t  pipe_step;
    uint8_t  wait_cnt;
    uint8_t  open_lease_cnt;

    uint64_t abs_pre_q;
    uint64_t abs_pim_q;
    u80_t    sq_even_72;
    u80_t    sq_odd_72;
    u80_t    sum_sq_72;
    u80_t    eh_eref_72;
    uint32_t cross_mid_25;
    uint32_t cross_hi_25;
    uint32_t cross_top_24;
    bool     super_unitary_q;
    bool     energy_ok_q;
    int32_t  r_p[6];
} gate_state_t;

typedef struct {
    bool     rst_n;
    bool     fram_cal_ready;
    bool     chain_arm_en;
    bool     chain_step_en;
    bool     cir_tap_valid;
    uint32_t tick;
    uint32_t x0_in;
    uint32_t target_c_in;
    uint32_t x_step_in;
    uint16_t step_witness_16;
    uint16_t w_ext_id_in;
    uint32_t uwb_dt_ticks;
    uint32_t dt_min_ticks_in;
    uint32_t dt_max_ticks_in;
    int16_t  cir_i;
    int16_t  cir_q;
    int16_t  ref_i;
    int16_t  ref_q;
    uint64_t e_ref_in;
    uint64_t e_min_in;
    uint64_t e_max_in;
    uint16_t rho_p_in;
    bool     wal_commit_done;
    bool     wal_io_error;
    bool     hw_line_active;
    bool     hw_fault_async;
    bool     l01_reset;
    uint32_t l01_token;
} cycle_in_t;

static void gate_reset(gate_state_t *s) {
    memset(s, 0, sizeof(*s));
    s->verdict = GATE_HOLD;
    s->fsm_state = S_IDLE;
}

static void compute_dsp_products(const gate_state_t *s, int32_t dsp_p[6]) {
    int16_t a[6] = {0, 0, 0, 0, 0, 0};
    int16_t b[6] = {0, 0, 0, 0, 0, 0};

    if (s->fsm_state == S_CIR_TAPS) {
        a[0] = s->w_ci; b[0] = s->w_ri;
        a[1] = s->w_cq; b[1] = s->w_rq;
        a[2] = s->w_cq; b[2] = s->w_ri;
        a[3] = s->w_ci; b[3] = s->w_rq;
        a[4] = s->w_ci; b[4] = s->w_ci;
        a[5] = s->w_cq; b[5] = s->w_cq;
    } else if (s->fsm_state == S_CAUCHY_PIPE) {
        int16_t pre_0 = (int16_t)(s->abs_pre_q & 0xFFFu);
        int16_t pre_1 = (int16_t)((s->abs_pre_q >> 12u) & 0xFFFu);
        int16_t pre_2 = (int16_t)((s->abs_pre_q >> 24u) & 0xFFFu);
        int16_t pim_0 = (int16_t)(s->abs_pim_q & 0xFFFu);
        int16_t pim_1 = (int16_t)((s->abs_pim_q >> 12u) & 0xFFFu);
        int16_t pim_2 = (int16_t)((s->abs_pim_q >> 24u) & 0xFFFu);
        int16_t eh_0  = (int16_t)(s->e_h_out & 0xFFFu);
        int16_t eh_1  = (int16_t)((s->e_h_out >> 12u) & 0xFFFu);
        int16_t eh_2  = (int16_t)((s->e_h_out >> 24u) & 0xFFFu);
        int16_t er_0  = (int16_t)(s->w_e_ref & 0xFFFu);
        int16_t er_1  = (int16_t)((s->w_e_ref >> 12u) & 0xFFFu);
        int16_t er_2  = (int16_t)((s->w_e_ref >> 24u) & 0xFFFu);

        switch (s->pipe_step) {
            case 1u:
                a[0] = pre_0; b[0] = pre_0;
                a[1] = pre_0; b[1] = pre_1;
                a[2] = pre_1; b[2] = pre_1;
                a[3] = pre_0; b[3] = pre_2;
                a[4] = pre_1; b[4] = pre_2;
                a[5] = pre_2; b[5] = pre_2;
                break;
            case 2u:
                a[0] = pim_0; b[0] = pim_0;
                a[1] = pim_0; b[1] = pim_1;
                a[2] = pim_1; b[2] = pim_1;
                a[3] = pim_0; b[3] = pim_2;
                a[4] = pim_1; b[4] = pim_2;
                a[5] = pim_2; b[5] = pim_2;
                break;
            case 3u:
                a[0] = eh_0; b[0] = er_0;
                a[1] = eh_0; b[1] = er_1;
                a[2] = eh_1; b[2] = er_0;
                a[3] = eh_0; b[3] = er_2;
                a[4] = eh_1; b[4] = er_1;
                a[5] = eh_2; b[5] = er_0;
                break;
            case 4u:
                a[0] = eh_1; b[0] = er_2;
                a[1] = eh_2; b[1] = er_1;
                a[2] = eh_2; b[2] = er_2;
                break;
            case 7u:
                for (unsigned int j = 0u; j < 6u; ++j) {
                    a[j] = (int16_t)limb12_of_u80(s->eh_eref_72, j);
                    b[j] = (int16_t)(s->w_rho_p & 0x1FFu);
                }
                break;
            default:
                break;
        }
    }

    for (unsigned int i = 0u; i < 6u; ++i) {
        dsp_p[i] = (int32_t)a[i] * (int32_t)b[i];
    }
}

static void gate_step(gate_state_t *s, const cycle_in_t *in) {
    if (!in->rst_n) {
        gate_state_t keep = *s;
        gate_reset(s);
        s->w_target_c      = keep.w_target_c;
        s->w_dt_min        = keep.w_dt_min;
        s->w_dt_max        = keep.w_dt_max;
        s->w_e_ref         = keep.w_e_ref;
        s->w_e_min         = keep.w_e_min;
        s->w_e_max         = keep.w_e_max;
        s->w_rho_p         = keep.w_rho_p;
        s->w_ci            = keep.w_ci;
        s->w_cq            = keep.w_cq;
        s->w_ri            = keep.w_ri;
        s->w_rq            = keep.w_rq;
        s->abs_pre_q       = keep.abs_pre_q;
        s->abs_pim_q       = keep.abs_pim_q;
        s->sq_even_72      = keep.sq_even_72;
        s->sq_odd_72       = keep.sq_odd_72;
        s->sum_sq_72       = keep.sum_sq_72;
        s->eh_eref_72      = keep.eh_eref_72;
        s->cross_mid_25    = keep.cross_mid_25;
        s->cross_hi_25     = keep.cross_hi_25;
        s->cross_top_24    = keep.cross_top_24;
        s->super_unitary_q = keep.super_unitary_q;
        s->energy_ok_q     = keep.energy_ok_q;
        for (int i = 0; i < 6; ++i) {
            s->r_p[i] = keep.r_p[i];
        }
        return;
    }

    gate_state_t cur = *s;
    int32_t dsp_p[6];
    compute_dsp_products(&cur, dsp_p);

    bool tick_ok         = (!cur.tick_seen) || (in->tick > cur.last_tick);
    bool rising_l01      = in->l01_reset && (!cur.prev_l01_reset);
    bool rising_wal_done = in->wal_commit_done && (!cur.prev_wal_done);
    bool welded_relay    = (cur.verdict != GATE_OPEN) && in->hw_line_active;
    bool active_flt      = in->hw_fault_async || welded_relay || in->wal_io_error;

    uint64_t e_ref36 = in->e_ref_in & 0xFFFFFFFFFULL;
    uint64_t e_min36 = in->e_min_in & 0xFFFFFFFFFULL;
    uint64_t e_max36 = in->e_max_in & 0xFFFFFFFFFULL;
    uint16_t rho9    = (uint16_t)(in->rho_p_in & 0x1FFu);

    bool bad_arm = (in->w_ext_id_in == 0u)
                || in->wal_commit_done
                || (in->x0_in == in->target_c_in)
                || (e_ref36 == 0ULL)
                || (e_min36 == 0ULL)
                || (e_max36 < e_min36)
                || (rho9 == 0u)
                || (rho9 > 256u)
                || (in->dt_min_ticks_in == 0u)
                || (in->dt_max_ticks_in < in->dt_min_ticks_in);

    uint8_t  step_hamming = popcount32_u(in->x_step_in ^ cur.x_prev);
    uint16_t fold_prev    = (uint16_t)((cur.x_prev & 0xFFFFu) ^ ((cur.x_prev >> 16u) & 0xFFFFu) ^ in->step_witness_16);
    uint16_t step_expect  = chi16_bij(fold_prev);
    bool     hamming_ok   = (step_hamming >= 4u) && (step_hamming <= 16u);
    bool     local_law_ok = (in->step_witness_16 != 0u) && ((uint16_t)(in->x_step_in & 0xFFFFu) == step_expect);
    bool     causal_dt_ok = (in->uwb_dt_ticks >= cur.w_dt_min) && (in->uwb_dt_ticks <= cur.w_dt_max);
    bool     shortcut_err = (cur.chain_idx < 3u) && (in->x_step_in == cur.w_target_c);
    bool     final_c_err  = (cur.chain_idx == 3u) && (in->x_step_in != cur.w_target_c);
    bool     step_all_ok  = tick_ok && hamming_ok && local_law_ok && causal_dt_ok && (!shortcut_err) && (!final_c_err);

    /* Scratchpad updates */
    for (int i = 0; i < 6; ++i) {
        s->r_p[i] = dsp_p[i];
    }
    if (in->chain_arm_en && in->fram_cal_ready && (!active_flt)
        && ((cur.fsm_state == S_IDLE) || (cur.fsm_state == S_OPEN_ACTIVE))
        && tick_ok && (!bad_arm)) {
        s->w_target_c = in->target_c_in;
        s->w_dt_min   = in->dt_min_ticks_in;
        s->w_dt_max   = in->dt_max_ticks_in;
        s->w_e_ref    = e_ref36;
        s->w_e_min    = e_min36;
        s->w_e_max    = e_max36;
        s->w_rho_p    = rho9;
    }
    if ((cur.fsm_state == S_CIR_TAPS) && in->cir_tap_valid && (cur.tap_idx < 16u)) {
        s->w_ci = in->cir_i;
        s->w_cq = in->cir_q;
        s->w_ri = in->ref_i;
        s->w_rq = in->ref_q;
    }
    if (cur.fsm_state == S_CAUCHY_PIPE) {
        switch (cur.pipe_step) {
            case 0u:
                s->abs_pre_q = abs_pre36(cur.p_re_out);
                s->abs_pim_q = abs_pre36(cur.p_im_out);
                break;
            case 2u:
                s->sq_even_72 = sq_even_from_rp(cur.r_p);
                s->sq_odd_72  = sq_odd_from_rp(cur.r_p);
                break;
            case 3u:
                s->sum_sq_72  = mask72(u80_add(cur.sq_even_72, cur.sq_odd_72));
                s->sq_even_72 = sq_even_from_rp(cur.r_p);
                s->sq_odd_72  = sq_odd_from_rp(cur.r_p);
                break;
            case 4u: {
                s->sum_sq_72 = mask72(u80_add(cur.sum_sq_72, cur.sq_even_72));
                uint32_t c24 = ((uint32_t)cur.r_p[3] & 0xFFFFFFu)
                             + ((uint32_t)cur.r_p[4] & 0xFFFFFFu)
                             + ((uint32_t)cur.r_p[5] & 0xFFFFFFu);
                u80_t base = u80_add(
                    u80_from_u64((uint64_t)((uint32_t)cur.r_p[0] & 0xFFFFFFu)),
                    u80_shl(u80_from_u64((uint64_t)(c24 & 0x3FFFFFFu)), 24u));
                s->eh_eref_72   = mask72(base);
                s->cross_mid_25 = (((uint32_t)cur.r_p[1] & 0xFFFFFFu) + ((uint32_t)cur.r_p[2] & 0xFFFFFFu)) & 0x1FFFFFFu;
                break;
            }
            case 5u:
                s->sum_sq_72    = mask72(u80_add(cur.sum_sq_72, cur.sq_odd_72));
                s->eh_eref_72   = mask72(u80_add(cur.eh_eref_72, u80_shl(u80_from_u64((uint64_t)cur.cross_mid_25), 12u)));
                s->cross_hi_25  = (((uint32_t)cur.r_p[0] & 0xFFFFFFu) + ((uint32_t)cur.r_p[1] & 0xFFFFFFu)) & 0x1FFFFFFu;
                s->cross_top_24 = (uint32_t)cur.r_p[2] & 0xFFFFFFu;
                break;
            case 6u: {
                u80_t hi = u80_add(
                    u80_shl(u80_from_u64((uint64_t)cur.cross_top_24), 48u),
                    u80_shl(u80_from_u64((uint64_t)cur.cross_hi_25), 36u));
                s->eh_eref_72 = mask72(u80_add(cur.eh_eref_72, hi));
                break;
            }
            case 7u:
                s->super_unitary_q = u80_gt(cur.sum_sq_72, cur.eh_eref_72);
                s->energy_ok_q     = (cur.e_h_out >= cur.w_e_min) && (cur.e_h_out <= cur.w_e_max);
                break;
            default:
                break;
        }
    }

    /* Fail-closed FSM updates */
    s->prev_l01_reset = in->l01_reset;
    s->prev_wal_done  = in->wal_commit_done;

    if (active_flt) {
        s->verdict        = GATE_KILL;
        s->fsm_state      = S_KILL_LATCHED;
        s->wal_commit_req = false;
        s->cauchy_pass    = false;
        s->tap_d1         = false;
        s->tap_d2         = false;
        s->open_lease_cnt = 0u;
        if (cur.fsm_state != S_KILL_LATCHED) {
            s->kill_count = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
        }
        return;
    }

    if (rising_l01) {
        s->wal_commit_req = false;
        s->cauchy_pass    = false;
        s->tap_d1         = false;
        s->tap_d2         = false;
        s->open_lease_cnt = 0u;
        if ((in->l01_token == L01_MAGIC) && tick_ok) {
            s->last_tick = in->tick;
            s->tick_seen = true;
            s->verdict   = GATE_HOLD;
            s->fsm_state = S_IDLE;
            s->chain_idx = 0u;
            s->tap_idx   = 0u;
            s->wait_cnt  = 0u;
        } else {
            s->verdict   = GATE_KILL;
            s->fsm_state = S_KILL_LATCHED;
            if (cur.fsm_state != S_KILL_LATCHED) {
                s->kill_count = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
            }
        }
        return;
    }

    switch (cur.fsm_state) {
        case S_KILL_LATCHED:
            s->verdict        = GATE_KILL;
            s->wal_commit_req = false;
            s->open_lease_cnt = 0u;
            break;

        case S_TRAP_LATCHED:
            s->verdict        = GATE_TRAP;
            s->wal_commit_req = false;
            s->open_lease_cnt = 0u;
            if (in->chain_arm_en || in->chain_step_en || in->cir_tap_valid) {
                s->verdict    = GATE_KILL;
                s->fsm_state  = S_KILL_LATCHED;
                s->kill_count = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
            }
            break;

        case S_IDLE:
        case S_OPEN_ACTIVE:
            if (cur.fsm_state == S_OPEN_ACTIVE) {
                if (cur.open_lease_cnt <= 1u) {
                    s->verdict        = GATE_HOLD;
                    s->fsm_state      = S_IDLE;
                    s->open_lease_cnt = 0u;
                } else {
                    s->open_lease_cnt = (uint8_t)(cur.open_lease_cnt - 1u);
                }
            }
            if (in->chain_step_en || in->cir_tap_valid) {
                s->verdict        = GATE_KILL;
                s->fsm_state      = S_KILL_LATCHED;
                s->open_lease_cnt = 0u;
                s->kill_count     = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
            } else if (in->chain_arm_en) {
                s->verdict        = GATE_HOLD;
                s->open_lease_cnt = 0u;
                s->cauchy_pass    = false;
                s->wal_commit_req = false;
                if (!in->fram_cal_ready) {
                    s->fsm_state = S_IDLE;
                } else if ((!tick_ok) || bad_arm) {
                    s->verdict    = GATE_KILL;
                    s->fsm_state  = S_KILL_LATCHED;
                    s->kill_count = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
                } else {
                    s->last_tick  = in->tick;
                    s->tick_seen  = true;
                    s->x_prev     = in->x0_in;
                    s->chain_idx  = 0u;
                    s->tap_idx    = 0u;
                    s->acc_cnt    = 0u;
                    s->tap_d1     = false;
                    s->tap_d2     = false;
                    s->p_re_out   = 0;
                    s->p_im_out   = 0;
                    s->e_h_out    = 0ULL;
                    s->lhs_80_out = u80_zero();
                    s->rhs_80_out = u80_zero();
                    s->wait_cnt   = 0u;
                    s->fsm_state  = S_CHAIN;
                }
            }
            break;

        case S_CHAIN:
            s->verdict = GATE_HOLD;
            if (in->chain_arm_en || in->cir_tap_valid) {
                s->verdict    = GATE_KILL;
                s->fsm_state  = S_KILL_LATCHED;
                s->kill_count = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
            } else if (in->chain_step_en) {
                if (step_all_ok) {
                    s->last_tick = in->tick;
                    s->tick_seen = true;
                    s->x_prev    = in->x_step_in;
                    s->chain_idx = (uint8_t)((cur.chain_idx + 1u) & 0x7u);
                    s->wait_cnt  = 0u;
                    if (cur.chain_idx == 3u) {
                        s->fsm_state = S_CIR_TAPS;
                        s->tap_idx   = 0u;
                        s->acc_cnt   = 0u;
                        s->tap_d1    = false;
                        s->tap_d2    = false;
                    }
                } else {
                    s->verdict    = GATE_KILL;
                    s->fsm_state  = S_KILL_LATCHED;
                    s->kill_count = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
                }
            } else {
                if (cur.wait_cnt >= MAX_CHAIN_WAIT_CYCLES) {
                    s->verdict    = GATE_TRAP;
                    s->fsm_state  = S_TRAP_LATCHED;
                    s->trap_count = (cur.trap_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.trap_count + 1u);
                } else {
                    s->wait_cnt = (uint8_t)(cur.wait_cnt + 1u);
                }
            }
            break;

        case S_CIR_TAPS:
            s->verdict = GATE_HOLD;
            if (in->chain_arm_en || in->chain_step_en || (in->cir_tap_valid && (cur.tap_idx >= 16u))) {
                s->verdict    = GATE_KILL;
                s->fsm_state  = S_KILL_LATCHED;
                s->tap_d1     = false;
                s->tap_d2     = false;
                s->kill_count = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
            } else {
                s->tap_d2 = cur.tap_d1;
                if (in->cir_tap_valid) {
                    s->tap_d1   = true;
                    s->tap_idx  = (uint8_t)((cur.tap_idx + 1u) & 0x1Fu);
                    s->wait_cnt = 0u;
                } else {
                    s->tap_d1 = false;
                    if (cur.tap_idx < 16u) {
                        if (cur.wait_cnt >= MAX_TAP_WAIT_CYCLES) {
                            s->verdict    = GATE_TRAP;
                            s->fsm_state  = S_TRAP_LATCHED;
                            s->trap_count = (cur.trap_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.trap_count + 1u);
                        } else {
                            s->wait_cnt = (uint8_t)(cur.wait_cnt + 1u);
                        }
                    }
                }

                if (cur.tap_d2) {
                    s->p_re_out = sext37(cur.p_re_out + (int64_t)cur.r_p[0] + (int64_t)cur.r_p[1]);
                    s->p_im_out = sext37(cur.p_im_out + (int64_t)cur.r_p[2] - (int64_t)cur.r_p[3]);
                    uint64_t sq_i = (uint64_t)((uint32_t)cur.r_p[4] & 0x7FFFFFFFu);
                    uint64_t sq_q = (uint64_t)((uint32_t)cur.r_p[5] & 0x7FFFFFFFu);
                    s->e_h_out  = (cur.e_h_out + sq_i + sq_q) & 0xFFFFFFFFFULL;
                    s->acc_cnt  = (uint8_t)((cur.acc_cnt + 1u) & 0x1Fu);
                    if (cur.acc_cnt == 15u) {
                        s->fsm_state = S_CAUCHY_PIPE;
                        s->pipe_step = 0u;
                        s->tap_d1    = false;
                        s->tap_d2    = false;
                    }
                }
            }
            break;

        case S_CAUCHY_PIPE:
            s->verdict = GATE_HOLD;
            if (in->chain_arm_en || in->chain_step_en || in->cir_tap_valid) {
                s->verdict    = GATE_KILL;
                s->fsm_state  = S_KILL_LATCHED;
                s->kill_count = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
            } else if (cur.pipe_step == 8u) {
                s->lhs_80_out = u80_shl(cur.sum_sq_72, 8u);
                s->rhs_80_out = scale80_disjoint(cur.r_p);
                s->pipe_step  = 9u;
            } else if (cur.pipe_step == 9u) {
                if (cur.super_unitary_q) {
                    s->cauchy_pass = false;
                    s->verdict     = GATE_KILL;
                    s->fsm_state   = S_KILL_LATCHED;
                    s->kill_count  = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
                } else if (cur.energy_ok_q && u80_ge(cur.lhs_80_out, cur.rhs_80_out)) {
                    s->cauchy_pass    = true;
                    s->wal_commit_req = true;
                    s->wait_cnt       = 0u;
                    s->fsm_state      = S_WAIT_WAL;
                } else {
                    s->cauchy_pass = false;
                    s->verdict     = GATE_TRAP;
                    s->fsm_state   = S_TRAP_LATCHED;
                    s->trap_count  = (cur.trap_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.trap_count + 1u);
                }
            } else {
                s->pipe_step = (uint8_t)((cur.pipe_step + 1u) & 0xFu);
            }
            break;

        case S_WAIT_WAL:
            s->verdict = GATE_HOLD;
            if (in->chain_arm_en || in->chain_step_en || in->cir_tap_valid) {
                s->wal_commit_req = false;
                s->verdict        = GATE_KILL;
                s->fsm_state      = S_KILL_LATCHED;
                s->kill_count     = (cur.kill_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.kill_count + 1u);
            } else if (rising_wal_done) {
                s->wal_commit_req = false;
                s->verdict        = GATE_OPEN;
                s->fsm_state      = S_OPEN_ACTIVE;
                s->open_lease_cnt = MAX_OPEN_LEASE_CYCLES;
                s->commit_epoch   = (cur.commit_epoch == 0xFFFFu) ? 0xFFFFu : (uint16_t)(cur.commit_epoch + 1u);
            } else if (cur.wait_cnt >= MAX_WAL_WAIT_CYCLES) {
                s->wal_commit_req = false;
                s->verdict        = GATE_TRAP;
                s->fsm_state      = S_TRAP_LATCHED;
                s->trap_count     = (cur.trap_count == 0xFFu) ? 0xFFu : (uint8_t)(cur.trap_count + 1u);
            } else {
                s->wait_cnt = (uint8_t)(cur.wait_cnt + 1u);
            }
            break;

        default:
            s->verdict        = GATE_KILL;
            s->fsm_state      = S_KILL_LATCHED;
            s->wal_commit_req = false;
            break;
    }
}

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "Usage: %s <stimulus.txt>\n", argv[0]);
        return 2;
    }
    FILE *fp = fopen(argv[1], "r");
    if (fp == NULL) {
        perror("fopen");
        return 2;
    }

    gate_state_t st;
    gate_reset(&st);

    unsigned int rst_n, cal, arm, step_en, tap_vld;
    uint32_t tick, x0_in, target_c, x_step, uwb_dt, dt_min, dt_max, l01_tok;
    unsigned int sw16, wext16, rho_p, wal_done, wal_err, hw_line, hw_flt, l01_rst;
    int cir_i, cir_q, ref_i, ref_q;
    uint64_t e_ref, e_min, e_max;

    unsigned int cyc = 0u;
    while (fscanf(
               fp,
               "%u %u %u %u %u %" SCNu32 " %" SCNx32 " %" SCNx32 " %" SCNx32
               " %x %x %" SCNu32 " %" SCNu32 " %" SCNu32 " %d %d %d %d"
               " %" SCNx64 " %" SCNx64 " %" SCNx64 " %u %u %u %u %u %u %" SCNx32,
               &rst_n, &cal, &arm, &step_en, &tap_vld,
               &tick, &x0_in, &target_c, &x_step,
               &sw16, &wext16, &uwb_dt, &dt_min, &dt_max,
               &cir_i, &cir_q, &ref_i, &ref_q,
               &e_ref, &e_min, &e_max, &rho_p,
               &wal_done, &wal_err, &hw_line, &hw_flt, &l01_rst, &l01_tok) == 28) {
        cycle_in_t in;
        in.rst_n           = (rst_n != 0u);
        in.fram_cal_ready  = (cal != 0u);
        in.chain_arm_en    = (arm != 0u);
        in.chain_step_en   = (step_en != 0u);
        in.cir_tap_valid   = (tap_vld != 0u);
        in.tick            = tick;
        in.x0_in           = x0_in;
        in.target_c_in     = target_c;
        in.x_step_in       = x_step;
        in.step_witness_16 = (uint16_t)sw16;
        in.w_ext_id_in     = (uint16_t)wext16;
        in.uwb_dt_ticks    = uwb_dt;
        in.dt_min_ticks_in = dt_min;
        in.dt_max_ticks_in = dt_max;
        in.cir_i           = (int16_t)cir_i;
        in.cir_q           = (int16_t)cir_q;
        in.ref_i           = (int16_t)ref_i;
        in.ref_q           = (int16_t)ref_q;
        in.e_ref_in        = e_ref;
        in.e_min_in        = e_min;
        in.e_max_in        = e_max;
        in.rho_p_in        = (uint16_t)rho_p;
        in.wal_commit_done = (wal_done != 0u);
        in.wal_io_error    = (wal_err != 0u);
        in.hw_line_active  = (hw_line != 0u);
        in.hw_fault_async  = (hw_flt != 0u);
        in.l01_reset       = (l01_rst != 0u);
        in.l01_token       = l01_tok;

        gate_step(&st, &in);

        unsigned int act5v = ((st.verdict == GATE_OPEN) && (!in.hw_fault_async) && (!in.wal_io_error)) ? 1u : 0u;
        unsigned int v_mv  = (act5v != 0u) ? 5000u : 0u;
        uint64_t pre_u37   = (uint64_t)st.p_re_out & 0x1FFFFFFFFFULL;
        uint64_t pim_u37   = (uint64_t)st.p_im_out & 0x1FFFFFFFFFULL;

        printf("%u %02X %u %u %u %u %u %u %u %010" PRIX64 " %010" PRIX64 " %09" PRIX64
               " %04X%016" PRIX64 " %04X%016" PRIX64 " %04X %02X %02X\n",
               cyc,
               (unsigned int)st.verdict,
               act5v,
               v_mv,
               (unsigned int)st.fsm_state,
               (unsigned int)st.chain_idx,
               (unsigned int)st.tap_idx,
               st.wal_commit_req ? 1u : 0u,
               st.cauchy_pass ? 1u : 0u,
               pre_u37,
               pim_u37,
               st.e_h_out,
               (unsigned int)st.lhs_80_out.hi, st.lhs_80_out.lo,
               (unsigned int)st.rhs_80_out.hi, st.rhs_80_out.lo,
               (unsigned int)st.commit_epoch,
               (unsigned int)st.trap_count,
               (unsigned int)st.kill_count);
        ++cyc;
    }

    fclose(fp);
    return 0;
}
