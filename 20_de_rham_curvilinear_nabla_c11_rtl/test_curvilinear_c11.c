#define _POSIX_C_SOURCE 200809L
#include "curvilinear_nabla_sluice.h"

#include <stdio.h>

static void sync_grad_edges(cn_frame_in_t *f) {
    int32_t g[12];
    cn_grad_cell(f->f_corners, g);
    for (int k = 0; k < 12; ++k) f->e_edges[k] = (int16_t)g[k];
}

static cn_frame_in_t make_cart_base(uint32_t act, uint32_t wit) {
    cn_frame_in_t f;
    f.s_anchor = 0xCAFE12A5u;
    f.q_pass1  = 0x31415926u;
    f.q_pass2  = 0x31415926u;
    f.y_cand   = cn_nlk_involute(f.s_anchor, f.q_pass1);

    f.coord_sys        = CN_COORD_CARTESIAN;
    f.at_radial_origin = false;
    f.at_north_pole    = false;

    const int16_t fc[8] = { 100, -250, 320, 40, -150, 610, 80, -490 };
    for (int i = 0; i < 8; ++i) f.f_corners[i] = fc[i];
    sync_grad_edges(&f);

    const int16_t a_v[12] = { 21, -45, 73, -12, 64, 31, -52, 19, -81, 44, 15, -27 };
    int32_t ca[6];
    cn_curl_cell(a_v, ca);
    for (int m = 0; m < 6; ++m) f.b_faces[m] = (int16_t)ca[m];
    f.q_source = 0;

    const int16_t st[7] = { 500, 400, 600, 550, 450, 300, 700 };
    for (int s = 0; s < 7; ++s) f.s_star[s] = st[s];
    for (int m = 0; m < 6; ++m) f.hodge_w[m] = 1u;

    f.lap_source         = 0L;
    f.lap_open_max       = 50L;
    f.lap_kill_max       = 2000L;
    f.require_exact_grad = true;
    f.require_curl_zero  = true;
    f.mandate_granted    = true;
    f.action_id          = act;
    f.witness_id         = wit;
    f.async_kill_n       = true;
    f.l01_kill_reset     = false;
    f.l01_trap_clear     = false;
    return f;
}

