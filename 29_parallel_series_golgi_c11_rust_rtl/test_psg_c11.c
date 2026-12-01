/* ============================================================================
 * Cell 29 — test_psg_c11.c
 * 24-Vector Canonical Suite + INT16_MIN Safety + 256 B SHA-256 fsync WAL Test
 * ============================================================================ */

#include <stdio.h>
#include <stdlib.h>
#include <inttypes.h>
#include "psg_golgi.h"

static void assert_cond(int ok, const char *msg) {
    if (!ok) {
        fprintf(stderr, "[FAIL] %s\n", msg);
        exit(1);
    }
}

int main(int argc, char **argv) {
    /* 1. Verify INT16_MIN (-32768) excursion & abs have zero signed overflow */
    assert_cond(psg_abs16_u32(-32768) == 32768u, "INT16_MIN abs16_u32");
    assert_cond(psg_box_excursion(-32768, 100u) == 32668u, "INT16_MIN box excursion");
    assert_cond(psg_verify_hex_involutions(-32768, 16384, 16384) == 1, "Hex involutions at INT16_MIN");

    /* 2. Canonical 24-vector sequence */
    const psg_frame_t vecs[24] = {
        /* 00: Outside box (130,-80,-50) -> R_Sigma=30, F_haptic=360, HOLD_PARALLEL_IMP */
        { 130,  -80,  -50, 100u, 12u,  300u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u,  10u, 5000u, 0u, 0u},
        /* 01: Inside box (60,-40,-20) -> R_Sigma=0, airlock 50 < 100 -> HOLD_AIRLOCK_DWELL */
        {  60,  -40,  -20, 100u, 12u,  300u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u,  20u, 5000u, 0u, 0u},
        /* 02: Airlock 100 >= 100, commit_req == 0 -> HOLD_NO_COMMIT_REQ */
        {  60,  -40,  -20, 100u, 12u,  300u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 1u, 0x0101u, 0x0909u,  30u, 5000u, 0u, 0u},
        /* 03: commit_req == 1, missing external witness -> HOLD_NO_WITNESS (Theorem 1) */
        {  60,  -40,  -20, 100u, 12u,  300u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 0u, 0x0101u, 0x0000u,  40u, 5000u, 0u, 0u},
        /* 04: Full parallel + series pass + explicit W_ext -> OPEN_AUTHORIZED (5000 mV) */
        {  60,  -40,  -20, 100u, 12u,  300u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u,  50u, 5000u, 0u, 0u},
        /* 05: ISOMETRIC STALL: inside box (20,-10,-10) so R_Sigma==0 & F_haptic==0, f_series=1200 -> KILL_GOLGI_OVERLOAD */
        {  20,  -10,  -10, 100u, 12u, 1200u, 1200u, 50u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u,  60u, 5000u, 0u, 0u},
        /* 06: Clean frame while kill_latched -> stays KILL_LATCHED */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u,  70u, 5000u, 0u, 0u},
        /* 07: L01 reset with stale replay clock n=60 <= last_n=60 -> KILL_REPLAY_CLOCK */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u,  60u, 5000u, 1u, PSG_L01_MAGIC},
        /* 08: Authenticated L01 reset with rising n=90 -> HOLD (L01_RECOVERED) */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u,  90u, 5000u, 1u, PSG_L01_MAGIC},
        /* 09: Hexagonal lattice defect q1+q2+q3 = +5 != 0 -> TRAP_HEX_DEFECT */
        {  40,  -20,  -15, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 100u, 5000u, 0u, 0u},
        /* 10: Clean frame while trap_latched -> stays TRAP_LATCHED */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 110u, 5000u, 0u, 0u},
        /* 11: KILL > TRAP subsumption: Golgi overload while trap_latched -> escalates to KILL */
        {  20,  -10,  -10, 100u, 12u, 1500u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 120u, 5000u, 0u, 0u},
        /* 12: Valid L01 recovery at n=130 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 130u, 5000u, 1u, PSG_L01_MAGIC},
        /* 13: 1812 Moscow Ghost Win: u_gain=40 > 0, c_cost=95 => u_net=-55 < 0 -> TRAP_GHOST_WIN */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 40, 95u,  10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 140u, 5000u, 0u, 0u},
        /* 14: Valid L01 recovery at n=150 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 150u, 5000u, 1u, PSG_L01_MAGIC},
        /* 15: D108 Gate Damping Exhaustion: noise=850 drops gamma=160 < 200 -> TRAP_DAMPING_EXH */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u, 850u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 160u, 5000u, 0u, 0u},
        /* 16: Valid L01 recovery at n=170 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 170u, 5000u, 1u, PSG_L01_MAGIC},
        /* 17: Theorem 2 Sabotage: prev_gate==HOLD != OPEN & i_act=18 > i_leak=5 -> KILL_SABOTAGE_LEAK */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u, 18u, 5u, 60000u, 30, 10u,  10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 180u, 5000u, 0u, 0u},
        /* 18: Valid L01 recovery at n=190 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 190u, 5000u, 1u, PSG_L01_MAGIC},
        /* 19: Poincare Horizon Breach at INT16_MIN (-32768, 16384, 16384) -> KILL_POINCARE_HORIZON */
        {-32768, 16384, 16384, 100u, 12u, 200u, 1200u, 0u, 5u, 60000u, 30, 10u, 10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 200u, 5000u, 0u, 0u},
        /* 20: Valid L01 recovery at n=210 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 210u, 5000u, 1u, PSG_L01_MAGIC},
        /* 21: SosioNomos Breach during airlock dwell (10 < 100) -> immediate KILL_NOMOS_BREACH */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  10u, 100u, 0u, 1u, 1u, 1u, 0x0101u, 0x0909u, 220u, 5000u, 0u, 0u},
        /* 22: Valid L01 recovery at n=230 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 230u, 5000u, 1u, PSG_L01_MAGIC},
        /* 23: Self-witnessing wit_tag == cand_tag == 0x0101 -> KILL_SELF_WITNESS */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0101u, 240u, 5000u, 0u, 0u}
    };

    psg_state_t st;
    psg_state_init(&st);
    const char *wal_path = (argc > 1) ? argv[1] : NULL;

    for (int i = 0; i < 24; ++i) {
        psg_out_t o = psg_golgi_step(&st, &vecs[i]);
        if (i == 0) {
            assert_cond(o.gate == PSG_GATE_HOLD && o.f_haptic == 360u && o.u_act_mv == 0u, "Vec 00 parallel impedance HOLD");
        }
        if (i == 4) {
            assert_cond(o.gate == PSG_GATE_OPEN && o.u_act_mv == 5000u, "Vec 04 OPEN_AUTHORIZED");
        }
        if (i == 5) {
            assert_cond(o.r_sigma == 0u && o.f_haptic == 0u && o.gate == PSG_GATE_KILL && o.reason == PSG_RSN_GOLGI_OVERLOAD,
                        "Vec 05 isometric stall caught by series Golgi gate");
        }
        if (i == 11) {
            assert_cond(o.gate == PSG_GATE_KILL && o.reason == PSG_RSN_GOLGI_OVERLOAD,
                        "Vec 11 KILL > TRAP subsumption");
        }
        if (wal_path != NULL) {
            assert_cond(psg_append_wal_256b(wal_path, &st, &vecs[i], &o) == 0, "256B fsync WAL append");
        }
        printf("VEC %02d: %016" PRIX64 ":%u:%u:%u\n",
               i, o.parity_word, o.f_haptic, (unsigned)o.u_act_mv, (unsigned)o.gamma_out);
    }
    return 0;
}
