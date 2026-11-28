extern crate arithmetic_codex_sluice;
use arithmetic_codex_sluice::*;

fn make_martin_base(act: u32, wit: u32) -> AcFrameIn {
    let s_anchor = 0xCAFE_12A5;
    let q_pass = 0x3141_5926;
    let j_dim: [i8; 7] = [0, -2, 0, 1, 0, 0, 0];
    AcFrameIn {
        s_anchor,
        y_cand: ac_nlk_involute(s_anchor, q_pass),
        q_pass1: q_pass,
        q_pass2: q_pass,
        dim_num: j_dim,
        dim_den: j_dim,
        dim_req: [0; 7],
        p_l: 27,
        q_l: 64,
        p_r: 9,
        q_r: 16,
        a_l: 0,
        b_l: 1,
        a_r: 9,
        b_r: 16,
        hensel_odd_d: 3,
        hensel_rhs: 21,
        hensel_x_claimed: 7,
        zeck_bits: 0x0214,
        zeck_expected_val: 100,
        btern_rails: 0x0121,
        mandate_granted: true,
        action_id: act,
        witness_id: wit,
        async_kill_n: true,
        l01_kill_reset: false,
        l01_trap_clear: false,
    }
}

fn main() {
    let mut ctx = AcCtx::new();
    let names = [
        "R01", "R02", "R03", "R04", "R05", "R06", "R07", "R08",
        "R09", "R10", "R11", "R12", "R13", "R14", "R15", "R16",
        "R17", "R18", "R19", "R20", "R21", "R22", "R23",
    ];
    let mut frames = [make_martin_base(0, 0); 23];

    frames[0] = make_martin_base(0x701, 0xA001);

    frames[1] = make_martin_base(0x702, 0xA002);
    let v_dim: [i8; 7] = [1, 2, -3, -1, 0, 0, 0];
    frames[1].dim_num = v_dim;
    frames[1].dim_den = [0; 7];
    frames[1].dim_req = v_dim;
    frames[1].hensel_odd_d = 0xFFFF;
    frames[1].hensel_rhs = 777;
    frames[1].hensel_x_claimed = 0u16.wrapping_sub(777);
    frames[1].btern_rails = ac_btern8_negate(0x0121);

    frames[2] = make_martin_base(0x703, 0xA003);
    frames[2].a_r = 1; frames[2].b_r = 2;

    frames[3] = make_martin_base(0x704, 0xA004);
    frames[4] = make_martin_base(0x705, 0xA005);

    frames[5] = make_martin_base(0x706, 0xA006);
    frames[5].zeck_bits = 0x0006;
    frames[5].zeck_expected_val = 5;

    frames[6] = make_martin_base(0x707, 0xA007);
    frames[6].l01_trap_clear = true;
    frames[6].mandate_granted = false;

    frames[7] = make_martin_base(0x708, 0xA008);
    frames[7].a_l = 9; frames[7].b_l = 16;
    frames[7].a_r = 1; frames[7].b_r = 1;

    frames[8] = make_martin_base(0x709, 0xA009);
    frames[8].l01_kill_reset = true;

    frames[9] = make_martin_base(0x70A, 0xA00A);
    frames[10] = make_martin_base(0x70B, 0xA00B);
    frames[10].l01_kill_reset = true;

    frames[11] = make_martin_base(0x70C, 0xA00C);
    frames[11].dim_num[2] = -2; frames[11].dim_den[2] = 0; frames[11].dim_req[2] = -3;
    frames[11].zeck_bits = 0x0006;

    frames[12] = make_martin_base(0x70D, 0xA00D);
    frames[13] = make_martin_base(0x70E, 0xA00E);
    frames[14] = make_martin_base(0x70F, 0xA00F);
    frames[14].l01_kill_reset = true;

    frames[15] = make_martin_base(0x710, 0xA010);
    frames[15].hensel_x_claimed = 8;

    frames[16] = make_martin_base(0x711, 0xA011);
    frames[16].l01_trap_clear = true;
    frames[16].hensel_odd_d = 25;
    frames[16].hensel_rhs = 250;
    frames[16].hensel_x_claimed = 10;
    frames[16].btern_rails = 1 << 14;

    frames[17] = make_martin_base(0x712, 0xA012);
    frames[17].btern_rails = 0x0003;

    frames[18] = make_martin_base(0x713, 0xA013);
    frames[19] = make_martin_base(0x714, 0xA014);
    frames[20] = make_martin_base(0x715, 0xA015);
    frames[20].l01_kill_reset = true;

    frames[21] = make_martin_base(0x716, 0xA016);
    frames[21].hensel_odd_d = 7;
    frames[21].hensel_rhs = 700;
    frames[21].hensel_x_claimed = 100;
    frames[21].btern_rails = 0x5555;

    frames[22] = make_martin_base(0x717, 0xA017);
    frames[22].hensel_odd_d = 6;

    for i in 0..23 {
        let out = ac_step(&mut ctx, &frames[i]);
        if out.state == AC_GATE_OPEN {
            let w = out.witness.expect("OPEN must mint CodexOpenWitness");
            assert_eq!(w.u_btern(), out.u_btern_out);
            assert_eq!(w.hensel_inv(), out.hensel_inv);
            assert_eq!(w.wal_head(), out.wal_head);
        } else {
            assert!(out.witness.is_none());
        }
        println!(
            "{}: s=0x{:02x} hpis=0x{:x} u={} hinv=0x{:04x} zeck={} si={} zok={} open={} kill={} trap={} cool={} wal=0x{:08x} cnt={}",
            names[i], out.state, out.hpis_vec, out.u_btern_out, out.hensel_inv,
            out.zeck_decoded, out.si_ok as u8, out.zeck_ok as u8,
            out.q_open as u8, out.kill_latched as u8, out.trap_latched as u8,
            out.cooling_active as u8, out.wal_head, out.wal_count
        );
        if i == 21 {
            let av = ctx.async_kill_assert();
            println!("R22_ASYNC: hpis=0x{:x} u=0 open=0 kill=1 cool=1", av);
        }
    }
}
