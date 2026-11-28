#![no_std]
#![forbid(unsafe_code)]

pub const AC_GATE_KILL: u8 = 0x00;
pub const AC_GATE_HOLD: u8 = 0x3C;
pub const AC_GATE_TRAP: u8 = 0x5A;
pub const AC_GATE_OPEN: u8 = 0xA5;

pub const AC_GUARD_BYTE: u8 = 0xA5;
pub const AC_PRESENT_SBOX64: u64 = 0x2174_8FE3_DA09_B65C;
pub const AC_WAL_GENESIS: u32 = 0x811C_9DC5;
pub const AC_COOLDOWN_STEPS: u8 = 2;

pub struct CodexOpenWitness {
    u_btern: i16,
    hensel_inv: u16,
    wal_head: u32,
}

impl CodexOpenWitness {
    #[inline]
    pub fn u_btern(&self) -> i16 {
        self.u_btern
    }
    #[inline]
    pub fn hensel_inv(&self) -> u16 {
        self.hensel_inv
    }
    #[inline]
    pub fn wal_head(&self) -> u32 {
        self.wal_head
    }
}

#[derive(Clone, Copy)]
pub struct AcFrameIn {
    pub s_anchor: u32,
    pub y_cand: u32,
    pub q_pass1: u32,
    pub q_pass2: u32,
    pub dim_num: [i8; 7],
    pub dim_den: [i8; 7],
    pub dim_req: [i8; 7],
    pub p_l: i16,
    pub q_l: i16,
    pub p_r: i16,
    pub q_r: i16,
    pub a_l: i16,
    pub b_l: i16,
    pub a_r: i16,
    pub b_r: i16,
    pub hensel_odd_d: u16,
    pub hensel_rhs: u16,
    pub hensel_x_claimed: u16,
    pub zeck_bits: u16,
    pub zeck_expected_val: u16,
    pub btern_rails: u16,
    pub mandate_granted: bool,
    pub action_id: u32,
    pub witness_id: u32,
    pub async_kill_n: bool,
    pub l01_kill_reset: bool,
    pub l01_trap_clear: bool,
}

pub struct AcCtx {
    pub wal_head: u32,
    pub wal_count: u32,
    pub cooldown_cnt: u8,
    pub async_kill_ok: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub q_open_reg: bool,
    pub u_btern_reg: i16,
}

pub struct AcStepOut {
    pub state: u8,
    pub hpis_vec: u8,
    pub u_btern_out: i16,
    pub hensel_inv: u16,
    pub zeck_decoded: u16,
    pub si_ok: bool,
    pub zeck_ok: bool,
    pub q_open: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub cooling_active: bool,
    pub wal_appended: bool,
    pub wal_head: u32,
    pub wal_count: u32,
    pub witness: Option<CodexOpenWitness>,
}

#[inline]
fn sbox4(nib: u16) -> u16 {
    ((AC_PRESENT_SBOX64 >> ((nib & 0x0F) << 2)) & 0x0F) as u16
}

#[inline]
fn sbox16(v: u16) -> u16 {
    (sbox4(v >> 12) << 12) | (sbox4(v >> 8) << 8) | (sbox4(v >> 4) << 4) | sbox4(v)
}

#[inline]
fn feistel_f16(h: u16, k: u16) -> u16 {
    let s = sbox16(h ^ k);
    s.rotate_left(3) ^ s.rotate_left(11)
}

