#![no_std]
#![forbid(unsafe_code)]

//! CARBON 148 — `omega_rm13_hexad_arbiter.rs`
//! Bit-eksakt `#![no_std]` Rust-tvilling til `omega_rm13_hexad_arbiter.h` og `.sv`.

pub const GATE_KILL: u8 = 0x00;
pub const GATE_HOLD: u8 = 0x3C;
pub const GATE_TRAP: u8 = 0x5A;
pub const GATE_OPEN: u8 = 0xA5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HexadSample {
    pub eval_valid: bool,
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub wit_valid: bool,
    pub ch_states: [u8; 6],
    pub seq_tick: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HexadCtx {
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub boot_verified: bool,
    pub tick_seeded: bool,
    pub l01_s0: bool,
    pub l01_s1: bool,
    pub l01_prev: bool,
    pub last_tick: u32,
    pub fault_mask: u8,
    pub state: u8,
    pub voltage_mv: u16,
}

#[inline]
pub const fn rm13_is_valid(code: u8) -> bool {
    matches!(code, GATE_KILL | GATE_HOLD | GATE_TRAP | GATE_OPEN)
}

impl Default for HexadCtx {
    fn default() -> Self {
        Self::new()
    }
}

impl HexadCtx {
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
            fault_mask: 0,
            state: GATE_HOLD,
            voltage_mv: 0,
        }
    }

    pub fn step(&mut self, s: &HexadSample) -> u8 {
        let l01_rising = self.l01_s1 && !self.l01_prev;
        self.l01_prev = self.l01_s1;
        self.l01_s1 = self.l01_s0;
        self.l01_s0 = s.l01_key_raw;

        let mut fmask: u8 = 0;
        let mut any_invalid_cw = false;
        let mut any_ch_kill = false;
        let mut any_ch_trap = false;
        let mut all_ch_open = true;

        let mut i: usize = 0;
        while i < 6 {
            let c = s.ch_states[i];
            if !rm13_is_valid(c) {
                any_invalid_cw = true;
                fmask |= 1u8 << i;
            } else if c == GATE_KILL {
                any_ch_kill = true;
                fmask |= 1u8 << i;
            } else if c == GATE_TRAP {
                any_ch_trap = true;
                all_ch_open = false;
            } else if c != GATE_OPEN {
                all_ch_open = false;
            }
            i += 1;
        }

        if any_invalid_cw {
            fmask |= 0x40;
        }
        if s.ext_kill_in {
            fmask |= 0x80;
        }

        let hard_fault = s.ext_kill_in || any_invalid_cw || any_ch_kill;
        if hard_fault {
            self.kill_latched = true;
            self.fault_mask = fmask;
            self.state = GATE_KILL;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if l01_rising {
            self.kill_latched = false;
            self.boot_verified = false;
            self.fault_mask = 0;
            self.voltage_mv = 0;
            if any_ch_trap {
                self.trap_latched = true;
                self.state = GATE_TRAP;
                return GATE_TRAP;
            }
            self.trap_latched = false;
            self.state = GATE_HOLD;
            return GATE_HOLD;
        }

        if self.kill_latched {
            self.state = GATE_KILL;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if any_ch_trap {
            self.trap_latched = true;
            self.state = GATE_TRAP;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }

        if !s.eval_valid {
            self.voltage_mv = if self.state == GATE_OPEN && !self.trap_latched {
                5000
            } else {
                0
            };
            return self.state;
        }

        if self.trap_latched {
            self.state = GATE_TRAP;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }

        if self.tick_seeded && s.seq_tick <= self.last_tick {
            self.trap_latched = true;
            self.fault_mask |= 0x80;
            self.state = GATE_TRAP;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }
        self.last_tick = s.seq_tick;
        self.tick_seeded = true;

        if !self.boot_verified {
            self.boot_verified = true;
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        if !all_ch_open || !s.wit_valid {
            self.state = GATE_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.state = GATE_OPEN;
        self.voltage_mv = 5000;
        GATE_OPEN
    }
}
