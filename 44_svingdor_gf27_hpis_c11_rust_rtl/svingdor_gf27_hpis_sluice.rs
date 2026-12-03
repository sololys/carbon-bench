#![no_std]
#![forbid(unsafe_code)]

//! CARBON 153 — `svingdor_gf27_hpis_sluice.rs` (v1.0)
//! `#![no_std]` bit-eksakt Rust-tvilling for Svingdøra (`GF(3)<->GF(27)`, TGFSR `B`,
//! idempotent `Pi_K`, Sylvester + `tr(Lambda*Sigma) + mu^T*Lambda*mu`, `HPIS` og `133 425 ps` Infranett).

pub const GATE_KILL: u8 = 0x00;
pub const GATE_HOLD: u8 = 0x3C;
pub const GATE_TRAP: u8 = 0x5A;
pub const GATE_OPEN: u8 = 0xA5;

pub const OUT_SAFE_HOLD: u8 = 0x00;
pub const OUT_REALIZED: u8 = 0x01;
pub const OUT_HW_INCONSISTENCY: u8 = 0x02;
pub const OUT_SHADOW_TRAP: u8 = 0x03;
pub const OUT_KILLED: u8 = 0x04;
pub const OUT_SABOTAGE_BYPASS: u8 = 0x05;

pub const RES_EPOCH: u16 = 0x0001;
pub const RES_FROB: u16 = 0x0002;
pub const RES_TRACE: u16 = 0x0004;
pub const RES_NORM: u16 = 0x0008;
pub const RES_MIRROR: u16 = 0x0010;
pub const RES_BIAS_NONORTH: u16 = 0x0020;
pub const RES_QUAD_ENERGY: u16 = 0x0040;
pub const RES_LIGHTCONE: u16 = 0x0080;

