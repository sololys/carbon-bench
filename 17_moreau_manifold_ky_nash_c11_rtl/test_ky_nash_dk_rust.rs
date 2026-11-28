extern crate ky_nash_dk_sluice;

use ky_nash_dk_sluice::*;

struct TestVec {
    id: &'static str,
    async_kill_n: bool,
    l01_kill_reset: bool,
    l01_trap_clear: bool,
    sym_ok: bool,
    pi_zero: bool,
    rail_fault: bool,
    action_id: u32,
    witness_id: u32,
    in_space: bool,
    medium_ok: bool,
    uncert: bool,
    u_loc: i32,
    c_k: i32,
    s_irr: i32,
    r_w: i32,
    tamper_net: bool,
    tampered_val: i64,
    current_u: i64,
    delta_k: i32,
    pulse_async_after: bool,
    exp_verdict: u8,
    exp_dk: u8,
}

fn main() {
    let mut ctx = SluiceCtx::new(50, 100);

    let vecs: [TestVec; 16] = [
        TestVec { id: "G01", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x101, witness_id: 0xA001, in_space: true, medium_ok: true,  uncert: false, u_loc:  30, c_k:   10, s_irr:  5, r_w:  5, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_HOLD, exp_dk: 0x2 },
        TestVec { id: "G02", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x102, witness_id: 0xA002, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_OPEN, exp_dk: 0x1 },
        TestVec { id: "G03", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x103, witness_id: 0xA003, in_space: true, medium_ok: true,  uncert: true,  u_loc: 120, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_HOLD, exp_dk: 0x2 },
        TestVec { id: "G04", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x104, witness_id: 0x0000, in_space: true, medium_ok: true,  uncert: false, u_loc: 120, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_HOLD, exp_dk: 0x2 },
        TestVec { id: "G05", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x105, witness_id: 0xA005, in_space: true, medium_ok: true,  uncert: false, u_loc: 120, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k: 60, pulse_async_after: false, exp_verdict: KND_GATE_HOLD, exp_dk: 0x2 },
        TestVec { id: "G06", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x106, witness_id: 0xA006, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: true,  tampered_val: 999, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_TRAP, exp_dk: 0x2 },
        TestVec { id: "G07", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x107, witness_id: 0xA007, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_TRAP, exp_dk: 0x2 },
        TestVec { id: "G08", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: true,  sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x108, witness_id: 0xA008, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_OPEN, exp_dk: 0x1 },
        TestVec { id: "G09", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x109, witness_id: 0xA009, in_space: true, medium_ok: false, uncert: false, u_loc: 500, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_KILL, exp_dk: 0x6 },
        TestVec { id: "G10", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x10A, witness_id: 0xA00A, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_KILL, exp_dk: 0x6 },
        TestVec { id: "G11", async_kill_n: true, l01_kill_reset: true,  l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x10B, witness_id: 0xA00B, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_HOLD, exp_dk: 0x2 },
        TestVec { id: "G12", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x10C, witness_id: 0xA00C, in_space: true, medium_ok: true,  uncert: false, u_loc:  10, c_k: -500, s_irr:  0, r_w:  0, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_KILL, exp_dk: 0x6 },
        TestVec { id: "G13", async_kill_n: true, l01_kill_reset: true,  l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x10D, witness_id: 0xA00D, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_HOLD, exp_dk: 0x2 },
        TestVec { id: "G14", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: false, pi_zero: true, rail_fault: false, action_id: 0x10E, witness_id: 0xA00E, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_KILL, exp_dk: 0x6 },
        TestVec { id: "G15", async_kill_n: true, l01_kill_reset: true,  l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x10F, witness_id: 0xA00F, in_space: true, medium_ok: true,  uncert: false, u_loc: 100, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: false, exp_verdict: KND_GATE_HOLD, exp_dk: 0x2 },
        TestVec { id: "G16", async_kill_n: true, l01_kill_reset: false, l01_trap_clear: false, sym_ok: true,  pi_zero: true, rail_fault: false, action_id: 0x110, witness_id: 0xA010, in_space: true, medium_ok: true,  uncert: false, u_loc: 110, c_k:   10, s_irr: 10, r_w: 10, tamper_net: false, tampered_val:   0, current_u: 20, delta_k:  5, pulse_async_after: true,  exp_verdict: KND_GATE_OPEN, exp_dk: 0x1 },
    ];

    for v in &vecs {
        let mut cand = game_pre_evaluate(
            v.action_id, v.in_space, v.medium_ok, v.witness_id,
            v.uncert, v.u_loc, v.c_k, v.s_irr, v.r_w,
        );
        if v.tamper_net {
            cand.u_net = v.tampered_val;
        }
        let out = sluice_tick(
            &mut ctx, v.async_kill_n, v.l01_kill_reset, v.l01_trap_clear,
            v.sym_ok, v.pi_zero, v.rail_fault, &cand, v.current_u, v.delta_k,
        );
        assert_eq!(out.verdict, v.exp_verdict);
        assert_eq!(out.dk_vec, v.exp_dk);
        assert_eq!(out.open_witness.is_some(), out.verdict == KND_GATE_OPEN);
        if let Some(ref w) = out.open_witness {
            assert_eq!(w.action_id(), v.action_id);
            assert_eq!(w.wal_head(), out.wal_head);
            assert_eq!(w.verified_u_net(), out.verified_u_net);
        }

        println!(
            "{}: v=0x{:02x} dk=0x{:x} open={} kill={} trap={} net={} wal=0x{:08x} cnt={}",
            v.id, out.verdict, out.dk_vec,
            u8::from(out.q_open), u8::from(out.kill_latched), u8::from(out.trap_latched),
            out.verified_u_net, out.wal_head, out.wal_count
        );

        if v.pulse_async_after {
            let async_dk = ctx.async_kill_assert();
            assert_eq!(async_dk, 0x6);
            println!("G16_ASYNC: dk=0x{:x} open=0 kill=1", async_dk);

            let c17 = game_pre_evaluate(0x111, true, true, 0xA011, false, 110, 10, 10, 10);
            let o17 = sluice_tick(&mut ctx, true, false, false, true, true, false, &c17, 20, 5);
            assert_eq!(o17.verdict, KND_GATE_KILL);
            assert_eq!(o17.dk_vec, 0x6);
            println!(
                "G17: v=0x{:02x} dk=0x{:x} open={} kill={} trap={} net={} wal=0x{:08x} cnt={}",
                o17.verdict, o17.dk_vec, u8::from(o17.q_open), u8::from(o17.kill_latched),
                u8::from(o17.trap_latched), o17.verified_u_net, o17.wal_head, o17.wal_count
            );

            let c18 = game_pre_evaluate(0x112, true, true, 0xA012, false, 110, 10, 10, 10);
            let o18 = sluice_tick(&mut ctx, true, true, false, true, true, false, &c18, 20, 5);
            println!(
                "G18: v=0x{:02x} dk=0x{:x} open={} kill={} trap={} net={} wal=0x{:08x} cnt={}",
                o18.verdict, o18.dk_vec, u8::from(o18.q_open), u8::from(o18.kill_latched),
                u8::from(o18.trap_latched), o18.verified_u_net, o18.wal_head, o18.wal_count
            );

            let c19 = game_pre_evaluate(0x113, true, true, 0xA013, false, 110, 10, 10, 10);
            let o19 = sluice_tick(&mut ctx, true, false, false, true, true, true, &c19, 20, 5);
            assert_eq!(o19.verdict, KND_GATE_KILL);
            assert_eq!(o19.dk_vec, 0x6);
            println!(
                "G19: v=0x{:02x} dk=0x{:x} open={} kill={} trap={} net={} wal=0x{:08x} cnt={}",
                o19.verdict, o19.dk_vec, u8::from(o19.q_open), u8::from(o19.kill_latched),
                u8::from(o19.trap_latched), o19.verified_u_net, o19.wal_head, o19.wal_count
            );
        }
    }
}