#[inline]
pub fn ac_nlk_involute(st: u32, qk: u32) -> u32 {
    let mut l = (st >> 16) as u16;
    let mut r = (st & 0xFFFF) as u16;
    let kl = (qk >> 16) as u16;
    let kr = (qk & 0xFFFF) as u16;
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
fn wal_advance(prev: u32, act: u32, wit: u32, st: u8, u_bt: i16, h_inv: u16) -> u32 {
    let w0 = prev ^ act ^ 0x9E37_79B9 ^ (h_inv as u32);
    let w1 = wit ^ (((st as u32) << 24) | ((u_bt as u16) as u32));
    perm32(w0) ^ perm32(w1).rotate_left(11)
}

#[inline]
pub fn ac_hensel_inv16(d: u16) -> u16 {
    if (d & 1) == 0 {
        return 0;
    }
    let mut x = d;
    x = x.wrapping_mul(2u16.wrapping_sub(d.wrapping_mul(x)));
    x = x.wrapping_mul(2u16.wrapping_sub(d.wrapping_mul(x)));
    x = x.wrapping_mul(2u16.wrapping_sub(d.wrapping_mul(x)));
    x
}

#[inline]
pub fn ac_btern8_negate(rails: u16) -> u16 {
    ((rails & 0x5555) << 1) | ((rails & 0xAAAA) >> 1)
}

pub fn ac_zeckendorf_decode(z: u16) -> (u16, bool) {
    const FIB: [u16; 16] = [1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233, 377, 610, 987, 1597];
    let non_adj = (z & (z >> 1)) == 0;
    let mut sum = 0u16;
    let mut k = 0;
    while k < 16 {
        if ((z >> k) & 1) != 0 {
            sum = sum.wrapping_add(FIB[k]);
        }
        k += 1;
    }
    (sum, non_adj)
}

pub fn ac_btern8_decode(rails: u16) -> (i16, bool) {
    const POW3: [i16; 8] = [1, 3, 9, 27, 81, 243, 729, 2187];
    let mut acc = 0i16;
    let mut k = 0;
    while k < 8 {
        let tr = (rails >> (2 * k)) & 0x03;
        if tr == 3 {
            return (0, true);
        } else if tr == 1 {
            acc += POW3[k];
        } else if tr == 2 {
            acc -= POW3[k];
        }
        k += 1;
    }
    (acc, false)
}

impl AcCtx {
    pub fn new() -> Self {
        Self {
            wal_head: AC_WAL_GENESIS,
            wal_count: 0,
            cooldown_cnt: 0,
            async_kill_ok: true,
            kill_latched: false,
            trap_latched: false,
            q_open_reg: false,
            u_btern_reg: 0,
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

pub fn ac_step(ctx: &mut AcCtx, inp: &AcFrameIn) -> AcStepOut {
    let mut wal_appended = false;

    let mut si_ok = true;
    let mut i = 0;
    while i < 7 {
        if (inp.dim_num[i] as i16) - (inp.dim_den[i] as i16) != (inp.dim_req[i] as i16) {
            si_ok = false;
        }
        i += 1;
    }

    let den_ok = inp.q_l > 0 && inp.q_r > 0 && inp.b_l > 0 && inp.b_r > 0;
    let pl_qr = (inp.p_l as i32) * (inp.q_r as i32);
    let pr_ql = (inp.p_r as i32) * (inp.q_l as i32);
    let al_br = (inp.a_l as i32) * (inp.b_r as i32);
    let ar_bl = (inp.a_r as i32) * (inp.b_l as i32);
    let pr_bl = (inp.p_r as i32) * (inp.b_l as i32);
    let al_qr = (inp.a_l as i32) * (inp.q_r as i32);
    let pl_br = (inp.p_l as i32) * (inp.b_r as i32);
    let ar_ql = (inp.a_r as i32) * (inp.q_l as i32);
    let pl_bl = (inp.p_l as i32) * (inp.b_l as i32);
    let pr_br = (inp.p_r as i32) * (inp.b_r as i32);
    let ar_qr = (inp.a_r as i32) * (inp.q_r as i32);

    let range_wf = den_ok && pl_qr < pr_ql && al_br <= ar_bl;
    let range_disjoint = !range_wf || pr_bl <= al_qr || pl_br > ar_ql;
    let range_subset = range_wf && pl_bl >= al_qr && pr_br <= ar_qr;
    let range_straddle = range_wf && !range_disjoint && !range_subset;

    let hensel_unit_ok = (inp.hensel_odd_d & 1) == 1;
    let h_inv = ac_hensel_inv16(inp.hensel_odd_d);
    let x_exact = inp.hensel_rhs.wrapping_mul(h_inv);
    let hensel_eq_ok = hensel_unit_ok && inp.hensel_x_claimed == x_exact;

    let (zeck_val, zeck_non_adj) = ac_zeckendorf_decode(inp.zeck_bits);
    let zeck_ok = zeck_non_adj && zeck_val == inp.zeck_expected_val;

    let (u_btern, btern_short) = ac_btern8_decode(inp.btern_rails);

    let state: u8;
    if !inp.async_kill_n {
        ctx.async_kill_ok = false;
        ctx.kill_latched = true;
        ctx.q_open_reg = false;
        ctx.u_btern_reg = 0;
        ctx.cooldown_cnt = AC_COOLDOWN_STEPS;
        state = AC_GATE_KILL;
    } else if ctx.kill_latched || !ctx.async_kill_ok {
        ctx.q_open_reg = false;
        ctx.u_btern_reg = 0;
        ctx.kill_latched = true;
        if !ctx.async_kill_ok {
            ctx.async_kill_ok = true;
            ctx.cooldown_cnt = AC_COOLDOWN_STEPS;
            state = AC_GATE_KILL;
        } else if ctx.cooldown_cnt > 0 {
            ctx.cooldown_cnt -= 1;
            state = AC_GATE_KILL;
        } else if inp.l01_kill_reset && inp.witness_id != 0 {
            ctx.kill_latched = false;
            ctx.trap_latched = false;
            ctx.wal_head = wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, AC_GATE_HOLD, 0, 0);
            ctx.wal_count += 1;
            wal_appended = true;
            state = AC_GATE_HOLD;
        } else {
            state = AC_GATE_KILL;
        }
    } else {
        let eff_trap = if inp.l01_trap_clear && inp.witness_id != 0 {
            false
        } else {
            ctx.trap_latched
        };
        let anchor_ok = ((inp.s_anchor & 0xFF) as u8) == AC_GUARD_BYTE;
        let mask_frozen = inp.q_pass1 == inp.q_pass2;
        let nlk_ok = ac_nlk_involute(inp.y_cand, inp.q_pass1) == inp.s_anchor;

        let any_kill = !anchor_ok || !mask_frozen || !si_ok || range_disjoint || !hensel_unit_ok || btern_short;
        let any_trap = !any_kill && (!nlk_ok || !zeck_ok || !hensel_eq_ok || eff_trap);
        let any_hold = !any_kill && !any_trap && (range_straddle || !inp.mandate_granted || inp.witness_id == 0);

        let cand_v = if any_kill {
            AC_GATE_KILL
        } else if any_trap {
            AC_GATE_TRAP
        } else if any_hold {
            AC_GATE_HOLD
        } else {
            AC_GATE_OPEN
        };

        if cand_v == AC_GATE_KILL {
            ctx.kill_latched = true;
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            ctx.u_btern_reg = 0;
            ctx.cooldown_cnt = AC_COOLDOWN_STEPS;
            state = AC_GATE_KILL;
        } else if cand_v == AC_GATE_TRAP {
            if ctx.q_open_reg {
                ctx.cooldown_cnt = AC_COOLDOWN_STEPS;
            } else if ctx.cooldown_cnt > 0 {
                ctx.cooldown_cnt -= 1;
            }
            ctx.trap_latched = true;
            ctx.q_open_reg = false;
            ctx.u_btern_reg = 0;
            state = AC_GATE_TRAP;
        } else if ctx.cooldown_cnt > 0 {
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            ctx.u_btern_reg = 0;
            ctx.cooldown_cnt -= 1;
            state = AC_GATE_HOLD;
        } else if cand_v == AC_GATE_OPEN {
            ctx.trap_latched = false;
            ctx.q_open_reg = true;
            ctx.u_btern_reg = u_btern;
            ctx.wal_head = wal_advance(ctx.wal_head, inp.action_id, inp.witness_id, AC_GATE_OPEN, u_btern, h_inv);
            ctx.wal_count += 1;
            wal_appended = true;
            state = AC_GATE_OPEN;
        } else {
            if ctx.q_open_reg {
                ctx.cooldown_cnt = AC_COOLDOWN_STEPS;
            }
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            ctx.u_btern_reg = 0;
            state = AC_GATE_HOLD;
        }
    }

    let q_open = ctx.q_open_reg && ctx.async_kill_ok;
    let u_out = if q_open { ctx.u_btern_reg } else { 0 };
    let witness = if q_open && state == AC_GATE_OPEN {
        Some(CodexOpenWitness {
            u_btern: u_out,
            hensel_inv: h_inv,
            wal_head: ctx.wal_head,
        })
    } else {
        None
    };

    AcStepOut {
        state,
        hpis_vec: ctx.live_hpis_vec(),
        u_btern_out: u_out,
        hensel_inv: h_inv,
        zeck_decoded: zeck_val,
        si_ok,
        zeck_ok,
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
