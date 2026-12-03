#![forbid(unsafe_code)]
#[path = "ddb_gibbs_duhem_mxene_sluice.rs"]
mod ddb;
use ddb::*;

fn nom(tick: u32, auth: bool) -> DdbGdMxeneIn {
    DdbGdMxeneIn {
        eval_valid: true,
        ext_kill_in: false,
        l01_key_raw: false,
        anaerobic_ok: true,
        gde_meniscus_ok: false,
        nh3_scrubber_ok: true,
        claim_dc_mag_shield: false,
        has_mumetal_or_zfc_liner: false,
        claim_direct_open: false,
        authorize_open: auth,
        force_illegal_open: false,
        hpis_permit: true,
        wal_committed: true,
        channel_id: 2,
        trap_lim: 2,
        m_a_deci: 1,
        m_b_deci: 2,
        m_salt_deci: 1,
        free_fluoride_ppm: 0,
        gde_overpressure_kpa: 15,
        na2so4_mmol_kg: 150,
        phi_a_pm: 793,
        phi_b_pm: 753,
        gd_tol: 80,
        p_n2_kpa: 200,
        c_n2_min_umol: 800,
        ph_centi: 700,
        lease_cycles: 3,
        ln_gam_a_milli: -807,
        ln_gam_b_milli: -981,
        mxene_pot_mv_agcl: -300,
        temp_mk: 298_150,
        seq_tick: tick,
        cand_id: 21,
        wit_id: 909,
    }
}

#[test]
fn test_ddb_gibbs_duhem_mxene_rust() {
    let mut ctx = DdbGdMxeneCtx::new();
    assert_eq!(ctx.step(&nom(1, true)), GATE_HOLD);
    assert_eq!(ctx.gd_residual, 52);
    assert_eq!(ctx.step(&nom(2, true)), GATE_OPEN);
    assert_eq!(ctx.voltage_mv, 5000);

    let mut dc_bluff = nom(3, false);
    dc_bluff.claim_dc_mag_shield = true;
    dc_bluff.trap_lim = 4;
    assert_eq!(ctx.step(&dc_bluff), GATE_HOLD);
    assert_ne!(ctx.pi_residual & RES_DC_SHIELD_BLUFF, 0);

    let mut sub3_breach = nom(4, false);
    sub3_breach.p_n2_kpa = 301;
    assert_eq!(ctx.step(&sub3_breach), GATE_KILL);
}
