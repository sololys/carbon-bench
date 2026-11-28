#define _POSIX_C_SOURCE 200809L
#include "arithmetic_codex_sluice.h"

#include <stdio.h>

static ac_frame_in_t make_martin_base(uint32_t act, uint32_t wit) {
    ac_frame_in_t f;
    f.s_anchor = 0xCAFE12A5u;
    f.q_pass1  = 0x31415926u;
    f.q_pass2  = 0x31415926u;
    f.y_cand   = ac_nlk_involute(f.s_anchor, f.q_pass1);

    const int8_t j_dim[7] = { 0, -2, 0, 1, 0, 0, 0 };
    for (int i = 0; i < 7; ++i) {
        f.dim_num[i] = j_dim[i];
        f.dim_den[i] = j_dim[i];
        f.dim_req[i] = 0;
    }

    /* Martin 1979 Range [27/64, 9/16) contained inside K = [0/1, 9/16] */
    f.p_l = 27; f.q_l = 64;
    f.p_r = 9;  f.q_r = 16;
    f.a_l = 0;  f.b_l = 1;
    f.a_r = 9;  f.b_r = 16;

    /* Hensel 2-adic: d = 3 -> inv = 0xAAAB, rhs = 21 -> x = 7 */
    f.hensel_odd_d     = 3u;
    f.hensel_rhs       = 21u;
    f.hensel_x_claimed = 7u;

    /* Zeckendorf: 100 = 89 + 8 + 3 = F_11 + F_6 + F_4 = 0x0214 */
    f.zeck_bits         = 0x0214u;
    f.zeck_expected_val = 100u;

    /* Balanced ternary: +81 - 9 + 1 = +73 (0x0121) */
    f.btern_rails     = 0x0121u;
    f.mandate_granted = true;
    f.action_id       = act;
    f.witness_id      = wit;
    f.async_kill_n    = true;
    f.l01_kill_reset  = false;
    f.l01_trap_clear  = false;
    return f;
}

