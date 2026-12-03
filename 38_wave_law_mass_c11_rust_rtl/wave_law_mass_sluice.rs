#![no_std]
#![forbid(unsafe_code)]

//! CARBON 147 — `wave_law_mass_sluice.rs`
//! Bit-eksakt `#![no_std]` Rust-tvilling til `wave_law_mass_sluice.h` og `.sv`.

pub const GATE_KILL: u8 = 0x00;
pub const GATE_HOLD: u8 = 0x3C;
pub const GATE_TRAP: u8 = 0x5A;
pub const GATE_OPEN: u8 = 0xA5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WaveSample {
    pub eval_valid: bool,
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub m0: i32,
    pub m1: i32,
    pub m2: i32,
    pub m3: i32,
    pub cut_1: i32,
    pub cut_2: i32,
    pub cut_3: i32,
    pub cut_4: i32,
    pub belnap_t: u8,
    pub belnap_f: u8,
    pub seq_tick: u32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WaveCfg {
    pub cut_trap_lim: u16,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WaveCtx {
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub boot_verified: bool,
    pub tick_seeded: bool,
    pub l01_s0: bool,
    pub l01_s1: bool,
    pub l01_prev: bool,
    pub last_tick: u32,
    pub cut_streak: u16,
    pub state: u8,
    pub m2_sign: u8,
    pub m2_mag: u64,
    pub voltage_mv: u16,
}

#[inline]
fn abs_sq_u64(v: i32) -> u64 {
    let mag = (v as i64).unsigned_abs();
    mag * mag
}

impl Default for WaveCtx {
    fn default() -> Self {
        Self::new()
    }
}

impl WaveCtx {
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
            cut_streak: 0,
            state: GATE_HOLD,
            m2_sign: 0,
            m2_mag: 0,
            voltage_mv: 0,
        }
    }

    pub fn step(&mut self, s: &WaveSample, cfg: &WaveCfg) -> u8 {
        let l01_rising = self.l01_s1 && !self.l01_prev;
        self.l01_prev = self.l01_s1;
        self.l01_s1 = self.l01_s0;
        self.l01_s0 = s.l01_key_raw;

        let poison = s.m0 == i32::MIN
            || s.m1 == i32::MIN
            || s.m2 == i32::MIN
            || s.m3 == i32::MIN
            || s.cut_1 == i32::MIN
            || s.cut_2 == i32::MIN
            || s.cut_3 == i32::MIN
            || s.cut_4 == i32::MIN;

        let belnap_bad = s.belnap_t > 1 || s.belnap_f > 1 || (s.belnap_t == 1 && s.belnap_f == 1);
        let cfg_bad = cfg.cut_trap_lim == 0;
        let hard_fault = s.ext_kill_in || poison || belnap_bad || cfg_bad;

        if hard_fault {
            self.kill_latched = true;
            self.state = GATE_KILL;
            self.m2_sign = 0;
            self.m2_mag = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if l01_rising {
            let dead_on_l01 = s.m0 == 0 && s.m1 == 0 && s.m2 == 0 && s.m3 == 0;
            if s.eval_valid && !dead_on_l01 {
                let l_msq = abs_sq_u64(s.m1) + abs_sq_u64(s.m2) + abs_sq_u64(s.m3);
                let l_m0sq = abs_sq_u64(s.m0);
                if l_msq < l_m0sq {
                    self.kill_latched = true;
                    self.trap_latched = false;
                    self.boot_verified = false;
                    self.cut_streak = 0;
                    self.state = GATE_KILL;
                    self.m2_sign = 0;
                    self.m2_mag = 0;
                    self.voltage_mv = 0;
                    return GATE_KILL;
                }
            }
            self.kill_latched = false;
            self.trap_latched = false;
            self.boot_verified = false;
            self.cut_streak = 0;
            self.state = GATE_HOLD;
            self.m2_sign = 0;
            self.m2_mag = 0;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        if self.kill_latched {
            self.state = GATE_KILL;
            self.m2_sign = 0;
            self.m2_mag = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if !s.eval_valid {
            self.m2_sign = 0;
            self.m2_mag = 0;
            self.voltage_mv = if self.state == GATE_OPEN && !self.trap_latched {
                5000
            } else {
                0
            };
            return self.state;
        }

        if s.m0 == 0 && s.m1 == 0 && s.m2 == 0 && s.m3 == 0 {
            self.m2_sign = 0;
            self.m2_mag = 0;
            self.state = if self.trap_latched { GATE_TRAP } else { GATE_HOLD };
            self.voltage_mv = 0;
            return self.state;
        }

        let m_sq = abs_sq_u64(s.m1) + abs_sq_u64(s.m2) + abs_sq_u64(s.m3);
        let m0_sq = abs_sq_u64(s.m0);

        if m_sq < m0_sq {
            self.kill_latched = true;
            self.state = GATE_KILL;
            self.m2_sign = 2;
            self.m2_mag = m0_sq - m_sq;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if self.trap_latched {
            self.state = GATE_TRAP;
            self.m2_sign = if m_sq > m0_sq { 1 } else { 0 };
            self.m2_mag = m_sq - m0_sq;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }

        if self.tick_seeded && s.seq_tick <= self.last_tick {
            self.trap_latched = true;
            self.state = GATE_TRAP;
            self.m2_sign = if m_sq > m0_sq { 1 } else { 0 };
            self.m2_mag = m_sq - m0_sq;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }
        self.last_tick = s.seq_tick;
        self.tick_seeded = true;

        if m_sq == m0_sq {
            self.m2_sign = 0;
            self.m2_mag = 0;
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.m2_sign = 1;
        self.m2_mag = m_sq - m0_sq;

        let cuts_ok = s.cut_1 == 0 && s.cut_2 == 0 && s.cut_3 == 0 && s.cut_4 == 0;
        if !cuts_ok {
            self.cut_streak = self.cut_streak.saturating_add(1);
            if self.cut_streak >= cfg.cut_trap_lim {
                self.trap_latched = true;
                self.state = GATE_TRAP;
            } else {
                self.state = GATE_HOLD;
            }
            self.voltage_mv = 0;
            return self.state;
        }

        self.cut_streak = 0;

        if !self.boot_verified {
            self.boot_verified = true;
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        let belnap_true = s.belnap_t == 1 && s.belnap_f == 0;
        let witness_ok = s.cand_id != 0 && s.wit_id != 0 && s.wit_id != s.cand_id;
        if !belnap_true || !witness_ok {
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.state = GATE_OPEN;
        self.voltage_mv = 5000;
        GATE_OPEN
    }
}
