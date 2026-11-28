#![no_std]
#![forbid(unsafe_code)]

pub const CCS_STACK_KILL: u8 = 0x00;
pub const CCS_STACK_HOLD: u8 = 0x3C;
pub const CCS_STACK_TRAP: u8 = 0x5A;
pub const CCS_STACK_OPEN: u8 = 0xA5;
pub const CCS_GUARD_BYTE: u32 = 0xA5;
pub const CCS_PRESENT_SBOX64: u64 = 0x2174_8FE3_DA09_B65C;
pub const CCS_WAL_GENESIS: u32 = 0x811C_9DC5;
pub const CCS_COOLDOWN_STEPS: u8 = 2;
pub const CCS_Q_EPS: i32 = 256;

#[derive(Clone, Copy, Debug)]
pub struct FrameIn {
    pub s_anchor: u32,
    pub y_cand: u32,
    pub q_key_pass1: u32,
    pub q_key_pass2: u32,
    pub uncertainty_permille: i16,
    pub irreversib_permille: i16,
    pub capa_load_permille: i16,
    pub witness_age_cycles: u32,
    pub symmetry_peer_equal: bool,
    pub mandate_granted: bool,
    pub action_id: u32,
    pub witness_id: u32,
    pub u_nom: i16,
    pub u_lo: i16,
    pub u_hi: i16,
    pub g_t: i16,
    pub g_prev: i16,
    pub beta: i16,
    pub b_t: i16,
    pub tau_hold: i16,
    pub tau_kill: i16,
    pub async_kill_n: bool,
    pub l01_kill_reset: bool,
    pub l01_trap_clear: bool,
    pub inject_rail_fault: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct StackCtx {
    pub tau_fresh_max: u32,
    pub wal_head: u32,
    pub wal_count: u32,
    pub cooldown_cnt: u8,
    pub async_kill_ok: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub q_open_reg: bool,
    pub u_out_reg: i16,
}

#[derive(Debug, PartialEq, Eq)]
pub struct CvtkOpenWitness {
    action_id: u32,
    u_clamped: i16,
    wal_head: u32,
}

impl CvtkOpenWitness {
    pub fn action_id(&self) -> u32 { self.action_id }
    pub fn u_clamped(&self) -> i16 { self.u_clamped }
    pub fn wal_head(&self) -> u32 { self.wal_head }
}

#[derive(Debug)]
pub struct StepOut {
    pub verdict: u8,
    pub hpis_vec: u8,
    pub u_out: i16,
    pub q_open: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub cooling_active: bool,
    pub wal_appended: bool,
    pub wal_head: u32,
    pub wal_count: u32,
    pub open_witness: Option<CvtkOpenWitness>,
}

#[inline]
fn sbox4(nib: u16) -> u16 {
    ((CCS_PRESENT_SBOX64 >> (((nib & 0x0F) as u32) << 2)) & 0x0F) as u16
}

#[inline]
fn sbox16(v: u16) -> u16 {
    (sbox4(v >> 12) << 12) | (sbox4(v >> 8) << 8) | (sbox4(v >> 4) << 4) | sbox4(v)
}

#[inline]
fn feistel_f16(half: u16, key: u16) -> u16 {
    let s = sbox16(half ^ key);
    s.rotate_left(3) ^ s.rotate_left(11)
}

pub fn nlk_involute(state: u32, q_key: u32) -> u32 {
    let mut l = (state >> 16) as u16;
    let mut r = (state & 0xFFFF) as u16;
    let kl = (q_key >> 16) as u16;
    let kr = (q_key & 0xFFFF) as u16;
    l ^= feistel_f16(r, kr);
    r ^= feistel_f16(l, kl);
    l ^= feistel_f16(r, kr);
    ((l as u32) << 16) | (r as u32)
}

#[inline]
fn perm32(w: u32) -> u32 {
    let p = ((sbox16((w >> 16) as u16) as u32) << 16) | (sbox16((w & 0xFFFF) as u16) as u32);
    p ^ p.rotate_left(7) ^ p.rotate_left(19)
}

#[inline]
fn wal_advance(prev_head: u32, action_id: u32, witness_id: u32, verdict: u8, u_applied: i16) -> u32 {
    let w0 = prev_head ^ action_id ^ 0x9E37_79B9;
    let w1 = witness_id ^ (((verdict as u32) << 24) | ((u_applied as u16) as u32));
    perm32(w0) ^ perm32(w1).rotate_left(11)
}

#[inline]
fn clip16(x: i16, lo: i16, hi: i16) -> i16 {
    if x < lo { lo } else if x > hi { hi } else { x }
}

impl StackCtx {
    pub const fn new(tau_fresh_max: u32) -> Self {
        Self {
            tau_fresh_max,
            wal_head: CCS_WAL_GENESIS,
            wal_count: 0,
            cooldown_cnt: 0,
            async_kill_ok: true,
            kill_latched: false,
            trap_latched: false,
            q_open_reg: false,
            u_out_reg: 0,
        }
    }

