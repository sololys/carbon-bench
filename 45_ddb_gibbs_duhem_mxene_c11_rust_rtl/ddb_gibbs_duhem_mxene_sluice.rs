#![cfg_attr(not(test), no_std)]
#![forbid(unsafe_code)]

//! CARBON 154 — `ddb_gibbs_duhem_mxene_sluice.rs` (v1.0)
//! Flyttallsfri `#![no_std]` referansesluse for DDB / Gibbs-Duhem konsistens,
//! Na2SO4-H2O SLE (-1,20 C / +32,38 C), MXene anodisk TiO2-vern og sub-3-bar
//! Weisenberger-Schumpe N2/H2/NH3 loselighetsport (`INSPIRED_BY != IMPLEMENTS != PROVES`).

pub const GATE_KILL: u8 = 0x00;
pub const GATE_HOLD: u8 = 0x3C;
pub const GATE_TRAP: u8 = 0x5A;
pub const GATE_OPEN: u8 = 0xA5;

pub const OUT_SAFE_HOLD: u8 = 0x00;
pub const OUT_REALIZED: u8 = 0x01;
pub const OUT_HW_INCONSISTENCY: u8 = 0x02;
pub const OUT_SHADOW_TRAP: u8 = 0x03;
pub const OUT_KILLED: u8 = 0x04;

pub const RES_MIRABILITE_COLD: u16 = 0x0001;
pub const RES_PRECIPITATION: u16 = 0x0002;
pub const RES_GIBBS_DUHEM: u16 = 0x0004;
pub const RES_MXENE_WINDOW: u16 = 0x0008;
pub const RES_DC_SHIELD_BLUFF: u16 = 0x0010;
pub const RES_N2_SALTED_OUT: u16 = 0x0020;
pub const RES_GDE_FLOOD_BLOW: u16 = 0x0040;
pub const RES_NH3_VOLATILE: u16 = 0x0080;

pub const TEMP_EUTECTIC_KILL_MK: u32 = 272_150;
pub const TEMP_MIRABILITE_HOLD_MK: u32 = 278_150;
pub const TEMP_PERITECTIC_MK: u32 = 305_530;
pub const TEMP_RETROGRADE_MK: u32 = 313_150;
pub const TEMP_HARD_MAX_KILL_MK: u32 = 333_150;
pub const MAX_SUB3BAR_KPA: u16 = 300;

const SALTING_Q10_LUT: [u16; 36] = [ 1024, 941, 864, 794, 730, 670, 616, 566, 520, 478, 439, 403, 371, 340, 313, 287, 264, 243, 223, 205, 188, 173, 159, 146, 134, 123, 113, 104, 96, 88, 81, 74, 68, 63, 57, 53 ];

#[inline]
pub const fn salting_q10(m_deci: u8) -> u16 {
    if (m_deci as usize) < 36 {
        SALTING_Q10_LUT[m_deci as usize]
    } else {
        53
    }
}

#[inline]
pub const fn na2so4_msat_mmol(temp_mk: u32) -> u16 {
    if temp_mk < 278_150 {
        330
    } else if temp_mk < 283_150 {
        450
    } else if temp_mk < 288_150 {
        640
    } else if temp_mk < 293_150 {
        925
    } else if temp_mk < 298_150 {
        1370
    } else if temp_mk < 303_150 {
        1970
    } else if temp_mk < TEMP_PERITECTIC_MK {
        2870
    } else if temp_mk <= TEMP_RETROGRADE_MK {
        3400
    } else {
        3180
    }
}

