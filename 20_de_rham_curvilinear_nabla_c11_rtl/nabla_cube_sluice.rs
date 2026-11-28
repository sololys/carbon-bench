#![no_std]
#![forbid(unsafe_code)]

pub const NB_GATE_KILL: u8 = 0x00;
pub const NB_GATE_HOLD: u8 = 0x3C;
pub const NB_GATE_TRAP: u8 = 0x5A;
pub const NB_GATE_OPEN: u8 = 0xA5;

pub const NB_GUARD_BYTE: u8 = 0xA5;
pub const NB_PRESENT_SBOX64: u64 = 0x2174_8FE3_DA09_B65C;
pub const NB_WAL_GENESIS: u32 = 0x811C_9DC5;
pub const NB_COOLDOWN_STEPS: u8 = 2;

pub struct DeRhamEquilibriumWitness {
    wal_head: u32,
    laplacian: i32,
}

impl DeRhamEquilibriumWitness {
    #[inline]
    pub fn wal_head(&self) -> u32 {
        self.wal_head
    }
    #[inline]
    pub fn laplacian(&self) -> i32 {
        self.laplacian
    }
}

#[derive(Clone, Copy)]
pub struct NbFrameIn {
    pub s_anchor: u32,
    pub y_cand: u32,
    pub q_pass1: u32,
    pub q_pass2: u32,
    pub f_corners: [i16; 8],
    pub e_edges: [i16; 12],
    pub b_faces: [i16; 6],
    pub q_source: i16,
    pub s_star: [i16; 7],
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

pub struct NbCtx {
    pub wal_head: u32,
    pub wal_count: u32,
    pub cooldown_cnt: u8,
    pub async_kill_ok: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub q_open_reg: bool,
}

pub struct NbStepOut {
    pub state: u8,
    pub hpis_vec: u8,
    pub laplacian: i32,
    pub div_residual: i32,
    pub curl_l1_norm: i32,
    pub grad_l1_diff: i32,
    pub q_open: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub cooling_active: bool,
    pub wal_appended: bool,
    pub wal_head: u32,
    pub wal_count: u32,
    pub witness: Option<DeRhamEquilibriumWitness>,
}

#[inline]
fn sbox4(nib: u16) -> u16 {
    ((NB_PRESENT_SBOX64 >> ((nib & 0x0F) << 2)) & 0x0F) as u16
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
pub fn nb_nlk_involute(state: u32, q_key: u32) -> u32 {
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
fn wal_advance(prev: u32, act: u32, wit: u32, st: u8, lap: i32, q_src: i32) -> u32 {
    let w0 = prev ^ act ^ 0x9E37_79B9 ^ ((lap as u32) & 0xFFFF);
    let w1 = wit ^ (((st as u32) << 24) | ((q_src as u32) & 0xFFFF));
    perm32(w0) ^ perm32(w1).rotate_left(11)
}

pub fn nb_grad_cube(f: &[i16; 8]) -> [i32; 12] {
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

pub fn nb_curl_cube(e: &[i16; 12]) -> [i32; 6] {
    [
        (e[4] as i32) + (e[10] as i32) - (e[6] as i32) - (e[8] as i32),
        (e[5] as i32) + (e[11] as i32) - (e[7] as i32) - (e[9] as i32),
        (e[8] as i32) + (e[2] as i32) - (e[9] as i32) - (e[0] as i32),
        (e[10] as i32) + (e[3] as i32) - (e[11] as i32) - (e[1] as i32),
        (e[0] as i32) + (e[5] as i32) - (e[1] as i32) - (e[4] as i32),
        (e[2] as i32) + (e[7] as i32) - (e[3] as i32) - (e[6] as i32),
    ]
}

pub fn nb_div_cube(b: &[i16; 6]) -> i32 {
    ((b[1] as i32) - (b[0] as i32))
        + ((b[3] as i32) - (b[2] as i32))
        + ((b[5] as i32) - (b[4] as i32))
}

pub fn nb_laplacian_7pt(s: &[i16; 7]) -> i32 {
    let sum_nb = (s[1] as i32) + (s[2] as i32) + (s[3] as i32) + (s[4] as i32) + (s[5] as i32) + (s[6] as i32);
    let s0 = s[0] as i32;
    sum_nb - ((s0 * 4) + (s0 * 2))
}

impl NbCtx {
    pub fn new() -> Self {
        Self {
            wal_head: NB_WAL_GENESIS,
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

pub fn nb_step(ctx: &mut NbCtx, inp: &NbFrameIn) -> NbStepOut {
    let mut wal_appended = false;
    let g = nb_grad_cube(&inp.f_corners);
    let c = nb_curl_cube(&inp.e_edges);

    let mut grad_l1: i32 = 0;
    let mut k = 0;
    while k < 12 {
        grad_l1 += ((inp.e_edges[k] as i32) - g[k]).abs();
        k += 1;
    }
    let mut curl_l1: i32 = 0;
    let mut m = 0;
    while m < 6 {
        curl_l1 += c[m].abs();
        m += 1;
    }

    let div_res = nb_div_cube(&inp.b_faces) - (inp.q_source as i32);
    let lap_val = nb_laplacian_7pt(&inp.s_star);
    let abs_lap = lap_val.abs();

    let state: u8;
    if !inp.async_kill_n {
        ctx.async_kill_ok = false;
        ctx.kill_latched = true;
        ctx.q_open_reg = false;
        ctx.cooldown_cnt = NB_COOLDOWN_STEPS;
        state = NB_GATE_KILL;
    } else if ctx.kill_latched || !ctx.async_kill_ok {
        ctx.q_open_reg = false;
        ctx.kill_latched = true;
        if !ctx.async_kill_ok {
            ctx.async_kill_ok = true;
            ctx.cooldown_cnt = NB_COOLDOWN_STEPS;
            state = NB_GATE_KILL;
        } else if ctx.cooldown_cnt > 0 {
            ctx.cooldown_cnt -= 1;
            state = NB_GATE_KILL;
        } else if inp.l01_kill_reset && inp.witness_id != 0 {
            ctx.kill_latched = false;
            ctx.trap_latched = false;
            ctx.wal_head = wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, NB_GATE_HOLD, 0, 0);
            ctx.wal_count += 1;
            wal_appended = true;
            state = NB_GATE_HOLD;
        } else {
            state = NB_GATE_KILL;
        }
    } else {
        let eff_trap = if inp.l01_trap_clear && inp.witness_id != 0 {
            false
        } else {
            ctx.trap_latched
        };
        let anchor_ok = ((inp.s_anchor & 0xFF) as u8) == NB_GUARD_BYTE;
        let mask_frozen = inp.q_pass1 == inp.q_pass2;
        let nlk_ok = nb_nlk_involute(inp.y_cand, inp.q_pass1) == inp.s_anchor;
        let cfg_bad = inp.lap_open_max < 0 || inp.lap_kill_max < inp.lap_open_max;

        let any_kill = !anchor_ok || !mask_frozen || cfg_bad || div_res != 0 || abs_lap > inp.lap_kill_max;
        let vortex_trap = (inp.require_curl_zero && curl_l1 != 0) || (inp.require_exact_grad && grad_l1 != 0);
        let any_trap = !any_kill && (!nlk_ok || vortex_trap || eff_trap);
        let any_hold = !any_kill && !any_trap && (abs_lap > inp.lap_open_max || !inp.mandate_granted || inp.witness_id == 0);

        let cand_v = if any_kill {
            NB_GATE_KILL
        } else if any_trap {
            NB_GATE_TRAP
        } else if any_hold {
            NB_GATE_HOLD
        } else {
            NB_GATE_OPEN
        };

        if cand_v == NB_GATE_KILL {
            ctx.kill_latched = true;
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            ctx.cooldown_cnt = NB_COOLDOWN_STEPS;
            state = NB_GATE_KILL;
        } else if cand_v == NB_GATE_TRAP {
            if ctx.q_open_reg {
                ctx.cooldown_cnt = NB_COOLDOWN_STEPS;
            } else if ctx.cooldown_cnt > 0 {
                ctx.cooldown_cnt -= 1;
            }
            ctx.trap_latched = true;
            ctx.q_open_reg = false;
            state = NB_GATE_TRAP;
        } else if ctx.cooldown_cnt > 0 {
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            ctx.cooldown_cnt -= 1;
            state = NB_GATE_HOLD;
        } else if cand_v == NB_GATE_OPEN {
            ctx.trap_latched = false;
            ctx.q_open_reg = true;
            ctx.wal_head = wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, NB_GATE_OPEN, lap_val, inp.q_source as i32);
            ctx.wal_count += 1;
            wal_appended = true;
            state = NB_GATE_OPEN;
        } else {
            if ctx.q_open_reg {
                ctx.cooldown_cnt = NB_COOLDOWN_STEPS;
            }
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            state = NB_GATE_HOLD;
        }
    }

    let q_open = ctx.q_open_reg && ctx.async_kill_ok;
    let witness = if q_open && state == NB_GATE_OPEN {
        Some(DeRhamEquilibriumWitness {
            wal_head: ctx.wal_head,
            laplacian: lap_val,
        })
    } else {
        None
    };

    NbStepOut {
        state,
        hpis_vec: ctx.live_hpis_vec(),
        laplacian: lap_val,
        div_residual: div_res,
        curl_l1_norm: curl_l1,
        grad_l1_diff: grad_l1,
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
