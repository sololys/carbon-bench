#![no_std]
//! Cell 46 — SI-2019 Josephson, rf-SQUID, Casimir & ZFC Meissner Sluice (`#![no_std]`, `0 float`).

pub const STATE_KILL: u8 = 0x00;
pub const STATE_TRAP: u8 = 0x5A;
pub const STATE_HOLD: u8 = 0x3C;
pub const STATE_OPEN: u8 = 0xA5;

pub const PHI0_DEN_SCALED: u64 = 534_058_878;
pub const PHI0_NUM_SCALED: u64 = 1_104_345_025;
pub const SHAPIRO_TOL_5PV: u64 = 2_670_294_390;
pub const FREQ_MIN_KHZ: u32 = 1_000_000;

pub const BETA_PROD_MIN: u32 = 329_107;
pub const BETA_PROD_MAX: u32 = 658_212;

pub const CASIMIR_SLEW_MAX: u32 = 86;
pub const CASIMIR_KILL_MAX: u32 = 173;

pub const TEMP_CREEP_UK: i32 = 12_000;
pub const TEMP_CRIT_R_UK: i32 = 15_000;
pub const TEMP_MAX_VALID_UK: i32 = 500_000_000;

pub const FLAG_ZFC_INNER_OK: u8 = 0x01;
pub const FLAG_COPPER_LEAK: u8 = 0x02;
pub const FLAG_RDUMP_RELIEF_OK: u8 = 0x04;
pub const FLAG_CLAIM_OPEN: u8 = 0x08;
pub const FLAG_W_EXT_VALID: u8 = 0x10;
pub const FLAG_HPIS_PERMIT: u8 = 0x20;
pub const FLAG_HPIS_BYPASS_SENSE: u8 = 0x40;
pub const FLAG_L01_RESET: u8 = 0x80;

pub const RES_FLUX_CREEP: u16 = 0x0001;
pub const RES_SHAPIRO_UNLOCK: u16 = 0x0002;
pub const RES_NO_DOUBLE_WELL: u16 = 0x0004;
pub const RES_HYSTERETIC_FREEZE: u16 = 0x0008;
pub const RES_CASIMIR_SLEW: u16 = 0x0010;
pub const RES_TRAPPED_VORTEX: u16 = 0x0020;

pub const SCAR_VORTEX: u8 = 0x01;
pub const SCAR_CASIMIR: u8 = 0x02;

