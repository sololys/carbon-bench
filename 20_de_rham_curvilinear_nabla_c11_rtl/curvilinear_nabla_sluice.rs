#![no_std]
#![forbid(unsafe_code)]

pub const CN_GATE_KILL: u8 = 0x00;
pub const CN_GATE_HOLD: u8 = 0x3C;
pub const CN_GATE_TRAP: u8 = 0x5A;
pub const CN_GATE_OPEN: u8 = 0xA5;

pub const CN_COORD_CARTESIAN: u8 = 0;
pub const CN_COORD_CYLINDRICAL: u8 = 1;
pub const CN_COORD_SPHERICAL: u8 = 2;

pub const CN_GUARD_BYTE: u8 = 0xA5;
pub const CN_PRESENT_SBOX64: u64 = 0x2174_8FE3_DA09_B65C;
pub const CN_WAL_GENESIS: u32 = 0x811C_9DC5;
pub const CN_COOLDOWN_STEPS: u8 = 2;

pub struct CurvilinearWitness {
    coord_sys: u8,
    wal_head: u32,
}

impl CurvilinearWitness {
    #[inline]
    pub fn coord_sys(&self) -> u8 {
        self.coord_sys
    }
    #[inline]
    pub fn wal_head(&self) -> u32 {
        self.wal_head
    }
}

#[derive(Clone, Copy)]
pub struct CnFrameIn {
    pub s_anchor: u32,
    pub y_cand: u32,
    pub q_pass1: u32,
    pub q_pass2: u32,
    pub coord_sys: u8,
    pub at_radial_origin: bool,
    pub at_north_pole: bool,
    pub f_corners: [i16; 8],
    pub e_edges: [i16; 12],
    pub b_faces: [i16; 6],
    pub q_source: i16,
    pub s_star: [i16; 7],
    pub hodge_w: [u8; 6],
    pub lap_source: i32,
    pub lap_open_max: i32,
    pub lap_kill_max: i32,
    pub require_exact_grad: bool,
    pub require_curl_zero: bool,
    pub mandate_granted: bool,
    pub action_id: u32,
    pub witness_id: u32,
    pub async_kill_n: bool,
    pub l01_kill_reset: bool,
    pub l01_trap_clear: bool,
}

pub struct CnCtx {
    pub wal_head: u32,
    pub wal_count: u32,
    pub cooldown_cnt: u8,
    pub async_kill_ok: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub q_open_reg: bool,
}

pub struct CnStepOut {
    pub state: u8,
    pub hpis_vec: u8,
    pub lap_residual: i32,
    pub div_residual: i32,
    pub singularity_fault: bool,
    pub vortex_detected: bool,
    pub q_open: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub cooling_active: bool,
    pub wal_appended: bool,
    pub wal_head: u32,
    pub wal_count: u32,
    pub witness: Option<CurvilinearWitness>,
}

