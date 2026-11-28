extern crate atomic_sluice_3600;
use atomic_sluice_3600::*;

fn make_lyman_alpha(act: u32, wit: u32, u_nom: i16) -> AsFrameIn {
    let s_anchor = 0xCAFE_12A5;
    let q_pass = 0x3141_5926;
    AsFrameIn {
        s_anchor,
        y_cand: as_nlk_involute(s_anchor, q_pass),
        q_pass1: q_pass,
        q_pass2: q_pass,
        n_init: 2,
        l_init: 1,
        ml_init: 0,
        two_ms_init: 1,
        n_final: 1,
        l_final: 0,
        ml_final: 0,
        two_ms_final: 1,
        occ_valid: true,
        occ_n: 1,
        occ_l: 0,
        occ_ml: 0,
        occ_two_ms: -1,
        de_rydberg_claimed: 2700,
        error_count: 100,
        rho_min_pm: 300,
        load_pm: 300,
        witness_age_cycles: 10,
        symmetry_peer_equal: true,
        mandate_granted: true,
        action_id: act,
        witness_id: wit,
        loop_residual_pi: 0,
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
    let mut ctx = AsCtx::new(100);
    let names = [
        "A01", "A02", "A03", "A04", "A05", "A06", "A07",
        "A08", "A09", "A10", "A11", "A12", "A13", "A14",
        "A15", "A16", "A17", "A18", "A19", "A20", "A21",
    ];
    let mut frames = [make_lyman_alpha(0, 0, 0); 21];

    frames[0] = make_lyman_alpha(0x401, 0xD001, 800);

    frames[1] = make_lyman_alpha(0x402, 0xD002, 3000);
    frames[1].n_init = 3; frames[1].l_init = 2; frames[1].ml_init = 1;
    frames[1].n_final = 2; frames[1].l_final = 1; frames[1].ml_final = 0;
    frames[1].occ_valid = false;
    frames[1].de_rydberg_claimed = 500;

    frames[2] = make_lyman_alpha(0x403, 0xD003, 800);
    frames[2].n_final = 2; frames[2].l_final = 1; frames[2].ml_final = 0;
    frames[2].occ_valid = false;
    frames[2].de_rydberg_claimed = 0;

    frames[3] = make_lyman_alpha(0x404, 0xD004, 800);
    frames[4] = make_lyman_alpha(0x405, 0xD005, 800);

    frames[5] = make_lyman_alpha(0x406, 0xD006, 0);
    frames[5].n_init = 4; frames[5].l_init = 1; frames[5].ml_init = 0;
    frames[5].n_final = 2; frames[5].l_final = 0; frames[5].ml_final = 0;
    frames[5].occ_valid = false;
    frames[5].de_rydberg_claimed = 675;
    frames[5].beta = 8192;
    frames[5].b_t = -1;

    frames[6] = make_lyman_alpha(0x407, 0xD007, 500);
    frames[6].l_init = 0;

    frames[7] = make_lyman_alpha(0x408, 0xD008, 500);
    frames[8] = make_lyman_alpha(0x409, 0xD009, 500);

    frames[9] = make_lyman_alpha(0x40A, 0xD00A, 500);
    frames[9].y_cand ^= 1;
    frames[9].symmetry_peer_equal = false;

    frames[10] = make_lyman_alpha(0x40B, 0xD00B, 500);
    frames[10].l01_kill_reset = true;

    frames[11] = make_lyman_alpha(0x40C, 0xD00C, 500);

    frames[12] = make_lyman_alpha(0x40D, 0xD00D, 500);
    frames[12].l01_kill_reset = true;

    frames[13] = make_lyman_alpha(0x40E, 0xD00E, 500);
    frames[13].y_cand ^= 1;

    frames[14] = make_lyman_alpha(0x40F, 0xD00F, 500);
    frames[14].l01_trap_clear = true;
    frames[14].loop_residual_pi = 7;

    frames[15] = make_lyman_alpha(0x410, 0xD010, 500);
    frames[15].occ_two_ms = 1;

    frames[16] = make_lyman_alpha(0x411, 0xD011, 500);
    frames[17] = make_lyman_alpha(0x412, 0xD012, 500);

    frames[18] = make_lyman_alpha(0x413, 0xD013, 500);
    frames[18].l01_kill_reset = true;

    frames[19] = make_lyman_alpha(0x414, 0xD014, 600);
    frames[19].n_init = 4; frames[19].l_init = 3; frames[19].ml_init = 2;
    frames[19].n_final = 3; frames[19].l_final = 2; frames[19].ml_final = 1;
    frames[19].occ_valid = false;
    frames[19].de_rydberg_claimed = 175;

    frames[20] = make_lyman_alpha(0x415, 0xD015, 600);
    frames[20].error_count = -5;

    for i in 0..21 {
        let out = as_step(&mut ctx, &frames[i]);
        if out.state == AS_GATE_OPEN {
            let w = out.witness.expect("OPEN must issue PhotonEmissionWitness");
            assert_eq!(w.u_authorized(), out.u_out);
            assert_eq!(w.de_rydberg3600(), out.de_photon);
            assert_eq!(w.wal_head(), out.wal_head);
        } else {
            assert!(out.witness.is_none());
        }
        println!(
            "{}: s=0x{:02x} hpis=0x{:x} u={} de={} open={} kill={} trap={} cool={} wal=0x{:08x} cnt={}",
            names[i], out.state, out.hpis_vec, out.u_out, out.de_photon,
            out.q_open as u8, out.kill_latched as u8, out.trap_latched as u8,
            out.cooling_active as u8, out.wal_head, out.wal_count
        );
        if i == 19 {
            let av = ctx.async_kill_assert();
            println!("A20_ASYNC: hpis=0x{:x} u=0 de=0 open=0 kill=1 cool=1", av);
        }
    }
}
