/*
 * kora_sylvester_hw_gate_ref.c
 *
 * Sluse-revidert syklusnøyaktig 0-float ISO C11 referansemodell for
 * kora_sylvester_hw_gate:
 *   1. Eksakt 3-kanals 32x16->48 tidsdelt DSP-skjema (step 0..27, 6 SB_MAC16).
 *   2. Atomisk TOCTOU-frysing av alle innganger ved frame_start, samt direkte
 *      GATE_KILL ved overlappende frame_start midt i aktiv pipeline.
 *   3. Full 3x3 Q12 Joseph-oppdatering (I - KH)P(I - KH)^T + KRK^T + eksakt
 *      3x3 Sylvester-sjekk (Delta_1..3 > 0) og avvisning av degenerert R <= 0
 *      ved ikke-null gain (K != 0 eller H != 0).
 *   4. Strengt stigende tick på BÅDE frame_start og L01-reset, 64-syklus
 *      OPEN-leietidsvakt, og GATE_TRAP (0x5A) karantene ved 0xFFFF bussfeil.
 *
 * Epistemic boundary: INSPIRED_BY != IMPLEMENTS != PROVES.
 */

#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#define GATE_KILL 0x00u
#define GATE_HOLD 0x3Cu
#define GATE_TRAP 0x5Au
#define GATE_OPEN 0xA5u

#define MIN_OPEN_DEBOUNCE     3u
#define MAX_OPEN_LEASE_CYCLES 64u
#define STEP_IDLE             31u

typedef struct {
    bool     frame_start;
    uint32_t tick;
    int16_t  p11_in, p12_in, p13_in;
    int16_t          p22_in, p23_in;
    int16_t                  p33_in;
    int16_t  k1_q12, k2_q12, k3_q12;
    int16_t  h1_q12, h2_q12, h3_q12;
    int16_t  r_q12;
    int32_t  u_classical;
    int16_t  u_quantum;
    uint16_t eps_q_q12;
    int32_t  u_clamp_max;
    bool     wal_pre_committed;
    bool     hw_line_active;
    bool     hw_fault_async;
    bool     operator_ack;
    bool     l01_reset;
} kora_sylv_cycle_in_t;

typedef struct {
    uint8_t  verdict;
    int32_t  reg_u_out;
    uint8_t  open_lease_cnt;
    uint8_t  step;
    bool     frame_done;
    uint32_t last_tick;
    bool     tick_seen;
    bool     prev_l01_reset;
    bool     joseph_ovf;
    bool     w_eps_bus_fault;

    int32_t  p11_post, p12_post, p13_post;
    int32_t  p22_post, p23_post, p33_post;
    int16_t  delta1;
    int32_t  delta2;
    int64_t  delta3;

    bool     sylvester_pd_ok;
    bool     sabotage_latched;
    bool     hw_open_fault;
    uint8_t  open_debounce;
    uint8_t  sabotage_count;

    /* Atomically frozen TOCTOU-proof frame & pipeline registers */
    int16_t  w_p[3][3];
    int16_t  w_k[3];
    int16_t  w_h[3];
    int16_t  w_r;
    int32_t  w_u_cls;
    int16_t  w_u_qnt;
    uint16_t w_weight_u13;
    int32_t  w_u_max;

    int16_t  mat_a[3][3];
    int32_t  mat_b[3][3];
    int32_t  c_11, c_12, c_13, c_22, c_23, c_33;
    int32_t  vec_kr[3];
    int32_t  u_q_eff;
    int32_t  sylv_sq12, sylv_sq13, sylv_sq23, sylv_p23;
    int64_t  sylv_t1, sylv_t2, sylv_t3, sylv_t4;
    int64_t  r_p0, r_p1, r_p2;
} kora_sylv_state_t;

static inline int64_t sar_i64(int64_t x, unsigned int sh) {
    if (x >= 0) {
        return (int64_t)((uint64_t)x >> sh);
    }
    uint64_t mag = (uint64_t)(-(x + 1));
    return -((int64_t)(mag >> sh) + 1);
}

static inline int16_t sat_i16(int64_t x) {
    if (x > 32767) {
        return 32767;
    }
    if (x < -32768) {
        return -32768;
    }
    return (int16_t)x;
}

static inline int32_t clamp_pi_k(int64_t val, int32_t limit) {
    if (limit <= 0) {
        return 0;
    }
    if (val > (int64_t)limit) {
        return limit;
    }
    if (val < -(int64_t)limit) {
        return -limit;
    }
    return (int32_t)val;
}

