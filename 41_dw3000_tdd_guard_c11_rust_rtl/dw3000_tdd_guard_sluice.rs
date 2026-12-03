#![no_std]
#![forbid(unsafe_code)]

//! CARBON 150 — `dw3000_tdd_guard_sluice.rs` (Revidert v1.1)
//! Bit-eksakt `#![no_std]` Rust-tvilling til `dw3000_tdd_guard_sluice.h` og `.sv`.

pub const GATE_KILL: u8 = 0x00;
pub const GATE_HOLD: u8 = 0x3C;
pub const GATE_TRAP: u8 = 0x5A;
pub const GATE_OPEN: u8 = 0xA5;

pub const TDD_PHASE_DL_TX: u8 = 0;
pub const TDD_PHASE_GUARD_G: u8 = 1;
pub const TDD_PHASE_UL_RX: u8 = 2;

pub const TDD_DIR_NONE: u8 = 0x00;
pub const TDD_DIR_1_EXTEND_GUARD: u8 = 0x01;
pub const TDD_DIR_2_STANDOFF_HOLD: u8 = 0x02;
pub const TDD_DIR_3_RANGE_TAPER: u8 = 0x03;
pub const TDD_DIR_4_WAIT_UL_SLOT: u8 = 0x04;

pub const TICK_MASK40: u64 = 0x0000_00FF_FFFF_FFFF;
pub const T_TURNAROUND_TICKS: u64 = 19_169_280;
pub const ACLR_KILL_DB: u8 = 30;
pub const ACLR_SAFE_MIN_DB: u8 = 45;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Dw3000TddIn {
    pub eval_valid: bool,
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub tdd_phase: u8,
    pub pa_tx_en: bool,
    pub lna_rx_en: bool,
    pub carrier_lock_ok: bool,
    pub sts_quality_ok: bool,
    pub aclr_db: u8,
    pub t_tx_ticks: u64,
    pub t_rx_ticks: u64,
    pub tdd_guard_ticks: u32,
    pub tr_switch_ticks: u16,
    pub min_standoff_ticks: u32,
    pub max_flight_ticks: u32,
    pub hard_kill_flight_ticks: u32,
    pub lease_cycles: u16,
    pub guard_trap_lim: u8,
    pub seq_tick: u32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Dw3000TddCtx {
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub boot_verified: bool,
    pub tick_seeded: bool,
    pub l01_s0: bool,
    pub l01_s1: bool,
    pub l01_prev: bool,
    pub last_tick: u32,
    pub lease_rem: u16,
    pub guard_streak: u8,
    pub state: u8,
    pub tdd_dir: u8,
    pub net_flight_ticks: u32,
    pub r_ticks: i64,
    pub voltage_mv: u16,
}

impl Default for Dw3000TddCtx {
    fn default() -> Self {
        Self::new()
    }
}

impl Dw3000TddCtx {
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
            lease_rem: 0,
            guard_streak: 0,
            state: GATE_HOLD,
            tdd_dir: TDD_DIR_NONE,
            net_flight_ticks: 0,
            r_ticks: 0,
            voltage_mv: 0,
        }
    }

    pub fn step(&mut self, s: &Dw3000TddIn) -> u8 {
        let l01_rising = self.l01_s1 && !self.l01_prev;
        self.l01_prev = self.l01_s1;
        self.l01_s1 = self.l01_s0;
        self.l01_s0 = s.l01_key_raw;

        let duplex_bleed = (s.pa_tx_en && s.lna_rx_en)
            || (s.pa_tx_en && s.tdd_phase != TDD_PHASE_DL_TX)
            || (s.lna_rx_en && s.tdd_phase == TDD_PHASE_DL_TX)
            || (s.tdd_phase > TDD_PHASE_UL_RX);

        let spec_kill = (!s.carrier_lock_ok) || (s.aclr_db < ACLR_KILL_DB);
        let min_guard_req = (s.tr_switch_ticks as u64) + (s.min_standoff_ticks as u64);
        let cfg_bad = (s.tdd_guard_ticks as u64) < min_guard_req
            || s.min_standoff_ticks == 0
            || s.max_flight_ticks < s.min_standoff_ticks
            || s.hard_kill_flight_ticks <= s.max_flight_ticks
            || s.lease_cycles == 0
            || s.guard_trap_lim == 0;

        let tx40 = s.t_tx_ticks & TICK_MASK40;
        let rx40 = s.t_rx_ticks & TICK_MASK40;
        let raw_rtt = rx40.wrapping_sub(tx40) & TICK_MASK40;
        let underflow = raw_rtt < T_TURNAROUND_TICKS;
        let net40 = if underflow {
            0
        } else {
            raw_rtt.wrapping_sub(T_TURNAROUND_TICKS) & TICK_MASK40
        };
        let tof_kill = underflow || (net40 == 0) || (net40 > (s.hard_kill_flight_ticks as u64));

        let immediate_fault = s.ext_kill_in || duplex_bleed || spec_kill || cfg_bad || (s.eval_valid && tof_kill);
        if immediate_fault {
            self.kill_latched = true;
            self.lease_rem = 0;
            self.state = GATE_KILL;
            self.tdd_dir = TDD_DIR_NONE;
            self.net_flight_ticks = 0;
            self.r_ticks = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        let aclr_trap = s.aclr_db >= ACLR_KILL_DB && s.aclr_db < ACLR_SAFE_MIN_DB;
        let sts_trap = s.eval_valid && (!s.sts_quality_ok);
        let imm_trap = aclr_trap || sts_trap;

        if l01_rising {
            self.kill_latched = false;
            self.trap_latched = imm_trap;
            self.boot_verified = false;
            self.lease_rem = 0;
            self.guard_streak = 0;
            self.state = if imm_trap { GATE_TRAP } else { GATE_HOLD };
            self.tdd_dir = TDD_DIR_NONE;
            self.net_flight_ticks = 0;
            self.r_ticks = 0;
            self.voltage_mv = 0;
            return self.state;
        }

        if self.kill_latched {
            self.lease_rem = 0;
            self.state = GATE_KILL;
            self.tdd_dir = TDD_DIR_NONE;
            self.net_flight_ticks = 0;
            self.r_ticks = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if imm_trap {
            self.trap_latched = true;
        }

        if !s.eval_valid {
            if self.trap_latched {
                self.lease_rem = 0;
                self.state = GATE_TRAP;
                self.voltage_mv = 0;
            } else if self.state == GATE_OPEN {
                if self.lease_rem <= 1 {
                    self.lease_rem = 0;
                    self.state = GATE_HOLD;
                    self.voltage_mv = 0;
                } else {
                    self.lease_rem -= 1;
                    self.voltage_mv = 5000;
                }
            } else {
                self.lease_rem = 0;
                self.voltage_mv = 0;
            }
            return self.state;
        }

        let net32 = net40 as u32;
        let guard_air_budget = s.tdd_guard_ticks - (s.tr_switch_ticks as u32);
        let eff_max = if guard_air_budget < s.max_flight_ticks {
            guard_air_budget
        } else {
            s.max_flight_ticks
        };

        let under_min = net32 < s.min_standoff_ticks;
        let over_eff = (!under_min) && (net32 > eff_max);
        let over_g = net32 > guard_air_budget;

        let (r_val, dir) = if under_min {
            ((s.min_standoff_ticks - net32) as i64, TDD_DIR_2_STANDOFF_HOLD)
        } else if over_eff {
            (
                -((net32 - eff_max) as i64),
                if over_g {
                    TDD_DIR_1_EXTEND_GUARD
                } else {
                    TDD_DIR_3_RANGE_TAPER
                },
            )
        } else if s.tdd_phase != TDD_PHASE_UL_RX {
            (0i64, TDD_DIR_4_WAIT_UL_SLOT)
        } else {
            (0i64, TDD_DIR_NONE)
        };

        self.net_flight_ticks = net32;
        self.r_ticks = r_val;
        self.tdd_dir = dir;

        if self.tick_seeded && s.seq_tick <= self.last_tick {
            self.trap_latched = true;
        }

        if self.trap_latched {
            self.lease_rem = 0;
            self.state = GATE_TRAP;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }
        self.last_tick = s.seq_tick;
        self.tick_seeded = true;

        if under_min || over_eff {
            self.guard_streak = self.guard_streak.saturating_add(1);
            if self.guard_streak >= s.guard_trap_lim {
                self.trap_latched = true;
                self.state = GATE_TRAP;
            } else {
                self.state = GATE_HOLD;
            }
            self.lease_rem = 0;
            self.voltage_mv = 0;
            return self.state;
        }

        if s.tdd_phase != TDD_PHASE_UL_RX {
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.guard_streak = 0;

        if !self.boot_verified {
            self.boot_verified = true;
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        let wit_ok = s.cand_id != 0 && s.wit_id != 0 && s.wit_id != s.cand_id;
        if !wit_ok {
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.lease_rem = s.lease_cycles;
        self.state = GATE_OPEN;
        self.voltage_mv = 5000;
        GATE_OPEN
    }
}
