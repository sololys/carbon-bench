extern crate cvtk_cpca_stack;

use cvtk_cpca_stack::*;

fn make_nominal(act: u32, wit: u32, u_nom: i16) -> FrameIn {
    let s_anchor = 0xCAFE_12A5;
    let q_key = 0x3141_5926;
    FrameIn {
        s_anchor,
        y_cand: nlk_involute(s_anchor, q_key),
        q_key_pass1: q_key,
        q_key_pass2: q_key,
        uncertainty_permille: 100,
        irreversib_permille: 300,
        capa_load_permille: 300,
        witness_age_cycles: 10,
        symmetry_peer_equal: true,
        mandate_granted: true,
        action_id: act,
        witness_id: wit,
        u_nom,
        u_lo: -4096,
        u_hi: 4096,
        g_t: -2048,
        g_prev: -2304,
        beta: 4096,
        b_t: 1024,
        tau_hold: 4096,
        tau_kill: 2048,
        async_kill_n: true,
        l01_kill_reset: false,
        l01_trap_clear: false,
        inject_rail_fault: false,
    }
}

fn main() {
    let mut ctx = StackCtx::new(100);
    let names = [
        "C01", "C02", "C03", "C04", "C05", "C06",
        "C07", "C08", "C09", "C10", "C11", "C12",
        "C13", "C14", "C15", "C16", "C17", "C18",
    ];

    let mut frames = [make_nominal(0, 0, 0); 18];
    frames[0] = make_nominal(0x201, 0xB001, 800);
    frames[1] = make_nominal(0x202, 0xB002, 3000);
    frames[2] = make_nominal(0x203, 0xB003, 800);
    frames[2].witness_age_cycles = 150;
    frames[3] = make_nominal(0x204, 0xB004, 800);
    frames[4] = make_nominal(0x205, 0xB005, 800);

    frames[5] = make_nominal(0x206, 0xB006, 0);
    frames[5].beta = 8192;
    frames[5].b_t = -1;

    frames[6] = make_nominal(0x207, 0xB007, 0);
    frames[6].beta = -8192;
    frames[6].b_t = -1;

    frames[7] = make_nominal(0x208, 0xB008, 777);
    frames[7].beta = 0;
    frames[7].b_t = 500;

    frames[8] = make_nominal(0x209, 0xB009, 500);
    frames[8].y_cand ^= 1;

    frames[9] = make_nominal(0x20A, 0xB00A, 500);
    frames[9].l01_trap_clear = true;

    frames[10] = make_nominal(0x20B, 0xB00B, 500);

    frames[11] = make_nominal(0x20C, 0xB00C, 500);
    frames[11].mandate_granted = false;

    frames[12] = make_nominal(0x20D, 0xB00D, 500);
    frames[12].uncertainty_permille = 400;
    frames[12].irreversib_permille = 300;

    frames[13] = make_nominal(0x20E, 0xB00E, 500);
    frames[13].l01_kill_reset = true;

    frames[14] = make_nominal(0x20F, 0xB00F, 500);

    frames[15] = make_nominal(0x210, 0xB010, 500);
    frames[15].l01_kill_reset = true;

    frames[16] = make_nominal(0x211, 0xB011, 600);
    frames[17] = make_nominal(0x212, 0xB012, 600);

    for i in 0..18 {
        let out = stack_step(&mut ctx, &frames[i]);
        if out.verdict == CCS_STACK_OPEN {
            assert!((frames[i].beta as i64) * (out.u_out as i64) <= (frames[i].b_t as i64) * 4096);
            assert!(out.open_witness.is_some());
        } else {
            assert_eq!(out.u_out, 0);
            assert!(out.open_witness.is_none());
        }
        if i == 5 { assert_eq!(out.u_out, -1); }
        if i == 6 { assert_eq!(out.u_out, 1); }

        println!(
            "{}: v=0x{:02x} hpis=0x{:x} u={} open={} kill={} trap={} cool={} wal=0x{:08x} cnt={}",
            names[i], out.verdict, out.hpis_vec, out.u_out,
            u8::from(out.q_open), u8::from(out.kill_latched),
            u8::from(out.trap_latched), u8::from(out.cooling_active),
            out.wal_head, out.wal_count
        );

        if i == 16 {
            let av = ctx.async_kill_assert();
            assert_eq!(av, 0xE);
            println!("C17_ASYNC: hpis=0x{:x} u=0 open=0 kill=1 cool=1", av);
        }
    }
}
