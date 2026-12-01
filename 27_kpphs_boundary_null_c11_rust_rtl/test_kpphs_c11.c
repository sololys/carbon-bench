/* ============================================================================
 * carbon-bench // Cell 27 — test_kpphs_c11.c
 * 24-Vector Canonical Suite + Portable u128 + Zero-Deadband + 384 B fsync Test
 * ============================================================================ */

#include <stdio.h>
#include <stdlib.h>
#include "kpphs_boundary_null.h"

static void assert_cond(int ok, const char *msg) {
    if (!ok) {
        fprintf(stderr, "[FAIL] %s\n", msg);
        exit(1);
    }
}

int main(int argc, char **argv) {
    /* 1. Verify portable 128-bit rational cross-multiplication near 2^64-1 */
    uint64_t big_a = 0xFFFFFFFFFFFFFF00ULL;
    uint64_t big_b = 0xFFFFFFFFFFFFFF01ULL;
    assert_cond(kpphs_rat64_le(big_a, big_b, big_a, big_b) == 1, "u128 reflexivity");
    assert_cond(kpphs_rat64_le(big_a, big_b, big_b, big_a) == 1, "u128 strict ordering");
    assert_cond(kpphs_rat64_le(big_b, big_a, big_a, big_b) == 0, "u128 reverse ordering");

    /* 2. Verify convergent step_s reaches exact 0 residual even for shift = 5 */
    int16_t k_test = 0;
    for (int i = 0; i < 40; ++i) {
        k_test = kpphs_step_s(k_test, -17, 5);
    }
    assert_cond(k_test == -17, "step_s exact convergence to -17 without deadband");

    /* 3. Canonical 24-vector sequence */
    const kpphs_frame_t vecs[24] = {
        /* 00: Large initial misfit -> HOLD relaxing, E_perp dominates */
        { 32,  24, 2, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u,  10u, 500u,  100, 100u, 1u, 50000u, 1u, 1u, 100u, 0u, 0u},
        /* 01: Relax toward (12, -8), within tol=50000, no external witness -> HOLD_NO_WITNESS */
        { 12,  -8, 1, 0, 1, 0, 0x0101u, 0x0000u, 0u, 10u,  20u, 500u,  100, 100u, 1u, 50000u, 1u, 1u, 100u, 0u, 0u},
        /* 02..07: Rapid s=1 relaxation down into |diff| <= 3 (< 2^3 deadband) */
        { 12,  -8, 1, 0, 1, 0, 0x0101u, 0x0000u, 0u, 10u,  30u, 500u,  100, 100u, 1u, 50000u, 1u, 1u, 100u, 0u, 0u},
        { 12,  -8, 1, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u,  40u, 500u,  100, 100u, 1u, 50000u, 1u, 1u, 100u, 0u, 0u},
        { 12,  -8, 1, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u,  50u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 0u, 0u},
        { 12,  -8, 1, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u,  60u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 0u, 0u},
        { 12,  -8, 1, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u,  70u, 500u,  100, 100u, 1u,     0u, 1u, 1u, 100u, 0u, 0u},
        { 12,  -8, 1, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u,  80u, 500u,  100, 100u, 1u,     0u, 1u, 1u, 100u, 0u, 0u},
        /* 08..10: s=3 deadband tail (|diff| < 8 -> step_s steps by 1 all the way to N_O == 0!) */
        { 12,  -8, 3, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u,  90u, 500u,  100, 100u, 1u,     0u, 1u, 1u, 100u, 0u, 0u},
        { 12,  -8, 3, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u, 100u, 500u,  100, 100u, 1u,     0u, 1u, 1u, 100u, 0u, 0u},
        /* 10: Exact N_O == 0 reached & comm_norm == 0 allowed ON the manifold -> OPEN_AUTH */
        { 12,  -8, 3, 0, 1, 1, 0x0101u, 0x0909u, 0u,  0u, 110u, 500u,  100, 100u, 1u,     0u, 1u, 1u, 100u, 0u, 0u},
        /* 11: Exact N_O == 0 with commit_req == 0 -> stays in HOLD (u = 0) */
        { 12,  -8, 3, 0, 0, 1, 0x0101u, 0x0909u, 0u, 10u, 120u, 500u,  100, 100u, 1u,     0u, 1u, 1u, 100u, 0u, 0u},
        /* 12: Away from manifold (N_O > 0) with [H_X, O_K] == 0 -> TRAP_DARK_SUBSPACE */
        {100, 100, 2, 0, 1, 1, 0x0101u, 0x0909u, 0u,  0u, 130u, 500u,  100, 100u, 1u, 50000u, 1u, 1u, 100u, 0u, 0u},
        /* 13: Clean frame while trap_latched -> stays TRAP_LATCHED */
        { 12,  -8, 2, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u, 140u, 500u,  100, 100u, 1u, 50000u, 1u, 1u, 100u, 0u, 0u},
        /* 14: Authenticated Level 01 recovery -> HOLD (L01_RECOVERED) */
        {  0,   0, 2, 0, 0, 0, 0x0101u, 0x0000u, 0u, 10u, 150u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 1u, KPPHS_L01_MAGIC},
        /* 15: Boundary pole N_h == 0 (h == 0 -> -ln 0 == +inf) -> 1-cycle KILL_BARRIER_POLE */
        { 10,  10, 2, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u, 160u, 500u,    0, 100u, 1u,   500u, 1u, 1u, 100u, 0u, 0u},
        /* 16: Clean frame while kill_latched -> stays KILL_LATCHED */
        { 10,  10, 2, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u, 170u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 0u, 0u},
        /* 17: L01 reset attempted with REPLAY n == 160 <= last_n -> rejected, stays KILL_LATCHED */
        {  0,   0, 2, 0, 0, 0, 0x0101u, 0x0000u, 0u, 10u, 160u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 1u, KPPHS_L01_MAGIC},
        /* 18: Valid L01 reset with rising n = 180 -> HOLD (L01_RECOVERED) */
        {  0,   0, 2, 0, 0, 0, 0x0101u, 0x0000u, 0u, 10u, 180u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 1u, KPPHS_L01_MAGIC},
        /* 19: Replay n == 180 on normal frame -> 1-cycle KILL_REPLAY_CLOCK */
        { 10,  10, 2, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u, 180u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 0u, 0u},
        /* 20: Valid L01 reset at n = 190 -> HOLD */
        {  0,   0, 2, 0, 0, 0, 0x0101u, 0x0000u, 0u, 10u, 190u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 1u, KPPHS_L01_MAGIC},
        /* 21: Temporal horizon breach n = 250 > n_star = 200 -> 1-cycle KILL_HORIZON */
        { 10,  10, 2, 0, 1, 1, 0x0101u, 0x0909u, 0u, 10u, 250u, 200u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 0u, 0u},
        /* 22: Valid L01 reset at n = 260 -> HOLD */
        {  0,   0, 2, 0, 0, 0, 0x0101u, 0x0000u, 0u, 10u, 260u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 1u, KPPHS_L01_MAGIC},
        /* 23: Self-witnessing wit_tag == cand_tag == 0x0101 -> 1-cycle KILL_SELF_WITNESS */
        { 10,  10, 2, 0, 1, 1, 0x0101u, 0x0101u, 0u, 10u, 270u, 500u,  100, 100u, 1u,   500u, 1u, 1u, 100u, 0u, 0u}
    };

    kpphs_state_t st;
    kpphs_state_init(&st);

    const char *wal_path = (argc > 1) ? argv[1] : NULL;

    for (int i = 0; i < 24; ++i) {
        kpphs_out_t o = kpphs_boundary_null_step(&st, &vecs[i]);
        /* Exact POVM trace conservation invariant */
        assert_cond(o.w_pass + o.w_perp == o.w_tot, "POVM trace conservation W_pass + W_perp == W_tot");
        if (i == 10) {
            assert_cond(o.n_o == 0ULL && o.gate == KPPHS_GATE_OPEN, "Vec 10 exact boundary-null OPEN");
        }
        if (i == 11) {
            assert_cond(o.n_o == 0ULL && o.gate == KPPHS_GATE_HOLD, "Vec 11 one-way HOLD at N_O == 0");
        }
        if (i == 12) {
            assert_cond(o.gate == KPPHS_GATE_TRAP, "Vec 12 dark-subspace TRAP");
        }
        if (i == 15) {
            assert_cond(o.gate == KPPHS_GATE_KILL && o.reason == KPPHS_RSN_KILL_BARRIER_POLE, "Vec 15 barrier KILL");
        }
        if (wal_path != NULL) {
            assert_cond(kpphs_wal_append_fsync(wal_path, (uint32_t)i, &vecs[i], &o) == 0, "fsync WAL write");
        }
        printf("VEC %02d: %016llX:%llu:%d,%d,%d\n",
               i,
               (unsigned long long)o.parity_word,
               (unsigned long long)o.n_o,
               (int)o.k00, (int)o.k01, (int)o.k11);
    }
    return 0;
}
