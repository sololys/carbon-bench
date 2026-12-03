#![no_std]
#![forbid(unsafe_code)]

//! CARBON 152 — `gf256_zi_coupled_sluice.rs` (v1.0)
//! Bit-eksakt `#![no_std]` Rust-tvilling til `gf256_zi_coupled_sluice.h` og `.sv`.

pub const GATE_KILL: u8 = 0x00;
pub const GATE_HOLD: u8 = 0x3C;
pub const GATE_TRAP: u8 = 0x5A;
pub const GATE_OPEN: u8 = 0xA5;

pub const DIR_NONE: u8 = 0x00;
pub const DIR_1_BEAT0_HOLD_LOAD: u8 = 0x01;
pub const DIR_2_REST_OR_BOOT_HOLD: u8 = 0x02;
pub const DIR_3_SEAM_RESIDUAL: u8 = 0x03;
pub const DIR_4_TRAP_ISOLATED: u8 = 0x04;

pub const MASK_FROZEN: u16 = 0x5A5A;
pub const CANONICAL_STATE: i32 = 0x0100;
pub const AES_MOD_POLY: u32 = 0x1B;

#[inline]
pub const fn mul_aes(a: u8, b: u8) -> u8 {
    let mut p: u32 = 0;
    let mut aa: u32 = a as u32;
    let mut bb: u32 = b as u32;
    let mut i: u32 = 0;
    while i < 8 {
        let lsb_mask = (0u32.wrapping_sub(bb & 1)) & 0xFF;
        p ^= aa & lsb_mask;
        let hi_mask = (0u32.wrapping_sub((aa >> 7) & 1)) & 0xFF;
        aa = ((aa << 1) & 0xFF) ^ (AES_MOD_POLY & hi_mask);
        bb >>= 1;
        i += 1;
    }
    (p & 0xFF) as u8
}

#[inline]
pub const fn contract_half_i32(x: i32, target: i32) -> i32 {
    let diff: i64 = (x as i64) - (target as i64);
    let step: i64 = if diff >= 0 { diff / 2 } else { -((-diff) / 2) };
    ((target as i64) + step) as i32
}