uint8_t kora_sylv_pipe_stage(const kora_sylv_state_t *st) {
    if (st->step == STEP_IDLE) {
        return 0u;
    }
    if (st->step <= 12u) {
        return 1u;
    }
    if (st->step <= 21u) {
        return 2u;
    }
    if (st->step <= 26u) {
        return 3u;
    }
    return 4u;
}

void kora_sylv_init(kora_sylv_state_t *st) {
    *st = (kora_sylv_state_t){0};
    st->verdict = GATE_HOLD;
    st->step    = STEP_IDLE;
}

int32_t kora_sylv_comb_u_out_safe(
    const kora_sylv_state_t *st,
    const kora_sylv_cycle_in_t *in
) {
    bool sabotage_now = (st->verdict != GATE_OPEN) && in->hw_line_active;
    if (!in->hw_fault_async && !sabotage_now && !st->sabotage_latched &&
        st->sylvester_pd_ok && (st->verdict == GATE_OPEN)) {
        return st->reg_u_out;
    }
    return 0;
}

static void eval_shared_dsp(
    const kora_sylv_state_t *st,
    int64_t *p0,
    int64_t *p1,
    int64_t *p2
) {
    int32_t a0 = 0, a1 = 0, a2 = 0;
    int16_t b0 = 0, b1 = 0, b2 = 0;

    int16_t s_m11 = (int16_t)st->p11_post;
    int16_t s_m12 = (int16_t)st->p12_post;
    int16_t s_m13 = (int16_t)st->p13_post;
    int16_t s_m22 = (int16_t)st->p22_post;
    int16_t s_m23 = (int16_t)st->p23_post;
    int16_t s_m33 = (int16_t)st->p33_post;

    switch (st->step) {
        case 0u:
            a0 = st->w_k[0]; b0 = st->w_h[0];
            a1 = st->w_k[0]; b1 = st->w_h[1];
            a2 = st->w_k[0]; b2 = st->w_h[2];
            break;
        case 1u:
            a0 = st->w_k[1]; b0 = st->w_h[0];
            a1 = st->w_k[1]; b1 = st->w_h[1];
            a2 = st->w_k[1]; b2 = st->w_h[2];
            break;
        case 2u:
            a0 = st->w_k[2]; b0 = st->w_h[0];
            a1 = st->w_k[2]; b1 = st->w_h[1];
            a2 = st->w_k[2]; b2 = st->w_h[2];
            break;
        case 3u: case 4u: case 5u: {
            unsigned int j = st->step - 3u;
            a0 = st->w_p[0][j]; b0 = st->mat_a[0][0];
            a1 = st->w_p[1][j]; b1 = st->mat_a[0][1];
            a2 = st->w_p[2][j]; b2 = st->mat_a[0][2];
            break;
        }
        case 6u: case 7u: case 8u: {
            unsigned int j = st->step - 6u;
            a0 = st->w_p[0][j]; b0 = st->mat_a[1][0];
            a1 = st->w_p[1][j]; b1 = st->mat_a[1][1];
            a2 = st->w_p[2][j]; b2 = st->mat_a[1][2];
            break;
        }
        case 9u: case 10u: case 11u: {
            unsigned int j = st->step - 9u;
            a0 = st->w_p[0][j]; b0 = st->mat_a[2][0];
            a1 = st->w_p[1][j]; b1 = st->mat_a[2][1];
            a2 = st->w_p[2][j]; b2 = st->mat_a[2][2];
            break;
        }
        case 12u:
            a0 = st->mat_b[0][0]; b0 = st->mat_a[0][0];
            a1 = st->mat_b[0][1]; b1 = st->mat_a[0][1];
            a2 = st->mat_b[0][2]; b2 = st->mat_a[0][2];
            break;
        case 13u:
            a0 = st->mat_b[0][0]; b0 = st->mat_a[1][0];
            a1 = st->mat_b[0][1]; b1 = st->mat_a[1][1];
            a2 = st->mat_b[0][2]; b2 = st->mat_a[1][2];
            break;
        case 14u:
            a0 = st->mat_b[0][0]; b0 = st->mat_a[2][0];
            a1 = st->mat_b[0][1]; b1 = st->mat_a[2][1];
            a2 = st->mat_b[0][2]; b2 = st->mat_a[2][2];
            break;
        case 15u:
            a0 = st->mat_b[1][0]; b0 = st->mat_a[1][0];
            a1 = st->mat_b[1][1]; b1 = st->mat_a[1][1];
            a2 = st->mat_b[1][2]; b2 = st->mat_a[1][2];
            break;
        case 16u:
            a0 = st->mat_b[1][0]; b0 = st->mat_a[2][0];
            a1 = st->mat_b[1][1]; b1 = st->mat_a[2][1];
            a2 = st->mat_b[1][2]; b2 = st->mat_a[2][2];
            break;
        case 17u:
            a0 = st->mat_b[2][0]; b0 = st->mat_a[2][0];
            a1 = st->mat_b[2][1]; b1 = st->mat_a[2][1];
            a2 = st->mat_b[2][2]; b2 = st->mat_a[2][2];
            break;
        case 18u:
            a0 = st->w_k[0]; b0 = st->w_r;
            a1 = st->w_k[1]; b1 = st->w_r;
            a2 = st->w_k[2]; b2 = st->w_r;
            break;
        case 19u:
            a0 = (int32_t)st->w_weight_u13; b0 = st->w_u_qnt;
            break;
        case 20u:
            a0 = st->vec_kr[0]; b0 = st->w_k[0];
            a1 = st->vec_kr[0]; b1 = st->w_k[1];
            a2 = st->vec_kr[0]; b2 = st->w_k[2];
            break;
        case 21u:
            a0 = st->vec_kr[1]; b0 = st->w_k[1];
            a1 = st->vec_kr[1]; b1 = st->w_k[2];
            a2 = st->vec_kr[2]; b2 = st->w_k[2];
            break;
        case 22u:
            a0 = s_m12; b0 = s_m12;
            a1 = s_m13; b1 = s_m13;
            break;
        case 23u:
            a0 = s_m11; b0 = s_m22;
            a1 = s_m23; b1 = s_m23;
            a2 = s_m12; b2 = s_m23;
            break;
        case 24u:
            a0 = st->sylv_sq13; b0 = s_m22;
            break;
        case 25u:
            a0 = st->delta2;    b0 = s_m33;
            a1 = st->sylv_p23;  b1 = s_m13;
            a2 = st->sylv_sq23; b2 = s_m11;
            break;
        default:
            break;
    }

    *p0 = (int64_t)a0 * (int64_t)b0;
    *p1 = (int64_t)a1 * (int64_t)b1;
    *p2 = (int64_t)a2 * (int64_t)b2;
}