pub const FAULT_NONE: u8 = 0x00;
pub const FAULT_NON_MONOTONIC: u8 = 0x01;
pub const FAULT_SENSOR_POISON: u8 = 0x02;
pub const FAULT_THERMAL_R: u8 = 0x03;
pub const FAULT_IC_QUENCH: u8 = 0x04;
pub const FAULT_CASIMIR_KILL: u8 = 0x05;
pub const FAULT_COPPER_LEAK: u8 = 0x06;
pub const FAULT_NO_RDUMP: u8 = 0x07;
pub const FAULT_HPIS_BYPASS: u8 = 0x08;
pub const FAULT_UNPAID_CLAIM: u8 = 0x09;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Jsm155Input {
    pub seq_tick: u32,
    pub temp_uk: i32,
    pub freq_khz: u32,
    pub shapiro_pv: u32,
    pub loop_ph: u16,
    pub ic_na: u16,
    pub bias_na: i16,
    pub dphi_awb_ns: i16,
    pub shapiro_n: u8,
    pub flags: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Jsm155Ctx {
    pub state: u8,
    pub scar_mask: u8,
    pub fault_code: u8,
    pub booted: u8,
    pub prev_l01_reset: u8,
    pub casimir_streak: u8,
    pub last_tick: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Jsm155Output {
    pub state: u8,
    pub voltage_mv: u16,
    pub crowbar_active: u8,
    pub pi_comb: u16,
    pub scar_mask: u8,
    pub fault_code: u8,
    pub beta_prod: u32,
}

impl Jsm155Ctx {
    pub const fn new() -> Self {
        Self {
            state: STATE_HOLD,
            scar_mask: 0,
            fault_code: FAULT_NONE,
            booted: 0,
            prev_l01_reset: 0,
            casimir_streak: 0,
            last_tick: 0,
        }
    }
}

#[inline]
pub fn shapiro_locked(freq_khz_24: u32, shapiro_pv_26: u32, step_n_3: u8) -> bool {
    if step_n_3 < 1 || step_n_3 > 4 || freq_khz_24 < FREQ_MIN_KHZ {
        return false;
    }
    let lhs = PHI0_DEN_SCALED * (shapiro_pv_26 as u64);
    let rhs = PHI0_NUM_SCALED * (freq_khz_24 as u64) * (step_n_3 as u64);
    let diff = lhs.abs_diff(rhs);
    diff <= SHAPIRO_TOL_5PV
}

pub fn jsm155_step(ctx: &mut Jsm155Ctx, inp: &Jsm155Input) -> Jsm155Output {
    let freq_24 = inp.freq_khz & 0x00FF_FFFF;
    let pv_26 = inp.shapiro_pv & 0x03FF_FFFF;
    let l_10 = inp.loop_ph & 0x03FF;
    let ic_12 = inp.ic_na & 0x0FFF;
    let n_3 = inp.shapiro_n & 0x07;

    let l01_line: u8 = if (inp.flags & FLAG_L01_RESET) != 0 { 1 } else { 0 };
    let l01_rising = l01_line == 1 && ctx.prev_l01_reset == 0;
    ctx.prev_l01_reset = l01_line;

    let tick_ok = if ctx.booted == 0 {
        inp.seq_tick >= 1
    } else {
        inp.seq_tick == ctx.last_tick.wrapping_add(1)
    };

    let abs_bias = (inp.bias_na as i32).unsigned_abs();
    let abs_dphi = (inp.dphi_awb_ns as i32).unsigned_abs();

    let imm_fault = if !tick_ok {
        FAULT_NON_MONOTONIC
    } else if inp.temp_uk < 0 || inp.temp_uk > TEMP_MAX_VALID_UK {
        FAULT_SENSOR_POISON
    } else if inp.temp_uk > TEMP_CRIT_R_UK {
        FAULT_THERMAL_R
    } else if ic_12 == 0 || abs_bias > (ic_12 as u32) {
        FAULT_IC_QUENCH
    } else if abs_dphi > CASIMIR_KILL_MAX {
        FAULT_CASIMIR_KILL
    } else if (inp.flags & FLAG_COPPER_LEAK) != 0 {
        FAULT_COPPER_LEAK
    } else if (inp.flags & FLAG_RDUMP_RELIEF_OK) == 0 {
        FAULT_NO_RDUMP
    } else if (inp.flags & FLAG_HPIS_BYPASS_SENSE) != 0 {
        FAULT_HPIS_BYPASS
    } else {
        FAULT_NONE
    };

    let beta_prod = (l_10 as u32) * (ic_12 as u32);
    let res_creep = if inp.temp_uk > TEMP_CREEP_UK { RES_FLUX_CREEP } else { 0 };
    let res_shapiro = if shapiro_locked(freq_24, pv_26, n_3) { 0 } else { RES_SHAPIRO_UNLOCK };
    let res_low_b = if beta_prod < BETA_PROD_MIN { RES_NO_DOUBLE_WELL } else { 0 };
    let res_high_b = if beta_prod > BETA_PROD_MAX { RES_HYSTERETIC_FREEZE } else { 0 };
    let res_casimir = if abs_dphi > CASIMIR_SLEW_MAX { RES_CASIMIR_SLEW } else { 0 };
    let res_vortex = if (inp.flags & FLAG_ZFC_INNER_OK) == 0 { RES_TRAPPED_VORTEX } else { 0 };
    let pi_comb = res_creep | res_shapiro | res_low_b | res_high_b | res_casimir | res_vortex;

    let zfc_ok = (inp.flags & FLAG_ZFC_INNER_OK) != 0;
    let claim_open = (inp.flags & FLAG_CLAIM_OPEN) != 0;
    let w_ext_valid = (inp.flags & FLAG_W_EXT_VALID) != 0;
    let hpis_permit = (inp.flags & FLAG_HPIS_PERMIT) != 0;

    ctx.booted = 1;
    ctx.last_tick = inp.seq_tick;

    if imm_fault != FAULT_NONE {
        ctx.state = STATE_KILL;
        ctx.fault_code = imm_fault;
        ctx.casimir_streak = 0;
    } else if l01_rising && inp.temp_uk <= TEMP_CREEP_UK && zfc_ok && res_casimir == 0 {
        ctx.state = STATE_HOLD;
        ctx.scar_mask = 0;
        ctx.fault_code = FAULT_NONE;
        ctx.casimir_streak = 0;
    } else if ctx.state == STATE_KILL {
        ctx.state = STATE_KILL;
    } else {
        if !zfc_ok {
            ctx.scar_mask |= SCAR_VORTEX;
        }
        if res_casimir != 0 {
            if ctx.casimir_streak >= 1 {
                ctx.scar_mask |= SCAR_CASIMIR;
            } else {
                ctx.casimir_streak = 1;
            }
        } else {
            ctx.casimir_streak = 0;
        }

        let unpaid_open = pi_comb != 0 || ctx.scar_mask != 0 || !w_ext_valid || !hpis_permit;
        if claim_open && unpaid_open {
            ctx.state = STATE_KILL;
            ctx.fault_code = FAULT_UNPAID_CLAIM;
        } else if ctx.scar_mask != 0 {
            ctx.state = STATE_TRAP;
        } else if pi_comb != 0 {
            ctx.state = STATE_HOLD;
        } else if w_ext_valid && hpis_permit {
            ctx.state = STATE_OPEN;
        } else {
            ctx.state = STATE_HOLD;
        }
    }

    Jsm155Output {
        state: ctx.state,
        voltage_mv: if ctx.state == STATE_OPEN { 5000 } else { 0 },
        crowbar_active: if ctx.state == STATE_KILL { 1 } else { 0 },
        pi_comb,
        scar_mask: ctx.scar_mask,
        fault_code: ctx.fault_code,
        beta_prod,
    }
}
