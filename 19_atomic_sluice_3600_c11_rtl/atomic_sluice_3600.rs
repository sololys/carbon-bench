#![no_std]
#![forbid(unsafe_code)]

pub const AS_GATE_KILL: u8 = 0x00;
pub const AS_GATE_HOLD: u8 = 0x3C;
pub const AS_GATE_TRAP: u8 = 0x5A;
pub const AS_GATE_OPEN: u8 = 0xA5;

pub const AS_GUARD_BYTE: u8 = 0xA5;
pub const AS_PRESENT_SBOX64: u64 = 0x2174_8FE3_DA09_B65C;
pub const AS_WAL_GENESIS: u32 = 0x811C_9DC5;
pub const AS_COOLDOWN_STEPS: u8 = 2;
pub const AS_Q_EPS: i32 = 256;
pub const AS_CAPA_HOLD_MAX: i16 = 540;
pub const AS_ETOR_MARGIN_PM: i32 = 50;

/// Linear witness token constructible strictly inside `as_step` upon `AS_GATE_OPEN (0xA5)`.
pub struct PhotonEmissionWitness {
    u_authorized: i16,
    de_rydberg3600: i16,
    wal_head: u32,
}

impl PhotonEmissionWitness {
    #[inline]
    pub fn u_authorized(&self) -> i16 {
        self.u_authorized
    }
    #[inline]
    pub fn de_rydberg3600(&self) -> i16 {
        self.de_rydberg3600
    }
    #[inline]
    pub fn wal_head(&self) -> u32 {
        self.wal_head
    }
}

