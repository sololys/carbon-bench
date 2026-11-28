#include <stdio.h>
#include "manifold_paradox_sluice.h"

static void emit(unsigned int idx, const mp_eval_out_t *o) {
    printf("P%02u: port=0x%02x open=%u c=%u u=(%d,%d,%d) g=0x%08x pi=(%llu,%lld,%llu) kill=%u trap=%u\n",
           idx,
           (unsigned int)o->port_verdict,
           o->gate_open ? 1u : 0u,
           (unsigned int)o->koord_ut.kart_id,
           (int)o->koord_ut.u.u1, (int)o->koord_ut.u.u2, (int)o->koord_ut.u.u3,
           (unsigned int)o->koord_ut.g,
           (unsigned long long)o->meter.pi_rosetta,
           (long long)o->meter.pi_loschmidt,
           (unsigned long long)o->meter.pi_godel,
           o->kill_laas_ut ? 1u : 0u,
           o->trap_laas_ut ? 1u : 0u);
}

int main(void) {
    /* Algebraic self-check: involution H_k^2 == I & atlas tau_10(tau_01(u)) == u */
    for (uint32_t i = 0u; i < 32u; ++i) {
        mp_koord_t ck = {(uint8_t)(i & 1u), {(int32_t)i * 3 - 40, (int32_t)i * -2 + 15, (int32_t)i}, i * 0x11111111u};
        uint32_t k = mp_mangfoldighet_nokkel32(0x6996A55Au, ck);
        uint32_t v = 0xCAFEBABEu ^ (i * 0x01020304u);
        if (mp_koblet_involutt32(mp_koblet_involutt32(v, k), k) != v) return 1;

        mp_vec3_i32_t u1 = {0, 0, 0}, u0_rt = {0, 0, 0};
        if (!mp_kart_0_til_1(ck.u, &u1) || !mp_kart_1_til_0(u1, &u0_rt)) return 1;
        if (u0_rt.u1 != ck.u.u1 || u0_rt.u2 != ck.u.u2 || u0_rt.u3 != ck.u.u3) return 1;
    }

    mp_sluse_ctx_t ctx = {
        .min_K            = {-100, -100, -100},
        .max_K            = { 100,  100,  100},
        .grunn_nokkel     = 0x6996A55Au,
        .tau_rosetta_hold = 4u,
        .q_commit_max     = 8u,
        .aktiv_g          = 0u,
        .trap_laas        = false,
        .kill_laas        = false
    };

    const mp_vec3_i32_t z3 = {0, 0, 0};
    mp_eval_out_t r;
    uint32_t b;

    /* P01 (Case 1): Boundary Moreau-Nash equilibrium u=(100,0,0), F=(+10,0,0), zero paradox -> OPEN (0xA5), switches to Chart 1 */
    mp_koord_t k1 = {0u, {100, 0, 0}, 0u};
    mp_vec3_i32_t f1 = {10, 0, 0};
    b = mp_pakk_billett32(ctx.grunn_nokkel, k1, f1);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k1, f1, false, z3, 0u, b, true, 8, 8, 0u, false, true, true);
    emit(1u, &r);
    mp_koord_t k_cur = r.koord_ut;

    /* P02: Replay old ticket b at evolved manifold fiber k_cur -> TRAP (0x5A) */
    mp_vec3_i32_t f1_c1 = {0, 10, 0};
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_cur, f1_c1, false, z3, 0u, b, true, 8, 8, 0u, false, true, true);
    emit(2u, &r);

    /* P03: Explicit l01_trap_clear -> HOLD (0x3C) */
    r = mp_evaluer_paradoks_sluse(&ctx, false, true, k_cur, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    emit(3u, &r);

    /* P04: Covariant Chart-1 equilibrium u_1=(40,80,0), F_1=(0,10,0) [d(tau_10)=(10,0,0)], overlap u_nabo=(100,0,0) -> OPEN */
    mp_vec3_i32_t nabo_exact = {100, 0, 0};
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_cur, f1_c1);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_cur, f1_c1, true, nabo_exact, 0u, b, true, 8, 8, 0u, false, true, true);
    emit(4u, &r);

    /* P05: Sync to interior (0, (20,0,0), 0x13579bdf), then zero motion F=(0,0,0) -> HOLD & exact g_ut == g_inn */
    mp_koord_t k_rest = {0u, {20, 0, 0}, 0x13579BDFu};
    (void)mp_evaluer_paradoks_sluse(&ctx, false, true, k_rest, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_rest, z3);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_rest, z3, false, z3, 0u, b, true, 0, 0, 0u, false, false, false);
    emit(5u, &r);

    /* P06: Interior step (20,0,0) + (50,0,0) -> u0=(70,0,0) > 60 -> auto-charts to c=1, u=(40,50,0) in HOLD */
    mp_vec3_i32_t f_step = {50, 0, 0};
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_rest, f_step);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_rest, f_step, false, z3, 0u, b, true, 5, 5, 0u, false, false, true);
    emit(6u, &r);
    k_cur = r.koord_ut;

    /* P07: Bounded Rosetta collar tension (pi_R = 3 <= tau_R = 4, covered by intervensjon=4) -> stays HOLD even with w_ext=1 */
    mp_vec3_i32_t nabo_drift3 = {72, -1, 0};
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_cur, z3);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_cur, z3, true, nabo_drift3, 4u, b, true, 0, 0, 0u, false, false, true);
    emit(7u, &r);
    k_cur = r.koord_ut;

    /* P08: Broken Rosetta seam (pi_R = 10 > tau_R = 4) -> sticky KILL (0x00) */
    mp_vec3_i32_t nabo_break = {80, 0, 0};
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_cur, z3);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_cur, z3, true, nabo_break, 4u, b, true, 0, 0, 0u, false, false, true);
    emit(8u, &r);

    /* P09: l01_kill_reset to k2=(0, (20,0,0), 0) -> HOLD (0x3C) */
    mp_koord_t k2 = {0u, {20, 0, 0}, 0u};
    r = mp_evaluer_paradoks_sluse(&ctx, true, false, k2, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    emit(9u, &r);

    /* P10 (Case 2): Loschmidt heat leak in HOLD (W=10, dF=8, b=0 -> pi_L = +2) -> TRAP (0x5A) */
    mp_vec3_i32_t f2 = {5, 0, 0};
    b = mp_pakk_billett32(ctx.grunn_nokkel, k2, f2);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k2, f2, false, z3, 0u, b, true, 10, 8, 0u, false, false, false);
    emit(10u, &r);

    /* P11: Clear TRAP to k1, then authorized Landauer commit cut (b=3 pruned bits, W=11, dF=8 -> pi_L=+3 <= 8) -> OPEN (0xA5) */
    (void)mp_evaluer_paradoks_sluse(&ctx, false, true, k1, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    b = mp_pakk_billett32(ctx.grunn_nokkel, k1, f1);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k1, f1, false, z3, 0u, b, true, 11, 8, 3u, true, true, true);
    emit(11u, &r);
    k_cur = r.koord_ut;

    /* P12: Perpetual-motion / Maxwell-demon bluff (W=0, dF=5, b=10 -> q_net = -15 < 0) -> sticky KILL (0x00) */
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_cur, f1_c1);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_cur, f1_c1, false, z3, 0u, b, true, 0, 5, 10u, true, true, true);
    emit(12u, &r);

    /* P13 (Case 3): Reset to k2, then Godel self-reference paradox (claim OPEN while moving F=(5,0,0) -> pi_G=5) -> KILL (0x00) */
    (void)mp_evaluer_paradoks_sluse(&ctx, true, false, k2, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    b = mp_pakk_billett32(ctx.grunn_nokkel, k2, f2);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k2, f2, false, z3, 0u, b, true, 8, 8, 0u, false, true, true);
    emit(13u, &r);

    /* P14: Reset to 3-wall corner (100,-100,100), F=(30,-40,50) in normal cone, claim_open=1 -> pi_G=0 -> OPEN (0xA5) */
    mp_koord_t k_corner = {0u, {100, -100, 100}, 0u};
    mp_vec3_i32_t f_cone = {30, -40, 50};
    (void)mp_evaluer_paradoks_sluse(&ctx, true, false, k_corner, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_corner, f_cone);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_corner, f_cone, false, z3, 0u, b, true, 0, 0, 0u, false, true, true);
    emit(14u, &r);
    k_cur = r.koord_ut;

    /* P15: Oblique wall overshoot in Chart 1 F_1=(-15,20,0) [F_0=(20,15,0)], claim_open=0 -> TRAP (0x5A) */
    mp_vec3_i32_t f_obl_c1 = {-15, 20, 0};
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_cur, f_obl_c1);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_cur, f_obl_c1, false, z3, 0u, b, true, 0, 0, 0u, false, false, true);
    emit(15u, &r);

    /* P16: Blocked free return from TRAP without l01_trap_clear -> stays TRAP (0x5A) */
    b = mp_pakk_billett32(ctx.grunn_nokkel, k_cur, z3);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_cur, z3, false, z3, 0u, b, true, 0, 0, 0u, false, false, true);
    emit(16u, &r);

    /* P17: Clear TRAP, then Chart-1 INT32_MAX+20 overflow attack -> sticky KILL (0x00) */
    (void)mp_evaluer_paradoks_sluse(&ctx, false, true, k_cur, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    mp_koord_t k_ovf = {1u, {0, 2147483640, 0}, ctx.aktiv_g};
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k_ovf, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    emit(17u, &r);

    /* P18: Reset to origin, then !speil_puls_ok wire-cut shortcut -> sticky KILL (0x00) */
    mp_koord_t k0 = {0u, {0, 0, 0}, 0u};
    (void)mp_evaluer_paradoks_sluse(&ctx, true, false, k0, z3, false, z3, 0u, 0u, true, 0, 0, 0u, false, false, false);
    b = mp_pakk_billett32(ctx.grunn_nokkel, k0, z3);
    r = mp_evaluer_paradoks_sluse(&ctx, false, false, k0, z3, false, z3, 0u, b, false, 0, 0, 0u, false, false, true);
    emit(18u, &r);

    return 0;
}
