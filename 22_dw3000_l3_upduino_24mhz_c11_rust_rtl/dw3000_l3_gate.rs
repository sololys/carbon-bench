//! carbon-bench // Cell 22 — dw3000_l3_gate.rs
//! `#![no_std]` `#![forbid(unsafe_code)]` Zero-Float Rust Twin for DW3000 L3 Sluice.
//! Bit-identical cycle-by-cycle with `dw3000_l3_gate.h` and `dw3000_l3_gate.sv`.

#![no_std]
#![forbid(unsafe_code)]

pub const DW3000_TICK_MASK40: u64 = 0x0000_00FF_FFFF_FFFF;
pub const DW3000_EPOCH_MASK48: u64 = 0x0000_FFFF_FFFF_FFFF;

pub const DW3000_MIN_FLIGHT_TICKS: u64 = 1;
pub const DW3000_CAL_1M_RTT_TICKS: u64 = 426;
pub const DW3000_MAX_FLIGHT_TICKS: u64 = 8525;
pub const DW3000_T_TURNAROUND_TICKS: u64 = 19_169_280;
pub const DW3000_DEFAULT_LEASE_CYCLES: u32 = 2_400_000;

pub const DW3000_VERDICT_KILL: u8 = 0x00;
pub const DW3000_VERDICT_HOLD: u8 = 0x3C;
pub const DW3000_VERDICT_TRAP: u8 = 0x5A;
pub const DW3000_VERDICT_OPEN: u8 = 0xA5;

/// Unforgeable type-state witness minted strictly when `verdict_out == 0xA5`.
#[derive(Debug, PartialEq, Eq)]
pub struct Dw3000OpenWitness {
    epoch: u64,
    net_flight_ticks: u64,
    w_ext_tag: u8,
}

impl Dw3000OpenWitness {
    #[inline]
    pub const fn epoch(&self) -> u64 {
        self.epoch
    }

    #[inline]
    pub const fn net_flight_ticks(&self) -> u64 {
        self.net_flight_ticks
    }

