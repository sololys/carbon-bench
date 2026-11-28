extern crate curvilinear_nabla_sluice;
use curvilinear_nabla_sluice::*;

fn sync_grad_edges(f: &mut CnFrameIn) {
    let g = cn_grad_cell(&f.f_corners);
    for k in 0..12 {
        f.e_edges[k] = g[k] as i16;
    }
}

fn make_cart_base(act: u32, wit: u32) -> CnFrameIn {
    let s_anchor = 0xCAFE_12A5;
    let q_pass = 0x3141_5926;
    let fc: [i16; 8] = [100, -250, 320, 40, -150, 610, 80, -490];
    let a_v: [i16; 12] = [21, -45, 73, -12, 64, 31, -52, 19, -81, 44, 15, -27];
    let ca = cn_curl_cell(&a_v);
    let mut bf = [0i16; 6];
    for m in 0..6 {
        bf[m] = ca[m] as i16;
    }
    let mut f = CnFrameIn {
        s_anchor,
        y_cand: cn_nlk_involute(s_anchor, q_pass),
        q_pass1: q_pass,
        q_pass2: q_pass,
        coord_sys: CN_COORD_CARTESIAN,
        at_radial_origin: false,
        at_north_pole: false,
        f_corners: fc,
        e_edges: [0; 12],
        b_faces: bf,
        q_source: 0,
        s_star: [500, 400, 600, 550, 450, 300, 700],
        hodge_w: [1; 6],
        lap_source: 0,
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
    };
    sync_grad_edges(&mut f);
    f
}

fn main() {
    let mut ctx = CnCtx::new();
    let names = [
        "V01", "V02", "V03", "V04", "V05", "V06", "V07",
        "V08", "V09", "V10", "V11", "V12", "V13", "V14",
        "V15", "V16", "V17", "V18", "V19", "V20",
    ];
    let mut frames = [make_cart_base(0, 0); 20];

    frames[0] = make_cart_base(0x601, 0xF001);

    frames[1] = make_cart_base(0x602, 0xF002);
    frames[1].coord_sys = CN_COORD_CYLINDRICAL;
    frames[1].hodge_w = [1, 3, 2, 2, 2, 2];
    frames[1].s_star = [300, 600, 200, 300, 300, 300, 300];

    frames[2] = make_cart_base(0x603, 0xF003);
    frames[2].coord_sys = CN_COORD_CYLINDRICAL;
    frames[2].at_radial_origin = true;
    frames[2].f_corners[2] = frames[2].f_corners[0];
    frames[2].f_corners[6] = frames[2].f_corners[4];
    sync_grad_edges(&mut frames[2]);
    frames[2].b_faces = [0, 400, 0, 0, 0, 0];
    frames[2].q_source = 400;
    frames[2].hodge_w = [0, 2, 1, 1, 1, 1];
    frames[2].s_star = [500, 9999, 300, 500, 500, 500, 500];
    frames[2].lap_source = -400;

    frames[3] = make_cart_base(0x604, 0xF004);
    frames[3].coord_sys = CN_COORD_SPHERICAL;
    frames[3].hodge_w = [2, 6, 4, 4, 4, 4];
    frames[3].s_star = [300, 600, 200, 300, 300, 300, 300];

    frames[4] = make_cart_base(0x605, 0xF005);
    frames[4].coord_sys = CN_COORD_SPHERICAL;
    frames[4].at_radial_origin = true;
    frames[4].at_north_pole = true;
    frames[4].f_corners = [600, 300, 600, 280, 600, 300, 600, 260];
    sync_grad_edges(&mut frames[4]);
    frames[4].b_faces = [0, 600, 0, 0, 0, 0];
    frames[4].q_source = 600;
    frames[4].hodge_w = [0, 2, 0, 1, 1, 1];
    frames[4].s_star = [600, 0, 300, 0, 600, 600, 600];
    frames[4].lap_source = -600;

    frames[5] = frames[3];
    frames[5].action_id = 0x606; frames[5].witness_id = 0xF006;
    frames[5].s_star[1] = 720;

    frames[6] = frames[3]; frames[6].action_id = 0x607; frames[6].witness_id = 0xF007;
    frames[7] = frames[3]; frames[7].action_id = 0x608; frames[7].witness_id = 0xF008;

    frames[8] = frames[1];
    frames[8].action_id = 0x609; frames[8].witness_id = 0xF009;
    frames[8].e_edges[4] += 19;

    frames[9] = frames[1];
    frames[9].action_id = 0x60A; frames[9].witness_id = 0xF00A;
    frames[9].l01_trap_clear = true;
    frames[9].mandate_granted = false;

    frames[10] = frames[4];
    frames[10].action_id = 0x60B; frames[10].witness_id = 0xF00B;
    frames[10].e_edges[8] = 15;

    frames[11] = frames[3]; frames[11].action_id = 0x60C; frames[11].witness_id = 0xF00C;
    frames[11].l01_kill_reset = true;

    frames[12] = frames[3]; frames[12].action_id = 0x60D; frames[12].witness_id = 0xF00D;

    frames[13] = frames[3]; frames[13].action_id = 0x60E; frames[13].witness_id = 0xF00E;
    frames[13].l01_kill_reset = true;

    frames[14] = frames[3]; frames[14].action_id = 0x60F; frames[14].witness_id = 0xF00F;
    frames[14].b_faces[1] += 9;
    frames[14].y_cand ^= 1;

    frames[15] = frames[3]; frames[15].action_id = 0x610; frames[15].witness_id = 0xF010;
    frames[16] = frames[3]; frames[16].action_id = 0x611; frames[16].witness_id = 0xF011;

    frames[17] = frames[3]; frames[17].action_id = 0x612; frames[17].witness_id = 0xF012;
    frames[17].l01_kill_reset = true;

    frames[18] = frames[3]; frames[18].action_id = 0x613; frames[18].witness_id = 0xF013;
    frames[19] = frames[3]; frames[19].action_id = 0x614; frames[19].witness_id = 0xF014;

    for i in 0..20 {
        let out = cn_step(&mut ctx, &frames[i]);
        if out.state == CN_GATE_OPEN {
            let w = out.witness.expect("OPEN must mint CurvilinearWitness");
            assert_eq!(w.coord_sys(), frames[i].coord_sys);
            assert_eq!(w.wal_head(), out.wal_head);
        } else {
            assert!(out.witness.is_none());
        }
        println!(
            "{}: c={} s=0x{:02x} hpis=0x{:x} lap={} div={} sing={} vort={} open={} kill={} trap={} cool={} wal=0x{:08x} cnt={}",
            names[i], frames[i].coord_sys, out.state, out.hpis_vec,
            out.lap_residual, out.div_residual,
            out.singularity_fault as u8, out.vortex_detected as u8,
            out.q_open as u8, out.kill_latched as u8, out.trap_latched as u8,
            out.cooling_active as u8, out.wal_head, out.wal_count
        );
        if i == 18 {
            let av = ctx.async_kill_assert();
            println!("V19_ASYNC: hpis=0x{:x} open=0 kill=1 cool=1", av);
        }
    }
}
