#![no_std]
#![forbid(unsafe_code)]

pub const KND_GATE_KILL: u8 = 0x00;
pub const KND_GATE_HOLD: u8 = 0x55;
pub const KND_GATE_TRAP: u8 = 0x5A;
pub const KND_GATE_OPEN: u8 = 0xA5;
pub const KND_PRESENT_SBOX64: u64 = 0x2174_8FE3_DA09_B65C;
pub const KND_WAL_GENESIS: u32 = 0x811C_9DC5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct GameCand {
    pub u_local: i32,
    pub c_structure: i32,
    pub s_irreversible: i32,
    pub r_witness: i32,
    pub u_net: i64,
    pub action_id: u32,
    pub witness_id: u32,
    pub in_action_space: bool,
    pub medium_intact: bool,
    pub uncertainty_high: bool,
    pub arith_valid: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SluiceCtx {
    pub tau_open: i32,
    pub tau_kill: i32,
    pub wal_head: u32,
    pub wal_count: u32,
    pub async_kill_ok: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub q_open_reg: bool,
}

/* Unforgeable witness token minted ONLY on GATE_OPEN (0xA5) */
#[derive(Debug, PartialEq, Eq)]
pub struct NashOpenWitness {
    action_id: u32,
    wal_head: u32,
    verified_u_net: i64,
}

impl NashOpenWitness {
    pub fn action_id(&self) -> u32 { self.action_id }
    pub fn wal_head(&self) -> u32 { self.wal_head }
    pub fn verified_u_net(&self) -> i64 { self.verified_u_net }
}

#[derive(Debug, PartialEq, Eq)]
pub struct StepOut {
    pub verdict: u8,
    pub dk_vec: u8,
    pub q_open: bool,
    pub q_open_n: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub wal_appended: bool,
    pub verified_u_net: i64,
    pub wal_head: u32,
    pub wal_count: u32,
    pub open_witness: Option<NashOpenWitness>,
}

#[inline]
fn sbox4(nib: u16) -> u16 {
    ((KND_PRESENT_SBOX64 >> (((nib & 0x0F) as u32) << 2)) & 0x0F) as u16
}

#[inline]
fn sbox16(v: u16) -> u16 {
    (sbox4(v >> 12) << 12) | (sbox4(v >> 8) << 8) | (sbox4(v >> 4) << 4) | sbox4(v)
}

#[inline]
fn perm32(w: u32) -> u32 {
    let p = ((sbox16((w >> 16) as u16) as u32) << 16) | (sbox16((w & 0xFFFF) as u16) as u32);
    p ^ p.rotate_left(7) ^ p.rotate_left(19)
}

#[inline]
pub fn wal_advance(prev_head: u32, action_id: u32, witness_id: u32, tag_byte: u8, low24_net: u32) -> u32 {
    let w0 = prev_head ^ action_id ^ 0x9E37_79B9;
    let w1 = witness_id ^ (((tag_byte as u32) << 24) | (low24_net & 0x00FF_FFFF));
    perm32(w0) ^ perm32(w1).rotate_left(11)
}

impl SluiceCtx {
    pub const fn new(tau_open: i32, tau_kill: i32) -> Self {
        Self {
            tau_open,
            tau_kill,
            wal_head: KND_WAL_GENESIS,
            wal_count: 0,
            async_kill_ok: true,
            kill_latched: false,
            trap_latched: false,
            q_open_reg: false,
        }
    }

    #[inline]
    pub fn live_dk_vec(&self) -> u8 {
        let q = self.q_open_reg && self.async_kill_ok;
        let qn = !q;
        let kl = self.kill_latched || !self.async_kill_ok;
        ((kl as u8) << 2) | ((qn as u8) << 1) | (q as u8)
    }

    #[inline]
    pub fn async_kill_assert(&mut self) -> u8 {
        self.async_kill_ok = false;
        self.live_dk_vec()
    }
}

pub fn game_pre_evaluate(
    action_id: u32,
    in_action_space: bool,
    medium_intact: bool,
    witness_id: u32,
    uncertainty_high: bool,
    u_local: i32,
    c_structure: i32,
    s_irreversible: i32,
    r_witness: i32,
) -> GameCand {
    let arith_valid = c_structure >= 0 && s_irreversible >= 0 && r_witness >= 0;
    let u_net = (u_local as i64) - (c_structure as i64) - (s_irreversible as i64) - (r_witness as i64);
    GameCand {
        u_local,
        c_structure,
        s_irreversible,
        r_witness,
        u_net,
        action_id,
        witness_id,
        in_action_space,
        medium_intact,
        uncertainty_high,
        arith_valid,
    }
}

#[allow(clippy::too_many_arguments)]
pub fn sluice_tick(
    ctx: &mut SluiceCtx,
    async_kill_n: bool,
    l01_kill_reset: bool,
    l01_trap_clear: bool,
    symmetry_peer_equal: bool,
    pi_zero: bool,
    inject_rail_fault: bool,
    cand: &GameCand,
    current_u_net: i64,
    delta_k: i32,
) -> StepOut {
    let verified_u_net = (cand.u_local as i64)
        - (cand.c_structure as i64)
        - (cand.s_irreversible as i64)
        - (cand.r_witness as i64);
    let mut wal_appended = false;
    let mut open_witness = None;
    let verdict: u8;

    if !async_kill_n {
        ctx.async_kill_ok = false;
        ctx.kill_latched = true;
        ctx.q_open_reg = false;
        verdict = KND_GATE_KILL;
    } else if l01_kill_reset && cand.witness_id != 0 {
        ctx.async_kill_ok = true;
        ctx.kill_latched = false;
        ctx.trap_latched = false;
        ctx.q_open_reg = false;
        ctx.wal_head = wal_advance(ctx.wal_head, cand.action_id, cand.witness_id, KND_GATE_HOLD, 0x00FF_FFFF);
        ctx.wal_count = ctx.wal_count.wrapping_add(1);
        wal_appended = true;
        verdict = KND_GATE_HOLD;
    } else {
        let prior_kill = ctx.kill_latched || !ctx.async_kill_ok;
        let eff_trap = if l01_trap_clear && cand.witness_id != 0 && !prior_kill {
            false
        } else {
            ctx.trap_latched
        };
        let costs_ok = cand.c_structure >= 0 && cand.s_irreversible >= 0 && cand.r_witness >= 0;
        let tau_ok = ctx.tau_open > 0 && ctx.tau_kill > ctx.tau_open;
        let hard_kill = prior_kill
            || !symmetry_peer_equal
            || !tau_ok
            || !costs_ok
            || !cand.arith_valid
            || !cand.in_action_space
            || !cand.medium_intact
            || delta_k < 0
            || delta_k >= ctx.tau_kill;
        let tamper = !hard_kill && (verified_u_net != cand.u_net);

        let omega_v = if hard_kill {
            KND_GATE_KILL
        } else if tamper || eff_trap {
            KND_GATE_TRAP
        } else if cand.uncertainty_high
            || cand.witness_id == 0
            || delta_k >= ctx.tau_open
            || verified_u_net <= current_u_net
        {
            KND_GATE_HOLD
        } else {
            KND_GATE_OPEN
        };

        let d_cand = omega_v == KND_GATE_OPEN;
        let d_cand_n = if inject_rail_fault { d_cand } else { !d_cand };
        let rail_valid = d_cand != d_cand_n;

        if omega_v == KND_GATE_KILL || !rail_valid {
            ctx.kill_latched = true;
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            verdict = KND_GATE_KILL;
        } else if omega_v == KND_GATE_TRAP {
            ctx.kill_latched = false;
            ctx.trap_latched = true;
            ctx.q_open_reg = false;
            verdict = KND_GATE_TRAP;
        } else if d_cand && pi_zero {
            ctx.kill_latched = false;
            ctx.trap_latched = false;
            ctx.q_open_reg = true;
            let low24 = ((verified_u_net as u64) & 0x00FF_FFFF) as u32;
            ctx.wal_head = wal_advance(ctx.wal_head, cand.action_id, cand.witness_id, KND_GATE_OPEN, low24);
            ctx.wal_count = ctx.wal_count.wrapping_add(1);
            wal_appended = true;
            verdict = KND_GATE_OPEN;
            open_witness = Some(NashOpenWitness {
                action_id: cand.action_id,
                wal_head: ctx.wal_head,
                verified_u_net,
            });
        } else {
            ctx.kill_latched = false;
            ctx.trap_latched = eff_trap;
            ctx.q_open_reg = false;
            verdict = KND_GATE_HOLD;
        }
    }

    let q_open = ctx.q_open_reg && ctx.async_kill_ok;
    let q_open_n = !q_open;
    let kill_latched = ctx.kill_latched || !ctx.async_kill_ok;

    StepOut {
        verdict,
        dk_vec: ctx.live_dk_vec(),
        q_open,
        q_open_n,
        kill_latched,
        trap_latched: ctx.trap_latched,
        wal_appended,
        verified_u_net,
        wal_head: ctx.wal_head,
        wal_count: ctx.wal_count,
        open_witness,
    }
}
