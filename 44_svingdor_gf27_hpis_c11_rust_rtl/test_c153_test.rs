#![forbid(unsafe_code)]

#[path = "svingdor_gf27_hpis_sluice.rs"]
mod svd;

use svd::*;

fn nom(tick: u32, tag: u16, p_auth: bool, hpis: bool) -> SvingdorGf27HpisIn {
    SvingdorGf27HpisIn {
        eval_valid: true,
        ext_kill_in: false,
        l01_key_raw: false,
        link_lock_ok: true,
        diode_reverse_leak: false,
        seed_override_en: false,
        np_claim_direct_open: false,
        p_authorize_open: p_auth,
        p_force_illegal_open: false,
        require_orth_mu: true,
        hpis_permit: hpis,
        hpis_bypass_sense: false,
        wal_committed: true,
        track_id: 1,
        trap_lim: 2,
        p_gf3_tr_exp: 1,
        p_gf3_norm_exp: 2,
        gf27_b0: 0x26, // gamma^5
        gf27_b1: 0x20, // gamma^15
        gf27_b2: 0x2A, // gamma^19
        np_epoch_tag: tag,
        lease_cycles: 3,
        x0: -25,
        x1: -25,
        x2: 14,
        x3: -14,
        lam00: 4,
        lam01: 1,
        lam11: 4,
        sig00: 5,
        sig01: 1,
        sig11: 5,
        mu0: 2,
        mu1: -2,
        q_max: 100,
        tof_ps: 110_000,
        seed_override_val: TGFSR_SEED,
        seq_tick: tick,
        cand_id: 7,
        wit_id: 77,
    }
}

#[test]
fn gf27_orbit5_and_zero_hole_guard() {
    let mut ctx = SvingdorGf27HpisCtx::new();
    let s1 = nom(1, ctx.epoch_tag, false, true);
    assert_eq!(ctx.step(&s1), GATE_HOLD);

    let s2 = nom(2, ctx.epoch_tag, true, true);
    assert_eq!(ctx.step(&s2), GATE_OPEN);
    assert_eq!(ctx.outcome, OUT_REALIZED);
    assert_eq!(ctx.voltage_mv, 5000);
    assert_eq!(ctx.quad_energy, 66);

    // Null-hull B*0 = 0 vakt
    let mut s_zero = nom(3, ctx.epoch_tag, false, true);
    s_zero.seed_override_en = true;
    s_zero.seed_override_val = 0;
    assert_eq!(ctx.step(&s_zero), GATE_KILL);
}
