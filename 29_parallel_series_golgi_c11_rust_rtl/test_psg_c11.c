/* ============================================================================
 * Cell 29 — test_psg_c11.c
 * 36-Vector Canonical Suite + Zero-Threshold & Point-Box Guards + INT16_MIN +
 * 0xFFFF Commit Saturation + Mode-0600 Durable-First WAL Fault Injection (/dev/full)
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

    /* 2. Verify saturating commit_count at 0xFFFF (never wraps to 0) */
    {
        psg_state_t st_sat;
        psg_state_init(&st_sat);
        st_sat.commit_count = 0xFFFEu;
        psg_frame_t f_sat = { 0, 0, 0, 100u, 12u, 100u, 1200u, 0u, 5u, 60000u, 30, 10u, 0u, 0u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 10u, 5000u, 0u, 0u };
        psg_out_t o1 = psg_golgi_step(&st_sat, &f_sat);
        f_sat.n = 20u;
        psg_out_t o2 = psg_golgi_step(&st_sat, &f_sat);
        f_sat.n = 30u;
        psg_out_t o3 = psg_golgi_step(&st_sat, &f_sat);
        assert_cond(o1.gate == PSG_GATE_OPEN && o1.commit_count == 0xFFFFu, "commit_count reaches 0xFFFF");
        assert_cond(o2.gate == PSG_GATE_OPEN && o2.commit_count == 0xFFFFu, "commit_count saturates at 0xFFFF (2)");
        assert_cond(o3.gate == PSG_GATE_OPEN && o3.commit_count == 0xFFFFu, "commit_count saturates at 0xFFFF (3)");
    }

    /* 3. Deliverable (e): Durable-First WAL fault injection (open & /dev/full ENOSPC write) */
    {
        psg_state_t st_io;
        psg_state_init(&st_io);
        memset(st_io.sha256_head, 0xA7, 32u);
        uint8_t saved_head[32];
        memcpy(saved_head, st_io.sha256_head, 32u);

        psg_frame_t f_ok = { 20, -10, -10, 100u, 12u, 200u, 1200u, 0u, 5u, 60000u, 30, 10u, 10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 10u, 5000u, 0u, 0u };
        psg_out_t o_ok = psg_golgi_step(&st_io, &f_ok);
        assert_cond(o_ok.gate == PSG_GATE_OPEN && o_ok.u_act_mv == 5000u, "Pre-WAL step OPEN");

        /* Fault 1: open() failure on missing directory */
        int rc_open = psg_append_wal_256b("/nonexistent_psg_dir_cell29/wal.bin", &st_io, &f_ok, &o_ok);
        assert_cond(rc_open == -1, "WAL open failure returns -1");
        assert_cond(memcmp(st_io.sha256_head, saved_head, 32u) == 0, "sha256_head untouched on open failure");
        assert_cond(st_io.kill_latched == 1u && o_ok.gate == PSG_GATE_KILL && o_ok.reason == PSG_RSN_WAL_IO_FAIL && o_ok.u_act_mv == 0u,
                    "Fail-closed KILL + 0 mV on open failure");

        /* Fault 2: mid-stream write() ENOSPC failure on /dev/full */
        if (access("/dev/full", W_OK) == 0) {
            psg_state_t st_full;
            psg_state_init(&st_full);
            memset(st_full.sha256_head, 0x5C, 32u);
            memcpy(saved_head, st_full.sha256_head, 32u);
            psg_out_t o_full = psg_golgi_step(&st_full, &f_ok);
            assert_cond(o_full.gate == PSG_GATE_OPEN && o_full.u_act_mv == 5000u, "Pre-/dev/full step OPEN");

            int rc_full = psg_append_wal_256b("/dev/full", &st_full, &f_ok, &o_full);
            assert_cond(rc_full == -1, "/dev/full ENOSPC write failure returns -1");
            assert_cond(memcmp(st_full.sha256_head, saved_head, 32u) == 0, "sha256_head untouched on write/ENOSPC failure");
            assert_cond(st_full.kill_latched == 1u && o_full.gate == PSG_GATE_KILL && o_full.reason == PSG_RSN_WAL_IO_FAIL && o_full.u_act_mv == 0u,
                        "Fail-closed KILL + 0 mV on /dev/full ENOSPC");
        }
    }

    /* 4. Canonical 36-vector sequence (including all 5 zero-threshold fractures & box_lim == 0) */
    const psg_frame_t vecs[36] = {
        /* 00: Outside box (130,-80,-50) -> R_Sigma=30, F_haptic=360, HOLD_PARALLEL_IMP */
        { 130,  -80,  -50, 100u, 12u,  300u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u,  10u, 5000u, 0u, 0u},
        /* 01: Inside box (60,-40,-20) -> R_Sigma=0, airlock 50 < 100 -> HOLD_AIRLOCK_DWELL */
        {  60,  -40,  -20, 100u, 12u,  300u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u,  20u, 5000u, 0u, 0u},
        /* 02: Airlock 100 >= 100, commit_req == 0 -> HOLD_NO_COMMIT_REQ */
        {  60,  -40,  -20, 100u, 12u,  300u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 1u, 0x0101u, 0x0909u,  30u, 5000u, 0u, 0u},
        /* 03: commit_req == 1, missing external witness -> HOLD_NO_WITNESS */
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
        /* 13: 1812 Ghost Win: u_gain=40 > 0, c_cost=95 => u_net=-55 < 0 -> TRAP_GHOST_WIN */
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
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0101u, 240u, 5000u, 0u, 0u},
        /* 24: Valid L01 recovery at n=250 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 250u, 5000u, 1u, PSG_L01_MAGIC},
        /* 25: Deliverable (d1): Degenerate k_imp == 0 -> KILL_ZERO_THRESHOLD (0x0B) */
        {  20,  -10,  -10, 100u,  0u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 260u, 5000u, 0u, 0u},
        /* 26: Valid L01 recovery at n=270 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 270u, 5000u, 1u, PSG_L01_MAGIC},
        /* 27: Deliverable (d2): Degenerate gamma_min == 0 -> KILL_ZERO_THRESHOLD (0x0B) */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u,   0u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 280u, 5000u, 0u, 0u},
        /* 28: Valid L01 recovery at n=290 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 290u, 5000u, 1u, PSG_L01_MAGIC},
        /* 29: Deliverable (d3): Degenerate airlock_req == 0 -> KILL_ZERO_THRESHOLD (0x0B) */
        {  20,  -10,  -10, 100u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u,   0u,   0u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 300u, 5000u, 0u, 0u},
        /* 30: Valid L01 recovery at n=310 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 310u, 5000u, 1u, PSG_L01_MAGIC},
        /* 31: Deliverable (d4): Degenerate f_golgi_max == 0 -> KILL_ZERO_THRESHOLD (0x0B) */
        {  20,  -10,  -10, 100u, 12u,    0u,    0u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 320u, 5000u, 0u, 0u},
        /* 32: Valid L01 recovery at n=330 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 330u, 5000u, 1u, PSG_L01_MAGIC},
        /* 33: Deliverable (d5): Degenerate r_sq_max == 0 -> KILL_ZERO_THRESHOLD (0x0B) */
        {   0,    0,    0, 100u, 12u,  200u, 1200u,  0u, 5u,     0u, 30, 10u,  10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 340u, 5000u, 0u, 0u},
        /* 34: Valid L01 recovery at n=350 -> HOLD */
        {   0,    0,    0, 100u, 12u,    0u, 1200u,  0u, 5u, 60000u, 20, 10u,  10u, 10u, 200u,  50u, 100u, 0u, 0u, 0u, 0u, 0x0101u, 0x0000u, 350u, 5000u, 1u, PSG_L01_MAGIC},
        /* 35: Point-box box_lim == 0 at origin (0,0,0) with valid thresholds & W_ext -> OPEN_AUTHORIZED */
        {   0,    0,    0,   0u, 12u,  200u, 1200u,  0u, 5u, 60000u, 30, 10u,  10u, 10u, 200u, 100u, 100u, 0u, 0u, 1u, 1u, 0x0101u, 0x0909u, 360u, 5000u, 0u, 0u}
    };

    psg_state_t st;
    psg_state_init(&st);
    const char *wal_path = (argc > 1) ? argv[1] : NULL;

    for (int i = 0; i < 36; ++i) {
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
        if (i == 25 || i == 27 || i == 29 || i == 31 || i == 33) {
            assert_cond(o.gate == PSG_GATE_KILL && o.reason == PSG_RSN_ZERO_THRESHOLD && o.u_act_mv == 0u,
                        "Vec zero-threshold rejected to KILL (0x0B)");
        }
        if (i == 35) {
            assert_cond(o.gate == PSG_GATE_OPEN && o.u_act_mv == 5000u && o.commit_count == 2u,
                        "Vec 35 origin point-box (box_lim == 0) OPEN");
        }
        if (wal_path != NULL) {
            assert_cond(psg_append_wal_256b(wal_path, &st, &vecs[i], &o) == 0, "256B fsync WAL append");
        }
        printf("VEC %02d: %016" PRIX64 ":%u:%u:%u\n",
               i, o.parity_word, o.f_haptic, (unsigned)o.u_act_mv, (unsigned)o.gamma_out);
    }
    return 0;
}
