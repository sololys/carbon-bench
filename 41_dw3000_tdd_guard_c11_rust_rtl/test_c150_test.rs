#![forbid(unsafe_code)]

#[path = "dw3000_tdd_guard_sluice.rs"]
mod tdd;

use tdd::{
    Dw3000TddCtx, Dw3000TddIn, GATE_HOLD, GATE_KILL, GATE_OPEN, GATE_TRAP, TDD_DIR_1_EXTEND_GUARD,
    TDD_DIR_2_STANDOFF_HOLD, TDD_DIR_3_RANGE_TAPER, TDD_DIR_4_WAIT_UL_SLOT, TDD_DIR_NONE,
    TDD_PHASE_GUARD_G, TDD_PHASE_UL_RX, TICK_MASK40, T_TURNAROUND_TICKS,
};

fn nominal(tick: u32, net_tof: u64) -> Dw3000TddIn {
    let tx = 50_000u64;
    Dw3000TddIn {
        eval_valid: true,
        ext_kill_in: false,
        l01_key_raw: false,
        tdd_phase: TDD_PHASE_UL_RX,
        pa_tx_en: false,
        lna_rx_en: true,
        carrier_lock_ok: true,
        sts_quality_ok: true,
        aclr_db: 50,
        t_tx_ticks: tx,
        t_rx_ticks: tx.wrapping_add(T_TURNAROUND_TICKS).wrapping_add(net_tof) & TICK_MASK40,
        tdd_guard_ticks: 12_000,
        tr_switch_ticks: 1_000,
        min_standoff_ticks: 426,
        max_flight_ticks: 8_525,
        hard_kill_flight_ticks: 17_050,
        lease_cycles: 2,
        guard_trap_lim: 3,
        seq_tick: tick,
        cand_id: 10,
        wit_id: 303,
    }
}

#[test]
fn dw3000_tdd_lease_no_streak_launder_and_guard_pa_kill() {
    let mut ctx = Dw3000TddCtx::new();
    assert_eq!(ctx.step(&nominal(1, 2000)), GATE_HOLD);
    assert_eq!(ctx.step(&nominal(2, 2000)), GATE_OPEN);
    assert_eq!(ctx.voltage_mv, 5000);

    // 1. Leietidsutløp på 2 ledige sykluser -> HOLD (0 mV)
    let mut idle = nominal(2, 2000);
    idle.eval_valid = false;
    assert_eq!(ctx.step(&idle), GATE_OPEN);
    assert_eq!(ctx.step(&idle), GATE_HOLD);
    assert_eq!(ctx.voltage_mv, 0);

    // 2. Krageavvik #1 -> GUARD_G mellomsyklus hvitvasker IKKE guard_streak!
    assert_eq!(ctx.step(&nominal(3, 9000)), GATE_HOLD);
    assert_eq!(ctx.tdd_dir, TDD_DIR_3_RANGE_TAPER);
    assert_eq!(ctx.guard_streak, 1);

    let mut in_g = nominal(4, 2000);
    in_g.tdd_phase = TDD_PHASE_GUARD_G;
    in_g.lna_rx_en = false;
    assert_eq!(ctx.step(&in_g), GATE_HOLD);
    assert_eq!(ctx.tdd_dir, TDD_DIR_4_WAIT_UL_SLOT);
    assert_eq!(ctx.guard_streak, 1);

    assert_eq!(ctx.step(&nominal(5, 11_500)), GATE_HOLD);
    assert_eq!(ctx.tdd_dir, TDD_DIR_1_EXTEND_GUARD);
    assert_eq!(ctx.guard_streak, 2);

    assert_eq!(ctx.step(&nominal(6, 300)), GATE_TRAP);
    assert_eq!(ctx.tdd_dir, TDD_DIR_2_STANDOFF_HOLD);

    // 3. PA aktiv i GUARD_G ved eval_valid=false -> umiddelbar KILL!
    let mut pa_g = nominal(7, 2000);
    pa_g.eval_valid = false;
    pa_g.tdd_phase = TDD_PHASE_GUARD_G;
    pa_g.pa_tx_en = true;
    pa_g.lna_rx_en = false;
    assert_eq!(ctx.step(&pa_g), GATE_KILL);
    assert_eq!(ctx.tdd_dir, TDD_DIR_NONE);
}