int main(void) {
    cn_ctx_t ctx;
    cn_init(&ctx);

    cn_frame_in_t frames[20];
    const char *names[20] = {
        "V01", "V02", "V03", "V04", "V05", "V06", "V07",
        "V08", "V09", "V10", "V11", "V12", "V13", "V14",
        "V15", "V16", "V17", "V18", "V19", "V20"
    };

    /* V01: Cartesian (x,y,z), W=[1,1,1,1,1,1], curl(grad)==0, div(curl)==0, lap==0 -> OPEN 0xA5 */
    frames[0] = make_cart_base(0x601u, 0xF001u);

    /* V02: Cylindrical (s,phi,z) off-axis: W_s- = 1, W_s+ = 3, s = [300, 600, 200, 300, 300, 300, 300]
     *      => 1*(600-300) + 3*(200-300) = +300 - 300 == 0! -> OPEN 0xA5 */
    frames[1] = make_cart_base(0x602u, 0xF002u);
    frames[1].coord_sys  = CN_COORD_CYLINDRICAL;
    frames[1].hodge_w[0] = 1u; frames[1].hodge_w[1] = 3u;
    frames[1].hodge_w[2] = 2u; frames[1].hodge_w[3] = 2u;
    frames[1].hodge_w[4] = 2u; frames[1].hodge_w[5] = 2u;
    frames[1].s_star[0] = 300; frames[1].s_star[1] = 600; frames[1].s_star[2] = 200;
    frames[1].s_star[3] = 300; frames[1].s_star[4] = 300; frames[1].s_star[5] = 300; frames[1].s_star[6] = 300;

    /* V03: Cylindrical AT z-AXIS (s_in == 0): pinched axis wedge!
     *      f(u1=0, u2=0, z) == f(u1=0, u2=1, z) => e[4]=0, e[6]=0; b[0]=0, W[0]=0, line charge q=400 on b[1]=400 -> OPEN 0xA5 */
    frames[2] = make_cart_base(0x603u, 0xF003u);
    frames[2].coord_sys        = CN_COORD_CYLINDRICAL;
    frames[2].at_radial_origin = true;
    frames[2].f_corners[2] = frames[2].f_corners[0];
    frames[2].f_corners[6] = frames[2].f_corners[4];
    sync_grad_edges(&frames[2]);
    for (int m = 0; m < 6; ++m) frames[2].b_faces[m] = 0;
    frames[2].b_faces[1] = 400;
    frames[2].q_source   = 400;
    frames[2].hodge_w[0] = 0u; frames[2].hodge_w[1] = 2u;
    frames[2].s_star[0] = 500; frames[2].s_star[1] = 9999; frames[2].s_star[2] = 300;
    frames[2].s_star[3] = 500; frames[2].s_star[4] = 500; frames[2].s_star[5] = 500; frames[2].s_star[6] = 500;
    frames[2].lap_source = -400L; /* 2*(300-500) = -400 line source balanced! */

    /* V04: Spherical (r,theta,phi) Vacuum Coulomb 1/r at r=2!
     *      W_r- = 1*2 = 2, W_r+ = 2*3 = 6; s(r=1)=600, s(r=2)=300, s(r=3)=200
     *      => 2*(600-300) + 6*(200-300) = +600 - 600 == 0 EXACT! -> OPEN 0xA5 */
    frames[3] = make_cart_base(0x604u, 0xF004u);
    frames[3].coord_sys  = CN_COORD_SPHERICAL;
    frames[3].hodge_w[0] = 2u; frames[3].hodge_w[1] = 6u;
    frames[3].hodge_w[2] = 4u; frames[3].hodge_w[3] = 4u;
    frames[3].hodge_w[4] = 4u; frames[3].hodge_w[5] = 4u;
    frames[3].s_star[0] = 300; frames[3].s_star[1] = 600; frames[3].s_star[2] = 200;
    frames[3].s_star[3] = 300; frames[3].s_star[4] = 300; frames[3].s_star[5] = 300; frames[3].s_star[6] = 300;

    /* V05: Spherical AT NUCLEUS (r_in=0) AND NORTH POLE (theta_in=0) simultaneously!
     *      All r=0 vertices equal (fc[0]=fc[2]=fc[4]=fc[6]=600) AND theta=0 phi-pair equal (fc[5]=fc[1]=300)
     *      => e[4]=e[6]=e[8]=e[9]=e[10]=0, curl(grad)==0 on pinched spherical pyramid!
     *      Gauss point nucleus charge q=600 -> b[0]=0, b[1]=600, b[2]=0, W[0]=0, W[2]=0 -> OPEN 0xA5 */
    frames[4] = make_cart_base(0x605u, 0xF005u);
    frames[4].coord_sys        = CN_COORD_SPHERICAL;
    frames[4].at_radial_origin = true;
    frames[4].at_north_pole    = true;
    frames[4].f_corners[0] = 600; frames[4].f_corners[2] = 600;
    frames[4].f_corners[4] = 600; frames[4].f_corners[6] = 600;
    frames[4].f_corners[1] = 300; frames[4].f_corners[5] = 300;
    frames[4].f_corners[3] = 280; frames[4].f_corners[7] = 260;
    sync_grad_edges(&frames[4]);
    for (int m = 0; m < 6; ++m) frames[4].b_faces[m] = 0;
    frames[4].b_faces[1] = 600;
    frames[4].q_source   = 600;
    frames[4].hodge_w[0] = 0u; frames[4].hodge_w[1] = 2u;
    frames[4].hodge_w[2] = 0u; frames[4].hodge_w[3] = 1u;
    frames[4].hodge_w[4] = 1u; frames[4].hodge_w[5] = 1u;
    frames[4].s_star[0] = 600; frames[4].s_star[1] = 0;   frames[4].s_star[2] = 300;
    frames[4].s_star[3] = 0;   frames[4].s_star[4] = 600; frames[4].s_star[5] = 600; frames[4].s_star[6] = 600;
    frames[4].lap_source = -600L; /* 2*(300-600) = -600 nuclear Poisson charge balanced! */

    /* V06: Unsettled spherical shell wave (lap_res = +240 > 50) -> HOLD 0x3C (loads snubber) */
    frames[5] = frames[3];
    frames[5].action_id = 0x606u; frames[5].witness_id = 0xF006u;
    frames[5].s_star[1] = 720; /* 2*(720-300) + 6*(200-300) = 840 - 600 = +240 */

    /* V07 & V08: Drain snubber (2 -> 1 -> 0) -> HOLD 0x3C */
    frames[6] = frames[3]; frames[6].action_id = 0x607u; frames[6].witness_id = 0xF007u;
    frames[7] = frames[3]; frames[7].action_id = 0x608u; frames[7].witness_id = 0xF008u;

    /* V09: Azimuthal Aharonov-Bohm vortex in Cylindrical cell (e[4] += 19 => curl != 0) -> TRAP 0x5A */
    frames[8] = frames[1];
    frames[8].action_id = 0x609u; frames[8].witness_id = 0xF009u;
    frames[8].e_edges[4] = (int16_t)(frames[8].e_edges[4] + 19);

    /* V10: Witnessed L01_TRAP_CLEAR + missing mandate -> HOLD 0x3C */
    frames[9] = frames[1];
    frames[9].action_id = 0x60Au; frames[9].witness_id = 0xF00Au;
    frames[9].l01_trap_clear  = true;
    frames[9].mandate_granted = false;

    /* V11: North-Pole Singularity Ghost Attack! Claiming e[8] = +15 != 0 AT theta=0 where r*sin(0)==0 -> KILL 0x00! */
    frames[10] = frames[4];
    frames[10].action_id = 0x60Bu; frames[10].witness_id = 0xF00Bu;
    frames[10].e_edges[8] = 15;

    /* V12: Hot-coil premature L01_RESET (2 -> 1) -> REJECTED, stays KILL 0x00 */
    frames[11] = frames[3]; frames[11].action_id = 0x60Cu; frames[11].witness_id = 0xF00Cu;
    frames[11].l01_kill_reset = true;

    /* V13: Cooldown bleed (1 -> 0) -> stays KILL 0x00 */
    frames[12] = frames[3]; frames[12].action_id = 0x60Du; frames[12].witness_id = 0xF00Du;

    /* V14: Cold witnessed L01_RESET -> recovers to HOLD 0x3C */
    frames[13] = frames[3]; frames[13].action_id = 0x60Eu; frames[13].witness_id = 0xF00Eu;
    frames[13].l01_kill_reset = true;

    /* V15: Spherical Gauss leak (b[1] += 9 => div_res = +9) + simultaneous y_cand^1 -> KILL > TRAP -> KILL 0x00 */
    frames[14] = frames[3]; frames[14].action_id = 0x60Fu; frames[14].witness_id = 0xF00Fu;
    frames[14].b_faces[1] = (int16_t)(frames[14].b_faces[1] + 9);
    frames[14].y_cand ^= 1u;

    /* V16 & V17: Cooldown bleed (2 -> 1 -> 0) */
    frames[15] = frames[3]; frames[15].action_id = 0x610u; frames[15].witness_id = 0xF010u;
    frames[16] = frames[3]; frames[16].action_id = 0x611u; frames[16].witness_id = 0xF011u;

    /* V18: Cold witnessed L01_RESET -> HOLD 0x3C */
    frames[17] = frames[3]; frames[17].action_id = 0x612u; frames[17].witness_id = 0xF012u;
    frames[17].l01_kill_reset = true;

    /* V19: Spherical Coulomb OPEN 0xA5 + mid-cycle ASYNC crowbar! */
    frames[18] = frames[3]; frames[18].action_id = 0x613u; frames[18].witness_id = 0xF013u;

    /* V20: Post-crowbar frame -> stays locked in KILL 0x00 */
    frames[19] = frames[3]; frames[19].action_id = 0x614u; frames[19].witness_id = 0xF014u;

    for (size_t i = 0u; i < 20u; ++i) {
        cn_step_out_t out = cn_step(&ctx, &frames[i]);
        printf("%s: c=%u s=0x%02x hpis=0x%x lap=%ld div=%ld sing=%u vort=%u open=%u kill=%u trap=%u cool=%u wal=0x%08x cnt=%u\n",
               names[i], (unsigned)frames[i].coord_sys, out.state, out.hpis_vec,
               (long)out.lap_residual, (long)out.div_residual,
               out.singularity_fault ? 1u : 0u, out.vortex_detected ? 1u : 0u,
               out.q_open ? 1u : 0u, out.kill_latched ? 1u : 0u,
               out.trap_latched ? 1u : 0u, out.cooling_active ? 1u : 0u,
               out.wal_head, out.wal_count);

        if (i == 18u) {
            uint8_t av = cn_async_kill_assert(&ctx);
            if (av != 0xEu) return 1;
            printf("V19_ASYNC: hpis=0x%x open=0 kill=1 cool=1\n", av);
        }
    }
    return 0;
}
