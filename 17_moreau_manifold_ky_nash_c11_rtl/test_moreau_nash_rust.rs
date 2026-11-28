extern crate moreau_nash_mirror_sluice;

use moreau_nash_mirror_sluice::{
    eval_nash_speil_step, koblet_involutt32, mint_ticket32, syklus_nokkel32, EvalOut, SluseCtx,
    Vec3I32,
};

fn emit(idx: u32, o: &EvalOut) {
    println!(
        "M{:02}: port=0x{:02x} open={} x=({},{},{}) cyc={} kill={} trap={}",
        idx,
        o.port_verdict,
        if o.gate_open { 1 } else { 0 },
        o.x_ut.x,
        o.x_ut.y,
        o.x_ut.z,
        o.ny_syklus,
        if o.kill_laas_ut { 1 } else { 0 },
        if o.trap_laas_ut { 1 } else { 0 }
    );
}

fn main() {
    for s in 0..32u32 {
        let k = syklus_nokkel32(0x6996_A55A, s);
        let u = 0xDEAD_BEEF ^ s.wrapping_mul(0x0101_0101);
        assert_eq!(koblet_involutt32(koblet_involutt32(u, k), k), u);
    }

    let mut ctx = SluseCtx {
        min_boks: Vec3I32 { x: -100, y: -100, z: -100 },
        max_boks: Vec3I32 { x: 100, y: 100, z: 100 },
        grunn_nokkel: 0x6996_A55A,
        klokke_syklus: 10,
        kill_laas: false,
        trap_laas: false,
    };

    let mut x = Vec3I32 { x: 40, y: -20, z: 10 };
    let f_in = Vec3I32 { x: 15, y: 10, z: -5 };
    let f_0 = Vec3I32 { x: 0, y: 0, z: 0 };

    let mut t = mint_ticket32(ctx.grunn_nokkel, 10, x, f_in);
    let mut r = eval_nash_speil_step(&mut ctx, false, false, x, f_in, t, 10, true, true);
    x = r.x_ut;
    emit(1, &r);

    t = mint_ticket32(ctx.grunn_nokkel, 11, x, f_0);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_0, t, 11, true, false);
    x = r.x_ut;
    emit(2, &r);

    t = mint_ticket32(ctx.grunn_nokkel, 12, x, f_0);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_0, t, 12, true, true);
    x = r.x_ut;
    emit(3, &r);

    let f_to_wall = Vec3I32 { x: 45, y: 0, z: 0 };
    t = mint_ticket32(ctx.grunn_nokkel, 13, x, f_to_wall);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_to_wall, t, 13, true, true);
    x = r.x_ut;
    emit(4, &r);

    let f_normal = Vec3I32 { x: 25, y: 0, z: 0 };
    t = mint_ticket32(ctx.grunn_nokkel, 14, x, f_normal);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_normal, t, 14, true, true);
    x = r.x_ut;
    emit(5, &r);

    let f_corner_step = Vec3I32 { x: 0, y: -90, z: 95 };
    t = mint_ticket32(ctx.grunn_nokkel, 15, x, f_corner_step);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_corner_step, t, 15, true, true);
    x = r.x_ut;
    emit(6, &r);

    let f_corner_cone = Vec3I32 { x: 30, y: -40, z: 50 };
    t = mint_ticket32(ctx.grunn_nokkel, 16, x, f_corner_cone);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_corner_cone, t, 16, true, true);
    x = r.x_ut;
    emit(7, &r);

    let f_oblique = Vec3I32 { x: 20, y: 15, z: 0 };
    t = mint_ticket32(ctx.grunn_nokkel, 17, x, f_oblique);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_oblique, t, 17, true, true);
    emit(8, &r);

    t = mint_ticket32(ctx.grunn_nokkel, 18, x, f_0);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_0, t, 18, true, true);
    emit(9, &r);

    r = eval_nash_speil_step(&mut ctx, false, true, x, f_0, 0, 19, true, false);
    emit(10, &r);

    let f_sub = Vec3I32 { x: -10, y: 0, z: 0 };
    t = mint_ticket32(ctx.grunn_nokkel, 20, x, f_0);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_sub, t, 20, true, true);
    emit(11, &r);

    r = eval_nash_speil_step(&mut ctx, false, true, x, f_0, 0, 21, true, false);
    emit(12, &r);

    t = mint_ticket32(ctx.grunn_nokkel, 22, x, f_0) ^ 0x0001_0000;
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_0, t, 22, true, true);
    emit(13, &r);

    t = mint_ticket32(ctx.grunn_nokkel, 24, x, f_0);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_0, t, 99, true, true);
    emit(14, &r);

    t = mint_ticket32(ctx.grunn_nokkel, 24, x, f_0);
    r = eval_nash_speil_step(&mut ctx, false, false, x, f_0, t, 24, true, true);
    emit(15, &r);

    let x_mid = Vec3I32 { x: 0, y: 0, z: 0 };
    r = eval_nash_speil_step(&mut ctx, true, false, x_mid, f_0, 0, 24, true, false);
    emit(16, &r);

    let x_wrap = Vec3I32 { x: i32::MAX, y: 0, z: 0 };
    let f_wrap = Vec3I32 { x: i32::MAX, y: 0, z: 0 };
    t = mint_ticket32(ctx.grunn_nokkel, 25, x_wrap, f_wrap);
    r = eval_nash_speil_step(&mut ctx, false, false, x_wrap, f_wrap, t, 25, true, true);
    emit(17, &r);

    let _ = eval_nash_speil_step(&mut ctx, true, false, x_mid, f_0, 0, 25, true, false);
    t = mint_ticket32(ctx.grunn_nokkel, 26, x_mid, f_0);
    r = eval_nash_speil_step(&mut ctx, false, false, x_mid, f_0, t, 26, false, true);
    emit(18, &r);
}
