/* ============================================================================
 * carbon-bench // Cell 28 — test_h2_vesta_c11.c
 * 24-Vector Canonical Suite for H2-VESTA 9-Channel SOEC Sluice + fsync WAL
 * ============================================================================ */

#include <stdio.h>
#include <stdlib.h>
#include "h2_vesta_ors.h"

static void assert_cond(int ok, const char *msg) {
    if (!ok) {
        fprintf(stderr, "[FAIL] %s\n", msg);
        exit(1);
    }
}

int main(int argc, char **argv) {
    const h2v_frame_t vecs[24] = {
        /* 00: Nominal z=[2,1,2,1,2,1,1,1,1] (sum=18 == K_ref), thermal warm-up 650 < 750 -> HOLD_THERMAL_WAIT */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u,  10u, 500u, 100, 650u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 01: Thermal ready (780 >= 750), N_drift == 0, but no W_test -> HOLD_NO_WITNESS (One-Way Law) */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 0, 0x0101u, 0x0000u,  20u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 02: Run A — Thermal ready + W_test + N_drift == 0 -> OPEN_ELECTROLYSIS (u_H2 = 1) */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u,  30u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 03: Voltage (z2=8) & steam (z5=-6) transient -> enters [tau_1, tau_2) -> HOLD_DRIFT_BAND */
        {{ 2, 1, 8, 1, 2,-6, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u,  40u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 04: Run B (Section 11.3 Matched-State Divergence!) — IDENTICAL instantaneous z to Vec 02,
         *     but K_gamma carries Vec 03 history (N_drift=9075 >= 2000) -> HOLD_DRIFT_BAND (u_H2 = 0)! */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u,  50u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 05: Second consecutive nominal window -> N_drift == 0 -> OPEN_ELECTROLYSIS #2 */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u,  60u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 06: Operator standby (commit_req == 0) at N_drift == 0 -> HOLD_NO_WITNESS (u_H2 = 0) */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 0, 1, 0x0101u, 0x0909u,  70u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 07: Sensor-decoupling TRAP (|r_EKF|=30 while V, I, Z_imp == 0) -> TRAP_SENSOR_DECOUP */
        {{ 2, 1, 0, 0, 2, 1,30, 0, 1}, 0, 1, 1, 0x0101u, 0x0909u,  80u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 08: Clean frame while trap_latched -> stays TRAP_LATCHED */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u,  90u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 09: Authenticated Level 01 recovery -> HOLD (L01_RECOVERED) */
        {{ 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0, 0, 0, 0x0101u, 0x0000u, 100u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 1u, H2V_L01_MAGIC},
        /* 10: Severe multi-channel drift >= tau_2 -> KILL_DRIFT_TAU2 */
        {{30,25,20,15,20,-25,15,20,10}, 0, 1, 1, 0x0101u, 0x0909u, 110u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 11: Clean frame while kill_latched -> stays KILL_LATCHED */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u, 120u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 12: L01 replay attempt (n=110 <= last_n) -> rejected, stays KILL_LATCHED */
        {{ 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0, 0, 0, 0x0101u, 0x0000u, 110u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 1u, H2V_L01_MAGIC},
        /* 13: Valid L01 recovery at n=130 -> HOLD */
        {{ 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0, 0, 0, 0x0101u, 0x0000u, 130u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 1u, H2V_L01_MAGIC},
        /* 14: Hard envelope breach N_h == 0 -> 1-cycle KILL_ENVELOPE_H */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u, 140u, 500u,   0, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 15: Valid L01 recovery at n=150 -> HOLD */
        {{ 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0, 0, 0, 0x0101u, 0x0000u, 150u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 1u, H2V_L01_MAGIC},
        /* 16: Steam starvation channel bound breach z5 = -65 -> 1-cycle KILL_CHAN_BOUND */
        {{ 2, 1, 2, 1, 2,-65, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u, 160u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 17: Valid L01 recovery at n=170 -> HOLD */
        {{ 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0, 0, 0, 0x0101u, 0x0000u, 170u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 1u, H2V_L01_MAGIC},
        /* 18: Temporal horizon breach n=250 > n_star=200 -> 1-cycle KILL_HORIZON */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u, 250u, 200u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 19: Valid L01 recovery at n=260 -> HOLD */
        {{ 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0, 0, 0, 0x0101u, 0x0000u, 260u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 1u, H2V_L01_MAGIC},
        /* 20: Replay n=260 on normal frame -> 1-cycle KILL_REPLAY_CLOCK */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0909u, 260u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 21: Valid L01 recovery at n=270 -> HOLD */
        {{ 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0, 0, 0, 0x0101u, 0x0000u, 270u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 1u, H2V_L01_MAGIC},
        /* 22: Self-witnessing wit_tag == cand_tag -> 1-cycle KILL_SELF_WITNESS */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 0, 1, 1, 0x0101u, 0x0101u, 280u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u},
        /* 23: External copper E-stop -> 1-cycle KILL_EXT_ESTOP */
        {{ 2, 1, 2, 1, 2, 1, 1, 1, 1}, 1, 1, 1, 0x0101u, 0x0909u, 290u, 500u, 100, 780u, 750u, 18, 18, 18, 1u, 2000u, 80000u, 1u, 0u, 0u}
    };

    h2v_state_t st;
    h2v_state_init(&st);
    const char *wal_path = (argc > 1) ? argv[1] : NULL;

    h2v_out_t out_vec2 = {0};
    h2v_out_t out_vec4 = {0};

    for (int i = 0; i < 24; ++i) {
        h2v_out_t o = h2v_ors_step(&st, &vecs[i]);
        if (i == 2) out_vec2 = o;
        if (i == 4) out_vec4 = o;
        if (wal_path != NULL) {
            assert_cond(h2v_wal_append_fsync(wal_path, (uint32_t)i, &vecs[i], &o) == 0, "fsync WAL");
        }
        printf("VEC %02d: %016llX:%llu:%d,%d,%d\n",
               i,
               (unsigned long long)o.parity_word,
               (unsigned long long)o.n_drift,
               (int)o.kg00, (int)o.kg01, (int)o.kg11);
    }

    /* Section 11.3 Matched-State Divergence proof */
    assert_cond(out_vec2.gate == H2V_GATE_OPEN && out_vec2.u_h2_active == 1u, "Run A OPEN");
    assert_cond(out_vec4.gate == H2V_GATE_HOLD && out_vec4.u_h2_active == 0u, "Run B HOLD under matched x(t)");
    return 0;
}
