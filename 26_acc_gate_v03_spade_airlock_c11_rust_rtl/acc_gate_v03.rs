#![no_std]
#![forbid(unsafe_code)]

//! carbon-bench // Cell 26 — acc_gate_v03.rs
//! Zero-float `#![no_std]` Rust twin of `acc_gate_v03.h` & `acc_gate_v03_sluice.sv`.

pub const ACC_STATE_KILL: u8 = 0x00;
pub const ACC_STATE_HOLD: u8 = 0x3C;
pub const ACC_STATE_TRAP: u8 = 0x5A;
pub const ACC_STATE_OPEN: u8 = 0xA5;

pub const ACC_RSN_OK_COMMIT: u8          = 0x01;
pub const ACC_RSN_L01_RECOVERED: u8      = 0x02;
pub const ACC_RSN_ID_MISMATCH: u8        = 0x10;
pub const ACC_RSN_NON_MONOTONIC_CLK: u8  = 0x11;
pub const ACC_RSN_TBF_TIMING: u8         = 0x12;
pub const ACC_RSN_TBF_TRAP: u8           = 0x13;
pub const ACC_RSN_INVALID_MRN_STEP: u8   = 0x14;
pub const ACC_RSN_PROFILE_RANGE: u8      = 0x15;
pub const ACC_RSN_FALSE_SPADE_TRAP: u8   = 0x16;
pub const ACC_RSN_PROFILE_DRIFT_TRAP: u8 = 0x17;
pub const ACC_RSN_INVALID_BOUND: u8      = 0x18;
pub const ACC_RSN_KERNEL_DRIFT: u8       = 0x19;
pub const ACC_RSN_NOISE_FLOOR: u8        = 0x1A;
pub const ACC_RSN_MISSING_SUBJ: u8       = 0x1B;
pub const ACC_RSN_AIRLOCK_HOLD: u8       = 0x1C;
pub const ACC_RSN_SELF_WITNESS: u8       = 0x1D;
pub const ACC_RSN_UNWITNESSED_HOLD: u8   = 0x1E;
pub const ACC_RSN_DEFAULT_HOLD: u8       = 0x1F;
pub const ACC_RSN_EXT_ESTOP: u8          = 0x20;
pub const ACC_RSN_LATCHED_KILL: u8       = 0x21;
pub const ACC_RSN_LATCHED_TRAP: u8       = 0x22;
pub const ACC_RSN_BAD_L01: u8            = 0x23;

