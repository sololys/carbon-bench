//! CARBON 140 — `nlk_proth_swar.rs`
//! `#![no_std]` zero-float Proth-NTT Barrett Butterfly (`p = 998244353`) +
//! 256-bit Dual-Mode SWAR + Hardened NLK Consequence Sluice.
//! Boundary: `INSPIRED_BY != IMPLEMENTS != PROVES`.

#![no_std]
#![forbid(unsafe_code)]

pub const NLK_PROTH_P: u32 = 998_244_353;
pub const NLK_PROTH_G: u32 = 3;
pub const NLK_PROTH_W8: u32 = 372_528_824;
pub const NLK_BARRETT_MU_LO: u32 = 1_299_317_818;
pub const NLK_LANDAUER_RJ_PER_BIT: u64 = 2_652_306;
pub const NLK_L01_TOKEN_MAGIC: u32 = 0x5249_534F;
pub const NLK_OPEN_MV: u16 = 5000;

pub const NLK_GATE_KILL: u8 = 0x00;
pub const NLK_GATE_HOLD: u8 = 0x3C;
pub const NLK_GATE_TRAP: u8 = 0x5A;
pub const NLK_GATE_OPEN: u8 = 0xA5;

pub const NLK_RSN_BOOT_HOLD: u8 = 0x00;
pub const NLK_RSN_OPEN_VERIFIED: u8 = 0x01;
pub const NLK_RSN_L01_CLEARED: u8 = 0x02;
pub const NLK_RSN_HOLD_MEAS_STALE: u8 = 0x03;
pub const NLK_RSN_HOLD_BOUNDARY: u8 = 0x04;
pub const NLK_RSN_HOLD_AUTH_REPLAY: u8 = 0x05;
pub const NLK_RSN_HOLD_UNVER_HW: u8 = 0x06;
pub const NLK_RSN_HOLD_WAL_NOT_RDY: u8 = 0x07;
pub const NLK_RSN_HOLD_CAL_FRAME: u8 = 0x08;
pub const NLK_RSN_TRAP_CRASH_UNK: u8 = 0x09;
pub const NLK_RSN_TRAP_LATCHED: u8 = 0x0A;
pub const NLK_RSN_KILL_LATCHED: u8 = 0x0B;
pub const NLK_RSN_KILL_FIELD_PAD: u8 = 0x0C;
pub const NLK_RSN_KILL_PARITY: u8 = 0x0D;
pub const NLK_RSN_KILL_THERMO_BND: u8 = 0x0E;
pub const NLK_RSN_KILL_EXT_OR_ZERO: u8 = 0x0F;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NlkProthState {
    pub gate: u8,
    pub reason: u8,
    pub kill_latched: u8,
    pub trap_latched: u8,
    pub monitor_coupled: u8,
    pub actuator_v_en: u8,
    pub boot_verified: u8,
    pub l01_prev_stb: u8,
    pub u_act_mv: u16,
    pub commit_count: u16,
    pub reset_epoch: u16,
    pub y_out: u32,
    pub bf_u_out: u32,
    pub bf_v_out: u32,
    pub seq_prev: u32,
    pub wal_tag: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct NlkProthIn {
    pub ext_kill: u8,
    pub l01_reset_stb: u8,
    pub l01_token: u32,
    pub selftest_ok: u8,
    pub gap_mode: u8,
    pub bf_u_in: u32,
    pub bf_v_in: u32,
    pub bf_w_in: u32,
    pub cand_bf_u: u32,
    pub cand_bf_v: u32,
    pub a_bits: [u64; 4],
    pub b_bits: [u64; 4],
    pub probe_idx: u8,
    pub ntt_conv_val: u32,
    pub y_cand_conv: u32,
    pub seq_num: u32,
    pub meas_en: u8,
    pub meas_stale: u8,
    pub e_err: u32,
    pub sigma_ref: u32,
    pub bits_erased: u32,
    pub q_diss_rj: u64,
    pub hash_valid: u8,
    pub wal_ready: u8,
    pub crash_inject: u8,
    pub l2_profile: u8,
    pub hw_verified: u8,
    pub ext_wit_ok: u8,
    pub cand_tag: u16,
    pub wit_tag: u16,
}

#[inline]
pub fn proth_add(a: u32, b: u32) -> u32 {
    let a_c = if a < NLK_PROTH_P { a as u64 } else { 0 };
    let b_c = if b < NLK_PROTH_P { b as u64 } else { 0 };
    let s = a_c + b_c;
    if s >= (NLK_PROTH_P as u64) {
        (s - (NLK_PROTH_P as u64)) as u32
    } else {
        s as u32
    }
}

#[inline]
pub fn proth_sub(a: u32, b: u32) -> u32 {
    let a_c = if a < NLK_PROTH_P { a as u64 } else { 0 };
    let b_c = if b < NLK_PROTH_P { b as u64 } else { 0 };
    if a_c >= b_c {
        (a_c - b_c) as u32
    } else {
        (a_c + (NLK_PROTH_P as u64) - b_c) as u32
    }
}

#[inline]
pub fn proth_mul_barrett(a: u32, b: u32) -> u32 {
    if (a >= NLK_PROTH_P) || (b >= NLK_PROTH_P) {
        return 0;
    }
    let z = (a as u64) * (b as u64);
    let z_lo = (z & 0xFFFF_FFFF) as u32;
    let z_hi = (z >> 32) as u32;

    let p0 = (z_lo as u64) * (NLK_BARRETT_MU_LO as u64);
    let p1 = (z_hi as u64) * (NLK_BARRETT_MU_LO as u64);
    let mid = p1 + ((z_lo as u64) << 2) + (p0 >> 32);
    let q = ((z_hi as u64) << 2) + (mid >> 32);

    let qp = ((q << 30) + q) - ((q << 26) + (q << 23));
    let mut r = z - qp;
    if r >= (NLK_PROTH_P as u64) {
        r -= NLK_PROTH_P as u64;
    }
    r as u32
}

#[inline]
pub fn proth_butterfly(u: u32, v: u32, w: u32) -> (u32, u32) {
    let vw = proth_mul_barrett(v, w);
    (proth_add(u, vw), proth_sub(u, vw))
}

#[inline]
pub fn funnel_shr128(upper64: u64, lower64: u64, sh: u32) -> u64 {
    let s = sh & 63;
    if s == 0 {
        lower64
    } else {
        (lower64 >> s) | (upper64 << (64 - s))
    }
}

pub fn swar_eval256(a: &[u64; 4], b: &[u64; 4], target_idx: u8, gap_mode: u8) -> u32 {
    let b_rev = [
        b[0].reverse_bits(),
        b[1].reverse_bits(),
        b[2].reverse_bits(),
        b[3].reverse_bits(),
    ];
    let idx_w = (target_idx >> 6) as usize;
    let max_w = if gap_mode != 0 { 3 - idx_w } else { idx_w };
    let mut acc: u32 = 0;

    let mut w = 0usize;
    while w <= max_w {
        let (upper64, lower64, sh) = if gap_mode != 0 {
            let src = w + idx_w;
            let lo = b[src];
            let hi = if src < 3 { b[src + 1] } else { 0 };
            (hi, lo, (target_idx & 63) as u32)
        } else {
            let top = (target_idx as usize) - (w << 6);
            let w_src = top >> 6;
            let rem = (top & 63) as u32;
            let lo = b_rev[w_src];
            let hi = if w_src > 0 { b_rev[w_src - 1] } else { 0 };
            (hi, lo, 63 - rem)
        };
        acc += (a[w] & funnel_shr128(upper64, lower64, sh)).count_ones();
        w += 1;
    }
    acc
}

#[inline]
pub fn wal_fold(prev_tag: u32, seq_num: u32, dut_u: u32, dut_v: u32, dut_swar: u32, wit_tag: u16) -> u32 {
    let mut mix = prev_tag ^ seq_num ^ dut_u.rotate_left(1) ^ dut_v ^ (dut_swar << 16) ^ (wit_tag as u32);
    mix ^= mix >> 16;
    mix = mix.wrapping_mul(0x85EB_CA6B);
    mix ^= mix >> 13;
    mix
}

impl NlkProthState {
    pub fn new() -> Self {
        Self {
            gate: NLK_GATE_HOLD,
            reason: NLK_RSN_BOOT_HOLD,
            kill_latched: 0,
            trap_latched: 0,
            monitor_coupled: 1,
            actuator_v_en: 0,
            boot_verified: 0,
            l01_prev_stb: 0,
            u_act_mv: 0,
            commit_count: 0,
            reset_epoch: 0,
            y_out: 0,
            bf_u_out: 0,
            bf_v_out: 0,
            seq_prev: 0,
            wal_tag: 0x4E4C_4B31,
        }
    }

    pub fn warm_reset(&mut self) {
        self.actuator_v_en = 0;
        self.u_act_mv = 0;
        self.y_out = 0;
        self.l01_prev_stb = 0;
        if self.kill_latched != 0 {
            self.gate = NLK_GATE_KILL;
            self.reason = NLK_RSN_KILL_LATCHED;
            self.monitor_coupled = 0;
        } else if self.trap_latched != 0 {
            self.gate = NLK_GATE_TRAP;
            self.reason = NLK_RSN_TRAP_LATCHED;
            self.monitor_coupled = 1;
        } else {
            self.gate = NLK_GATE_HOLD;
            self.reason = NLK_RSN_BOOT_HOLD;
            self.monitor_coupled = 1;
        }
    }

    pub fn parity_word(&self) -> u64 {
        let flags = (((self.kill_latched & 1) as u64) << 7)
            | (((self.trap_latched & 1) as u64) << 6)
            | (((self.monitor_coupled & 1) as u64) << 5)
            | (((self.actuator_v_en & 1) as u64) << 4)
            | (((self.boot_verified & 1) as u64) << 3);
        let w0 = ((self.gate as u64) << 56)
            | (((self.reason as u64) & 0x0F) << 48)
            | (flags << 48)
            | ((self.u_act_mv as u64) << 32)
            | ((self.commit_count as u64) << 16)
            | (self.reset_epoch as u64);
        let w1 = (((self.bf_u_out as u64) << 32) | (self.bf_v_out as u64))
            ^ (((self.seq_prev as u64) << 32) | (self.wal_tag as u64))
            ^ (self.y_out as u64);
        w0 ^ w1
    }

    pub fn step(&mut self, inp: &NlkProthIn) {
        let stb_now = if inp.l01_reset_stb != 0 { 1u8 } else { 0u8 };
        let l01_rise = (stb_now != 0) && (self.l01_prev_stb == 0);
        self.l01_prev_stb = stb_now;

        self.actuator_v_en = 0;
        self.u_act_mv = 0;
        self.y_out = 0;

        if inp.ext_kill != 0 {
            self.kill_latched = 1;
            self.monitor_coupled = 0;
            self.gate = NLK_GATE_KILL;
            self.reason = NLK_RSN_KILL_EXT_OR_ZERO;
            return;
        }

        if stb_now != 0 {
            let seq_ok = (inp.seq_num > self.seq_prev) && (inp.seq_num != 0xFFFF_FFFF);
            if l01_rise && (inp.l01_token == NLK_L01_TOKEN_MAGIC) && (inp.selftest_ok != 0) && seq_ok {
                self.seq_prev = inp.seq_num;
                if self.reset_epoch < 0xFFFF {
                    self.reset_epoch += 1;
                }
                self.kill_latched = 0;
                self.trap_latched = 0;
                self.boot_verified = 0;
                self.monitor_coupled = 1;
                self.gate = NLK_GATE_HOLD;
                self.reason = NLK_RSN_L01_CLEARED;
            } else if self.kill_latched != 0 {
                self.monitor_coupled = 0;
                self.gate = NLK_GATE_KILL;
                self.reason = NLK_RSN_KILL_LATCHED;
            } else if self.trap_latched != 0 {
                self.monitor_coupled = 1;
                self.gate = NLK_GATE_TRAP;
                self.reason = NLK_RSN_TRAP_LATCHED;
            } else {
                self.monitor_coupled = 1;
                self.gate = NLK_GATE_HOLD;
                self.reason = NLK_RSN_HOLD_AUTH_REPLAY;
            }
            return;
        }

        let (dut_u, dut_v) = proth_butterfly(inp.bf_u_in, inp.bf_v_in, inp.bf_w_in);
        let dut_swar = swar_eval256(&inp.a_bits, &inp.b_bits, inp.probe_idx, inp.gap_mode);

        let pad_err = (inp.gap_mode == 0)
            && ((inp.a_bits[2] != 0) || (inp.a_bits[3] != 0) || (inp.b_bits[2] != 0) || (inp.b_bits[3] != 0));
        let field_err = (inp.hash_valid == 0)
            || pad_err
            || (inp.probe_idx >= 255)
            || (inp.bf_u_in >= NLK_PROTH_P)
            || (inp.bf_v_in >= NLK_PROTH_P)
            || (inp.bf_w_in >= NLK_PROTH_P)
            || (inp.ntt_conv_val >= NLK_PROTH_P)
            || (inp.y_cand_conv >= NLK_PROTH_P);
        let zero_thr = (inp.meas_en != 0) && (inp.sigma_ref == 0);
        let par_err = ((dut_u ^ inp.cand_bf_u) != 0)
            || ((dut_v ^ inp.cand_bf_v) != 0)
            || ((dut_swar ^ inp.ntt_conv_val) != 0)
            || ((dut_swar ^ inp.y_cand_conv) != 0);

        let land_req = (inp.bits_erased as u64) * NLK_LANDAUER_RJ_PER_BIT;
        let land_kill = inp.q_diss_rj < land_req;
        let ten_e = 10u64 * (inp.e_err as u64);
        let nine_s = 9u64 * (inp.sigma_ref as u64);
        let fifteen_s = 15u64 * (inp.sigma_ref as u64);
        let meas_kill = (inp.meas_en != 0) && (inp.sigma_ref != 0) && (inp.meas_stale == 0) && (ten_e > fifteen_s);
        let meas_hold = (inp.meas_en != 0) && (ten_e >= nine_s);

        let wit_ok = (inp.ext_wit_ok != 0) && (inp.wit_tag != 0) && (inp.cand_tag != 0) && (inp.wit_tag != inp.cand_tag);
        let auth_hold = (!wit_ok) || (inp.seq_num <= self.seq_prev) || (inp.seq_num == 0xFFFF_FFFF);

        if self.kill_latched != 0 {
            self.monitor_coupled = 0;
            self.gate = NLK_GATE_KILL;
            self.reason = NLK_RSN_KILL_LATCHED;
        } else if zero_thr {
            self.kill_latched = 1;
            self.monitor_coupled = 0;
            self.gate = NLK_GATE_KILL;
            self.reason = NLK_RSN_KILL_EXT_OR_ZERO;
        } else if field_err {
            self.kill_latched = 1;
            self.monitor_coupled = 0;
            self.gate = NLK_GATE_KILL;
            self.reason = NLK_RSN_KILL_FIELD_PAD;
        } else if par_err {
            self.kill_latched = 1;
            self.monitor_coupled = 0;
            self.gate = NLK_GATE_KILL;
            self.reason = NLK_RSN_KILL_PARITY;
        } else if land_kill || meas_kill {
            self.kill_latched = 1;
            self.monitor_coupled = 0;
            self.gate = NLK_GATE_KILL;
            self.reason = NLK_RSN_KILL_THERMO_BND;
        } else if self.trap_latched != 0 {
            self.monitor_coupled = 1;
            self.gate = NLK_GATE_TRAP;
            self.reason = NLK_RSN_TRAP_LATCHED;
        } else if ((inp.meas_en != 0) && (inp.meas_stale != 0))
            || ((inp.l2_profile != 0) && (inp.meas_en == 0))
        {
            self.monitor_coupled = 1;
            self.gate = NLK_GATE_HOLD;
            self.reason = NLK_RSN_HOLD_MEAS_STALE;
        } else if meas_hold {
            self.monitor_coupled = 1;
            self.gate = NLK_GATE_HOLD;
            self.reason = NLK_RSN_HOLD_BOUNDARY;
        } else if auth_hold {
            self.monitor_coupled = 1;
            self.gate = NLK_GATE_HOLD;
            self.reason = NLK_RSN_HOLD_AUTH_REPLAY;
        } else if (inp.l2_profile != 0) && (inp.hw_verified == 0) {
            self.monitor_coupled = 1;
            self.gate = NLK_GATE_HOLD;
            self.reason = NLK_RSN_HOLD_UNVER_HW;
        } else if inp.wal_ready == 0 {
            self.monitor_coupled = 1;
            self.gate = NLK_GATE_HOLD;
            self.reason = NLK_RSN_HOLD_WAL_NOT_RDY;
        } else {
            self.seq_prev = inp.seq_num;
            self.monitor_coupled = 1;
            self.bf_u_out = dut_u;
            self.bf_v_out = dut_v;
            if inp.crash_inject != 0 {
                self.trap_latched = 1;
                self.gate = NLK_GATE_TRAP;
                self.reason = NLK_RSN_TRAP_CRASH_UNK;
            } else if self.boot_verified == 0 {
                if (inp.meas_en != 0) && (inp.meas_stale == 0) {
                    self.boot_verified = 1;
                }
                self.gate = NLK_GATE_HOLD;
                self.reason = NLK_RSN_HOLD_CAL_FRAME;
            } else {
                self.wal_tag = wal_fold(self.wal_tag, inp.seq_num, dut_u, dut_v, dut_swar, inp.wit_tag);
                if self.commit_count < 0xFFFF {
                    self.commit_count += 1;
                }
                self.actuator_v_en = if inp.l2_profile != 0 { 1 } else { 0 };
                self.u_act_mv = if inp.l2_profile != 0 { NLK_OPEN_MV } else { 0 };
                self.gate = NLK_GATE_OPEN;
                self.reason = NLK_RSN_OPEN_VERIFIED;
                self.y_out = dut_swar;
            }
        }
    }
}