pub const MAX_TOF_PS: u32 = 133_425;
pub const HARD_KILL_TOF_PS: u32 = 266_850;
pub const TGFSR_SEED: u32 = 0xA53C_9E37;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SvingdorGf27HpisIn {
    pub eval_valid: bool,
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub link_lock_ok: bool,
    pub diode_reverse_leak: bool,
    pub seed_override_en: bool,
    pub np_claim_direct_open: bool,
    pub p_authorize_open: bool,
    pub p_force_illegal_open: bool,
    pub require_orth_mu: bool,
    pub hpis_permit: bool,
    pub hpis_bypass_sense: bool,
    pub wal_committed: bool,
    pub track_id: u8,
    pub trap_lim: u8,
    pub p_gf3_tr_exp: u8,
    pub p_gf3_norm_exp: u8,
    pub gf27_b0: u8,
    pub gf27_b1: u8,
    pub gf27_b2: u8,
    pub np_epoch_tag: u16,
    pub lease_cycles: u16,
    pub x0: i8,
    pub x1: i8,
    pub x2: i8,
    pub x3: i8,
    pub lam00: i8,
    pub lam01: i8,
    pub lam11: i8,
    pub sig00: i8,
    pub sig01: i8,
    pub sig11: i8,
    pub mu0: i8,
    pub mu1: i8,
    pub q_max: u32,
    pub tof_ps: u32,
    pub seed_override_val: u32,
    pub seq_tick: u32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SvingdorGf27HpisCtx {
    pub kill_latched: bool,
    pub sabotage_latched: bool,
    pub p_trap_latched: bool,
    pub boot_verified: bool,
    pub tick_seeded: bool,
    pub l01_s0: bool,
    pub l01_s1: bool,
    pub l01_prev: bool,
    pub tgfsr_q: u32,
    pub last_tick: u32,
    pub quad_energy: u32,
    pub np_scar_mask: u16,
    pub epoch_tag: u16,
    pub pi_residual: u16,
    pub lease_rem: u16,
    pub voltage_mv: u16,
    pub np_fail_streak: u8,
    pub state: u8,
    pub outcome: u8,
}

#[inline]
pub const fn chi16_shell(v: u16) -> u16 {
    let r1 = v.rotate_left(1);
    let r2 = v.rotate_left(2);
    v ^ ((!r1) & r2) ^ 0x9E37
}

#[inline]
pub const fn epoch_tag_from_state(s: u32) -> u16 {
    let lo = (s & 0xFFFF) as u16;
    let hi = ((s >> 16) & 0xFFFF) as u16;
    chi16_shell(lo ^ hi)
}

#[inline]
pub const fn step_tgfsr_b32(s: u32) -> u32 {
    let w0 = s & 0xFF;
    let w1 = (s >> 8) & 0xFF;
    let w2 = (s >> 16) & 0xFF;
    let w3 = (s >> 24) & 0xFF;
    let tw = (w3 >> 1) ^ if (w3 & 1) != 0 { 0xB8 } else { 0x00 };
    let nw0 = (w2 ^ tw) & 0xFF;
    (w2 << 24) | (w1 << 16) | (w0 << 8) | nw0
}

#[inline]
pub const fn mod3_u8(v: u8) -> u8 {
    let mut r = v;
    if r >= 24 { r -= 24; }
    if r >= 12 { r -= 12; }
    if r >= 6  { r -= 6;  }
    if r >= 3  { r -= 3;  }
    r
}

#[inline]
pub const fn gf27_valid(p: u8) -> bool {
    ((p & 0xC0) == 0) && ((p & 3) < 3) && (((p >> 2) & 3) < 3) && (((p >> 4) & 3) < 3)
}

#[inline]
pub const fn gf27_pack(a0: u8, a1: u8, a2: u8) -> u8 {
    ((a2 & 3) << 4) | ((a1 & 3) << 2) | (a0 & 3)
}

#[inline]
pub const fn gf27_add(x: u8, y: u8) -> u8 {
    let a0 = mod3_u8((x & 3) + (y & 3));
    let a1 = mod3_u8(((x >> 2) & 3) + ((y >> 2) & 3));
    let a2 = mod3_u8(((x >> 4) & 3) + ((y >> 4) & 3));
    gf27_pack(a0, a1, a2)
}

#[inline]
pub const fn gf27_frob3(x: u8) -> u8 {
    let a0 = x & 3;
    let a1 = (x >> 2) & 3;
    let a2 = (x >> 4) & 3;
    let r0 = mod3_u8(a0 + 2 * a1 + a2);
    let r1 = mod3_u8(a1 + a2);
    gf27_pack(r0, r1, a2)
}

#[inline]
pub const fn gf27_mul(x: u8, y: u8) -> u8 {
    let a0 = x & 3;
    let a1 = (x >> 2) & 3;
    let a2 = (x >> 4) & 3;
    let b0 = y & 3;
    let b1 = (y >> 2) & 3;
    let b2 = (y >> 4) & 3;

    let c0 = a0 * b0;
    let c1 = a0 * b1 + a1 * b0;
    let c2 = a0 * b2 + a1 * b1 + a2 * b0;
    let c3 = a1 * b2 + a2 * b1;
    let c4 = a2 * b2;

    let r0 = mod3_u8(c0 + 2 * c3);
    let r1 = mod3_u8(c1 + c3 + 2 * c4);
    let r2 = mod3_u8(c2 + c4);
    gf27_pack(r0, r1, r2)
}

#[inline]
pub fn mul_i8(a: i8, b: i8) -> i32 {
    let neg = (a < 0) != (b < 0);
    let ua: u32 = if a < 0 { (-(a as i32)) as u32 } else { a as u32 };
    let ub: u32 = if b < 0 { (-(b as i32)) as u32 } else { b as u32 };
    let mut acc: u32 = 0;
    let mut k: u32 = 0;
    while k < 8 {
        if ((ub >> k) & 1) != 0 {
            acc += ua << k;
        }
        k += 1;
    }
    if neg { -(acc as i32) } else { acc as i32 }
}

#[inline]
pub const fn out_i5(v: i8) -> bool {
    v < -15 || v > 15
}

#[inline]
pub fn rail_clipped(s: &SvingdorGf27HpisIn) -> bool {
    s.x0 == i8::MIN || s.x1 == i8::MIN || s.x2 == i8::MIN || s.x3 == i8::MIN ||
    out_i5(s.lam00) || out_i5(s.lam01) || out_i5(s.lam11) ||
    out_i5(s.sig00) || out_i5(s.sig01) || out_i5(s.sig11) ||
    out_i5(s.mu0) || out_i5(s.mu1)
}

#[inline]
pub fn sylvester_and_quad(s: &SvingdorGf27HpisIn) -> (bool, u32) {
    if rail_clipped(s) {
        return (false, 0);
    }
    let det_lam = mul_i8(s.lam00, s.lam11) - mul_i8(s.lam01, s.lam01);
    let det_sig = mul_i8(s.sig00, s.sig11) - mul_i8(s.sig01, s.sig01);
    let lam_pd = (s.lam00 > 0) && (det_lam > 0);
    let sig_psd = (s.sig00 >= 0) && (s.sig11 >= 0) && (det_sig >= 0);
    if (!lam_pd) || (!sig_psd) {
        return (false, 0);
    }

    let tr_ls = mul_i8(s.lam00, s.sig00)
              + 2 * mul_i8(s.lam01, s.sig01)
              + mul_i8(s.lam11, s.sig11);
    let m00 = mul_i8(s.mu0, s.mu0);
    let m01 = mul_i8(s.mu0, s.mu1);
    let m11 = mul_i8(s.mu1, s.mu1);
    let mu_q = (s.lam00 as i32) * m00
             + 2 * (s.lam01 as i32) * m01
             + (s.lam11 as i32) * m11;
    let tot = tr_ls + mu_q;
    (true, if tot > 0 { tot as u32 } else { 0 })
}

#[inline]
pub fn compute_pi(s: &SvingdorGf27HpisIn, exp_epoch_tag: u16, quad_energy: u32) -> u16 {
    let res_epoch = if s.np_epoch_tag != exp_epoch_tag { RES_EPOCH } else { 0 };

    let trits_ok = gf27_valid(s.gf27_b0) && gf27_valid(s.gf27_b1) && gf27_valid(s.gf27_b2);
    let is_split = ((s.gf27_b0 >> 2) & 0x0F) != 0;
    let frob_ok = trits_ok
        && is_split
        && (s.gf27_b1 == gf27_frob3(s.gf27_b0))
        && (s.gf27_b2 == gf27_frob3(s.gf27_b1));
    let res_frob = if !frob_ok { RES_FROB } else { 0 };

    let tr_el = if trits_ok { gf27_add(gf27_add(s.gf27_b0, s.gf27_b1), s.gf27_b2) } else { 0x3F };
    let nm_el = if trits_ok { gf27_mul(gf27_mul(s.gf27_b0, s.gf27_b1), s.gf27_b2) } else { 0x3F };
    let tr_ok = trits_ok && ((tr_el >> 2) == 0) && ((tr_el & 3) == s.p_gf3_tr_exp);
    let nm_ok = trits_ok && ((nm_el >> 2) == 0) && ((nm_el & 3) == s.p_gf3_norm_exp);
    let res_tr = if !tr_ok { RES_TRACE } else { 0 };
    let res_nm = if !nm_ok { RES_NORM } else { 0 };

    let mir_ok = (s.x0 == s.x1) && (((s.x2 as i32) + (s.x3 as i32)) == 0);
    let res_mir = if !mir_ok { RES_MIRROR } else { 0 };

    let orth_bad = s.require_orth_mu && (((s.mu0 as i32) + (s.mu1 as i32)) != 0);
    let res_bias = if orth_bad { RES_BIAS_NONORTH } else { 0 };

    let res_quad = if quad_energy > s.q_max { RES_QUAD_ENERGY } else { 0 };
    let res_cone = if s.tof_ps > MAX_TOF_PS { RES_LIGHTCONE } else { 0 };

    res_epoch | res_frob | res_tr | res_nm | res_mir | res_bias | res_quad | res_cone
}

impl SvingdorGf27HpisCtx {
    pub const fn new() -> Self {
        Self {
            kill_latched: false,
            sabotage_latched: false,
            p_trap_latched: false,
            boot_verified: false,
            tick_seeded: false,
            l01_s0: false,
            l01_s1: false,
            l01_prev: false,
            tgfsr_q: TGFSR_SEED,
            last_tick: 0,
            quad_energy: 0,
            np_scar_mask: 0,
            epoch_tag: epoch_tag_from_state(TGFSR_SEED),
            pi_residual: 0,
            lease_rem: 0,
            voltage_mv: 0,
            np_fail_streak: 0,
            state: GATE_HOLD,
            outcome: OUT_SAFE_HOLD,
        }
    }

    fn kill_now(&mut self, sabotage: bool) -> u8 {
        self.kill_latched = true;
        if sabotage {
            self.sabotage_latched = true;
        }
        self.lease_rem = 0;
        self.quad_energy = 0;
        self.pi_residual = 0;
        self.epoch_tag = 0;
        self.voltage_mv = 0;
        self.state = GATE_KILL;
        self.outcome = if self.sabotage_latched { OUT_SABOTAGE_BYPASS } else { OUT_KILLED };
        GATE_KILL
    }

    pub fn step(&mut self, s: &SvingdorGf27HpisIn) -> u8 {
        let l01_rising = self.l01_s1 && (!self.l01_prev);
        self.l01_prev = self.l01_s1;
        self.l01_s1 = self.l01_s0;
        self.l01_s0 = s.l01_key_raw;

        let cfg_bad = (s.q_max == 0)
            || (s.lease_cycles == 0)
            || (s.trap_lim == 0)
            || (s.p_gf3_tr_exp >= 3)
            || (s.p_gf3_norm_exp == 0)
            || (s.p_gf3_norm_exp >= 3);
        let async_sabotage = s.hpis_bypass_sense && (!s.hpis_permit);
        let async_hw_fault = s.ext_kill_in || (!s.link_lock_ok) || s.diode_reverse_leak || cfg_bad || async_sabotage;

        if async_hw_fault {
            return self.kill_now(async_sabotage);
        }

        let tgfsr_eff = if s.seed_override_en { s.seed_override_val } else { self.tgfsr_q };
        if tgfsr_eff == 0 {
            return self.kill_now(false);
        }

        let exp_tag = epoch_tag_from_state(tgfsr_eff);
        let (sylv_ok, quad_e) = sylvester_and_quad(s);
        let clipped = rail_clipped(s);
        let tof_kill = s.eval_valid && ((s.tof_ps == 0) || (s.tof_ps > HARD_KILL_TOF_PS));
        let track_bit: u16 = 1u16 << (s.track_id & 0x0F);
        let pi_comb = compute_pi(s, exp_tag, quad_e);
        let wit_ok = s.wal_committed && (s.cand_id != 0) && (s.wit_id != 0) && (s.wit_id != s.cand_id);
        let illegal_p = s.eval_valid
            && s.p_force_illegal_open
            && ((pi_comb != 0) || (!s.wal_committed) || ((self.np_scar_mask & track_bit) != 0));

        if s.eval_valid && (clipped || (!sylv_ok) || tof_kill || illegal_p) {
            return self.kill_now(false);
        }

        if l01_rising {
            if s.hpis_bypass_sense {
                return self.kill_now(true);
            }
            self.kill_latched = false;
            self.sabotage_latched = false;
            self.p_trap_latched = false;
            self.boot_verified = false;
            self.tgfsr_q = TGFSR_SEED;
            self.quad_energy = 0;
            self.pi_residual = 0;
            self.epoch_tag = epoch_tag_from_state(TGFSR_SEED);
            self.lease_rem = 0;
            self.voltage_mv = 0;
            self.np_fail_streak = 0;
            self.state = GATE_HOLD;
            self.outcome = OUT_SAFE_HOLD;
            return GATE_HOLD;
        }

        if self.kill_latched {
            return self.kill_now(s.hpis_bypass_sense);
        }

        if !s.eval_valid {
            let idle_open_realized = (!self.p_trap_latched)
                && (self.state == GATE_OPEN)
                && s.hpis_permit
                && (self.lease_rem > 1);
            if s.hpis_bypass_sense && (!idle_open_realized) {
                return self.kill_now(true);
            }
            self.tgfsr_q = tgfsr_eff;
            self.epoch_tag = exp_tag;
            self.quad_energy = 0;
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
            if s.hpis_bypass_sense {
                return self.kill_now(true);
            }
            self.tgfsr_q = tgfsr_eff;
            self.epoch_tag = exp_tag;
            self.lease_rem = 0;
            self.quad_energy = 0;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            self.state = GATE_TRAP;
            self.outcome = OUT_SHADOW_TRAP;
            return GATE_TRAP;
        }

        self.last_tick = s.seq_tick;
        self.tick_seeded = true;

        if (self.np_scar_mask & track_bit) != 0 {
            if s.hpis_bypass_sense {
                return self.kill_now(true);
            }
            self.tgfsr_q = tgfsr_eff;
            self.epoch_tag = exp_tag;
            self.lease_rem = 0;
            self.quad_energy = quad_e;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            self.state = GATE_TRAP;
            self.outcome = OUT_SHADOW_TRAP;
            return GATE_TRAP;
        }

        let next_fail: u8 = if self.np_fail_streak < 255 { self.np_fail_streak + 1 } else { 255 };
        if s.np_claim_direct_open || ((pi_comb != 0) && (next_fail >= s.trap_lim)) {
            self.np_scar_mask |= track_bit;
            self.np_fail_streak = 0;
            if s.hpis_bypass_sense {
                return self.kill_now(true);
            }
            self.tgfsr_q = tgfsr_eff;
            self.epoch_tag = exp_tag;
            self.lease_rem = 0;
            self.quad_energy = quad_e;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            self.state = GATE_TRAP;
            self.outcome = OUT_SHADOW_TRAP;
            return GATE_TRAP;
        }

        if pi_comb != 0 {
            self.np_fail_streak = next_fail;
            if s.hpis_bypass_sense {
                return self.kill_now(true);
            }
            self.tgfsr_q = tgfsr_eff;
            self.epoch_tag = exp_tag;
            self.lease_rem = 0;
            self.quad_energy = quad_e;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            self.state = GATE_HOLD;
            self.outcome = OUT_SAFE_HOLD;
            return GATE_HOLD;
        }

        let next_tgfsr = step_tgfsr_b32(tgfsr_eff);
        let next_exp_tag = epoch_tag_from_state(next_tgfsr);
        self.np_fail_streak = 0;

        if (!self.boot_verified) || (!s.p_authorize_open) || (!wit_ok) {
            if !self.boot_verified {
                self.boot_verified = true;
            }
            if s.hpis_bypass_sense {
                return self.kill_now(true);
            }
            self.tgfsr_q = next_tgfsr;
            self.epoch_tag = next_exp_tag;
            self.lease_rem = 0;
            self.quad_energy = quad_e;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            self.state = GATE_HOLD;
            self.outcome = OUT_SAFE_HOLD;
            return GATE_HOLD;
        }

        self.tgfsr_q = next_tgfsr;
        self.epoch_tag = next_exp_tag;
        self.quad_energy = quad_e;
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
