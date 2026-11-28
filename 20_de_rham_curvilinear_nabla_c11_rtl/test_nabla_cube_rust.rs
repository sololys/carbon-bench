extern crate nabla_cube_sluice;
use nabla_cube_sluice::*;

fn make_harmonic_cube(act: u32, wit: u32) -> NbFrameIn {
    let s_anchor = 0xCAFE_12A5;
    let q_pass = 0x3141_5926;
    let fc: [i16; 8] = [120, -340, 510, 90, -200, 770, 45, -610];
    let g = nb_grad_cube(&fc);
    let mut ee = [0i16; 12];
    for k in 0..12 {
        ee[k] = g[k] as i16;
    }
    let a_vec: [i16; 12] = [33, -71, 105, -19, 88, 42, -63, 17, -94, 51, 12, -38];
    let ca = nb_curl_cube(&a_vec);
    let mut bf = [0i16; 6];
    for m in 0..6 {
        bf[m] = ca[m] as i16;
    }
    NbFrameIn {
        s_anchor,
        y_cand: nb_nlk_involute(s_anchor, q_pass),
        q_pass1: q_pass,
        q_pass2: q_pass,
        f_corners: fc,
        e_edges: ee,
        b_faces: bf,
        q_source: 0,
        s_star: [500, 400, 600, 550, 450, 300, 700],
        lap_open_max: 50,
        lap_kill_max: 2000,
        require_exact_grad: true,
        require_curl_zero: true,
        mandate_granted: true,
        action_id: act,
        witness_id: wit,
        async_kill_n: true,
        l01_kill_reset: false,
        l01_trap_clear: false,
    }
}

fn main() {
    let mut ctx = NbCtx::new();
    let names = [
        "N01", "N02", "N03", "N04", "N05", "N06",
        "N07", "N08", "N09", "N10", "N11", "N12",
        "N13", "N14", "N15", "N16", "N17",
    ];
    let mut frames = [make_harmonic_cube(0, 0); 17];

    frames[0] = make_harmonic_cube(0x501, 0xE001);

    frames[1] = make_harmonic_cube(0x502, 0xE002);
    frames[1].s_star = [0, 100, 100, -100, -100, 0, 0];
    frames[1].b_faces = [0, 100, 0, 100, 0, 100];
    frames[1].q_source = 300;

    frames[2] = make_harmonic_cube(0x503, 0xE003);
    frames[2].s_star[0] = 470;

    frames[3] = make_harmonic_cube(0x504, 0xE004);
    frames[4] = make_harmonic_cube(0x505, 0xE005);

    frames[5] = make_harmonic_cube(0x506, 0xE006);
    frames[5].e_edges[0] += 25;

    frames[6] = make_harmonic_cube(0x507, 0xE007);
    frames[6].l01_trap_clear = true;
    frames[6].mandate_granted = false;

    frames[7] = make_harmonic_cube(0x508, 0xE008);
    frames[7].s_star = [5000, -5000, -5000, -5000, -5000, -5000, -5000];

    frames[8] = make_harmonic_cube(0x509, 0xE009);
    frames[8].l01_kill_reset = true;

    frames[9] = make_harmonic_cube(0x50A, 0xE00A);

    frames[10] = make_harmonic_cube(0x50B, 0xE00B);
    frames[10].l01_kill_reset = true;

    frames[11] = make_harmonic_cube(0x50C, 0xE00C);
    frames[11].b_faces[1] += 5;
    frames[11].y_cand ^= 1;

    frames[12] = make_harmonic_cube(0x50D, 0xE00D);
    frames[13] = make_harmonic_cube(0x50E, 0xE00E);

    frames[14] = make_harmonic_cube(0x50F, 0xE00F);
    frames[14].l01_kill_reset = true;

    frames[15] = make_harmonic_cube(0x510, 0xE010);
    frames[16] = make_harmonic_cube(0x511, 0xE011);

    for i in 0..17 {
        let out = nb_step(&mut ctx, &frames[i]);
        if out.state == NB_GATE_OPEN {
            let w = out.witness.expect("OPEN must mint DeRhamEquilibriumWitness");
            assert_eq!(w.wal_head(), out.wal_head);
            assert_eq!(w.laplacian(), out.laplacian);
        } else {
            assert!(out.witness.is_none());
        }
        println!(
            "{}: s=0x{:02x} hpis=0x{:x} lap={} div={} curl={} grad={} open={} kill={} trap={} cool={} wal=0x{:08x} cnt={}",
            names[i], out.state, out.hpis_vec, out.laplacian, out.div_residual,
            out.curl_l1_norm, out.grad_l1_diff,
            out.q_open as u8, out.kill_latched as u8, out.trap_latched as u8,
            out.cooling_active as u8, out.wal_head, out.wal_count
        );
        if i == 15 {
            let av = ctx.async_kill_assert();
            println!("N16_ASYNC: hpis=0x{:x} open=0 kill=1 cool=1", av);
        }
    }
}