#[inline]
pub const fn abs_i16_safe(v: i16) -> u32 {
    let iv = v as i32;
    if iv < 0 { (-iv) as u32 } else { iv as u32 }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Gf256ZiCoupledIn {
    pub eval_valid: bool,
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub link_lock_ok: bool,
    pub rfm_beat: bool,
    pub claim_open: bool,
    pub wal_committed: bool,
    pub xor_a: bool,
    pub xor_b: bool,
    pub np_xor_prop: bool,
    pub np_gf_cand: u8,
    pub p_gf_inv_key: u8,
    pub trap_lim: u8,
    pub zi_min_l1: u16,
    pub return_mask: u16,
    pub lease_cycles: u16,
    pub z_tx_re: i16,
    pub z_tx_im: i16,
    pub z_rx_re: i16,
    pub z_rx_im: i16,
    pub cand_state: i32,
    pub j_coupling: u32,
    pub delta_omega: u32,
    pub seq_tick: u32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Gf256ZiCoupledCtx {
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub boot_verified: bool,
    pub tick_seeded: bool,
    pub rfm_loaded: bool,
    pub l01_s0: bool,
    pub l01_s1: bool,
    pub l01_prev: bool,
    pub hold_state_q: i32,
    pub rfm_mirror_q: u16,
    pub last_tick: u32,
    pub lease_rem: u16,
    pub fail_streak: u8,
    pub state: u8,
    pub dir_code: u8,
    pub gf_product: u8,
    pub pi_residual: u16,
    pub voltage_mv: u16,
}

impl Default for Gf256ZiCoupledCtx {
    fn default() -> Self {
        Self::new()
    }
}

#[inline]
pub const fn zi_rail_clipped(s: &Gf256ZiCoupledIn) -> bool {
    (s.z_tx_re == i16::MIN)
        || (s.z_tx_im == i16::MIN)
        || (s.z_rx_re == i16::MIN)
        || (s.z_rx_im == i16::MIN)
}

#[inline]
pub const fn compute_pi_residual(s: &Gf256ZiCoupledIn) -> (u8, u16) {
    let prod = mul_aes(s.np_gf_cand, s.p_gf_inv_key);
    let zero_guard = (s.np_gf_cand == 0) || (s.p_gf_inv_key == 0);
    let res_gf = ((prod ^ 0x01) as u16) | if zero_guard { 0x0100 } else { 0 };

    let xor_exp = s.xor_a != s.xor_b;
    let res_xor = if s.np_xor_prop != xor_exp { 0x0200 } else { 0 };

    let clipped = zi_rail_clipped(s);
    let sum_re = (s.z_tx_re as i32) + (s.z_rx_re as i32);
    let sum_im = (s.z_tx_im as i32) + (s.z_rx_im as i32);
    let mag_l1 = if clipped {
        0
    } else {
        abs_i16_safe(s.z_tx_re) + abs_i16_safe(s.z_tx_im)
    };
    let amp_bad = clipped || (mag_l1 < (s.zi_min_l1 as u32));

    let res_zi = (if sum_re != 0 { 0x0400 } else { 0 })
        | (if sum_im != 0 { 0x0800 } else { 0 })
        | (if amp_bad { 0x1000 } else { 0 })
        | (if clipped { 0x2000 } else { 0 });

    let j64 = s.j_coupling as u64;
    let dw64 = s.delta_omega as u64;
    let lhs_100j = (j64 << 6) + (j64 << 5) + (j64 << 2);
    let rhs_19dw = (dw64 << 4) + (dw64 << 1) + dw64;
    let coup_bad = (s.delta_omega == 0) || (lhs_100j > rhs_19dw);
    let res_coup = if coup_bad { 0x4000 } else { 0 };

    (prod, res_gf | res_xor | res_zi | res_coup)
}

impl Gf256ZiCoupledCtx {
    pub const fn new() -> Self {
        Self {
            kill_latched: false,
            trap_latched: false,
            boot_verified: false,
            tick_seeded: false,
            rfm_loaded: false,
            l01_s0: false,
            l01_s1: false,
            l01_prev: false,
            hold_state_q: 0,
            rfm_mirror_q: 0,
            last_tick: 0,
            lease_rem: 0,
            fail_streak: 0,
            state: GATE_HOLD,
            dir_code: DIR_NONE,
            gf_product: 0,
            pi_residual: 0,
            voltage_mv: 0,
        }
    }

    pub fn step(&mut self, s: &Gf256ZiCoupledIn) -> u8 {
        let l01_rising = self.l01_s1 && !self.l01_prev;
        self.l01_prev = self.l01_s1;
        self.l01_s1 = self.l01_s0;
        self.l01_s0 = s.l01_key_raw;

        let cfg_bad = (s.zi_min_l1 == 0) || (s.lease_cycles == 0) || (s.trap_lim == 0);
        let rail_clip = zi_rail_clipped(s);
        let (prod_comb, pi_comb) = compute_pi_residual(s);

        let hold_low16 = ((self.hold_state_q as u32) & 0xFFFF) as u16;
        let unmirrored = self.rfm_mirror_q ^ s.return_mask;
        let rfm_fault = s.eval_valid && s.rfm_beat && self.rfm_loaded && (unmirrored != hold_low16);

        let illegal_open_claim = s.eval_valid
            && s.claim_open
            && ((!s.rfm_beat)
                || (!self.rfm_loaded)
                || (pi_comb != 0)
                || (self.hold_state_q != CANONICAL_STATE)
                || (!s.wal_committed));

        let immediate_fault = s.ext_kill_in
            || (!s.link_lock_ok)
            || cfg_bad
            || (s.eval_valid && rail_clip)
            || rfm_fault
            || illegal_open_claim;

        if immediate_fault {
            self.kill_latched = true;
            self.rfm_loaded = false;
            self.lease_rem = 0;
            self.state = GATE_KILL;
            self.dir_code = DIR_NONE;
            self.gf_product = 0;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if l01_rising {
            self.kill_latched = false;
            self.trap_latched = false;
            self.boot_verified = false;
            self.rfm_loaded = false;
            self.lease_rem = 0;
            self.fail_streak = 0;
            self.state = GATE_HOLD;
            self.dir_code = DIR_NONE;
            self.gf_product = 0;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        if self.kill_latched {
            self.rfm_loaded = false;
            self.lease_rem = 0;
            self.state = GATE_KILL;
            self.dir_code = DIR_NONE;
            self.gf_product = 0;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_KILL;
        }

        if !s.eval_valid {
            if self.trap_latched {
                self.lease_rem = 0;
                self.state = GATE_TRAP;
                self.dir_code = DIR_4_TRAP_ISOLATED;
                self.gf_product = 0;
                self.pi_residual = 0;
                self.voltage_mv = 0;
            } else if self.state == GATE_OPEN {
                if self.lease_rem <= 1 {
                    self.lease_rem = 0;
                    self.state = GATE_HOLD;
                    self.dir_code = DIR_2_REST_OR_BOOT_HOLD;
                    self.gf_product = 0;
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

        let tick_replay = self.tick_seeded && (s.seq_tick <= self.last_tick);
        if self.trap_latched || tick_replay {
            self.trap_latched = true;
            self.rfm_loaded = false;
            self.lease_rem = 0;
            self.state = GATE_TRAP;
            self.dir_code = DIR_4_TRAP_ISOLATED;
            self.gf_product = 0;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_TRAP;
        }

        self.last_tick = s.seq_tick;
        self.tick_seeded = true;

        if !s.rfm_beat {
            let next_hold = contract_half_i32(s.cand_state, CANONICAL_STATE);
            let next_low16 = ((next_hold as u32) & 0xFFFF) as u16;
            self.hold_state_q = next_hold;
            self.rfm_mirror_q = next_low16 ^ MASK_FROZEN;
            self.rfm_loaded = true;
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.dir_code = DIR_1_BEAT0_HOLD_LOAD;
            self.gf_product = prod_comb;
            self.pi_residual = 0;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        if !self.rfm_loaded {
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.dir_code = DIR_1_BEAT0_HOLD_LOAD;
            self.gf_product = prod_comb;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.rfm_loaded = false;

        if pi_comb != 0 {
            if self.fail_streak < 255 {
                self.fail_streak += 1;
            }
            if self.fail_streak >= s.trap_lim {
                self.trap_latched = true;
                self.state = GATE_TRAP;
                self.dir_code = DIR_4_TRAP_ISOLATED;
            } else {
                self.state = GATE_HOLD;
                self.dir_code = DIR_3_SEAM_RESIDUAL;
            }
            self.lease_rem = 0;
            self.gf_product = prod_comb;
            self.pi_residual = pi_comb;
            self.voltage_mv = 0;
            return self.state;
        }

        self.fail_streak = 0;
        self.gf_product = prod_comb;
        self.pi_residual = 0;

        if self.hold_state_q != CANONICAL_STATE {
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.dir_code = DIR_2_REST_OR_BOOT_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        if !self.boot_verified {
            self.boot_verified = true;
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.dir_code = DIR_2_REST_OR_BOOT_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        let wit_ok =
            s.wal_committed && (s.cand_id != 0) && (s.wit_id != 0) && (s.wit_id != s.cand_id);

        if (!s.claim_open) || (!wit_ok) {
            self.lease_rem = 0;
            self.state = GATE_HOLD;
            self.dir_code = DIR_2_REST_OR_BOOT_HOLD;
            self.voltage_mv = 0;
            return GATE_HOLD;
        }

        self.lease_rem = s.lease_cycles;
        self.state = GATE_OPEN;
        self.dir_code = DIR_NONE;
        self.voltage_mv = 5000;
        GATE_OPEN
    }
}
