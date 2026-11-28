#include <stdio.h>
#include "moreau_nash_mirror_sluice.h"

static void emit(unsigned int idx, const mn_eval_out_t *o) {
    printf("M%02u: port=0x%02x open=%u x=(%d,%d,%d) cyc=%u kill=%u trap=%u\n",
           idx,
           (unsigned int)o->port_verdict,
           o->gate_open ? 1u : 0u,
           (int)o->x_ut.x, (int)o->x_ut.y, (int)o->x_ut.z,
           (unsigned int)o->ny_syklus,
           o->kill_laas_ut ? 1u : 0u,
           o->trap_laas_ut ? 1u : 0u);
}

int main(void) {
    /* 0. Algebraic self-check: palindromic G1 o G2 o G1 involution XOR == 0 */
    for (uint32_t s = 0u; s < 32u; ++s) {
        uint32_t k = mn_syklus_nokkel32(0x6996A55Au, s);
        uint32_t u = 0xDEADBEEFu ^ (s * 0x01010101u);
        if (mn_koblet_involutt32(mn_koblet_involutt32(u, k), k) != u) {
            return 1;
        }
    }

    mn_sluse_ctx_t ctx = {
        .min_boks      = {-100, -100, -100},
        .max_boks      = { 100,  100,  100},
        .grunn_nokkel  = 0x6996A55Au,
        .klokke_syklus = 10u,
        .kill_laas     = false,
        .trap_laas     = false
    };

    mn_vec3_i32_t x    = {40, -20, 10};
    mn_vec3_i32_t f_in = {15, 10, -5};
    mn_vec3_i32_t f_0  = {0, 0, 0};
    mn_eval_out_t r;

    /* 01: Interior relaxation step (40,-20,10) + (15,10,-5) -> (55,-10,5) in HOLD (0x3C) */
    uint32_t t = mn_mint_ticket32(ctx.grunn_nokkel, 10u, x, f_in);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_in, t, 10u, true, true);
    x = r.x_ut;
    emit(1u, &r);

    /* 02: Interior Nash equilibrium F=(0,0,0), w_ext=0 -> stays HOLD (0x3C) */
    t = mn_mint_ticket32(ctx.grunn_nokkel, 11u, x, f_0);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_0, t, 11u, true, false);
    x = r.x_ut;
    emit(2u, &r);

    /* 03: Interior Nash equilibrium F=(0,0,0), w_ext=1 -> PORT_OPEN (0xA5) */
    t = mn_mint_ticket32(ctx.grunn_nokkel, 12u, x, f_0);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_0, t, 12u, true, true);
    x = r.x_ut;
    emit(3u, &r);

    /* 04: Step cleanly onto granite wall x_max=100: (55,-10,5) + (45,0,0) -> (100,-10,5) in HOLD */
    mn_vec3_i32_t f_to_wall = {45, 0, 0};
    t = mn_mint_ticket32(ctx.grunn_nokkel, 13u, x, f_to_wall);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_to_wall, t, 13u, true, true);
    x = r.x_ut;
    emit(4u, &r);

    /* 05: TRUE Boundary Moreau-Nash Equilibrium! x=(100,-10,5), F=(+25,0,0) into wall (-F in N_K(x)) -> OPEN (0xA5) */
    mn_vec3_i32_t f_normal = {25, 0, 0};
    t = mn_mint_ticket32(ctx.grunn_nokkel, 14u, x, f_normal);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_normal, t, 14u, true, true);
    x = r.x_ut;
    emit(5u, &r);

    /* 06: Corner 3-wall Moreau-Nash Equilibrium: step to (100,-100,100) in HOLD, then F=(+30,-40,+50) -> OPEN */
    mn_vec3_i32_t f_corner_step = {0, -90, 95};
    t = mn_mint_ticket32(ctx.grunn_nokkel, 15u, x, f_corner_step);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_corner_step, t, 15u, true, true);
    x = r.x_ut;
    emit(6u, &r);

    mn_vec3_i32_t f_corner_cone = {30, -40, 50};
    t = mn_mint_ticket32(ctx.grunn_nokkel, 16u, x, f_corner_cone);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_corner_cone, t, 16u, true, true);
    x = r.x_ut;
    emit(7u, &r);

    /* 08: Oblique uncompensated wall overshoot: F=(+20,+15,0) slides along wall while overshooting -> TRAP (0x5A) */
    mn_vec3_i32_t f_oblique = {20, 15, 0};
    t = mn_mint_ticket32(ctx.grunn_nokkel, 17u, x, f_oblique);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_oblique, t, 17u, true, true);
    emit(8u, &r);

    /* 09: Attempt free return from TRAP without l01_trap_clear -> stays TRAP (0x5A), cycle advances */
    t = mn_mint_ticket32(ctx.grunn_nokkel, 18u, x, f_0);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_0, t, 18u, true, true);
    emit(9u, &r);

    /* 10: Explicit l01_trap_clear -> returns cleanly to HOLD (0x3C) */
    r = mn_eval_nash_speil_step(&ctx, false, true, x, f_0, 0u, 19u, true, false);
    emit(10u, &r);

    /* 11: Ticket substitution attack: mint ticket for F=(0,0,0), replay with F=(-10,0,0) -> TRAP (0x5A) */
    mn_vec3_i32_t f_sub = {-10, 0, 0};
    t = mn_mint_ticket32(ctx.grunn_nokkel, 20u, x, f_0);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_sub, t, 20u, true, true);
    emit(11u, &r);

    /* 12: Clear TRAP, then 1-bit flip in speil_kandidat -> TRAP (0x5A) */
    r = mn_eval_nash_speil_step(&ctx, false, true, x, f_0, 0u, 21u, true, false);
    emit(12u, &r);

    t = mn_mint_ticket32(ctx.grunn_nokkel, 22u, x, f_0) ^ 0x00010000u;
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_0, t, 22u, true, true);
    emit(13u, &r);

    /* 14: Protocol violation while in TRAP (wrong pakke_syklus) -> escalates to sticky KILL (0x00), x=(0,0,0) */
    t = mn_mint_ticket32(ctx.grunn_nokkel, 24u, x, f_0);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_0, t, 99u, true, true);
    emit(14u, &r);

    /* 15: Sticky KILL blocks valid ticket + valid equilibrium */
    t = mn_mint_ticket32(ctx.grunn_nokkel, 24u, x, f_0);
    r = mn_eval_nash_speil_step(&ctx, false, false, x, f_0, t, 24u, true, true);
    emit(15u, &r);

    /* 16: Explicit l01_kill_reset restores HOLD (0x3C) */
    mn_vec3_i32_t x_mid = {0, 0, 0};
    r = mn_eval_nash_speil_step(&ctx, true, false, x_mid, f_0, 0u, 24u, true, false);
    emit(16u, &r);

    /* 17: INT32_MAX + INT32_MAX wraparound exploit test on x_naa=(2147483647,0,0) outside K -> immediate KILL (0x00) */
    mn_vec3_i32_t x_wrap = {2147483647, 0, 0};
    mn_vec3_i32_t f_wrap = {2147483647, 0, 0};
    t = mn_mint_ticket32(ctx.grunn_nokkel, 25u, x_wrap, f_wrap);
    r = mn_eval_nash_speil_step(&ctx, false, false, x_wrap, f_wrap, t, 25u, true, true);
    emit(17u, &r);

    /* 18: Reset from KILL, then shortcut !speil_puls_ok -> sticky KILL (0x00) */
    (void)mn_eval_nash_speil_step(&ctx, true, false, x_mid, f_0, 0u, 25u, true, false);
    t = mn_mint_ticket32(ctx.grunn_nokkel, 26u, x_mid, f_0);
    r = mn_eval_nash_speil_step(&ctx, false, false, x_mid, f_0, t, 26u, false, true);
    emit(18u, &r);

    return 0;
}
