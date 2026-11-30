#![no_std]
#![forbid(unsafe_code)]

pub const POB_GATE_KILL: u8 = 0x00;
pub const POB_GATE_HOLD: u8 = 0x3C;
pub const POB_GATE_TRAP: u8 = 0x5A;
pub const POB_GATE_OPEN: u8 = 0xA5;

pub const POB_OP_ARM_CANDIDATE: u8 = 0;
pub const POB_OP_FRISCH_PULSE: u8  = 1;
pub const POB_OP_L01_RECOVER: u8   = 2;

pub const POB_SEAL_CYCLES: u16     = 400;
pub const POB_L01_TOKEN_MAGIC: u32 = 0x5249_534F;
pub const POB_WAL_GENESIS_TAG: u32 = 0x811C_9DC5;

const SQ6_TBL: [u16; 64] = [
       0,    1,    4,    9,   16,   25,   36,   49,
      64,   81,  100,  121,  144,  169,  196,  225,
     256,  289,  324,  361,  400,  441,  484,  529,
     576,  625,  676,  729,  784,  841,  900,  961,
    1024, 1089, 1156, 1225, 1296, 1369, 1444, 1521,
    1600, 1681, 1764, 1849, 1936, 2025, 2116, 2209,
    2304, 2401, 2500, 2601, 2704, 2809, 2916, 3025,
    3136, 3249, 3364, 3481, 3600, 3721, 3844, 3969,
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PobSluiceState {
    pub last_tick: u16,
    pub anchor_x: i16,
    pub cand_x: i16,
    pub cand_work: u16,
    pub seal_cnt: u16,
    pub cand_armed: u8,
    pub open_latched: u8,
    pub kill_latched: u8,
    pub epoch: u16,
    pub wal_tag: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct PobStepIn {
    pub op_mode: u8,
    pub tick_in: u16,
    pub x0: i16,
    pub x1: i16,
    pub x2: i16,
    pub x3: i16,
    pub box_limit: u16,
    pub q_cool_max: u16,
    pub t0_shift: u8,
    pub delta_axes_3b: u8,
    pub stiefel_mask_3b: u8,
    pub wave_omega: i16,
    pub wave_k: i16,
    pub force_n: i16,
    pub paid_diss: u16,
    pub tau_shift: u8,
    pub pruned_mask: u8,
    pub paid_heat_krj: u16,
    pub w_ext_id: u16,
    pub wal_fsync_ack: u8,
    pub hazard_in: u8,
    pub req_raw_readout: u8,
    pub claim_zero_work: u8,
    pub claim_work_at_rest: u8,
    pub req_d2_undo: u8,
    pub ky2_upper_leak: u8,
    pub l01_token: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PobStepOut {
    pub gate_state: u8,
    pub rail_mv: u16,
    pub anchor_x: i16,
    pub seal_cnt: u16,
    pub cand_armed: u8,
    pub kill_latched: u8,
    pub epoch: u16,
    pub wal_tag: u32,
}

#[inline]
pub fn pob_sq6(d: u16) -> u16 {
    if d >= 64 {
        4096
    } else {
        SQ6_TBL[d as usize]
    }
}

#[inline]
fn abs_i16(v: i16) -> u16 {
    let w = v as i32;
    if w < 0 { (-w) as u16 } else { w as u16 }
}

#[inline]
fn abs_diff_i16(a: i16, b: i16) -> u16 {
    let d = (a as i32) - (b as i32);
    if d < 0 { (-d) as u16 } else { d as u16 }
}

#[inline]
fn popcount8(x: u8) -> u16 {
    let mut c: u16 = 0;
    let mut i = 0;
    while i < 8 {
        c += ((x >> i) & 1) as u16;
        i += 1;
    }
    c
}

#[inline]
fn landauer_krj(n_bits: u16) -> u32 {
    let b = n_bits as u32;
    (b << 11) + (b << 9) + (b << 8) + (b << 5) + (b << 2) + (b << 1)
}

#[inline]
fn wal_mix(prev_tag: u32, tick: u16, x_u16: u16, epoch: u16, verdict: u8) -> u32 {
    let m = prev_tag ^ (((tick as u32) << 16) | (x_u16 as u32));
    let a = m.rotate_left(7).wrapping_add(0x9E37_79B9);
    a ^ (((epoch as u32) << 8) | (verdict as u32))
}

impl PobSluiceState {
    pub const fn new() -> Self {
        Self {
            last_tick: 0,
            anchor_x: 0,
            cand_x: 0,
            cand_work: 0,
            seal_cnt: 0,
            cand_armed: 0,
            open_latched: 0,
            kill_latched: 0,
            epoch: 0,
            wal_tag: POB_WAL_GENESIS_TAG,
        }
    }

    pub fn logic_reset(&mut self) {
        self.cand_x = 0;
        self.cand_work = 0;
        self.seal_cnt = 0;
        self.cand_armed = 0;
        self.open_latched = 0;
    }

    pub fn step(&mut self, inp: &PobStepIn) -> PobStepOut {
        let mode = inp.op_mode & 0x03;

        if mode == POB_OP_L01_RECOVER {
            let clean_l01 = inp.tick_in > self.last_tick
                && inp.l01_token == POB_L01_TOKEN_MAGIC
                && inp.hazard_in == 0
                && inp.req_raw_readout == 0
                && inp.claim_zero_work == 0
                && inp.claim_work_at_rest == 0
                && inp.req_d2_undo == 0
                && inp.ky2_upper_leak == 0;
            if clean_l01 {
                self.kill_latched = 0;
                self.cand_armed = 0;
                self.open_latched = 0;
                self.seal_cnt = 0;
                self.last_tick = inp.tick_in;
                self.wal_tag = wal_mix(self.wal_tag, inp.tick_in, self.anchor_x as u16, self.epoch, POB_GATE_HOLD);
            } else {
                self.kill_latched = 1;
                self.cand_armed = 0;
                self.open_latched = 0;
                self.seal_cnt = 0;
                self.wal_tag = wal_mix(self.wal_tag, inp.tick_in, self.anchor_x as u16, self.epoch, POB_GATE_KILL);
            }
        } else if self.kill_latched != 0 {
            self.cand_armed = 0;
            self.open_latched = 0;
            self.seal_cnt = 0;
        } else if mode == POB_OP_FRISCH_PULSE {
            if inp.hazard_in != 0
                || inp.req_raw_readout != 0
                || inp.claim_zero_work != 0
                || inp.claim_work_at_rest != 0
                || inp.req_d2_undo != 0
                || inp.ky2_upper_leak != 0
            {
                self.kill_latched = 1;
                self.cand_armed = 0;
                self.open_latched = 0;
                self.seal_cnt = 0;
                self.wal_tag = wal_mix(self.wal_tag, inp.tick_in, self.anchor_x as u16, self.epoch, POB_GATE_KILL);
            } else {
                if inp.tick_in > self.last_tick {
                    self.last_tick = inp.tick_in;
                }
                if self.cand_armed != 0 {
                let next_cnt = if self.seal_cnt < POB_SEAL_CYCLES { self.seal_cnt + 1 } else { POB_SEAL_CYCLES };
                self.seal_cnt = next_cnt;
                if next_cnt >= POB_SEAL_CYCLES && inp.wal_fsync_ack != 0 {
                    let next_epoch = if self.epoch < 0xFFFF { self.epoch + 1 } else { 0xFFFF };
                    self.wal_tag = wal_mix(self.wal_tag, inp.tick_in, self.cand_x as u16, next_epoch, POB_GATE_OPEN);
                    self.anchor_x = self.cand_x;
                    self.epoch = next_epoch;
                    self.cand_armed = 0;
                    self.open_latched = 1;
                } else {
                    self.open_latched = 0;
                }
                }
            }
        } else {
            let tick_ok = inp.tick_in > self.last_tick;
            let anchor_match = inp.x0 == self.anchor_x;
            let box_ok = inp.box_limit > 0
                && inp.box_limit <= 1024
                && abs_i16(inp.x0) <= inp.box_limit
                && abs_i16(inp.x1) <= inp.box_limit
                && abs_i16(inp.x2) <= inp.box_limit
                && abs_i16(inp.x3) <= inp.box_limit;

            let d1 = abs_diff_i16(inp.x1, inp.x0);
            let d2 = abs_diff_i16(inp.x2, inp.x1);
            let d3 = abs_diff_i16(inp.x3, inp.x2);
            let l_path32 = (d1 as u32) + (d2 as u32) + (d3 as u32);
            let l_path = if l_path32 > 0xFFFF { 0xFFFF } else { l_path32 as u16 };

            let t0_sh = inp.t0_shift & 0x03;
            let tau_sh = inp.tau_shift & 0x03;
            let slew_ok = d1 < 64
                && d2 < 64
                && d3 < 64
                && ((pob_sq6(d1) as u32) << t0_sh) <= (inp.q_cool_max as u32)
                && ((pob_sq6(d2) as u32) << t0_sh) <= (inp.q_cool_max as u32)
                && ((pob_sq6(d3) as u32) << t0_sh) <= (inp.q_cool_max as u32);

            let stiefel_unreach = (inp.delta_axes_3b & 0x07) & !(inp.stiefel_mask_3b & 0x07);
            let stiefel_ok = stiefel_unreach == 0;

            let wave_active = inp.wave_omega != 0 || inp.wave_k != 0;
            let wave_ok = !wave_active || (inp.wave_omega > 0 && inp.wave_omega == inp.wave_k);

            let force_ok = inp.force_n >= 0;
            let has_motion = l_path > 0;
            let zero_work_breach = has_motion && inp.claim_zero_work != 0;
            let rest_work_breach = !has_motion && inp.claim_work_at_rest != 0;
            let diss_ok = !has_motion || (l_path < 64 && ((inp.paid_diss as u32) << tau_sh) >= (pob_sq6(l_path) as u32));

            let hard_fault = !tick_ok
                || !anchor_match
                || !box_ok
                || !slew_ok
                || !stiefel_ok
                || !wave_ok
                || !force_ok
                || zero_work_breach
                || rest_work_breach
                || !diss_ok
                || inp.hazard_in != 0
                || inp.req_raw_readout != 0
                || inp.req_d2_undo != 0
                || inp.ky2_upper_leak != 0;

            if hard_fault {
                self.kill_latched = 1;
                self.cand_armed = 0;
                self.open_latched = 0;
                self.seal_cnt = 0;
                self.wal_tag = wal_mix(self.wal_tag, inp.tick_in, self.anchor_x as u16, self.epoch, POB_GATE_KILL);
            } else {
                self.last_tick = inp.tick_in;
                self.open_latched = 0;
                let req_heat = landauer_krj(popcount8(inp.pruned_mask));
                let landauer_ok = (inp.paid_heat_krj as u32) >= req_heat;

                if !has_motion || !landauer_ok || inp.w_ext_id == 0 || self.epoch == 0xFFFF {
                    self.cand_armed = 0;
                    self.seal_cnt = 0;
                } else {
                    self.cand_x = inp.x3;
                    self.cand_work = l_path;
                    self.cand_armed = 1;
                    self.seal_cnt = 1;
                }
            }
        }

        let (gate_state, rail_mv) = if self.kill_latched != 0 {
            (POB_GATE_KILL, 0)
        } else if self.open_latched != 0 {
            (POB_GATE_OPEN, 5000)
        } else {
            (POB_GATE_HOLD, 0)
        };

        PobStepOut {
            gate_state,
            rail_mv,
            anchor_x: self.anchor_x,
            seal_cnt: self.seal_cnt,
            cand_armed: self.cand_armed,
            kill_latched: self.kill_latched,
            epoch: self.epoch,
            wal_tag: self.wal_tag,
        }
    }
}
