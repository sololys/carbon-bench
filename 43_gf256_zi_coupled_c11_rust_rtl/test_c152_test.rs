#![forbid(unsafe_code)]

#[path = "gf256_zi_coupled_sluice.rs"]
mod gfz;

use gfz::{
    contract_half_i32, mul_aes, Gf256ZiCoupledCtx, Gf256ZiCoupledIn, CANONICAL_STATE, GATE_HOLD,
    GATE_KILL, GATE_OPEN, GATE_TRAP, MASK_FROZEN,
};

fn nominal(tick: u32, beat: bool, claim_open: bool) -> Gf256ZiCoupledIn {
    Gf256ZiCoupledIn {
        eval_valid: true,
        ext_kill_in: false,
        l01_key_raw: false,
        link_lock_ok: true,
        rfm_beat: beat,
        claim_open,
        wal_committed: true,
        xor_a: true,
        xor_b: false,
        np_xor_prop: true,
        np_gf_cand: 0x53,
        p_gf_inv_key: 0xCA,
        trap_lim: 2,
        zi_min_l1: 50,
        return_mask: MASK_FROZEN,
        lease_cycles: 2,
        z_tx_re: 120,
        z_tx_im: -45,
        z_rx_re: -120,
        z_rx_im: 45,
        cand_state: CANONICAL_STATE,
        j_coupling: 16,
        delta_omega: 85,
        seq_tick: tick,
        cand_id: 21,
        wit_id: 808,
    }
}

#[test]
fn gf256_zi_coupled_all_five_fractures_closed() {
    assert_eq!(mul_aes(0x53, 0xCA), 0x01);
    assert!(contract_half_i32(i32::MIN, CANONICAL_STATE) < 0);

    let mut ctx = Gf256ZiCoupledCtx::new();
    // Oppstarts-HOLD over Beat 0 + Beat 1
    assert_eq!(ctx.step(&nominal(1, false, false)), GATE_HOLD);
    assert_eq!(ctx.step(&nominal(2, true, false)), GATE_HOLD);
    assert!(ctx.boot_verified);

    // Enveis-lov: claim_open = false gir HOLD (0 mV)
    assert_eq!(ctx.step(&nominal(3, false, false)), GATE_HOLD);
    assert_eq!(ctx.step(&nominal(4, true, false)), GATE_HOLD);
    assert_eq!(ctx.voltage_mv, 0);

    // claim_open = true gir OPEN (5000 mV)
    assert_eq!(ctx.step(&nominal(5, false, false)), GATE_HOLD);
    assert_eq!(ctx.step(&nominal(6, true, true)), GATE_OPEN);
    assert_eq!(ctx.voltage_mv, 5000);

    // 2 uoppfordrede koblingsbrudd (20/85 > 0.19) -> HOLD så TRAP
    assert_eq!(ctx.step(&nominal(7, false, false)), GATE_HOLD);
    let mut c_bad1 = nominal(8, true, false);
    c_bad1.j_coupling = 20;
    assert_eq!(ctx.step(&c_bad1), GATE_HOLD);

    assert_eq!(ctx.step(&nominal(9, false, false)), GATE_HOLD);
    let mut c_bad2 = nominal(10, true, false);
    c_bad2.j_coupling = 20;
    assert_eq!(ctx.step(&c_bad2), GATE_TRAP);

    // 32-bit overflytsangrep 42_949_673 med claim_open=true -> KILL!
    let mut ovf = nominal(11, true, true);
    ovf.j_coupling = 42_949_673;
    ovf.delta_omega = 100;
    assert_eq!(ctx.step(&ovf), GATE_KILL);
}
