#![no_std]
#![forbid(unsafe_code)]

//! CARBON 151 — `antiparallel_p_np_sluice.rs` (v1.0)
//! Bit-eksakt `#![no_std]` Rust-tvilling til `antiparallel_p_np_sluice.h` og `.sv`.

pub const GATE_KILL: u8 = 0x00;
pub const GATE_HOLD: u8 = 0x3C;
pub const GATE_TRAP: u8 = 0x5A;
pub const GATE_OPEN: u8 = 0xA5;

pub const PNP_DIR_NONE: u8 = 0x00;
pub const PNP_DIR_1_WAIT_PAIR: u8 = 0x01;
pub const PNP_DIR_2_SEAM_RESIDUAL_REJECT: u8 = 0x02;
pub const PNP_DIR_3_NP_SLOT_QUARANTINED: u8 = 0x03;
pub const PNP_DIR_4_P_CAUSAL_COLLAR: u8 = 0x04;

pub const NOM_UWB_20M_TOF_PS: u32 = 133_425;
pub const HARD_KILL_40M_TOF_PS: u32 = 266_850;
pub const NP_SLOTS: u8 = 16;

#[inline]
pub const fn rotl16(x: u16, r: u32) -> u16 {
    x.rotate_left(r)
}

#[inline]
pub const fn chi16(x: u16, key: u16) -> u16 {
    let r2 = rotl16(x, 2);
    let r5 = rotl16(x, 5);
    let r11 = rotl16(x, 11);
    r2 ^ ((!r5) & r11) ^ key
}

#[inline]
pub const fn step_chi32(w_pre: u32, np_step: u32) -> u32 {
    let pre_lo = (w_pre & 0xFFFF) as u16;
    let pre_hi = ((w_pre >> 16) & 0xFFFF) as u16;
    let step_lo = (np_step & 0xFFFF) as u16;
    let step_hi = ((np_step >> 16) & 0xFFFF) as u16;

    let v0 = pre_hi ^ chi16(pre_lo ^ step_lo, 0x9E37);
    let u0 = pre_lo ^ chi16(v0 ^ step_hi, 0xA55A);
    ((v0 as u32) << 16) | (u0 as u32)
}

#[inline]
pub const fn syndrome_chi32(w_post: u32, np_step: u32) -> u32 {
    let post_lo = (w_post & 0xFFFF) as u16;
    let post_hi = ((w_post >> 16) & 0xFFFF) as u16;
    let step_lo = (np_step & 0xFFFF) as u16;
    let step_hi = ((np_step >> 16) & 0xFFFF) as u16;

    let syn_lo = chi16(post_lo ^ step_hi, 0xC3A5);
    let syn_hi = chi16(post_hi ^ step_lo, 0x5A3C);
    ((syn_hi as u32) << 16) | (syn_lo as u32)
}

#[inline]
pub const fn mirror_chi32(x: u32) -> u32 {
    let lo0 = (x & 0xFFFF) as u16;
    let hi0 = ((x >> 16) & 0xFFFF) as u16;
    let m_v = hi0 ^ chi16(lo0, 0x9E37);
    let m_u = lo0 ^ chi16(m_v, 0xA55A);
    let u_mid = m_u ^ 0x5A3C;
    let v_mid = m_v ^ 0xA5C3;
    let lo1 = u_mid ^ chi16(v_mid, 0xA55A);
    let hi1 = v_mid ^ chi16(lo1, 0x9E37);
    ((hi1 as u32) << 16) | (lo1 as u32)
}