pub const ACC_L01_TOKEN_MAGIC: u32 = 0x5249_534F;
pub const ACC_WAL_GENESIS_TAG: u32 = 0x811C_9DC5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AccFrameV03 {
    pub id_chain_valid: u8,
    pub ext_wit_prefix: u8,
    pub commit_req: u8,
    pub breach_action: u8,
    pub cand_tag: u16,
    pub subj_tag: u16,
    pub wit_tag: u16,

    pub val: i32,
    pub n: u32,
    pub n0: u32,
    pub na: u16,
    pub dt: u16,
    pub dt_min: u16,
    pub dt_max: u16,
    pub limit: i32,
    pub mrn_shift: u8,

    pub drift_num: u16,
    pub drift_den: u16,
    pub gain_num: u16,
    pub gain_den: u16,
    pub noise_num: u16,
    pub noise_den: u16,
    pub tau_num: u16,
    pub tau_den: u16,

    pub decl_c: i16,
    pub decl_a: i16,
    pub decl_e: i16,
    pub meas_c: i16,
    pub meas_a: i16,
    pub meas_e: i16,
    pub tol_k: i16,

    pub l01_reset_stb: u8,
    pub l01_token: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AccStepOut {
    pub gate: u8,
    pub q_n: u8,
    pub reason: u8,
    pub commit: u8,
    pub kill_latched: u8,
    pub trap_latched: u8,
    pub commit_count: u16,
    pub s_bar: i32,
    pub profile_l1: u16,
    pub wal_tag: u32,
    pub parity_word: u64,
}

#[derive(Clone, Copy, Debug)]
pub struct AccSluice {
    last_n: u32,
    commit_count: u16,
    kill_latched: u8,
    trap_latched: u8,
    wal_tag: u32,
}

#[inline]
const fn rotl32_7(v: u32) -> u32 {
    (v << 7) | (v >> 25)
}

#[inline]
const fn wal_mix(prev_wal: u32, n: u32, tag_pair: u32, gate: u8, reason: u8) -> u32 {
    let m = prev_wal ^ n ^ tag_pair;
    rotl32_7(m).wrapping_add(((gate as u32) << 8) | (reason as u32))
}

#[inline]
const fn pack_parity(
    gate: u8,
    q_n: u8,
    reason: u8,
    commit: u8,
    kill_l: u8,
    trap_l: u8,
    l1: u16,
    wal_tag: u32,
) -> u64 {
    let flags: u64 = (((commit & 1) as u64) << 2)
        | (((trap_l & 1) as u64) << 1)
        | ((kill_l & 1) as u64);
    let hi: u64 = ((gate as u64) << 56)
        | ((q_n as u64) << 48)
        | ((reason as u64) << 40)
        | ((flags ^ (((l1 >> 8) & 0xFF) as u64)) << 32);
    hi | ((wal_tag ^ (l1 as u32)) as u64)
}

#[inline]
const fn mrn_trunc_zero(val: i32, sh: u8) -> i32 {
    let v = val as i64;
    let mask: u64 = !((1u64 << sh) - 1u64);
    if v < 0 {
        let mag = (-v) as u64;
        let tr = mag & mask;
        (-(tr as i64)) as i32
    } else {
        ((v as u64) & mask) as i32
    }
}

impl Default for AccSluice {
    fn default() -> Self {
        Self::new()
    }
}

impl AccSluice {
    pub const fn new() -> Self {
        Self {
            last_n: 0,
            commit_count: 0,
            kill_latched: 0,
            trap_latched: 0,
            wal_tag: ACC_WAL_GENESIS_TAG,
        }
    }

    pub fn step(&mut self, inp: &AccFrameV03) -> AccStepOut {
        let gate: u8;
        let mut q_n: u8 = ACC_STATE_KILL;
        let reason: u8;
        let mut commit: u8 = 0;
        let mut s_bar: i32 = inp.val;
        let mut l1: u16 = 0;

        let id_ok = inp.id_chain_valid != 0;
        let self_wit = (inp.cand_tag != 0) && (inp.wit_tag == inp.cand_tag);
        let l01_ok = (inp.l01_reset_stb != 0) && (inp.l01_token == ACC_L01_TOKEN_MAGIC);
        let l01_t_ok = inp.n > self.last_n;
        let l01_reep = l01_ok && id_ok && (!self_wit) && (inp.n >= inp.n0) && l01_t_ok;

        if inp.l01_reset_stb != 0 {
            if l01_reep {
                self.last_n = inp.n;
                self.kill_latched = 0;
                self.trap_latched = 0;
                gate = ACC_STATE_HOLD;
                q_n = ACC_STATE_HOLD;
                reason = ACC_RSN_L01_RECOVERED;
                self.wal_tag = wal_mix(self.wal_tag, inp.n, ACC_L01_TOKEN_MAGIC, gate, reason);
            } else {
                self.kill_latched = 1;
                gate = ACC_STATE_KILL;
                q_n = ACC_STATE_KILL;
                reason = ACC_RSN_BAD_L01;
                self.wal_tag = wal_mix(self.wal_tag, inp.n, 0, gate, reason);
            }
        } else {
            let bad_clk = (inp.n == 0) || (inp.n <= self.last_n) || (inp.n < inp.n0);
            if id_ok && !bad_clk {
                self.last_n = inp.n;
            }

            if !id_ok {
                self.kill_latched = 1;
                gate = ACC_STATE_KILL;
                reason = ACC_RSN_ID_MISMATCH;
                self.wal_tag = wal_mix(self.wal_tag, inp.n, 0, gate, reason);
            } else if bad_clk {
                self.kill_latched = 1;
                gate = ACC_STATE_KILL;
                reason = ACC_RSN_NON_MONOTONIC_CLK;
                self.wal_tag = wal_mix(self.wal_tag, inp.n, 0, gate, reason);
            } else if self.kill_latched != 0 {
                gate = ACC_STATE_KILL;
                reason = ACC_RSN_LATCHED_KILL;
            } else {
                let tbf_t_bad = (inp.dt < inp.dt_min) || (inp.dt > inp.dt_max) || (inp.limit < 0);
                let tbf_m_bad =
                    ((inp.val as i64) < -(inp.limit as i64)) || ((inp.val as i64) > (inp.limit as i64));
                q_n = if tbf_t_bad {
                    ACC_STATE_KILL
                } else if tbf_m_bad {
                    ACC_STATE_TRAP
                } else {
                    ACC_STATE_OPEN
                };

                if q_n == ACC_STATE_KILL {
                    self.kill_latched = 1;
                    gate = ACC_STATE_KILL;
                    reason = ACC_RSN_TBF_TIMING;
                    self.wal_tag = wal_mix(self.wal_tag, inp.n, 0, gate, reason);
                } else if q_n == ACC_STATE_TRAP {
                    self.trap_latched = 1;
                    gate = ACC_STATE_TRAP;
                    reason = ACC_RSN_TBF_TRAP;
                    self.wal_tag = wal_mix(self.wal_tag, inp.n, 0, gate, reason);
                } else if inp.mrn_shift > 15 {
                    self.kill_latched = 1;
                    gate = ACC_STATE_KILL;
                    reason = ACC_RSN_INVALID_MRN_STEP;
                    self.wal_tag = wal_mix(self.wal_tag, inp.n, 0, gate, reason);
                } else {
                    s_bar = mrn_trunc_zero(inp.val, inp.mrn_shift);

                    let decl_ok = (inp.decl_c >= 0 && inp.decl_c <= 1000)
                        && (inp.decl_a >= 0 && inp.decl_a <= 1000)
                        && (inp.decl_e >= 0 && inp.decl_e <= 1000);
                    let meas_ok = (inp.meas_c >= 0 && inp.meas_c <= 1000)
                        && (inp.meas_a >= 0 && inp.meas_a <= 1000)
                        && (inp.meas_e >= 0 && inp.meas_e <= 1000);
                    let tol_ok = inp.tol_k >= 0 && inp.tol_k <= 3000;

                    let bounds_ok = (inp.drift_den > 0)
                        && (inp.gain_den > 0)
                        && (inp.noise_den > 0)
                        && (inp.tau_den > 0)
                        && (inp.noise_num > 0)
                        && (inp.tau_num > 0);
                    let breach_ok =
                        (inp.breach_action == ACC_STATE_HOLD) || (inp.breach_action == ACC_STATE_KILL);

                    let d_lhs = (inp.drift_num as u32) * (inp.tau_den as u32);
                    let d_rhs = (inp.tau_num as u32) * (inp.drift_den as u32);
                    let drift_lt = d_lhs < d_rhs;

                    let n_lhs = (inp.gain_num as u64) * (inp.noise_den as u64);
                    let p_rhs = (inp.noise_num as u64) * (inp.gain_den as u64);
                    let n_rhs = (p_rhs << 16) - p_rhs;
                    let err16_lt = n_lhs < n_rhs;

                    let tag_p = ((inp.cand_tag as u32) << 16) | (inp.wit_tag as u32);

                    if !decl_ok || !meas_ok || !tol_ok {
                        self.kill_latched = 1;
                        gate = ACC_STATE_KILL;
                        reason = ACC_RSN_PROFILE_RANGE;
                        self.wal_tag = wal_mix(self.wal_tag, inp.n, tag_p, gate, reason);
                    } else {
                        let dc = inp.decl_c.abs_diff(inp.meas_c);
                        let da = inp.decl_a.abs_diff(inp.meas_a);
                        let de = inp.decl_e.abs_diff(inp.meas_e);
                        l1 = dc + da + de;

                        let claims_spade =
                            (inp.decl_c >= 700) || (inp.decl_a >= 700) || (inp.decl_e >= 700);
                        let behaves_garden =
                            (inp.meas_c <= 300) || (inp.meas_a <= 300) || (inp.meas_e <= 300);

                        if !bounds_ok || !breach_ok {
                            self.kill_latched = 1;
                            gate = ACC_STATE_KILL;
                            reason = ACC_RSN_INVALID_BOUND;
                            self.wal_tag = wal_mix(self.wal_tag, inp.n, tag_p, gate, reason);
                        } else if self_wit {
                            self.kill_latched = 1;
                            gate = ACC_STATE_KILL;
                            reason = ACC_RSN_SELF_WITNESS;
                            self.wal_tag = wal_mix(self.wal_tag, inp.n, tag_p, gate, reason);
                        } else if !drift_lt && (inp.breach_action == ACC_STATE_KILL) {
                            self.kill_latched = 1;
                            gate = ACC_STATE_KILL;
                            reason = ACC_RSN_KERNEL_DRIFT;
                            self.wal_tag = wal_mix(self.wal_tag, inp.n, tag_p, gate, reason);
                        } else if !err16_lt && (inp.breach_action == ACC_STATE_KILL) {
                            self.kill_latched = 1;
                            gate = ACC_STATE_KILL;
                            reason = ACC_RSN_NOISE_FLOOR;
                            self.wal_tag = wal_mix(self.wal_tag, inp.n, tag_p, gate, reason);
                        } else if self.trap_latched != 0 {
                            gate = ACC_STATE_TRAP;
                            reason = ACC_RSN_LATCHED_TRAP;
                        } else if claims_spade && (behaves_garden || (l1 > (inp.tol_k as u16))) {
                            self.trap_latched = 1;
                            gate = ACC_STATE_TRAP;
                            reason = ACC_RSN_FALSE_SPADE_TRAP;
                            self.wal_tag = wal_mix(self.wal_tag, inp.n, tag_p, gate, reason);
                        } else if l1 > (inp.tol_k as u16) {
                            self.trap_latched = 1;
                            gate = ACC_STATE_TRAP;
                            reason = ACC_RSN_PROFILE_DRIFT_TRAP;
                            self.wal_tag = wal_mix(self.wal_tag, inp.n, tag_p, gate, reason);
                        } else if !drift_lt {
                            gate = ACC_STATE_HOLD;
                            reason = ACC_RSN_KERNEL_DRIFT;
                        } else if !err16_lt {
                            gate = ACC_STATE_HOLD;
                            reason = ACC_RSN_NOISE_FLOOR;
                        } else if inp.subj_tag == 0 {
                            gate = ACC_STATE_HOLD;
                            reason = ACC_RSN_MISSING_SUBJ;
                        } else if (inp.n - inp.n0) < (inp.na as u32) {
                            gate = ACC_STATE_HOLD;
                            reason = ACC_RSN_AIRLOCK_HOLD;
                        } else if (inp.ext_wit_prefix == 0) || (inp.wit_tag == 0) {
                            gate = ACC_STATE_HOLD;
                            reason = ACC_RSN_UNWITNESSED_HOLD;
                        } else if (inp.commit_req != 0) && (self.commit_count < 0xFFFF) {
                            self.commit_count += 1;
                            gate = ACC_STATE_OPEN;
                            commit = 1;
                            reason = ACC_RSN_OK_COMMIT;
                            self.wal_tag = wal_mix(self.wal_tag, inp.n, tag_p, gate, reason);
                        } else {
                            gate = ACC_STATE_HOLD;
                            reason = ACC_RSN_DEFAULT_HOLD;
                        }
                    }
                }
            }
        }

        AccStepOut {
            gate,
            q_n,
            reason,
            commit,
            kill_latched: self.kill_latched,
            trap_latched: self.trap_latched,
            commit_count: self.commit_count,
            s_bar,
            profile_l1: l1,
            wal_tag: self.wal_tag,
            parity_word: pack_parity(
                gate,
                q_n,
                reason,
                commit,
                self.kill_latched,
                self.trap_latched,
                l1,
                self.wal_tag,
            ),
        }
    }
}
