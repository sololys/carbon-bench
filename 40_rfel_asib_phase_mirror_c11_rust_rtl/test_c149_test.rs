#![forbid(unsafe_code)]

#[path = "rfel_asib_phase_mirror_sluice.rs"]
mod rfel;

use rfel::{
    RfelMirrorCtx, RfelMirrorIn, BMS_DIR_1_CHARGE_TAPER, BMS_DIR_2_SHED_LOAD,
    BMS_DIR_3_MIRABILITE_HEAT, BMS_DIR_4_ACTIVE_COOL, BMS_DIR_NONE, GATE_HOLD, GATE_KILL,
    GATE_OPEN, GATE_TRAP,
};

fn nominal(tick: u32) -> RfelMirrorIn {
    RfelMirrorIn {
        eval_valid: true,
        ext_kill_in: false,
        l01_key_raw: false,
        bom_mass_sum_kg: 1441,
        declared_mass_kg: 1441,
        rated_energy_wh: 50_000,
        claimed_wh_per_kg: 34,
        temp_min_mk: 293_150,
        temp_max_mk: 295_150,
        v_cell_min_mv: 1400,
        v_cell_max_mv: 1420,
        pressure_kpag: 5,
        spill_tray_wet: false,
        drain_valve_closed: true,
        lid_bolts_torqued: true,
        service_lockout_sw: false,
        contactor_prev: false,
        bus_measured_mv: 0,
        precharge_ready: true,
        wal_synced: true,
        collar_trap_lim: 3,
        seq_tick: tick,
        cand_id: 10,
        wit_id: 202,
    }
}

#[test]
fn rfel_2d_mirror_all_four_directives_and_kill_wipe() {
    let mut ctx = RfelMirrorCtx::new();
    assert_eq!(ctx.step(&nominal(1)), GATE_HOLD);
    assert_eq!(ctx.step(&nominal(2)), GATE_OPEN);
    assert_eq!(ctx.voltage_mv, 5000);
    assert_eq!(ctx.bms_dir, BMS_DIR_NONE);

    // 1. Mirabilite oppvarmingskrav
    let mut cold = nominal(3);
    cold.temp_min_mk = 275_000;
    assert_eq!(ctx.step(&cold), GATE_HOLD);
    assert_eq!(ctx.bms_dir, BMS_DIR_3_MIRABILITE_HEAT);
    assert_eq!(ctx.r_temp_mk, 3_150);

    // 2. Aktiv kjøling ved +37 C (310 150 mK)
    let mut hot = nominal(4);
    hot.temp_max_mk = 310_150;
    assert_eq!(ctx.step(&hot), GATE_HOLD);
    assert_eq!(ctx.bms_dir, BMS_DIR_4_ACTIVE_COOL);
    assert_eq!(ctx.r_temp_mk, -2_000);

    // 3. Lav-SoC lastreduksjon (950 mV -> r_v = +100 -> TRAP på 3. krageslag)
    let mut low_v = nominal(5);
    low_v.v_cell_min_mv = 950;
    low_v.v_cell_max_mv = 1000;
    assert_eq!(ctx.step(&low_v), GATE_TRAP);
    assert_eq!(ctx.bms_dir, BMS_DIR_2_SHED_LOAD);
    assert_eq!(ctx.r_volt_mv, 100);

    // 4. Eutektisk frys (<= 272 150 mK) ved eval_valid=false tømmer bms_dir til 0x00!
    let mut freeze = nominal(6);
    freeze.eval_valid = false;
    freeze.temp_min_mk = 272_150;
    assert_eq!(ctx.step(&freeze), GATE_KILL);
    assert_eq!(ctx.bms_dir, BMS_DIR_NONE);
    assert_eq!(BMS_DIR_1_CHARGE_TAPER, 1);
}
