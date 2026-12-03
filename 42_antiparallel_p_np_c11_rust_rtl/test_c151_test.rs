#![forbid(unsafe_code)]

#[path = "antiparallel_p_np_sluice.rs"]
mod pnp;

use pnp::{
    mirror_chi32, step_chi32, syndrome_chi32, AntiparallelPnpCtx, AntiparallelPnpIn, GATE_HOLD,
    GATE_KILL, GATE_OPEN, GATE_TRAP, HARD_KILL_40M_TOF_PS, NOM_UWB_20M_TOF_PS, PNP_DIR_1_WAIT_PAIR,
    PNP_DIR_2_SEAM_RESIDUAL_REJECT, PNP_DIR_3_NP_SLOT_QUARANTINED, PNP_DIR_NONE,
};

fn nominal(tick: u32, slot: u8) -> AntiparallelPnpIn {
    let anchor = 0x4A7F_219Cu32;
    let step = 0x00A5_0F33u32;
    let post = step_chi32(anchor, step);
    let syn = syndrome_chi32(post, step);
    let stamp = mirror_chi32(post ^ tick);

    AntiparallelPnpIn {
        eval_valid: true,
        ext_kill_in: false,
        l01_key_raw: false,
        diode_reverse_leak: false,
        p_link_lock_ok: true,
        np_valid: true,
        p_valid: true,
        np_claim_direct_open: false,
        p_force_open_claim: false,
        wal_committed: true,
        np_slot_id: slot,
        np_trap_lim: 2,
        min_step_pop: 2,
        max_step_pop: 12,
        lease_cycles: 2,
        np_w_pre: anchor,
        np_step: step,
        np_w_post: post,
        p_state_anchor: anchor,
        p_target_syndrome: syn,
        p_mirror_stamp: stamp,
        p_tof_ps: 65_000,
        p_max_tof_ps: NOM_UWB_20M_TOF_PS,
        p_hard_kill_tof_ps: HARD_KILL_40M_TOF_PS,
        seq_tick: tick,
        cand_id: 11,
        wit_id: 707,
    }
}

#[test]
fn antiparallel_p_np_sovereignty_scar_lease_and_bypass_kill() {
    let mut ctx = AntiparallelPnpCtx::new();
    assert_eq!(ctx.step(&nominal(1, 0)), GATE_HOLD);
    assert_eq!(ctx.pnp_dir, PNP_DIR_1_WAIT_PAIR);
    assert_eq!(ctx.step(&nominal(2, 0)), GATE_OPEN);
    assert_eq!(ctx.pnp_dir, PNP_DIR_NONE);
    assert_eq!(ctx.voltage_mv, 5000);

    // Leietidsutløp på 2 ledige sykluser -> HOLD (0 mV)
    let mut idle = nominal(2, 0);
    idle.eval_valid = false;
    assert_eq!(ctx.step(&idle), GATE_OPEN);
    assert_eq!(ctx.step(&idle), GATE_HOLD);
    assert_eq!(ctx.voltage_mv, 0);

    // 2 bom på NP-spor #2 svir KUN spor #2 i TRAP, uten å røre spor #5!
    let mut miss1 = nominal(3, 2);
    miss1.np_w_post ^= 0x10;
    assert_eq!(ctx.step(&miss1), GATE_HOLD);
    assert_eq!(ctx.pnp_dir, PNP_DIR_2_SEAM_RESIDUAL_REJECT);

    let mut half_wait = nominal(4, 2);
    half_wait.np_valid = false;
    assert_eq!(ctx.step(&half_wait), GATE_HOLD);
    assert_eq!(ctx.np_fail_streak, 1); // Ingen hvitvasking!

    let mut miss2 = nominal(5, 2);
    miss2.np_w_post ^= 0x20;
    assert_eq!(ctx.step(&miss2), GATE_TRAP);
    assert_eq!(ctx.pnp_dir, PNP_DIR_3_NP_SLOT_QUARANTINED);
    assert_eq!(ctx.np_scar_mask & (1 << 2), 1 << 2);

    // Ærlig NP-spor #5 åpner umiddelbart OPEN!
    assert_eq!(ctx.step(&nominal(6, 5)), GATE_OPEN);
    assert_eq!(ctx.voltage_mv, 5000);

    // Diode-bakstrøm kutter umiddelbart til KILL!
    let mut leak = nominal(7, 5);
    leak.eval_valid = false;
    leak.diode_reverse_leak = true;
    assert_eq!(ctx.step(&leak), GATE_KILL);
    assert_eq!(ctx.voltage_mv, 0);
}