#[derive(Clone, Copy, Debug)]
pub struct DdbGdMxeneIn {
    pub eval_valid: bool,
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub anaerobic_ok: bool,
    pub gde_meniscus_ok: bool,
    pub nh3_scrubber_ok: bool,
    pub claim_dc_mag_shield: bool,
    pub has_mumetal_or_zfc_liner: bool,
    pub claim_direct_open: bool,
    pub authorize_open: bool,
    pub force_illegal_open: bool,
    pub hpis_permit: bool,
    pub wal_committed: bool,
    pub channel_id: u8,
    pub trap_lim: u8,
    pub m_a_deci: u8,
    pub m_b_deci: u8,
    pub m_salt_deci: u8,
    pub free_fluoride_ppm: u8,
    pub gde_overpressure_kpa: u8,
    pub na2so4_mmol_kg: u16,
    pub phi_a_pm: u16,
    pub phi_b_pm: u16,
    pub gd_tol: u16,
    pub p_n2_kpa: u16,
    pub c_n2_min_umol: u16,
    pub ph_centi: u16,
    pub lease_cycles: u16,
    pub ln_gam_a_milli: i16,
    pub ln_gam_b_milli: i16,
    pub mxene_pot_mv_agcl: i16,
    pub temp_mk: u32,
    pub seq_tick: u32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct DdbGdMxeneCtx {
    pub kill_latched: bool,
    pub p_trap_latched: bool,
    pub boot_verified: bool,
    pub tick_seeded: bool,
    pub l01_s0: bool,
    pub l01_s1: bool,
    pub l01_prev: bool,
    pub last_tick: u32,
    pub gd_residual: u32,
    pub n2_scaled_lhs: u32,
    pub m_sat_mmol: u16,
    pub chem_scar_mask: u16,
    pub pi_residual: u16,
    pub lease_rem: u16,
    pub voltage_mv: u16,
    pub fail_streak: u8,
    pub state: u8,
    pub outcome: u8,
}

impl DdbGdMxeneCtx {
    pub const fn new() -> Self {
        Self {
            kill_latched: false,
            p_trap_latched: false,
            boot_verified: false,
            tick_seeded: false,
            l01_s0: false,
            l01_s1: false,
            l01_prev: false,
            last_tick: 0,
            gd_residual: 0,
            n2_scaled_lhs: 0,
            m_sat_mmol: 0,
            chem_scar_mask: 0,
            pi_residual: 0,
            lease_rem: 0,
            voltage_mv: 0,
            fail_streak: 0,
            state: GATE_HOLD,
            outcome: OUT_SAFE_HOLD,
        }
    }

    #[inline]
    fn kill_now(&mut self) -> u8 {
        self.kill_latched = true;
        self.lease_rem = 0;
        self.gd_residual = 0;
        self.n2_scaled_lhs = 0;
        self.m_sat_mmol = 0;
        self.pi_residual = 0;
        self.voltage_mv = 0;
        self.state = GATE_KILL;
        self.outcome = OUT_KILLED;
        GATE_KILL
    }

