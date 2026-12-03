#![no_std]
#![forbid(unsafe_code)]

//! CARBON 149 — `rfel_asib_phase_mirror_sluice.rs`
//! Bit-eksakt `#![no_std]` Rust-tvilling til `rfel_asib_phase_mirror_sluice.h` og `.sv`.

pub const GATE_KILL: u8 = 0x00;
pub const GATE_HOLD: u8 = 0x3C;
pub const GATE_TRAP: u8 = 0x5A;
pub const GATE_OPEN: u8 = 0xA5;

pub const BMS_DIR_NONE: u8 = 0x00;
pub const BMS_DIR_1_CHARGE_TAPER: u8 = 0x01;
pub const BMS_DIR_2_SHED_LOAD: u8 = 0x02;
pub const BMS_DIR_3_MIRABILITE_HEAT: u8 = 0x03;
pub const BMS_DIR_4_ACTIVE_COOL: u8 = 0x04;

pub const TEMP_EUTECTIC_KILL_MK: i32 = 272_150;
pub const TEMP_MIRABILITE_MIN_MK: i32 = 278_150;
pub const TEMP_SAFE_MAX_MK: i32 = 308_150;
pub const TEMP_HARD_MAX_KILL_MK: i32 = 313_150;

pub const CELL_UNDERVOLT_KILL_MV: i32 = 800;
pub const CELL_SAFE_MIN_MV: i32 = 1_050;
pub const CELL_SAFE_MAX_MV: i32 = 1_720;
pub const CELL_HER_KILL_MV: i32 = 1_800;
pub const CELL_SPREAD_TRAP_MV: i32 = 80;