#[inline]
pub const fn popcount16(x: u16) -> u8 {
    x.count_ones() as u8
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AntiparallelPnpIn {
    pub eval_valid: bool,
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub diode_reverse_leak: bool,
    pub p_link_lock_ok: bool,
    pub np_valid: bool,
    pub p_valid: bool,
    pub np_claim_direct_open: bool,
    pub p_force_open_claim: bool,
    pub wal_committed: bool,
    pub np_slot_id: u8,
    pub np_trap_lim: u8,
    pub min_step_pop: u8,
    pub max_step_pop: u8,
    pub lease_cycles: u16,
    pub np_w_pre: u32,
    pub np_step: u32,
    pub np_w_post: u32,
    pub p_state_anchor: u32,
    pub p_target_syndrome: u32,
    pub p_mirror_stamp: u32,
    pub p_tof_ps: u32,
    pub p_max_tof_ps: u32,
    pub p_hard_kill_tof_ps: u32,
    pub seq_tick: u32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AntiparallelPnpCtx {
    pub kill_latched: bool,
    pub p_trap_latched: bool,
    pub boot_verified: bool,
    pub tick_seeded: bool,
    pub l01_s0: bool,
    pub l01_s1: bool,
    pub l01_prev: bool,
    pub last_tick: u32,
    pub lease_rem: u16,
    pub np_scar_mask: u16,
    pub np_fail_streak: u8,
    pub p_collar_streak: u8,
    pub state: u8,
    pub pnp_dir: u8,
    pub pi_residual: u32,
    pub voltage_mv: u16,
}

impl Default for AntiparallelPnpCtx {
    fn default() -> Self {
        Self::new()
    }
}

#[inline]
pub const fn compute_pi_residual(s: &AntiparallelPnpIn) -> u32 {
    let exp_post = step_chi32(s.np_w_pre, s.np_step);
    let comp_syn = syndrome_chi32(s.np_w_post, s.np_step);
    let unmirrored = mirror_chi32(s.p_mirror_stamp);
    let pi_pre = s.np_w_pre ^ s.p_state_anchor;
    let pi_trans = s.np_w_post ^ exp_post;
    let pi_syn = comp_syn ^ s.p_target_syndrome;
    let pi_mirror = unmirrored ^ (s.np_w_post ^ s.seq_tick);
    let pop = popcount16((s.np_step & 0xFFFF) as u16);
    let pop_ok = (pop >= s.min_step_pop) && (pop <= s.max_step_pop);
    let pi_pop = if pop_ok { 0 } else { 0x8000_0000u32 | (pop as u32) };
    pi_pre | pi_trans | pi_syn | pi_mirror | pi_pop
}

impl AntiparallelPnpCtx {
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
            lease_rem: 0,
            np_scar_mask: 0,
            np_fail_streak: 0,
            p_collar_streak: 0,
            state: GATE_HOLD,
            pnp_dir: PNP_DIR_NONE,
            pi_residual: 0,
            voltage_mv: 0,
        }
    }

    pub fn step(&mut self, s: &AntiparallelPnpIn) -> u8 {
        let l01_rising = self.l01_s1 && !self.l01_prev;
        self.l01_prev = self.l01_s1;
        self.l01_s1 = self.l01_s0;
        self.l01_s0 = s.l01_key_raw;

        let cfg_bad = s.p_max_tof_ps == 0
            || s.p_hard_kill_tof_ps <= s.p_max_tof_ps
            || s.lease_cycles == 0
            || s.np_trap_lim == 0
            || s.min_step_pop > s.max_step_pop
            || s.max_step_pop > 16;

        let p_tof_kill = s.p_tof_ps == 0 || s.p_tof_ps > s.p_hard_kill_tof_ps;
        let pi_comb = compute_pi_residual(s);

        let slot_bad = s.np_slot_id >= NP_SLOTS;
        let slot_bit: u16 = if slot_bad {
            0
        } else {
            1u16 << ((s.np_slot_id & 0x0F) as u32)
        };
        let slot_scarred = (!slot_bad) && ((self.np_scar_mask & slot_bit) != 0);

        let internal_bypass = s.p_force_open_claim
            && ((!s.np_valid)
                || (!s.p_valid)
                || (!s.wal_committed)
                || slot_bad
                || slot_scarred
                || s.np_claim_direct_open
                || (pi_comb != 0));

        let immediate_fault = s.ext_kill_in
            || s.diode_reverse_leak
            || (!s.p_link_lock_ok)
            || cfg_bad
            || (s.eval_valid && s.p_valid && p_tof_kill)
            || (s.eval_valid && internal_bypass);

        if immediate_fault {
            self.kill_latched = true;
            self.lease_rem = 0;
            self.state = GATE_KILL;
            self.pnp_dir = PNP_DIR_NONE;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if l01_rising {
            self.kill_latched = false;
            self.p_trap_latched = false;
            self.boot_verified = false;
            self.lease_rem = 0;
            self.np_fail_streak = 0;
            self.p_collar_streak = 0;
            self.state = GATE_HOLD;
            self.pnp_dir = PNP_DIR_NONE;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        if self.kill_latched {
            self.lease_rem = 0;
            self.state = GATE_KILL;
            self.pnp_dir = PNP_DIR_NONE;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if !s.eval_valid {
            if self.p_trap_latched {
                self.lease_rem = 0;
                self.state = GATE_TRAP;
                self.pnp_dir = PNP_DIR_4_P_CAUSAL_COLLAR;
                self.pi_residual = 0;
                self.voltage_mv = 0;
            } else if self.state == GATE_OPEN {
                if self.lease_rem <= 1 {
                    self.lease_rem = 0;
                    self.state = GATE_HOLD;
                    self.pnp_dir = PNP_DIR_1_WAIT_PAIR;
                    self.pi_residual = 0;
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

        let p_replay = s.p_valid && self.tick_seeded && (s.seq_tick <= self.last_tick);
        if self.p_trap_latched || p_replay {
            self.p_trap_latched = true;
            self.lease_rem = 0;
            self.state = GATE_TRAP;
            self.pnp_dir = PNP_DIR_4_P_CAUSAL_COLLAR;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }

        if s.p_valid {
            self.last_tick = s.seq_tick;
            self.tick_seeded = true;
        }

        if s.p_valid && (s.p_tof_ps > s.p_max_tof_ps) {
            if self.p_collar_streak < 255 {
                self.p_collar_streak += 1;
            }
            if self.p_collar_streak >= s.np_trap_lim {
                self.p_trap_latched = true;
                self.state = GATE_TRAP;
            } else {
                self.state = GATE_HOLD;
            }
            self.lease_rem = 0;
            self.pnp_dir = PNP_DIR_4_P_CAUSAL_COLLAR;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return self.state;
        }

        if s.p_valid {
            self.p_collar_streak = 0;
        }

        if s.np_valid && (slot_bad || slot_scarred || s.np_claim_direct_open) {
            if (!slot_bad) && s.np_claim_direct_open {
                self.np_scar_mask |= slot_bit;
            }
            self.lease_rem = 0;
            self.state = GATE_TRAP;
            self.pnp_dir = PNP_DIR_3_NP_SLOT_QUARANTINED;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }

        if (!s.np_valid) || (!s.p_valid) {
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.pnp_dir = PNP_DIR_1_WAIT_PAIR;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        if pi_comb != 0 {
            if self.np_fail_streak < 255 {
                self.np_fail_streak += 1;
            }
            if self.np_fail_streak >= s.np_trap_lim {
                self.np_scar_mask |= slot_bit;
                self.np_fail_streak = 0;
                self.state = GATE_TRAP;
                self.pnp_dir = PNP_DIR_3_NP_SLOT_QUARANTINED;
            } else {
                self.state = GATE_HOLD;
                self.pnp_dir = PNP_DIR_2_SEAM_RESIDUAL_REJECT;
            }
            self.lease_rem = 0;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            return self.state;
        }

        self.np_fail_streak = 0;
        self.pi_residual = 0;

        if !self.boot_verified {
            self.boot_verified = true;
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.pnp_dir = PNP_DIR_1_WAIT_PAIR;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        let wit_ok =
            s.wal_committed && (s.cand_id != 0) && (s.wit_id != 0) && (s.wit_id != s.cand_id);

        if !wit_ok {
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.pnp_dir = PNP_DIR_1_WAIT_PAIR;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.lease_rem = s.lease_cycles;
        self.state = GATE_OPEN;
        self.pnp_dir = PNP_DIR_NONE;
        self.voltage_mv = 5000;
        GATE_OPEN
    }
}