    pub fn step(&mut self, s: &DdbGdMxeneIn) -> u8 {
        let l01_rising = self.l01_s1 && (!self.l01_prev);
        self.l01_prev = self.l01_s1;
        self.l01_s1 = self.l01_s0;
        self.l01_s0 = s.l01_key_raw;

        let d = s.m_salt_deci as u32;
        let salt_lo = (d << 6) + (d << 5) + (d << 2);
        let salt_hi = salt_lo + 100;

        let cfg_bad = (s.trap_lim == 0)
            || (s.lease_cycles == 0)
            || (s.gd_tol == 0)
            || (s.c_n2_min_umol == 0)
            || (s.na2so4_mmol_kg == 0)
            || (s.na2so4_mmol_kg > 5000)
            || (s.m_a_deci == 0)
            || (s.m_a_deci > 35)
            || (s.m_b_deci == 0)
            || (s.m_b_deci > 35)
            || (s.m_a_deci >= s.m_b_deci)
            || (s.m_salt_deci > 35)
            || ((s.na2so4_mmol_kg as u32) < salt_lo)
            || ((s.na2so4_mmol_kg as u32) >= salt_hi);

        let env_hard_kill = (s.temp_mk <= TEMP_EUTECTIC_KILL_MK)
            || (s.temp_mk > TEMP_HARD_MAX_KILL_MK)
            || (s.p_n2_kpa == 0)
            || (s.p_n2_kpa > MAX_SUB3BAR_KPA)
            || (s.ph_centi < 200)
            || (s.ph_centi > 1200)
            || (s.free_fluoride_ppm > 5)
            || (s.mxene_pot_mv_agcl < -1100)
            || (s.mxene_pot_mv_agcl > 450)
            || (s.phi_a_pm < 400)
            || (s.phi_a_pm > 1500)
            || (s.phi_b_pm < 400)
            || (s.phi_b_pm > 1500)
            || (s.ln_gam_a_milli < -3000)
            || (s.ln_gam_a_milli > 500)
            || (s.ln_gam_b_milli < -3000)
            || (s.ln_gam_b_milli > 500);

        if s.ext_kill_in || (!s.anaerobic_ok) || cfg_bad || env_hard_kill {
            return self.kill_now();
        }

        let m_sat = na2so4_msat_mmol(s.temp_mk);
        let s_q10 = salting_q10(s.m_salt_deci);

        let dphi_a = (s.phi_a_pm as i32) - 1000;
        let dphi_b = (s.phi_b_pm as i32) - 1000;
        let gd_lhs = 2 * (((s.m_b_deci as i32) * dphi_b) - ((s.m_a_deci as i32) * dphi_a));
        let gd_rhs = ((s.m_a_deci as i32) + (s.m_b_deci as i32))
            * ((s.ln_gam_b_milli as i32) - (s.ln_gam_a_milli as i32));
        let gd_abs = (gd_lhs - gd_rhs).unsigned_abs();

        let n2_lhs = ((s.p_n2_kpa as u32) * (s_q10 as u32)) << 5;
        let n2_rhs = ((s.c_n2_min_umol as u32) << 12) + ((s.c_n2_min_umol as u32) << 10);

        let gde_pressure_ok = (s.gde_overpressure_kpa >= 5) && (s.gde_overpressure_kpa <= 25);
        let gde_rescue = s.gde_meniscus_ok && gde_pressure_ok && (s.p_n2_kpa >= 100);
        let n2_starved = (n2_lhs < n2_rhs) && (!gde_rescue);

        let pi_comb = (if s.temp_mk < TEMP_MIRABILITE_HOLD_MK { RES_MIRABILITE_COLD } else { 0 })
            | (if s.na2so4_mmol_kg > m_sat { RES_PRECIPITATION } else { 0 })
            | (if gd_abs > (s.gd_tol as u32) { RES_GIBBS_DUHEM } else { 0 })
            | (if (s.mxene_pot_mv_agcl < -900) || (s.mxene_pot_mv_agcl > 200) { RES_MXENE_WINDOW } else { 0 })
            | (if s.claim_dc_mag_shield && (!s.has_mumetal_or_zfc_liner) { RES_DC_SHIELD_BLUFF } else { 0 })
            | (if n2_starved { RES_N2_SALTED_OUT } else { 0 })
            | (if s.gde_meniscus_ok && (!gde_pressure_ok) { RES_GDE_FLOOD_BLOW } else { 0 })
            | (if (!s.nh3_scrubber_ok) || (s.ph_centi > 900) || (s.ph_centi < 550) { RES_NH3_VOLATILE } else { 0 });

        let chan_bit: u16 = 1u16 << (s.channel_id & 0x0F);
        let wit_ok = s.wal_committed && (s.cand_id != 0) && (s.wit_id != 0) && (s.wit_id != s.cand_id);
        let illegal_open = s.eval_valid
            && s.force_illegal_open
            && ((pi_comb != 0) || (!s.wal_committed) || ((self.chem_scar_mask & chan_bit) != 0));

        if illegal_open {
            return self.kill_now();
        }

        if l01_rising {
            self.kill_latched = false;
            self.p_trap_latched = false;
            self.boot_verified = false;
            self.gd_residual = 0;
            self.n2_scaled_lhs = 0;
            self.m_sat_mmol = 0;
            self.pi_residual = 0;
            self.lease_rem = 0;
            self.voltage_mv = 0;
            self.fail_streak = 0;
            self.state = GATE_HOLD;
            self.outcome = OUT_SAFE_HOLD;
            return GATE_HOLD;
        }

        if self.kill_latched {
            return self.kill_now();
        }

        if !s.eval_valid {
            self.gd_residual = 0;
            self.n2_scaled_lhs = 0;
            self.m_sat_mmol = 0;
            self.pi_residual = 0;
            if self.p_trap_latched {
                self.lease_rem = 0;
                self.voltage_mv = 0;
                self.state = GATE_TRAP;
                self.outcome = OUT_SHADOW_TRAP;
            } else if self.state == GATE_OPEN {
                if !s.hpis_permit {
                    self.lease_rem = 0;
                    self.voltage_mv = 0;
                    self.outcome = OUT_HW_INCONSISTENCY;
                } else if self.lease_rem <= 1 {
                    self.lease_rem = 0;
                    self.voltage_mv = 0;
                    self.state = GATE_HOLD;
                    self.outcome = OUT_SAFE_HOLD;
                } else {
                    self.lease_rem -= 1;
                    self.voltage_mv = 5000;
                    self.outcome = OUT_REALIZED;
                }
            } else {
                self.lease_rem = 0;
                self.voltage_mv = 0;
            }
            return self.state;
        }

        let tick_replay = self.tick_seeded && (s.seq_tick <= self.last_tick);
        if self.p_trap_latched || tick_replay {
            self.p_trap_latched = true;
            self.lease_rem = 0;
            self.gd_residual = 0;
            self.n2_scaled_lhs = 0;
            self.m_sat_mmol = 0;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            self.state = GATE_TRAP;
            self.outcome = OUT_SHADOW_TRAP;
            return GATE_TRAP;
        }

        self.last_tick = s.seq_tick;
        self.tick_seeded = true;

        if (self.chem_scar_mask & chan_bit) != 0 {
            self.lease_rem = 0;
            self.gd_residual = gd_abs;
            self.n2_scaled_lhs = n2_lhs;
            self.m_sat_mmol = m_sat;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            self.state = GATE_TRAP;
            self.outcome = OUT_SHADOW_TRAP;
            return GATE_TRAP;
        }

        let next_fail = if self.fail_streak < 255 { self.fail_streak + 1 } else { 255 };
        if s.claim_direct_open || ((pi_comb != 0) && (next_fail >= s.trap_lim)) {
            self.chem_scar_mask |= chan_bit;
            self.fail_streak = 0;
            self.lease_rem = 0;
            self.gd_residual = gd_abs;
            self.n2_scaled_lhs = n2_lhs;
            self.m_sat_mmol = m_sat;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            self.state = GATE_TRAP;
            self.outcome = OUT_SHADOW_TRAP;
            return GATE_TRAP;
        }

        if pi_comb != 0 {
            self.fail_streak = next_fail;
            self.lease_rem = 0;
            self.gd_residual = gd_abs;
            self.n2_scaled_lhs = n2_lhs;
            self.m_sat_mmol = m_sat;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            self.state = GATE_HOLD;
            self.outcome = OUT_SAFE_HOLD;
            return GATE_HOLD;
        }

        self.fail_streak = 0;
        if (!self.boot_verified) || (!s.authorize_open) || (!wit_ok) {
            self.boot_verified = true;
            self.lease_rem = 0;
            self.gd_residual = gd_abs;
            self.n2_scaled_lhs = n2_lhs;
            self.m_sat_mmol = m_sat;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            self.state = GATE_HOLD;
            self.outcome = OUT_SAFE_HOLD;
            return GATE_HOLD;
        }

        self.gd_residual = gd_abs;
        self.n2_scaled_lhs = n2_lhs;
        self.m_sat_mmol = m_sat;
        self.pi_residual = 0;
        self.state = GATE_OPEN;
        if s.hpis_permit {
            self.lease_rem = s.lease_cycles;
            self.voltage_mv = 5000;
            self.outcome = OUT_REALIZED;
        } else {
            self.lease_rem = 0;
            self.voltage_mv = 0;
            self.outcome = OUT_HW_INCONSISTENCY;
        }
        GATE_OPEN
    }
}