#[derive(Clone, Copy)]
pub struct AsFrameIn {
    pub s_anchor: u32,
    pub y_cand: u32,
    pub q_pass1: u32,
    pub q_pass2: u32,
    pub n_init: i8,
    pub l_init: i8,
    pub ml_init: i8,
    pub two_ms_init: i8,
    pub n_final: i8,
    pub l_final: i8,
    pub ml_final: i8,
    pub two_ms_final: i8,
    pub occ_valid: bool,
    pub occ_n: i8,
    pub occ_l: i8,
    pub occ_ml: i8,
    pub occ_two_ms: i8,
    pub de_rydberg_claimed: i16,
    pub error_count: i16,
    pub rho_min_pm: i16,
    pub load_pm: i16,
    pub witness_age_cycles: u32,
    pub symmetry_peer_equal: bool,
    pub mandate_granted: bool,
    pub action_id: u32,
    pub witness_id: u32,
    pub loop_residual_pi: i16,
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

pub struct AsCtx {
    pub tau_fresh_max: u32,
    pub wal_head: u32,
    pub wal_count: u32,
    pub cooldown_cnt: u8,
    pub async_kill_ok: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub q_open_reg: bool,
    pub u_out_reg: i16,
    pub de_out_reg: i16,
}

pub struct AsStepOut {
    pub state: u8,
    pub hpis_vec: u8,
    pub u_out: i16,
    pub de_photon: i16,
    pub q_open: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub cooling_active: bool,
    pub wal_appended: bool,
    pub wal_head: u32,
    pub wal_count: u32,
    pub witness: Option<PhotonEmissionWitness>,
}

#[inline]
pub fn as_sbox4(nib: u16) -> u16 {
    ((AS_PRESENT_SBOX64 >> ((nib & 0x0F) << 2)) & 0x0F) as u16
}

#[inline]
pub fn as_sbox16(v: u16) -> u16 {
    (as_sbox4(v >> 12) << 12)
        | (as_sbox4(v >> 8) << 8)
        | (as_sbox4(v >> 4) << 4)
        | as_sbox4(v)
}

#[inline]
pub fn as_feistel_f16(half: u16, key: u16) -> u16 {
    let s = as_sbox16(half ^ key);
    s.rotate_left(3) ^ s.rotate_left(11)
}

#[inline]
pub fn as_nlk_involute(state: u32, q_key: u32) -> u32 {
    let mut l = (state >> 16) as u16;
    let mut r = (state & 0xFFFF) as u16;
    let kl = (q_key >> 16) as u16;
    let kr = (q_key & 0xFFFF) as u16;
    l ^= as_feistel_f16(r, kr);
    r ^= as_feistel_f16(l, kl);
    l ^= as_feistel_f16(r, kr);
    ((l as u32) << 16) | (r as u32)
}

#[inline]
fn as_perm32(w: u32) -> u32 {
    let p = ((as_sbox16((w >> 16) as u16) as u32) << 16) | (as_sbox16((w & 0xFFFF) as u16) as u32);
    p ^ p.rotate_left(7) ^ p.rotate_left(19)
}

#[inline]
fn as_wal_advance(prev: u32, act: u32, wit: u32, st: u8, u_app: i16, de: i16) -> u32 {
    let w0 = prev ^ act ^ 0x9E37_79B9 ^ (((de as u16) as u32) << 8);
    let w1 = wit ^ (((st as u32) << 24) | ((u_app as u16) as u32));
    as_perm32(w0) ^ as_perm32(w1).rotate_left(11)
}

#[inline]
fn shell_energy_3600(n: i8) -> Option<i16> {
    match n {
        1 => Some(-3600),
        2 => Some(-900),
        3 => Some(-400),
        4 => Some(-225),
        5 => Some(-144),
        6 => Some(-100),
        _ => None,
    }
}

#[inline]
fn qnum_valid(n: i8, l: i8, ml: i8, two_ms: i8) -> bool {
    (1..=6).contains(&n)
        && (0..n).contains(&l)
        && (-l..=l).contains(&ml)
        && (two_ms == -1 || two_ms == 1)
}

#[inline]
fn clip16(x: i16, lo: i16, hi: i16) -> i16 {
    if x < lo {
        lo
    } else if x > hi {
        hi
    } else {
        x
    }
}

impl AsCtx {
    pub fn new(tau_fresh_max: u32) -> Self {
        Self {
            tau_fresh_max,
            wal_head: AS_WAL_GENESIS,
            wal_count: 0,
            cooldown_cnt: 0,
            async_kill_ok: true,
            kill_latched: false,
            trap_latched: false,
            q_open_reg: false,
            u_out_reg: 0,
            de_out_reg: 0,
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
    let denom = if dg > AS_Q_EPS { dg as u32 } else { AS_Q_EPS as u32 };
    let lhs_tau = if g_t < 0 { (-(g_t as i32) as u32) << 12 } else { 0 };
    let tau_le_kill = (tau_kill > 0) && (lhs_tau <= ((tau_kill as u16) as u32) * denom);
    let tau_lt_hold = (tau_hold > 0) && (lhs_tau < ((tau_hold as u16) as u32) * denom);

    let b_scaled = (b_t as i32) << 12;

    if beta == 0 {
        let feas = b_t >= 0;
        let nom_safe = feas && u_nom >= u_lo && u_nom <= u_hi;
        let u_c = if feas { clip16(u_nom, u_lo, u_hi) } else { 0 };
        return (feas, nom_safe, tau_le_kill, tau_lt_hold, u_c);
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
            let um = if u_bnd > (u_hi as i32) { u_hi } else { u_bnd as i16 };
            (f, um)
        };
        if !feas {
            (false, false, tau_le_kill, tau_lt_hold, 0)
        } else {
            let ns = u_nom >= u_lo && u_nom <= u_max_safe && u_nom <= u_hi;
            (true, ns, tau_le_kill, tau_lt_hold, clip16(u_nom, u_lo, u_max_safe))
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
            let um = if u_bnd < (u_lo as i32) { u_lo } else { u_bnd as i16 };
            (f, um)
        };
        if !feas {
            (false, false, tau_le_kill, tau_lt_hold, 0)
        } else {
            let ns = u_nom >= u_min_safe && u_nom >= u_lo && u_nom <= u_hi;
            (true, ns, tau_le_kill, tau_lt_hold, clip16(u_nom, u_min_safe, u_hi))
        }
    }
}

pub fn as_step(ctx: &mut AsCtx, inp: &AsFrameIn) -> AsStepOut {
    let mut wal_appended = false;
    let state: u8;

    if !inp.async_kill_n {
        ctx.async_kill_ok = false;
        ctx.kill_latched = true;
        ctx.q_open_reg = false;
        ctx.u_out_reg = 0;
        ctx.de_out_reg = 0;
        ctx.cooldown_cnt = AS_COOLDOWN_STEPS;
        state = AS_GATE_KILL;
    } else {
        let prior_kill = ctx.kill_latched || !ctx.async_kill_ok;
        if prior_kill {
            ctx.q_open_reg = false;
            ctx.u_out_reg = 0;
            ctx.de_out_reg = 0;
            ctx.kill_latched = true;
            if !ctx.async_kill_ok {
                ctx.async_kill_ok = true;
                ctx.cooldown_cnt = AS_COOLDOWN_STEPS;
                state = AS_GATE_KILL;
            } else if ctx.cooldown_cnt > 0 {
                ctx.cooldown_cnt -= 1;
                state = AS_GATE_KILL;
            } else if inp.l01_kill_reset && inp.witness_id != 0 {
                ctx.kill_latched = false;
                ctx.trap_latched = false;
                ctx.wal_head = as_wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, AS_GATE_HOLD, 0, 0);
                ctx.wal_count += 1;
                wal_appended = true;
                state = AS_GATE_HOLD;
            } else {
                state = AS_GATE_KILL;
            }
        } else {
            let eff_trap = if inp.l01_trap_clear && inp.witness_id != 0 {
                false
            } else {
                ctx.trap_latched
            };

            let e_i_opt = shell_energy_3600(inp.n_init);
            let e_f_opt = shell_energy_3600(inp.n_final);
            let qn_ok = qnum_valid(inp.n_init, inp.l_init, inp.ml_init, inp.two_ms_init)
                && qnum_valid(inp.n_final, inp.l_final, inp.ml_final, inp.two_ms_final)
                && (!inp.occ_valid || qnum_valid(inp.occ_n, inp.occ_l, inp.occ_ml, inp.occ_two_ms))
                && e_i_opt.is_some()
                && e_f_opt.is_some();

            let e_init = e_i_opt.unwrap_or(0);
            let e_final = e_f_opt.unwrap_or(0);
            let de_exact = e_init - e_final;

            let pauli_kill = inp.occ_valid
                && inp.n_final == inp.occ_n
                && inp.l_final == inp.occ_l
                && inp.ml_final == inp.occ_ml
                && inp.two_ms_final == inp.occ_two_ms;

            let stationary_hold = qn_ok
                && inp.n_init == inp.n_final
                && inp.l_init == inp.l_final
                && inp.ml_init == inp.ml_final
                && inp.two_ms_init == inp.two_ms_final
                && inp.de_rydberg_claimed == 0;

            let interstitial_kill = !qn_ok
                || inp.n_init < inp.n_final
                || inp.de_rydberg_claimed != de_exact
                || (inp.n_init == inp.n_final && !stationary_hold);

            let dl = (inp.l_init - inp.l_final).abs();
            let dml = (inp.ml_init - inp.ml_final).abs();
            let dipole_allowed = inp.n_init > inp.n_final
                && dl == 1
                && dml <= 1
                && inp.two_ms_init == inp.two_ms_final;
            let metastable_hold = qn_ok && !interstitial_kill && !stationary_hold && !dipole_allowed;

            let anchor_ok = ((inp.s_anchor & 0xFF) as u8) == AS_GUARD_BYTE;
            let mask_frozen = inp.q_pass1 == inp.q_pass2;
            let nlk_ok = as_nlk_involute(inp.y_cand, inp.q_pass1) == inp.s_anchor;

            let range_ok = (0..=1000).contains(&inp.error_count)
                && (0..=1000).contains(&inp.rho_min_pm)
                && (0..=1000).contains(&inp.load_pm);
            let g_e: i32 = if inp.error_count >= 0 && inp.error_count < 500 {
                1000 - 2 * (inp.error_count as i32)
            } else {
                0
            };
            let etor_kill = !range_ok || g_e < (inp.rho_min_pm as i32);
            let etor_hold = (g_e - (inp.rho_min_pm as i32)) < AS_ETOR_MARGIN_PM
                || inp.load_pm > AS_CAPA_HOLD_MAX
                || inp.witness_age_cycles > ctx.tau_fresh_max;

            let cvtk_kill = !inp.symmetry_peer_equal;
            let cvtk_hold = !inp.mandate_granted || inp.witness_id == 0 || inp.loop_residual_pi != 0;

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

            let any_kill = !anchor_ok
                || !mask_frozen
                || pauli_kill
                || interstitial_kill
                || etor_kill
                || cvtk_kill
                || cpca_kill
                || (feasible && !post_barrier_ok);
            let any_trap = !any_kill && (!nlk_ok || eff_trap);
            let any_hold = !any_kill
                && !any_trap
                && (stationary_hold || metastable_hold || etor_hold || cvtk_hold || cpca_hold);

            let cand_v = if any_kill {
                AS_GATE_KILL
            } else if any_trap {
                AS_GATE_TRAP
            } else if any_hold {
                AS_GATE_HOLD
            } else {
                AS_GATE_OPEN
            };

            let d_cand = cand_v == AS_GATE_OPEN && ctx.cooldown_cnt == 0;
            let d_cand_n = if inp.inject_rail_fault { d_cand } else { !d_cand };
            let rail_ok = d_cand != d_cand_n;

            if cand_v == AS_GATE_KILL || !rail_ok {
                ctx.kill_latched = true;
                ctx.trap_latched = eff_trap;
                ctx.q_open_reg = false;
                ctx.u_out_reg = 0;
                ctx.de_out_reg = 0;
                ctx.cooldown_cnt = AS_COOLDOWN_STEPS;
                state = AS_GATE_KILL;
            } else if cand_v == AS_GATE_TRAP {
                if ctx.q_open_reg {
                    ctx.cooldown_cnt = AS_COOLDOWN_STEPS;
                } else if ctx.cooldown_cnt > 0 {
                    ctx.cooldown_cnt -= 1;
                }
                ctx.trap_latched = true;
                ctx.q_open_reg = false;
                ctx.u_out_reg = 0;
                ctx.de_out_reg = 0;
                state = AS_GATE_TRAP;
            } else if ctx.cooldown_cnt > 0 {
                ctx.trap_latched = eff_trap;
                ctx.q_open_reg = false;
                ctx.u_out_reg = 0;
                ctx.de_out_reg = 0;
                ctx.cooldown_cnt -= 1;
                state = AS_GATE_HOLD;
            } else if cand_v == AS_GATE_OPEN {
                ctx.trap_latched = false;
                ctx.q_open_reg = true;
                ctx.u_out_reg = u_cpca;
                ctx.de_out_reg = de_exact;
                ctx.wal_head = as_wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, AS_GATE_OPEN, u_cpca, de_exact);
                ctx.wal_count += 1;
                wal_appended = true;
                state = AS_GATE_OPEN;
            } else {
                if ctx.q_open_reg {
                    ctx.cooldown_cnt = AS_COOLDOWN_STEPS;
                }
                ctx.trap_latched = eff_trap;
                ctx.q_open_reg = false;
                ctx.u_out_reg = 0;
                ctx.de_out_reg = 0;
                state = AS_GATE_HOLD;
            }
        }
    }

    let q_open = ctx.q_open_reg && ctx.async_kill_ok;
    let u_out = if q_open { ctx.u_out_reg } else { 0 };
    let de_photon = if q_open { ctx.de_out_reg } else { 0 };
    let witness = if q_open && state == AS_GATE_OPEN {
        Some(PhotonEmissionWitness {
            u_authorized: u_out,
            de_rydberg3600: de_photon,
            wal_head: ctx.wal_head,
        })
    } else {
        None
    };

    AsStepOut {
        state,
        hpis_vec: ctx.live_hpis_vec(),
        u_out,
        de_photon,
        q_open,
        kill_latched: ctx.kill_latched || !ctx.async_kill_ok,
        trap_latched: ctx.trap_latched,
        cooling_active: ctx.cooldown_cnt > 0 || !ctx.async_kill_ok,
        wal_appended,
        wal_head: ctx.wal_head,
        wal_count: ctx.wal_count,
        witness,
    }
}