void kora_sylv_step_cycle(kora_sylv_state_t *st, const kora_sylv_cycle_in_t *in) {
    bool rising_reset   = (in->l01_reset && !st->prev_l01_reset);
    bool tick_monotonic = (!st->tick_seen && in->tick > 0u) || (in->tick > st->last_tick);
    bool start_req      = in->frame_start && (st->step == STEP_IDLE);
    bool overlap_flt    = in->frame_start && (st->step != STEP_IDLE);
    bool bad_start      = start_req && (!tick_monotonic || (in->u_clamp_max <= 0));
    bool bad_reset_tick = rising_reset && !tick_monotonic;

    bool sabotage_now   = (st->verdict != GATE_OPEN) && in->hw_line_active;
    bool hw_open_now    = (st->verdict == GATE_OPEN) && !in->hw_line_active;
    bool active_hw_flt  = in->hw_fault_async || sabotage_now || hw_open_now ||
                          overlap_flt || bad_start || bad_reset_tick;

    st->prev_l01_reset = in->l01_reset;
    st->frame_done     = false;

    if (sabotage_now) {
        st->sabotage_latched = true;
        if (st->sabotage_count < 255u) {
            st->sabotage_count++;
        }
    }
    if (hw_open_now) {
        st->hw_open_fault = true;
    }

    if (active_hw_flt) {
        st->verdict        = GATE_KILL;
        st->reg_u_out      = 0;
        st->open_lease_cnt = 0u;
        st->open_debounce  = 0u;
        st->step           = STEP_IDLE;
        return;
    }

    if ((st->verdict == GATE_KILL) || st->sabotage_latched) {
        st->step           = STEP_IDLE;
        st->open_lease_cnt = 0u;
        if (rising_reset) {
            st->last_tick        = in->tick;
            st->tick_seen        = true;
            st->verdict          = GATE_HOLD;
            st->reg_u_out        = 0;
            st->open_debounce    = 0u;
            st->sabotage_latched = false;
            st->hw_open_fault    = false;
            st->sylvester_pd_ok  = false;
        } else {
            st->verdict       = GATE_KILL;
            st->reg_u_out     = 0;
            st->open_debounce = 0u;
        }
        return;
    }

    if (rising_reset) {
        st->last_tick       = in->tick;
        st->tick_seen       = true;
        st->verdict         = GATE_HOLD;
        st->reg_u_out       = 0;
        st->open_lease_cnt  = 0u;
        st->open_debounce   = 0u;
        st->hw_open_fault   = false;
        st->sylvester_pd_ok = false;
        st->step            = STEP_IDLE;
        return;
    }

    if (st->verdict == GATE_OPEN) {
        if (!in->operator_ack || !in->wal_pre_committed || (st->open_lease_cnt == 0u)) {
            st->verdict        = GATE_HOLD;
            st->reg_u_out      = 0;
            if (!in->wal_pre_committed || (st->open_lease_cnt == 0u)) {
                st->open_debounce = 0u;
            }
            st->open_lease_cnt = 0u;
        } else {
            st->open_lease_cnt--;
        }
    } else {
        st->open_lease_cnt = 0u;
        if (!in->wal_pre_committed) {
            st->open_debounce = 0u;
        }
    }

    if (st->step == STEP_IDLE) {
        if (in->frame_start) {
            uint16_t eps_sat    = (in->eps_q_q12 > 4096u) ? 4096u : in->eps_q_q12;
            st->last_tick       = in->tick;
            st->tick_seen       = true;
            st->w_p[0][0]       = in->p11_in; st->w_p[0][1] = in->p12_in; st->w_p[0][2] = in->p13_in;
            st->w_p[1][0]       = in->p12_in; st->w_p[1][1] = in->p22_in; st->w_p[1][2] = in->p23_in;
            st->w_p[2][0]       = in->p13_in; st->w_p[2][1] = in->p23_in; st->w_p[2][2] = in->p33_in;
            st->w_k[0]          = in->k1_q12;
            st->w_k[1]          = in->k2_q12;
            st->w_k[2]          = in->k3_q12;
            st->w_h[0]          = in->h1_q12;
            st->w_h[1]          = in->h2_q12;
            st->w_h[2]          = in->h3_q12;
            st->w_r             = in->r_q12;
            st->w_u_cls         = in->u_classical;
            st->w_u_qnt         = in->u_quantum;
            st->w_weight_u13    = (uint16_t)(4096u - eps_sat);
            st->w_u_max         = in->u_clamp_max;
            st->joseph_ovf      = (in->r_q12 < 0);
            st->w_eps_bus_fault = (in->eps_q_q12 == 0xFFFFu);
            st->step            = 0u;
        }
        return;
    }

    int64_t next_p0 = 0, next_p1 = 0, next_p2 = 0;
    eval_shared_dsp(st, &next_p0, &next_p1, &next_p2);

    int64_t old_p0 = st->r_p0;
    int64_t old_p1 = st->r_p1;
    int64_t old_p2 = st->r_p2;
    int32_t sum3_q12 = (int32_t)sar_i64(old_p0 + old_p1 + old_p2, 12u);

    st->r_p0 = next_p0;
    st->r_p1 = next_p1;
    st->r_p2 = next_p2;

    switch (st->step) {
        case 0u:
            st->step = 1u;
            break;
        case 1u:
        case 2u:
        case 3u: {
            unsigned int r = st->step - 1u;
            int64_t a0 = ((r == 0u) ? 4096 : 0) - sar_i64(old_p0, 12u);
            int64_t a1 = ((r == 1u) ? 4096 : 0) - sar_i64(old_p1, 12u);
            int64_t a2 = ((r == 2u) ? 4096 : 0) - sar_i64(old_p2, 12u);
            if (a0 > 32767 || a0 < -32768 ||
                a1 > 32767 || a1 < -32768 ||
                a2 > 32767 || a2 < -32768) {
                st->joseph_ovf = true;
            }
            st->mat_a[r][0] = sat_i16(a0);
            st->mat_a[r][1] = sat_i16(a1);
            st->mat_a[r][2] = sat_i16(a2);
            st->step++;
            break;
        }
        case 4u:  st->mat_b[0][0] = sum3_q12; st->step = 5u;  break;
        case 5u:  st->mat_b[0][1] = sum3_q12; st->step = 6u;  break;
        case 6u:  st->mat_b[0][2] = sum3_q12; st->step = 7u;  break;
        case 7u:  st->mat_b[1][0] = sum3_q12; st->step = 8u;  break;
        case 8u:  st->mat_b[1][1] = sum3_q12; st->step = 9u;  break;
        case 9u:  st->mat_b[1][2] = sum3_q12; st->step = 10u; break;
        case 10u: st->mat_b[2][0] = sum3_q12; st->step = 11u; break;
        case 11u: st->mat_b[2][1] = sum3_q12; st->step = 12u; break;
        case 12u: st->mat_b[2][2] = sum3_q12; st->step = 13u; break;
        case 13u: st->c_11 = sum3_q12; st->step = 14u; break;
        case 14u: st->c_12 = sum3_q12; st->step = 15u; break;
        case 15u: st->c_13 = sum3_q12; st->step = 16u; break;
        case 16u: st->c_22 = sum3_q12; st->step = 17u; break;
        case 17u: st->c_23 = sum3_q12; st->step = 18u; break;
        case 18u: st->c_33 = sum3_q12; st->step = 19u; break;
        case 19u:
            st->vec_kr[0] = (int32_t)old_p0;
            st->vec_kr[1] = (int32_t)old_p1;
            st->vec_kr[2] = (int32_t)old_p2;
            st->step      = 20u;
            break;
        case 20u:
            st->u_q_eff = (int32_t)sar_i64(old_p0, 12u);
            st->step    = 21u;
            break;
        case 21u: {
            int32_t p0 = st->c_11 + (int32_t)sar_i64(old_p0, 24u);
            int32_t p1 = st->c_12 + (int32_t)sar_i64(old_p1, 24u);
            int32_t p2 = st->c_13 + (int32_t)sar_i64(old_p2, 24u);
            if (p0 > 32767 || p0 < -32768 ||
                p1 > 32767 || p1 < -32768 ||
                p2 > 32767 || p2 < -32768) {
                st->joseph_ovf = true;
            }
            st->p11_post = sat_i16(p0);
            st->p12_post = sat_i16(p1);
            st->p13_post = sat_i16(p2);
            st->step     = 22u;
            break;
        }
        case 22u: {
            int32_t p0 = st->c_22 + (int32_t)sar_i64(old_p0, 24u);
            int32_t p1 = st->c_23 + (int32_t)sar_i64(old_p1, 24u);
            int32_t p2 = st->c_33 + (int32_t)sar_i64(old_p2, 24u);
            if (p0 > 32767 || p0 < -32768 ||
                p1 > 32767 || p1 < -32768 ||
                p2 > 32767 || p2 < -32768) {
                st->joseph_ovf = true;
            }
            st->p22_post = sat_i16(p0);
            st->p23_post = sat_i16(p1);
            st->p33_post = sat_i16(p2);
            st->step     = 23u;
            break;
        }
        case 23u:
            st->sylv_sq12 = (int32_t)old_p0;
            st->sylv_sq13 = (int32_t)old_p1;
            st->delta1    = (int16_t)st->p11_post;
            st->step      = 24u;
            break;
        case 24u:
            st->delta2    = (int32_t)old_p0 - st->sylv_sq12;
            st->sylv_sq23 = (int32_t)old_p1;
            st->sylv_p23  = (int32_t)old_p2;
            st->step      = 25u;
            break;
        case 25u:
            st->sylv_t4 = old_p0;
            st->step    = 26u;
            break;
        case 26u:
            st->sylv_t1 = old_p0;
            st->sylv_t2 = old_p1 * 2;
            st->sylv_t3 = old_p2;
            st->step    = 27u;
            break;
        case 27u: {
            int64_t d3_commit = st->sylv_t1 + st->sylv_t2 - st->sylv_t3 - st->sylv_t4;
            bool kh_zero  = (st->w_k[0] == 0 && st->w_k[1] == 0 && st->w_k[2] == 0 &&
                             st->w_h[0] == 0 && st->w_h[1] == 0 && st->w_h[2] == 0);
            bool r_ok     = kh_zero ? (st->w_r == 0) : (st->w_r > 0);
            bool pd_ok    = (!st->joseph_ovf) && r_ok &&
                            (st->delta1 > 0) && (st->delta2 > 0) && (d3_commit > 0);
            st->delta3          = d3_commit;
            st->sylvester_pd_ok = pd_ok;
            st->frame_done      = true;
            st->step            = STEP_IDLE;

            if (!pd_ok) {
                st->verdict        = GATE_KILL;
                st->reg_u_out      = 0;
                st->open_lease_cnt = 0u;
                st->open_debounce  = 0u;
            } else if (st->w_eps_bus_fault) {
                st->verdict        = GATE_TRAP;
                st->reg_u_out      = 0;
                st->open_lease_cnt = 0u;
                st->open_debounce  = 0u;
            } else if (!in->wal_pre_committed) {
                st->verdict        = GATE_HOLD;
                st->reg_u_out      = 0;
                st->open_lease_cnt = 0u;
                st->open_debounce  = 0u;
            } else {
                uint8_t next_deb = (st->open_debounce < 255u)
                                   ? (uint8_t)(st->open_debounce + 1u)
                                   : 255u;
                st->open_debounce = next_deb;
                if (in->operator_ack && (next_deb >= MIN_OPEN_DEBOUNCE)) {
                    int64_t u_sum      = (int64_t)st->w_u_cls + (int64_t)st->u_q_eff;
                    st->verdict        = GATE_OPEN;
                    st->reg_u_out      = clamp_pi_k(u_sum, st->w_u_max);
                    st->open_lease_cnt = MAX_OPEN_LEASE_CYCLES;
                } else {
                    st->verdict        = GATE_HOLD;
                    st->reg_u_out      = 0;
                    st->open_lease_cnt = 0u;
                }
            }
            break;
        }
        default:
            st->step = STEP_IDLE;
            break;
    }
}