pub const PRESSURE_KILL_KPAG: u16 = 35;
pub const BUS_RESIDUAL_WELD_MV: u16 = 500;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RfelMirrorIn {
    pub eval_valid: bool,
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub bom_mass_sum_kg: u16,
    pub declared_mass_kg: u16,
    pub rated_energy_wh: u32,
    pub claimed_wh_per_kg: u8,
    pub temp_min_mk: i32,
    pub temp_max_mk: i32,
    pub v_cell_min_mv: i32,
    pub v_cell_max_mv: i32,
    pub pressure_kpag: u16,
    pub spill_tray_wet: bool,
    pub drain_valve_closed: bool,
    pub lid_bolts_torqued: bool,
    pub service_lockout_sw: bool,
    pub contactor_prev: bool,
    pub bus_measured_mv: u16,
    pub precharge_ready: bool,
    pub wal_synced: bool,
    pub collar_trap_lim: u8,
    pub seq_tick: u32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RfelMirrorCtx {
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub boot_verified: bool,
    pub tick_seeded: bool,
    pub l01_s0: bool,
    pub l01_s1: bool,
    pub l01_prev: bool,
    pub last_tick: u32,
    pub collar_streak: u8,
    pub state: u8,
    pub bms_dir: u8,
    pub p_temp_mk: i32,
    pub r_temp_mk: i64,
    pub p_volt_mv: i32,
    pub r_volt_mv: i64,
    pub voltage_mv: u16,
}

#[inline]
fn clamp_i32(x: i32, lo: i32, hi: i32) -> i32 {
    if x < lo {
        lo
    } else if x > hi {
        hi
    } else {
        x
    }
}

impl Default for RfelMirrorCtx {
    fn default() -> Self {
        Self::new()
    }
}

impl RfelMirrorCtx {
    pub const fn new() -> Self {
        Self {
            kill_latched: false,
            trap_latched: false,
            boot_verified: false,
            tick_seeded: false,
            l01_s0: false,
            l01_s1: false,
            l01_prev: false,
            last_tick: 0,
            collar_streak: 0,
            state: GATE_HOLD,
            bms_dir: BMS_DIR_NONE,
            p_temp_mk: 0,
            r_temp_mk: 0,
            p_volt_mv: 0,
            r_volt_mv: 0,
            voltage_mv: 0,
        }
    }

    pub fn step(&mut self, s: &RfelMirrorIn) -> u8 {
        let l01_rising = self.l01_s1 && !self.l01_prev;
        self.l01_prev = self.l01_s1;
        self.l01_s1 = self.l01_s0;
        self.l01_s0 = s.l01_key_raw;

        let poison = s.temp_min_mk == i32::MIN
            || s.temp_max_mk == i32::MIN
            || s.v_cell_min_mv == i32::MIN
            || s.v_cell_max_mv == i32::MIN;

        let claimed_wh = (s.claimed_wh_per_kg as u32) * (s.bom_mass_sum_kg as u32);
        let bom_bad = s.bom_mass_sum_kg == 0
            || s.declared_mass_kg < s.bom_mass_sum_kg
            || s.rated_energy_wh == 0
            || claimed_wh > s.rated_energy_wh;

        let weld_bad = (!s.contactor_prev) && (s.bus_measured_mv > BUS_RESIDUAL_WELD_MV);
        let gas_leak = (s.pressure_kpag > PRESSURE_KILL_KPAG) || s.spill_tray_wet;
        let cfg_bad = s.collar_trap_lim == 0;

        let temp_kill = poison
            || s.temp_min_mk > s.temp_max_mk
            || s.temp_min_mk <= TEMP_EUTECTIC_KILL_MK
            || s.temp_max_mk > TEMP_HARD_MAX_KILL_MK;

        let volt_kill = poison
            || s.v_cell_min_mv > s.v_cell_max_mv
            || s.v_cell_min_mv < CELL_UNDERVOLT_KILL_MV
            || s.v_cell_max_mv > CELL_HER_KILL_MV;

        let immediate_fault = s.ext_kill_in || poison || bom_bad || weld_bad || gas_leak || cfg_bad || temp_kill || volt_kill;
        if immediate_fault {
            self.kill_latched = true;
            self.state = GATE_KILL;
            self.bms_dir = BMS_DIR_NONE;
            self.p_temp_mk = 0;
            self.r_temp_mk = 0;
            self.p_volt_mv = 0;
            self.r_volt_mv = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        let spread_trap = (s.v_cell_max_mv - s.v_cell_min_mv) > CELL_SPREAD_TRAP_MV;
        let service_trap = (!s.service_lockout_sw) && (!s.drain_valve_closed || !s.lid_bolts_torqued);
        let imm_trap = spread_trap || service_trap;

        if l01_rising {
            self.kill_latched = false;
            self.trap_latched = imm_trap;
            self.boot_verified = false;
            self.collar_streak = 0;
            self.state = if imm_trap { GATE_TRAP } else { GATE_HOLD };
            self.bms_dir = BMS_DIR_NONE;
            self.p_temp_mk = 0;
            self.r_temp_mk = 0;
            self.p_volt_mv = 0;
            self.r_volt_mv = 0;
            self.voltage_mv = 0;
            return self.state;
        }

        if self.kill_latched {
            self.state = GATE_KILL;
            self.bms_dir = BMS_DIR_NONE;
            self.p_temp_mk = 0;
            self.r_temp_mk = 0;
            self.p_volt_mv = 0;
            self.r_volt_mv = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if imm_trap {
            self.trap_latched = true;
        }

        if !s.eval_valid {
            if self.trap_latched {
                self.state = GATE_TRAP;
                self.voltage_mv = 0;
            } else {
                self.voltage_mv = if self.state == GATE_OPEN { 5000 } else { 0 };
            }
            return self.state;
        }

        let t_probe = if s.temp_min_mk < TEMP_MIRABILITE_MIN_MK {
            s.temp_min_mk
        } else {
            s.temp_max_mk
        };
        let v_probe = if s.v_cell_min_mv < CELL_SAFE_MIN_MV {
            s.v_cell_min_mv
        } else {
            s.v_cell_max_mv
        };

        let p_t = clamp_i32(t_probe, TEMP_MIRABILITE_MIN_MK, TEMP_SAFE_MAX_MK);
        let p_v = clamp_i32(v_probe, CELL_SAFE_MIN_MV, CELL_SAFE_MAX_MV);

        let e_t = (t_probe as i64) - (p_t as i64);
        let e_v = (v_probe as i64) - (p_v as i64);
        let r_t = -e_t;
        let r_v = -e_v;

        let abs_et = e_t.unsigned_abs();
        let abs_ev = e_v.unsigned_abs();

        let dir = if abs_et == 0 && abs_ev == 0 {
            BMS_DIR_NONE
        } else if (abs_ev << 6) >= abs_et {
            if r_v < 0 {
                BMS_DIR_1_CHARGE_TAPER
            } else {
                BMS_DIR_2_SHED_LOAD
            }
        } else if r_t > 0 {
            BMS_DIR_3_MIRABILITE_HEAT
        } else {
            BMS_DIR_4_ACTIVE_COOL
        };

        self.p_temp_mk = p_t;
        self.r_temp_mk = r_t;
        self.p_volt_mv = p_v;
        self.r_volt_mv = r_v;
        self.bms_dir = dir;

        if self.tick_seeded && s.seq_tick <= self.last_tick {
            self.trap_latched = true;
        }
        if self.trap_latched {
            self.state = GATE_TRAP;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }
        self.last_tick = s.seq_tick;
        self.tick_seeded = true;

        if dir != BMS_DIR_NONE {
            self.collar_streak = self.collar_streak.saturating_add(1);
            if self.collar_streak >= s.collar_trap_lim {
                self.trap_latched = true;
                self.state = GATE_TRAP;
            } else {
                self.state = GATE_HOLD;
            }
            self.voltage_mv = 0;
            return self.state;
        }

        self.collar_streak = 0;

        if !self.boot_verified {
            self.boot_verified = true;
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        let wit_ok = s.cand_id != 0 && s.wit_id != 0 && s.wit_id != s.cand_id;
        if s.service_lockout_sw || !s.precharge_ready || !s.wal_synced || !wit_ok {
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.state = GATE_OPEN;
        self.voltage_mv = 5000;
        GATE_OPEN
    }
}