#[inline]
fn sbox4(nib: u16) -> u16 {
    ((CN_PRESENT_SBOX64 >> ((nib & 0x0F) << 2)) & 0x0F) as u16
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

#[inline]
pub fn cn_nlk_involute(state: u32, q_key: u32) -> u32 {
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
fn wal_advance(prev: u32, act: u32, wit: u32, st: u8, csys: u8, lap_r: i32, q_src: i32) -> u32 {
    let w0 = prev ^ act ^ 0x9E37_79B9 ^ (((csys as u32) << 16) | ((lap_r as u32) & 0xFFFF));
    let w1 = wit ^ (((st as u32) << 24) | ((q_src as u32) & 0xFFFF));
    perm32(w0) ^ perm32(w1).rotate_left(11)
}

pub fn cn_grad_cell(f: &[i16; 8]) -> [i32; 12] {
    [
        (f[1] as i32) - (f[0] as i32),
        (f[3] as i32) - (f[2] as i32),
        (f[5] as i32) - (f[4] as i32),
        (f[7] as i32) - (f[6] as i32),
        (f[2] as i32) - (f[0] as i32),
        (f[3] as i32) - (f[1] as i32),
        (f[6] as i32) - (f[4] as i32),
        (f[7] as i32) - (f[5] as i32),
        (f[4] as i32) - (f[0] as i32),
        (f[5] as i32) - (f[1] as i32),
        (f[6] as i32) - (f[2] as i32),
        (f[7] as i32) - (f[3] as i32),
    ]
}

pub fn cn_curl_cell(e: &[i16; 12]) -> [i32; 6] {
    [
        (e[4] as i32) + (e[10] as i32) - (e[6] as i32) - (e[8] as i32),
        (e[5] as i32) + (e[11] as i32) - (e[7] as i32) - (e[9] as i32),
        (e[8] as i32) + (e[2] as i32) - (e[9] as i32) - (e[0] as i32),
        (e[10] as i32) + (e[3] as i32) - (e[11] as i32) - (e[1] as i32),
        (e[0] as i32) + (e[5] as i32) - (e[1] as i32) - (e[4] as i32),
        (e[2] as i32) + (e[7] as i32) - (e[3] as i32) - (e[6] as i32),
    ]
}

pub fn cn_div_cell(b: &[i16; 6]) -> i32 {
    ((b[1] as i32) - (b[0] as i32))
        + ((b[3] as i32) - (b[2] as i32))
        + ((b[5] as i32) - (b[4] as i32))
}

pub fn cn_hodge_laplacian(s: &[i16; 7], w: &[u8; 6]) -> i32 {
    let s0 = s[0] as i32;
    let mut acc = 0i32;
    let mut m = 0;
    while m < 6 {
        acc += (w[m] as i32) * ((s[m + 1] as i32) - s0);
        m += 1;
    }
    acc
}

fn singularity_fault_check(inp: &CnFrameIn) -> bool {
    if inp.coord_sys > CN_COORD_SPHERICAL {
        return true;
    }
    if inp.coord_sys == CN_COORD_CARTESIAN {
        return inp.at_radial_origin || inp.at_north_pole;
    }
    if inp.coord_sys == CN_COORD_CYLINDRICAL {
        if inp.at_north_pole {
            return true;
        }
        if inp.at_radial_origin
            && (inp.e_edges[4] != 0 || inp.e_edges[6] != 0 || inp.b_faces[0] != 0 || inp.hodge_w[0] != 0)
        {
            return true;
        }
        return false;
    }
    if inp.at_radial_origin
        && (inp.e_edges[4] != 0
            || inp.e_edges[6] != 0
            || inp.e_edges[8] != 0
            || inp.e_edges[10] != 0
            || inp.b_faces[0] != 0
            || inp.hodge_w[0] != 0)
    {
        return true;
    }
    if inp.at_north_pole
        && (inp.e_edges[8] != 0 || inp.e_edges[9] != 0 || inp.b_faces[2] != 0 || inp.hodge_w[2] != 0)
    {
        return true;
    }
    false
}

impl CnCtx {
    pub fn new() -> Self {
        Self {
            wal_head: CN_WAL_GENESIS,
            wal_count: 0,
            cooldown_cnt: 0,
            async_kill_ok: true,
            kill_latched: false,
            trap_latched: false,
            q_open_reg: false,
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

pub fn cn_step(ctx: &mut CnCtx, inp: &CnFrameIn) -> CnStepOut {
    let mut wal_appended = false;
    let g = cn_grad_cell(&inp.f_corners);
    let c = cn_curl_cell(&inp.e_edges);

    let mut grad_nz = false;
    let mut k = 0;
    while k < 12 {
        if (inp.e_edges[k] as i32) != g[k] {
            grad_nz = true;
        }
        k += 1;
    }
    let mut curl_nz = false;
    let mut m = 0;
    while m < 6 {
        if c[m] != 0 {
            curl_nz = true;
        }
        m += 1;
    }

    let div_res = cn_div_cell(&inp.b_faces) - (inp.q_source as i32);
    let lap_res = cn_hodge_laplacian(&inp.s_star, &inp.hodge_w) - inp.lap_source;
    let abs_lap = lap_res.abs();
    let sing_flt = singularity_fault_check(inp);
    let vortex = (inp.require_curl_zero && curl_nz) || (inp.require_exact_grad && grad_nz);

    let state: u8;
    if !inp.async_kill_n {
        ctx.async_kill_ok = false;
        ctx.kill_latched = true;
        ctx.q_open_reg = false;
        ctx.cooldown_cnt = CN_COOLDOWN_STEPS;
        state = CN_GATE_KILL;
    } else if ctx.kill_latched || !ctx.async_kill_ok {
        ctx.q_open_reg = false;
        ctx.kill_latched = true;
        if !ctx.async_kill_ok {
            ctx.async_kill_ok = true;
            ctx.cooldown_cnt = CN_COOLDOWN_STEPS;
            state = CN_GATE_KILL;
        } else if ctx.cooldown_cnt > 0 {
            ctx.cooldown_cnt -= 1;
            state = CN_GATE_KILL;
        } else if inp.l01_kill_reset && inp.witness_id != 0 {
            ctx.kill_latched = false;
            ctx.trap_latched = false;
            ctx.wal_head = wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, CN_GATE_HOLD, inp.coord_sys, 0, 0);
            ctx.wal_count += 1;
            wal_appended = true;
            state = CN_GATE_HOLD;
        } else {
            state = CN_GATE_KILL;
        }
    } else {
        let eff_trap = if inp.l01_trap_clear && inp.witness_id != 0 {
            false
        } else {
            ctx.trap_latched
        };
        let anchor_ok = ((inp.s_anchor & 0xFF) as u8) == CN_GUARD_BYTE;
        let mask_frozen = inp.q_pass1 == inp.q_pass2;
        let nlk_ok = cn_nlk_involute(inp.y_cand, inp.q_pass1) == inp.s_anchor;
        let cfg_bad = inp.lap_open_max < 0 || inp.lap_kill_max < inp.lap_open_max;

        let any_kill = !anchor_ok || !mask_frozen || cfg_bad || sing_flt || div_res != 0 || abs_lap > inp.lap_kill_max;
        let any_trap = !any_kill && (!nlk_ok || vortex || eff_trap);
        let any_hold = !any_kill && !any_trap && (abs_lap > inp.lap_open_max || !inp.mandate_granted || inp.witness_id == 0);

        let cand_v = if any_kill {
            CN_GATE_KILL
        } else if any_trap {
            CN_GATE_TRAP
        } else if any_hold {
            CN_GATE_HOLD
        } else {
            CN_GATE_OPEN
        };

        if cand_v == CN_GATE_KILL {
            ctx.kill_latched = true;
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            ctx.cooldown_cnt = CN_COOLDOWN_STEPS;
            state = CN_GATE_KILL;
        } else if cand_v == CN_GATE_TRAP {
            if ctx.q_open_reg {
                ctx.cooldown_cnt = CN_COOLDOWN_STEPS;
            } else if ctx.cooldown_cnt > 0 {
                ctx.cooldown_cnt -= 1;
            }
            ctx.trap_latched = true;
            ctx.q_open_reg = false;
            state = CN_GATE_TRAP;
        } else if ctx.cooldown_cnt > 0 {
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            ctx.cooldown_cnt -= 1;
            state = CN_GATE_HOLD;
        } else if cand_v == CN_GATE_OPEN {
            ctx.trap_latched = false;
            ctx.q_open_reg = true;
            ctx.wal_head = wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, CN_GATE_OPEN, inp.coord_sys, lap_res, inp.q_source as i32);
            ctx.wal_count += 1;
            wal_appended = true;
            state = CN_GATE_OPEN;
        } else {
            if ctx.q_open_reg {
                ctx.cooldown_cnt = CN_COOLDOWN_STEPS;
            }
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            state = CN_GATE_HOLD;
        }
    }

    let q_open = ctx.q_open_reg && ctx.async_kill_ok;
    let witness = if q_open && state == CN_GATE_OPEN {
        Some(CurvilinearWitness {
            coord_sys: inp.coord_sys,
            wal_head: ctx.wal_head,
        })
    } else {
        None
    };

    CnStepOut {
        state,
        hpis_vec: ctx.live_hpis_vec(),
        lap_residual: lap_res,
        div_residual: div_res,
        singularity_fault: sing_flt,
        vortex_detected: vortex,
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