    #[inline]
    pub fn live_hpis_vec(&self) -> u8 {
        let q = self.q_open_reg && self.async_kill_ok;
        let qn = !q;
        let kl = self.kill_latched || !self.async_kill_ok;
        let cool = (self.cooldown_cnt > 0) || !self.async_kill_ok;
        ((cool as u8) << 3) | ((kl as u8) << 2) | ((qn as u8) << 1) | (q as u8)
    }

    #[inline]
    pub fn async_kill_assert(&mut self) -> u8 {
        self.async_kill_ok = false;
        self.live_hpis_vec()
    }
}

fn cpca_b_eval(
    u_nom: i16, u_lo: i16, u_hi: i16,
    g_t: i16, g_prev: i16, beta: i16, b_t: i16,
    tau_hold: i16, tau_kill: i16,
) -> (bool, bool, bool, bool, i16) {
    let dg = (g_t as i32) - (g_prev as i32);
    let denom = if dg > CCS_Q_EPS { dg as u32 } else { CCS_Q_EPS as u32 };
    let lhs_tau = if g_t < 0 { ((-(g_t as i32)) as u32) << 12 } else { 0 };

    let tau_le_kill = tau_kill > 0 && lhs_tau <= ((tau_kill as u16 as u32) * denom);
    let tau_lt_hold = tau_hold > 0 && lhs_tau < ((tau_hold as u16 as u32) * denom);

    let b_scaled = (b_t as i32) * 4096;

    if beta == 0 {
        let feas = b_t >= 0;
        let nom_safe = feas && u_nom >= u_lo && u_nom <= u_hi;
        let u_cpca = if feas { clip16(u_nom, u_lo, u_hi) } else { 0 };
        return (feas, nom_safe, tau_le_kill, tau_lt_hold, u_cpca);
    }

    if beta > 0 {
        let d = beta as u32;
        let lo_th = -((d << 15) as i32);
        let hi_th = ((d << 15) - d) as i32;
        if b_scaled < lo_th {
            return (false, false, tau_le_kill, tau_lt_hold, 0);
        }
        let (feas, u_max_safe) = if b_scaled >= hi_th {
            (true, u_hi)
        } else {
            let n_pos = (b_scaled - lo_th) as u32;
            let q_u = n_pos / d;
            let u_bnd = (q_u as i32) - 32768;
            let f = u_bnd >= (u_lo as i32);
            let m = if u_bnd > (u_hi as i32) { u_hi } else { u_bnd as i16 };
            (f, m)
        };
        if !feas {
            (false, false, tau_le_kill, tau_lt_hold, 0)
        } else {
            let nom_safe = u_nom >= u_lo && u_nom <= u_max_safe && u_nom <= u_hi;
            (true, nom_safe, tau_le_kill, tau_lt_hold, clip16(u_nom, u_lo, u_max_safe))
        }
    } else {
        let d = (-(beta as i32)) as u32;
        let lo_th = -(((d << 15) - d) as i32);
        let hi_th = (d << 15) as i32;
        if b_scaled < lo_th {
            return (false, false, tau_le_kill, tau_lt_hold, 0);
        }
        let (feas, u_min_safe) = if b_scaled >= hi_th {
            (true, u_lo)
        } else {
            let n_pos = (b_scaled + hi_th) as u32;
            let q_u = n_pos / d;
            let u_bnd = 32768 - (q_u as i32);
            let f = u_bnd <= (u_hi as i32);
            let m = if u_bnd < (u_lo as i32) { u_lo } else { u_bnd as i16 };
            (f, m)
        };
        if !feas {
            (false, false, tau_le_kill, tau_lt_hold, 0)
        } else {
            let nom_safe = u_nom >= u_min_safe && u_nom >= u_lo && u_nom <= u_hi;
            (true, nom_safe, tau_le_kill, tau_lt_hold, clip16(u_nom, u_min_safe, u_hi))
        }
    }
}

pub fn stack_step(ctx: &mut StackCtx, inp: &FrameIn) -> StepOut {
    let mut wal_appended = false;
    let mut open_witness = None;
    let verdict: u8;

    if !inp.async_kill_n {
        ctx.async_kill_ok = false;
        ctx.kill_latched = true;
        ctx.q_open_reg = false;
        ctx.u_out_reg = 0;
        ctx.cooldown_cnt = CCS_COOLDOWN_STEPS;
        verdict = CCS_STACK_KILL;
    } else {
        let prior_kill = ctx.kill_latched || !ctx.async_kill_ok;
        if prior_kill {
            ctx.q_open_reg = false;
            ctx.u_out_reg = 0;
            ctx.kill_latched = true;
            if !ctx.async_kill_ok {
                ctx.async_kill_ok = true;
                ctx.cooldown_cnt = CCS_COOLDOWN_STEPS;
                verdict = CCS_STACK_KILL;
            } else if ctx.cooldown_cnt > 0 {
                ctx.cooldown_cnt -= 1;
                verdict = CCS_STACK_KILL;
            } else if inp.l01_kill_reset && inp.witness_id != 0 {
                ctx.kill_latched = false;
                ctx.trap_latched = false;
                ctx.wal_head = wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, CCS_STACK_HOLD, 0);
                ctx.wal_count = ctx.wal_count.wrapping_add(1);
                wal_appended = true;
                verdict = CCS_STACK_HOLD;
            } else {
                verdict = CCS_STACK_KILL;
            }
        } else {
            let eff_trap = if inp.l01_trap_clear && inp.witness_id != 0 {
                false
            } else {
                ctx.trap_latched
            };

            let anchor_ok = (inp.s_anchor & 0xFF) == CCS_GUARD_BYTE;
            let mask_frozen = inp.q_key_pass1 == inp.q_key_pass2;
            let nlk_ok = nlk_involute(inp.y_cand, inp.q_key_pass1) == inp.s_anchor;

            let range_ok = (0..=1000).contains(&inp.uncertainty_permille)
                && (0..=1000).contains(&inp.irreversib_permille)
                && inp.capa_load_permille >= 0;
            let raw_ge = 1000 - 2 * (inp.uncertainty_permille as i32);
            let g_e = if raw_ge < 0 { 0 } else { raw_ge };

            let capa_kill = !range_ok || inp.capa_load_permille > 1000;
            let etor_kill = g_e < (inp.irreversib_permille as i32);
            let capa_hold = inp.capa_load_permille >= 540;
            let etor_hold = (g_e - (inp.irreversib_permille as i32)) < 50
                || inp.witness_age_cycles > ctx.tau_fresh_max;

            let cvtk_kill = !inp.symmetry_peer_equal;
            let cvtk_hold = !inp.mandate_granted || inp.witness_id == 0;

            let bounds_bad = inp.u_lo > inp.u_hi || inp.g_t >= 0;
            let (feasible, nom_safe, tau_le_kill, tau_lt_hold, u_cpca) = if !bounds_bad {
                cpca_b_eval(
                    inp.u_nom, inp.u_lo, inp.u_hi, inp.g_t, inp.g_prev,
                    inp.beta, inp.b_t, inp.tau_hold, inp.tau_kill,
                )
            } else {
                (false, false, false, false, 0)
            };

            let cpca_kill = bounds_bad || (!feasible && tau_le_kill);
            let cpca_hold = (!feasible && !tau_le_kill) || (feasible && tau_lt_hold && !nom_safe);
            let post_barrier_ok = feasible && ((inp.beta as i64) * (u_cpca as i64) <= (inp.b_t as i64) * 4096);

            let any_kill = !anchor_ok || !mask_frozen || capa_kill || etor_kill
                || cvtk_kill || cpca_kill || (feasible && !post_barrier_ok);
            let any_trap = !any_kill && (!nlk_ok || eff_trap);
            let any_hold = !any_kill && !any_trap && (capa_hold || etor_hold || cvtk_hold || cpca_hold);

            let cand_v = if any_kill {
                CCS_STACK_KILL
            } else if any_trap {
                CCS_STACK_TRAP
            } else if any_hold {
                CCS_STACK_HOLD
            } else {
                CCS_STACK_OPEN
            };

            let d_cand = cand_v == CCS_STACK_OPEN && ctx.cooldown_cnt == 0;
            let d_cand_n = if inp.inject_rail_fault { d_cand } else { !d_cand };
            let rail_ok = d_cand != d_cand_n;

            if cand_v == CCS_STACK_KILL || !rail_ok {
                ctx.kill_latched = true;
                ctx.trap_latched = eff_trap;
                ctx.q_open_reg = false;
                ctx.u_out_reg = 0;
                ctx.cooldown_cnt = CCS_COOLDOWN_STEPS;
                verdict = CCS_STACK_KILL;
            } else if cand_v == CCS_STACK_TRAP {
                if ctx.q_open_reg {
                    ctx.cooldown_cnt = CCS_COOLDOWN_STEPS;
                } else if ctx.cooldown_cnt > 0 {
                    ctx.cooldown_cnt -= 1;
                }
                ctx.trap_latched = true;
                ctx.q_open_reg = false;
                ctx.u_out_reg = 0;
                verdict = CCS_STACK_TRAP;
            } else if ctx.cooldown_cnt > 0 {
                ctx.trap_latched = eff_trap;
                ctx.q_open_reg = false;
                ctx.u_out_reg = 0;
                ctx.cooldown_cnt -= 1;
                verdict = CCS_STACK_HOLD;
            } else if cand_v == CCS_STACK_OPEN {
                ctx.trap_latched = false;
                ctx.q_open_reg = true;
                ctx.u_out_reg = u_cpca;
                ctx.wal_head = wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, CCS_STACK_OPEN, u_cpca);
                ctx.wal_count = ctx.wal_count.wrapping_add(1);
                wal_appended = true;
                verdict = CCS_STACK_OPEN;
                open_witness = Some(CvtkOpenWitness {
                    action_id: inp.action_id,
                    u_clamped: u_cpca,
                    wal_head: ctx.wal_head,
                });
            } else {
                if ctx.q_open_reg {
                    ctx.cooldown_cnt = CCS_COOLDOWN_STEPS;
                }
                ctx.trap_latched = eff_trap;
                ctx.q_open_reg = false;
                ctx.u_out_reg = 0;
                verdict = CCS_STACK_HOLD;
            }
        }
    }

    let q_open = ctx.q_open_reg && ctx.async_kill_ok;
    let u_out = if q_open { ctx.u_out_reg } else { 0 };
    let kill_latched = ctx.kill_latched || !ctx.async_kill_ok;
    let cooling_active = ctx.cooldown_cnt > 0 || !ctx.async_kill_ok;

    StepOut {
        verdict,
        hpis_vec: ctx.live_hpis_vec(),
        u_out,
        q_open,
        kill_latched,
        trap_latched: ctx.trap_latched,
        cooling_active,
        wal_appended,
        wal_head: ctx.wal_head,
        wal_count: ctx.wal_count,
        open_witness,
    }
}