    #[inline]
    pub const fn w_ext_tag(&self) -> u8 {
        self.w_ext_tag
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Dw3000L3Input {
    pub measurement_valid: bool,
    pub spi_frame_err: bool,
    pub async_kill_n: bool,
    pub l01_hw_key_clear: bool,
    pub key_clear_req: bool,
    pub t_tx_ticks: u64,
    pub t_rx_ticks: u64,
    pub sts_auth_ok: bool,
    pub phase_b_sig_ok: bool,
    pub epoch_in: u64,
    pub w_ext_tag: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Dw3000L3State {
    pub last_epoch: u64,
    pub net_flight_ticks_out: u64,
    pub lease_cnt: u32,
    pub lease_timeout_cycles: u32,
    pub valid_frame_cnt: u32,
    pub verdict_out: u8,
    pub epoch_initialized: bool,
    pub open_out: bool,
    pub kill_active_out: bool,
    pub trap_latched_out: bool,
}

impl Dw3000L3State {
    #[inline]
    pub const fn new(lease_cycles: u32) -> Self {
        Self {
            last_epoch: 0,
            net_flight_ticks_out: 0,
            lease_cnt: 0,
            lease_timeout_cycles: if lease_cycles == 0 { 1 } else { lease_cycles },
            valid_frame_cnt: 0,
            verdict_out: DW3000_VERDICT_HOLD,
            epoch_initialized: false,
            open_out: false,
            kill_active_out: false,
            trap_latched_out: false,
        }
    }

    #[inline]
    pub const fn pack_mask(&self) -> u8 {
        ((self.open_out as u8) << 0)
            | ((self.kill_active_out as u8) << 1)
            | ((self.trap_latched_out as u8) << 2)
    }

    pub fn step(&mut self, inp: &Dw3000L3Input) -> Option<Dw3000OpenWitness> {
        let tx40 = inp.t_tx_ticks & DW3000_TICK_MASK40;
        let rx40 = inp.t_rx_ticks & DW3000_TICK_MASK40;
        let ep48 = inp.epoch_in & DW3000_EPOCH_MASK48;

        let raw_rtt_ticks = rx40.wrapping_sub(tx40) & DW3000_TICK_MASK40;
        let underflow_fault = raw_rtt_ticks < DW3000_T_TURNAROUND_TICKS;
        let net_flight_ticks = if underflow_fault {
            0
        } else {
            raw_rtt_ticks.wrapping_sub(DW3000_T_TURNAROUND_TICKS) & DW3000_TICK_MASK40
        };
        let zero_tof_fault = (!underflow_fault) && (net_flight_ticks < DW3000_MIN_FLIGHT_TICKS);

        let range_ok = (!underflow_fault)
            && (!zero_tof_fault)
            && (net_flight_ticks <= DW3000_MAX_FLIGHT_TICKS);
        let epoch_ok = (ep48 > 0) && ((!self.epoch_initialized) || (ep48 > self.last_epoch));
        let w_ext_ok = inp.w_ext_tag != 0;

        let hard_kill_cond = underflow_fault
            || zero_tof_fault
            || (!range_ok)
            || (!inp.sts_auth_ok)
            || (!inp.phase_b_sig_ok);
        let dual_clear_cmd = inp.measurement_valid && inp.l01_hw_key_clear && inp.key_clear_req && epoch_ok && w_ext_ok;

        if !inp.async_kill_n {
            self.open_out = false;
            self.kill_active_out = true;
            self.trap_latched_out = true;
            self.lease_cnt = 0;
            self.verdict_out = DW3000_VERDICT_KILL;
            if inp.measurement_valid {
                self.net_flight_ticks_out = net_flight_ticks;
            }
            return None;
        }

        if inp.l01_hw_key_clear {
            if inp.measurement_valid {
                self.valid_frame_cnt = self.valid_frame_cnt.wrapping_add(1);
                self.net_flight_ticks_out = net_flight_ticks;
            }
            if inp.measurement_valid && hard_kill_cond {
                self.open_out = false;
                self.kill_active_out = true;
                self.trap_latched_out = true;
                self.lease_cnt = 0;
                self.verdict_out = DW3000_VERDICT_KILL;
            } else if dual_clear_cmd {
                self.open_out = false;
                self.kill_active_out = false;
                self.trap_latched_out = false;
                self.lease_cnt = 0;
                self.verdict_out = DW3000_VERDICT_HOLD;
            } else {
                self.open_out = false;
                self.lease_cnt = 0;
                self.verdict_out = if self.trap_latched_out {
                    DW3000_VERDICT_TRAP
                } else {
                    DW3000_VERDICT_HOLD
                };
            }
            return None;
        }

        if inp.measurement_valid {
            self.valid_frame_cnt = self.valid_frame_cnt.wrapping_add(1);
            self.net_flight_ticks_out = net_flight_ticks;

            if self.trap_latched_out {
                self.open_out = false;
                self.kill_active_out = true;
                self.trap_latched_out = true;
                self.lease_cnt = 0;
                self.verdict_out = DW3000_VERDICT_TRAP;
                return None;
            } else if hard_kill_cond {
                self.open_out = false;
                self.kill_active_out = true;
                self.trap_latched_out = true;
                self.lease_cnt = 0;
                self.verdict_out = DW3000_VERDICT_KILL;
                return None;
            } else if (!epoch_ok) || (!w_ext_ok) {
                self.open_out = false;
                self.kill_active_out = false;
                self.lease_cnt = 0;
                self.verdict_out = DW3000_VERDICT_HOLD;
                return None;
            } else {
                self.open_out = true;
                self.kill_active_out = false;
                self.last_epoch = ep48;
                self.epoch_initialized = true;
                self.lease_cnt = self.lease_timeout_cycles;
                self.verdict_out = DW3000_VERDICT_OPEN;
                return Some(Dw3000OpenWitness {
                    epoch: ep48,
                    net_flight_ticks,
                    w_ext_tag: inp.w_ext_tag,
                });
            }
        }

        if inp.spi_frame_err {
            self.open_out = false;
            self.lease_cnt = 0;
            if !self.trap_latched_out {
                self.kill_active_out = false;
                self.verdict_out = DW3000_VERDICT_HOLD;
            }
            return None;
        }

        if self.open_out {
            if self.lease_cnt <= 1 {
                self.lease_cnt = 0;
                self.open_out = false;
                self.verdict_out = DW3000_VERDICT_HOLD;
            } else {
                self.lease_cnt -= 1;
            }
        }

        None
    }
}

pub fn crc16_ccitt(buf: &[u8]) -> u16 {
    let mut crc: u16 = 0xFFFF;
    let mut i = 0;
    while i < buf.len() {
        crc ^= (buf[i] as u16) << 8;
        let mut b = 0;
        while b < 8 {
            if (crc & 0x8000) != 0 {
                crc = (crc << 1) ^ 0x1021;
            } else {
                crc <<= 1;
            }
            b += 1;
        }
        i += 1;
    }
    crc
}
