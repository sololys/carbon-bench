#define _POSIX_C_SOURCE 200809L
#include "nabla_cube_sluice.h"

#include <stdio.h>

static nb_frame_in_t make_harmonic_cube(uint32_t act, uint32_t wit) {
    nb_frame_in_t f;
    f.s_anchor = 0xCAFE12A5u;
    f.q_pass1  = 0x31415926u;
    f.q_pass2  = 0x31415926u;
    f.y_cand   = nb_nlk_involute(f.s_anchor, f.q_pass1);

    /* Non-trivial 3D vertex potential f_corners[8] */
    const int16_t fc[8] = { 120, -340, 510, 90, -200, 770, 45, -610 };
    int32_t g[12];
    for (int i = 0; i < 8; ++i) f.f_corners[i] = fc[i];
    nb_grad_cube(f.f_corners, g);
    for (int k = 0; k < 12; ++k) f.e_edges[k] = (int16_t)g[k];

    /* Solenoidal flux b = curl(a_vec) => div(b) == 0 identically! */
    const int16_t a_vec[12] = { 33, -71, 105, -19, 88, 42, -63, 17, -94, 51, 12, -38 };
    int32_t c_a[6];
    nb_curl_cube(a_vec, c_a);
    for (int m = 0; m < 6; ++m) f.b_faces[m] = (int16_t)c_a[m];
    f.q_source = 0;

    /* Exact discrete harmonic 7-pt star: sum_nb = 3000 == 6 * 500 => laplacian = 0 */
    const int16_t st[7] = { 500, 400, 600, 550, 450, 300, 700 };
    for (int s = 0; s < 7; ++s) f.s_star[s] = st[s];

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
    nb_ctx_t ctx;
    nb_init(&ctx);

    nb_frame_in_t frames[17];
    const char *names[17] = {
        "N01", "N02", "N03", "N04", "N05", "N06",
        "N07", "N08", "N09", "N10", "N11", "N12",
        "N13", "N14", "N15", "N16", "N17"
    };

    /* N01: Exact curl(grad(f))==0 + div(curl(a))==0 + harmonic star (lap==0) -> OPEN 0xA5 */
    frames[0] = make_harmonic_cube(0x501u, 0xE001u);

    /* N02: 3D saddle x^2 - y^2 (s=[0, 100, 100, -100, -100, 0, 0] => lap==0) + balanced source q=300 -> OPEN 0xA5 */
    frames[1] = make_harmonic_cube(0x502u, 0xE002u);
    frames[1].s_star[0] = 0;
    frames[1].s_star[1] = 100;  frames[1].s_star[2] = 100;
    frames[1].s_star[3] = -100; frames[1].s_star[4] = -100;
    frames[1].s_star[5] = 0;    frames[1].s_star[6] = 0;
    frames[1].b_faces[0] = 0; frames[1].b_faces[1] = 100;
    frames[1].b_faces[2] = 0; frames[1].b_faces[3] = 100;
    frames[1].b_faces[4] = 0; frames[1].b_faces[5] = 100;
    frames[1].q_source = 300;

    /* N03: Unsettled bowl curvature (s_0 = 470 => lap = 3000 - 2820 = +180 > 50) -> HOLD 0x3C (loads snubber) */
    frames[2] = make_harmonic_cube(0x503u, 0xE003u);
    frames[2].s_star[0] = 470;

    /* N04 & N05: Cooldown bleed (2 -> 1 -> 0) -> HOLD 0x3C */
    frames[3] = make_harmonic_cube(0x504u, 0xE004u);
    frames[4] = make_harmonic_cube(0x505u, 0xE005u);

    /* N06: Hidden rotational vortex on edge e[0] (+25 => curl != 0!) -> TRAP 0x5A */
    frames[5] = make_harmonic_cube(0x506u, 0xE006u);
    frames[5].e_edges[0] = (int16_t)(frames[5].e_edges[0] + 25);

    /* N07: Witnessed L01_TRAP_CLEAR + missing human mandate -> HOLD 0x3C */
    frames[6] = make_harmonic_cube(0x507u, 0xE007u);
    frames[6].l01_trap_clear = true;
    frames[6].mandate_granted = false;

    /* N08: Checkerboard sawtooth (+5000 center vs -5000 on all 6 neighbors => lap = -60000!) -> KILL 0x00 */
    frames[7] = make_harmonic_cube(0x508u, 0xE008u);
    frames[7].s_star[0] = 5000;
    for (int s = 1; s < 7; ++s) frames[7].s_star[s] = -5000;

    /* N09: Hot-coil premature L01_RESET (2 -> 1) -> REJECTED, stays KILL 0x00 */
    frames[8] = make_harmonic_cube(0x509u, 0xE009u);
    frames[8].l01_kill_reset = true;

    /* N10: Cooldown bleed (1 -> 0) -> stays KILL 0x00 */
    frames[9] = make_harmonic_cube(0x50Au, 0xE00Au);

    /* N11: Cold coil + witnessed L01_RESET -> recovers to HOLD 0x3C */
    frames[10] = make_harmonic_cube(0x50Bu, 0xE00Bu);
    frames[10].l01_kill_reset = true;

    /* N12: Gauss divergence leak (b[1] += 5 => div_res = +5 != 0!) + simultaneous y_cand^1 -> MUST KILL 0x00! */
    frames[11] = make_harmonic_cube(0x50Cu, 0xE00Cu);
    frames[11].b_faces[1] = (int16_t)(frames[11].b_faces[1] + 5);
    frames[11].y_cand ^= 1u;

    /* N13 & N14: Cooldown bleed (2 -> 1 -> 0) */
    frames[12] = make_harmonic_cube(0x50Du, 0xE00Du);
    frames[13] = make_harmonic_cube(0x50Eu, 0xE00Eu);

    /* N15: Cold witnessed L01_RESET -> HOLD 0x3C */
    frames[14] = make_harmonic_cube(0x50Fu, 0xE00Fu);
    frames[14].l01_kill_reset = true;

    /* N16: Clean equilibrium OPEN 0xA5 + mid-cycle ASYNC crowbar! */
    frames[15] = make_harmonic_cube(0x510u, 0xE010u);

    /* N17: Post-crowbar frame -> stays locked in KILL 0x00 */
    frames[16] = make_harmonic_cube(0x511u, 0xE011u);

    for (size_t i = 0u; i < 17u; ++i) {
        nb_step_out_t out = nb_step(&ctx, &frames[i]);
        /* Verify algebraic identities on N01 directly */
        if (i == 0u && (out.curl_l1_norm != 0L || out.div_residual != 0L || out.laplacian != 0L)) {
            return 1;
        }
        printf("%s: s=0x%02x hpis=0x%x lap=%ld div=%ld curl=%ld grad=%ld open=%u kill=%u trap=%u cool=%u wal=0x%08x cnt=%u\n",
               names[i], out.state, out.hpis_vec,
               (long)out.laplacian, (long)out.div_residual,
               (long)out.curl_l1_norm, (long)out.grad_l1_diff,
               out.q_open ? 1u : 0u, out.kill_latched ? 1u : 0u,
               out.trap_latched ? 1u : 0u, out.cooling_active ? 1u : 0u,
               out.wal_head, out.wal_count);

        if (i == 15u) {
            uint8_t av = nb_async_kill_assert(&ctx);
            if (av != 0xEu) return 1;
            printf("N16_ASYNC: hpis=0x%x open=0 kill=1 cool=1\n", av);
        }
    }
    return 0;
}