int main(void) {
    ac_ctx_t ctx;
    ac_init(&ctx);

    ac_frame_in_t frames[23];
    const char *names[23] = {
        "R01", "R02", "R03", "R04", "R05", "R06", "R07", "R08",
        "R09", "R10", "R11", "R12", "R13", "R14", "R15", "R16",
        "R17", "R18", "R19", "R20", "R21", "R22", "R23"
    };

    frames[0] = make_martin_base(0x701u, 0xA001u);

    /* R02: Hensel ...1111_2 = -1 (d=0xFFFF -> inv=0xFFFF) + wire-swapped btern -73 + Voltage SI */
    frames[1] = make_martin_base(0x702u, 0xA002u);
    {
        const int8_t v_dim[7] = { 1, 2, -3, -1, 0, 0, 0 };
        for (int i = 0; i < 7; ++i) {
            frames[1].dim_num[i] = v_dim[i];
            frames[1].dim_den[i] = 0;
            frames[1].dim_req[i] = v_dim[i];
        }
    }
    frames[1].hensel_odd_d     = 0xFFFFu;
    frames[1].hensel_rhs       = 777u;
    frames[1].hensel_x_claimed = (uint16_t)(0u - 777u);
    frames[1].btern_rails      = ac_btern8_negate(0x0121u);

    /* R03: Straddling boundary [27/64, 9/16) vs [0, 1/2] -> HOLD 0x3C (loads snubber) */
    frames[2] = make_martin_base(0x703u, 0xA003u);
    frames[2].a_r = 1; frames[2].b_r = 2;

    frames[3] = make_martin_base(0x704u, 0xA004u);
    frames[4] = make_martin_base(0x705u, 0xA005u);

    /* R06: Zeckendorf adjacent 11_2 bit-flip (0x0006 = F_4 + F_3 = 5) -> TRAP 0x5A */
    frames[5] = make_martin_base(0x706u, 0xA006u);
    frames[5].zeck_bits         = 0x0006u;
    frames[5].zeck_expected_val = 5u;

    /* R07: Witnessed L01_TRAP_CLEAR + missing mandate -> HOLD 0x3C */
    frames[6] = make_martin_base(0x707u, 0xA007u);
    frames[6].l01_trap_clear  = true;
    frames[6].mandate_granted = false;

    /* R08: Half-open endpoint exclusion: [27/64, 9/16) vs [9/16, 1] -> disjoint KILL 0x00! */
    frames[7] = make_martin_base(0x708u, 0xA008u);
    frames[7].a_l = 9; frames[7].b_l = 16;
    frames[7].a_r = 1; frames[7].b_r = 1;

    /* R09: Hot-coil premature L01_RESET -> rejected, stays KILL 0x00 */
    frames[8] = make_martin_base(0x709u, 0xA009u);
    frames[8].l01_kill_reset = true;

    frames[9]  = make_martin_base(0x70Au, 0xA00Au);
    frames[10] = make_martin_base(0x70Bu, 0xA00Bu);
    frames[10].l01_kill_reset = true;

    /* R12: SI 7-tuple unit bluff + simultaneous Zeck 11_2 -> KILL > TRAP -> KILL 0x00 */
    frames[11] = make_martin_base(0x70Cu, 0xA00Cu);
    frames[11].dim_num[2] = -2; frames[11].dim_den[2] = 0; frames[11].dim_req[2] = -3;
    frames[11].zeck_bits  = 0x0006u;

    frames[12] = make_martin_base(0x70Du, 0xA00Du);
    frames[13] = make_martin_base(0x70Eu, 0xA00Eu);
    frames[14] = make_martin_base(0x70Fu, 0xA00Fu);
    frames[14].l01_kill_reset = true;

    /* R16: Hensel wrong equation witness (x=8 != 7) -> TRAP 0x5A */
    frames[15] = make_martin_base(0x710u, 0xA010u);
    frames[15].hensel_x_claimed = 8u;

    /* R17: Clear TRAP + d=25 (inv=0x5C29), rhs=250 -> x=10, btern=+2187 -> OPEN 0xA5 */
    frames[16] = make_martin_base(0x711u, 0xA011u);
    frames[16].l01_trap_clear   = true;
    frames[16].hensel_odd_d     = 25u;
    frames[16].hensel_rhs       = 250u;
    frames[16].hensel_x_claimed = 10u;
    frames[16].btern_rails      = (uint16_t)(1u << 14u);

    /* R18: Balanced ternary forbidden 2'b11 dual-rail short -> KILL 0x00 */
    frames[17] = make_martin_base(0x712u, 0xA012u);
    frames[17].btern_rails = 0x0003u;

    frames[18] = make_martin_base(0x713u, 0xA013u);
    frames[19] = make_martin_base(0x714u, 0xA014u);
    frames[20] = make_martin_base(0x715u, 0xA015u);
    frames[20].l01_kill_reset = true;

    /* R22: Clean OPEN (d=7 -> inv=0xDB6D, rhs=700 -> x=100, btern=+3280 max) + R22_ASYNC crowbar! */
    frames[21] = make_martin_base(0x716u, 0xA016u);
    frames[21].hensel_odd_d     = 7u;
    frames[21].hensel_rhs       = 700u;
    frames[21].hensel_x_claimed = 100u;
    frames[21].btern_rails      = 0x5555u; /* All 8 trits = +1 => +3280 */

    /* R23: Post-crowbar + even d=6 non-unit -> locked in KILL 0x00 */
    frames[22] = make_martin_base(0x717u, 0xA017u);
    frames[22].hensel_odd_d = 6u;

    for (size_t i = 0u; i < 23u; ++i) {
        ac_step_out_t out = ac_step(&ctx, &frames[i]);
        if ((frames[i].hensel_odd_d & 1u) == 1u) {
            uint16_t prod = (uint16_t)((uint32_t)frames[i].hensel_odd_d * (uint32_t)out.hensel_inv);
            if (prod != 1u) return 1;
        }
        printf("%s: s=0x%02x hpis=0x%x u=%d hinv=0x%04x zeck=%u si=%u zok=%u open=%u kill=%u trap=%u cool=%u wal=0x%08x cnt=%u\n",
               names[i], out.state, out.hpis_vec, (int)out.u_btern_out,
               (unsigned)out.hensel_inv, (unsigned)out.zeck_decoded,
               out.si_ok ? 1u : 0u, out.zeck_ok ? 1u : 0u,
               out.q_open ? 1u : 0u, out.kill_latched ? 1u : 0u,
               out.trap_latched ? 1u : 0u, out.cooling_active ? 1u : 0u,
               out.wal_head, out.wal_count);

        if (i == 21u) {
            uint8_t av = ac_async_kill_assert(&ctx);
            if (av != 0xEu) return 1;
            printf("R22_ASYNC: hpis=0x%x u=0 open=0 kill=1 cool=1\n", av);
        }
    }
    return 0;
}