#ifdef KORA_SYLV_STANDALONE_CLI
int main(void) {
    kora_sylv_state_t st;
    kora_sylv_init(&st);

    unsigned int fstart, tick, eps_q, wal_ok, hw_line, hw_flt, ack, l01;
    int p11, p12, p13, p22, p23, p33;
    int k1, k2, k3, h1, h2, h3, rq;
    int u_cls, u_qnt, u_max;

    while (scanf("%u,%u,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%u,%d,%u,%u,%u,%u,%u",
                 &fstart, &tick,
                 &p11, &p12, &p13, &p22, &p23, &p33,
                 &k1, &k2, &k3, &h1, &h2, &h3, &rq,
                 &u_cls, &u_qnt, &eps_q, &u_max,
                 &wal_ok, &hw_line, &hw_flt, &ack, &l01) == 24) {
        kora_sylv_cycle_in_t in;
        in.frame_start       = (fstart != 0u);
        in.tick              = (uint32_t)tick;
        in.p11_in            = (int16_t)p11;
        in.p12_in            = (int16_t)p12;
        in.p13_in            = (int16_t)p13;
        in.p22_in            = (int16_t)p22;
        in.p23_in            = (int16_t)p23;
        in.p33_in            = (int16_t)p33;
        in.k1_q12            = (int16_t)k1;
        in.k2_q12            = (int16_t)k2;
        in.k3_q12            = (int16_t)k3;
        in.h1_q12            = (int16_t)h1;
        in.h2_q12            = (int16_t)h2;
        in.h3_q12            = (int16_t)h3;
        in.r_q12             = (int16_t)rq;
        in.u_classical       = (int32_t)u_cls;
        in.u_quantum         = (int16_t)u_qnt;
        in.eps_q_q12         = (uint16_t)eps_q;
        in.u_clamp_max       = (int32_t)u_max;
        in.wal_pre_committed = (wal_ok != 0u);
        in.hw_line_active    = (hw_line != 0u);
        in.hw_fault_async    = (hw_flt != 0u);
        in.operator_ack      = (ack != 0u);
        in.l01_reset         = (l01 != 0u);

        kora_sylv_step_cycle(&st, &in);
        int32_t u_safe = kora_sylv_comb_u_out_safe(&st, &in);
        uint8_t stage  = kora_sylv_pipe_stage(&st);

        printf("%02X,%u,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%" PRId64 ",%d,%d,%d,%u,%u\n",
               (unsigned int)st.verdict,
               (unsigned int)stage,
               st.frame_done ? 1 : 0,
               (int)u_safe,
               (int)st.p11_post,
               (int)st.p12_post,
               (int)st.p13_post,
               (int)st.p22_post,
               (int)st.p23_post,
               (int)st.p33_post,
               (int)st.delta1,
               (int)st.delta2,
               st.delta3,
               st.sylvester_pd_ok ? 1 : 0,
               st.sabotage_latched ? 1 : 0,
               st.hw_open_fault ? 1 : 0,
               (unsigned int)st.open_debounce,
               (unsigned int)st.sabotage_count);
    }
    return 0;
}
#endif
