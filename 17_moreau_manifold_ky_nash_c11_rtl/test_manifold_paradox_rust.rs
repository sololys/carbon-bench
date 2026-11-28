extern crate manifold_paradox_sluice;

use manifold_paradox_sluice::{
    evaluer_paradoks_sluse, kart_0_til_1, kart_1_til_0, koblet_involutt32, mangfoldighet_nokkel32,
    pakk_billett32, EvalOut, Koord, SluseCtx, Vec3I32,
};

fn emit(idx: u32, o: &EvalOut) {
    println!(
        "P{:02}: port=0x{:02x} open={} c={} u=({},{},{}) g=0x{:08x} pi=({},{},{}) kill={} trap={}",
        idx,
        o.port_verdict,
        if o.gate_open { 1 } else { 0 },
        o.koord_ut.kart_id,
        o.koord_ut.u.u1,
        o.koord_ut.u.u2,
        o.koord_ut.u.u3,
        o.koord_ut.g,
        o.meter.pi_rosetta,
        o.meter.pi_loschmidt,
        o.meter.pi_godel,
        if o.kill_laas_ut { 1 } else { 0 },
        if o.trap_laas_ut { 1 } else { 0 }
    );
}

fn main() {
    for i in 0..32u32 {
        let ck = Koord {
            kart_id: (i & 1) as u8,
            u: Vec3I32 {
                u1: (i as i32) * 3 - 40,
                u2: (i as i32) * -2 + 15,
                u3: i as i32,
            },
            g: i.wrapping_mul(0x1111_1111),
        };
        let k = mangfoldighet_nokkel32(0x6996_A55A, ck);
        let v = 0xCAFE_BABE ^ i.wrapping_mul(0x0102_0304);
        assert_eq!(koblet_involutt32(koblet_involutt32(v, k), k), v);
        let u1 = kart_0_til_1(ck.u).unwrap();
        let u0_rt = kart_1_til_0(u1).unwrap();
        assert_eq!(u0_rt, ck.u);
    }

    let mut ctx = SluseCtx {
        min_k: Vec3I32 { u1: -100, u2: -100, u3: -100 },
        max_k: Vec3I32 { u1: 100, u2: 100, u3: 100 },
        grunn_nokkel: 0x6996_A55A,
        tau_rosetta_hold: 4,
        q_commit_max: 8,
        aktiv_g: 0,
        trap_laas: false,
        kill_laas: false,
    };

    let z3 = Vec3I32 { u1: 0, u2: 0, u3: 0 };

    let k1 = Koord { kart_id: 0, u: Vec3I32 { u1: 100, u2: 0, u3: 0 }, g: 0 };
    let f1 = Vec3I32 { u1: 10, u2: 0, u3: 0 };
    let mut b = pakk_billett32(ctx.grunn_nokkel, k1, f1);
    let mut r = evaluer_paradoks_sluse(&mut ctx, false, false, k1, f1, false, z3, 0, b, true, 8, 8, 0, false, true, true);
    emit(1, &r);
    let mut k_cur = r.koord_ut;

    let f1_c1 = Vec3I32 { u1: 0, u2: 10, u3: 0 };
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_cur, f1_c1, false, z3, 0, b, true, 8, 8, 0, false, true, true);
    emit(2, &r);

    r = evaluer_paradoks_sluse(&mut ctx, false, true, k_cur, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    emit(3, &r);

    let nabo_exact = Vec3I32 { u1: 100, u2: 0, u3: 0 };
    b = pakk_billett32(ctx.grunn_nokkel, k_cur, f1_c1);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_cur, f1_c1, true, nabo_exact, 0, b, true, 8, 8, 0, false, true, true);
    emit(4, &r);

    let k_rest = Koord { kart_id: 0, u: Vec3I32 { u1: 20, u2: 0, u3: 0 }, g: 0x1357_9BDF };
    let _ = evaluer_paradoks_sluse(&mut ctx, false, true, k_rest, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    b = pakk_billett32(ctx.grunn_nokkel, k_rest, z3);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_rest, z3, false, z3, 0, b, true, 0, 0, 0, false, false, false);
    emit(5, &r);

    let f_step = Vec3I32 { u1: 50, u2: 0, u3: 0 };
    b = pakk_billett32(ctx.grunn_nokkel, k_rest, f_step);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_rest, f_step, false, z3, 0, b, true, 5, 5, 0, false, false, true);
    emit(6, &r);
    k_cur = r.koord_ut;

    let nabo_drift3 = Vec3I32 { u1: 72, u2: -1, u3: 0 };
    b = pakk_billett32(ctx.grunn_nokkel, k_cur, z3);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_cur, z3, true, nabo_drift3, 4, b, true, 0, 0, 0, false, false, true);
    emit(7, &r);
    k_cur = r.koord_ut;

    let nabo_break = Vec3I32 { u1: 80, u2: 0, u3: 0 };
    b = pakk_billett32(ctx.grunn_nokkel, k_cur, z3);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_cur, z3, true, nabo_break, 4, b, true, 0, 0, 0, false, false, true);
    emit(8, &r);

    let k2 = Koord { kart_id: 0, u: Vec3I32 { u1: 20, u2: 0, u3: 0 }, g: 0 };
    r = evaluer_paradoks_sluse(&mut ctx, true, false, k2, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    emit(9, &r);

    let f2 = Vec3I32 { u1: 5, u2: 0, u3: 0 };
    b = pakk_billett32(ctx.grunn_nokkel, k2, f2);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k2, f2, false, z3, 0, b, true, 10, 8, 0, false, false, false);
    emit(10, &r);

    let _ = evaluer_paradoks_sluse(&mut ctx, false, true, k1, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    b = pakk_billett32(ctx.grunn_nokkel, k1, f1);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k1, f1, false, z3, 0, b, true, 11, 8, 3, true, true, true);
    emit(11, &r);
    k_cur = r.koord_ut;

    b = pakk_billett32(ctx.grunn_nokkel, k_cur, f1_c1);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_cur, f1_c1, false, z3, 0, b, true, 0, 5, 10, true, true, true);
    emit(12, &r);

    let _ = evaluer_paradoks_sluse(&mut ctx, true, false, k2, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    b = pakk_billett32(ctx.grunn_nokkel, k2, f2);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k2, f2, false, z3, 0, b, true, 8, 8, 0, false, true, true);
    emit(13, &r);

    let k_corner = Koord { kart_id: 0, u: Vec3I32 { u1: 100, u2: -100, u3: 100 }, g: 0 };
    let f_cone = Vec3I32 { u1: 30, u2: -40, u3: 50 };
    let _ = evaluer_paradoks_sluse(&mut ctx, true, false, k_corner, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    b = pakk_billett32(ctx.grunn_nokkel, k_corner, f_cone);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_corner, f_cone, false, z3, 0, b, true, 0, 0, 0, false, true, true);
    emit(14, &r);
    k_cur = r.koord_ut;

    let f_obl_c1 = Vec3I32 { u1: -15, u2: 20, u3: 0 };
    b = pakk_billett32(ctx.grunn_nokkel, k_cur, f_obl_c1);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_cur, f_obl_c1, false, z3, 0, b, true, 0, 0, 0, false, false, true);
    emit(15, &r);

    b = pakk_billett32(ctx.grunn_nokkel, k_cur, z3);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_cur, z3, false, z3, 0, b, true, 0, 0, 0, false, false, true);
    emit(16, &r);

    let _ = evaluer_paradoks_sluse(&mut ctx, false, true, k_cur, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    let k_ovf = Koord { kart_id: 1, u: Vec3I32 { u1: 0, u2: 2_147_483_640, u3: 0 }, g: ctx.aktiv_g };
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k_ovf, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    emit(17, &r);

    let k0 = Koord { kart_id: 0, u: z3, g: 0 };
    let _ = evaluer_paradoks_sluse(&mut ctx, true, false, k0, z3, false, z3, 0, 0, true, 0, 0, 0, false, false, false);
    b = pakk_billett32(ctx.grunn_nokkel, k0, z3);
    r = evaluer_paradoks_sluse(&mut ctx, false, false, k0, z3, false, z3, 0, b, false, 0, 0, 0, false, false, true);
    emit(18, &r);
}
