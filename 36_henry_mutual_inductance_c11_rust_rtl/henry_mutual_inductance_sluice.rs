#![no_std]
#![forbid(unsafe_code)]

//! CARBON 145 — henry_mutual_inductance_sluice.rs
//! #![no_std] Rust-tvilling for Joseph Henry gjensidig-induktans- & metningssluse.

pub const HENRY_GATE_KILL: u8 = 0x00;
pub const HENRY_GATE_HOLD: u8 = 0x3C;
pub const HENRY_GATE_TRAP: u8 = 0x5A;
pub const HENRY_GATE_OPEN: u8 = 0xA5;

pub const HENRY_RSN_BOOT_HOLD: u8 = 0x00;
pub const HENRY_RSN_OPEN_COUPLED: u8 = 0x01;
pub const HENRY_RSN_L01_CLEARED: u8 = 0x02;
pub const HENRY_RSN_IDLE_HOLD: u8 = 0x03;
pub const HENRY_RSN_QUIET_DC_BLOCK: u8 = 0x04;
pub const HENRY_RSN_BOOT_CAL_OK: u8 = 0x05;
pub const HENRY_RSN_NO_WITNESS: u8 = 0x06;
pub const HENRY_RSN_KNEE_OR_ASYM_H: u8 = 0x07;
pub const HENRY_RSN_TAMPER_TRAP: u8 = 0x08;
pub const HENRY_RSN_TICK_REPLAY: u8 = 0x09;
pub const HENRY_RSN_TRAP_LATCHED: u8 = 0x0A;
pub const HENRY_RSN_KILL_LATCHED: u8 = 0x0B;
pub const HENRY_RSN_EXT_OR_STATE: u8 = 0x0C;
pub const HENRY_RSN_CFG_OR_POISON: u8 = 0x0D;
pub const HENRY_RSN_CORE_SAT_KILL: u8 = 0x0E;

pub const HENRY_L01_MAGIC: u32 = 0x4845_4E35;
const POISON_I32: u32 = 0x8000_0000;
const POISON_I64: u64 = 0x8000_0000_0000_0000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HenryBridgeIn {
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub l01_token: u32,
    pub eval_valid: bool,
    pub seq_tick: u32,
    pub i1_ma: i32,
    pub i2_ma: i32,
    pub di1_ma: i32,
    pub di2_ma: i32,
    pub dphi11_nwb: i32,
    pub dphi21_nwb: i32,
    pub dphi12_nwb: i32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HenryBridgeCfg {
    pub i_sat_max_ma: i32,
    pub i_bleed_max_ma: i32,
    pub di_min_ma: i32,
    pub l_kill_uh: i32,
    pub l_warn_uh: i32,
    pub m_min_uh: i32,
    pub tau_rec: i64,
    pub asym_trap_limit: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HenryBridgeRegs {
    pub state_q: u8,
    pub reason_q: u8,
    pub kill_latched_q: bool,
    pub trap_latched_q: bool,
    pub boot_verified_q: bool,
    pub asym_streak_q: u8,
    pub commit_count_q: u16,
    pub last_tick_q: u32,
    pub l01_s1_q: bool,
    pub l01_s2_q: bool,
    pub l01_prev_q: bool,
}

impl HenryBridgeRegs {
    pub const fn por_init() -> Self {
        Self {
            state_q: HENRY_GATE_HOLD,
            reason_q: HENRY_RSN_BOOT_HOLD,
            kill_latched_q: false,
            trap_latched_q: false,
            boot_verified_q: false,
            asym_streak_q: 0,
            commit_count_q: 0,
            last_tick_q: 0,
            l01_s1_q: false,
            l01_s2_q: false,
            l01_prev_q: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HenryBridgeOut {
    pub state_out: u8,
    pub reason_out: u8,
    pub actuate_5v: bool,
    pub voltage_mv_out: u16,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub boot_verified: bool,
    pub asym_streak: u8,
    pub commit_count: u16,
}

#[inline]
fn state_valid(st: u8) -> bool {
    matches!(st, HENRY_GATE_KILL | HENRY_GATE_HOLD | HENRY_GATE_TRAP | HENRY_GATE_OPEN)
}

#[inline]
fn is_poison_i32(v: i32) -> bool {
    (v as u32) == POISON_I32
}

#[inline]
fn abs_nonpoison_i32(v: i32) -> u32 {
    let u = v as u32;
    if v < 0 { 0u32.wrapping_sub(u) } else { u }
}

pub fn henry_bridge_step(
    r: &mut HenryBridgeRegs,
    inp: &HenryBridgeIn,
    cfg: &HenryBridgeCfg,
) -> HenryBridgeOut {
    let l01_rise = r.l01_s2_q && !r.l01_prev_q;
    let next_s1 = inp.l01_key_raw;
    let next_s2 = r.l01_s1_q;
    let next_prev = r.l01_s2_q;

    let corrupt = !state_valid(r.state_q);
    let cfg_poison = is_poison_i32(cfg.i_sat_max_ma)
        || is_poison_i32(cfg.i_bleed_max_ma)
        || is_poison_i32(cfg.di_min_ma)
        || is_poison_i32(cfg.l_kill_uh)
        || is_poison_i32(cfg.l_warn_uh)
        || is_poison_i32(cfg.m_min_uh)
        || (cfg.tau_rec as u64) == POISON_I64;

    let mut cfg_bad = cfg_poison
        || cfg.i_sat_max_ma <= 0
        || cfg.i_bleed_max_ma < 0
        || cfg.i_bleed_max_ma >= cfg.i_sat_max_ma
        || cfg.di_min_ma <= 0
        || cfg.l_kill_uh <= 0
        || cfg.l_warn_uh <= cfg.l_kill_uh
        || cfg.m_min_uh <= 0
        || cfg.tau_rec < 0
        || cfg.tau_rec == i64::MAX
        || cfg.asym_trap_limit == 0;
    if !cfg_bad {
        let mr = (cfg.m_min_uh as u32 as u64) * (cfg.di_min_ma as u32 as u64);
        let dmin = cfg.di_min_ma as u32 as u64;
        let arm_lo = (mr & 0xFFFF_FFFF) * dmin;
        let arm_hi = (mr >> 32) * dmin + (arm_lo >> 32);
        if (arm_hi >> 32) == 0 {
            let min_rec_arm = (arm_hi << 32) | (arm_lo & 0xFFFF_FFFF);
            if (cfg.tau_rec as u64) >= min_rec_arm {
                cfg_bad = true;
            }
        }
    }

    let in_poison = is_poison_i32(inp.i1_ma)
        || is_poison_i32(inp.i2_ma)
        || is_poison_i32(inp.di1_ma)
        || is_poison_i32(inp.di2_ma)
        || is_poison_i32(inp.dphi11_nwb)
        || is_poison_i32(inp.dphi21_nwb)
        || is_poison_i32(inp.dphi12_nwb);

    let abs_i1 = if !in_poison { abs_nonpoison_i32(inp.i1_ma) } else { 0 };
    let abs_i2 = if !in_poison { abs_nonpoison_i32(inp.i2_ma) } else { 0 };
    let abs_di1 = if !in_poison { abs_nonpoison_i32(inp.di1_ma) } else { 0 };
    let abs_di2 = if !in_poison { abs_nonpoison_i32(inp.di2_ma) } else { 0 };
    let abs_p11 = if !in_poison { abs_nonpoison_i32(inp.dphi11_nwb) } else { 0 };
    let abs_p21 = if !in_poison { abs_nonpoison_i32(inp.dphi21_nwb) } else { 0 };
    let abs_p12 = if !in_poison { abs_nonpoison_i32(inp.dphi12_nwb) } else { 0 };

    let coil_cooled = !in_poison
        && !cfg_bad
        && abs_i1 <= (cfg.i_bleed_max_ma as u32)
        && abs_i2 <= (cfg.i_bleed_max_ma as u32);
    let overcurrent = !cfg_bad
        && !in_poison
        && (abs_i1 > (cfg.i_sat_max_ma as u32) || abs_i2 > (cfg.i_sat_max_ma as u32));
    let dc_quiet = !cfg_bad
        && !in_poison
        && (abs_di1 < (cfg.di_min_ma as u32) || abs_di2 < (cfg.di_min_ma as u32));

    let mut sat_kill = false;
    let mut knee_or_asym = false;
    if !cfg_bad && !in_poison && !overcurrent && !dc_quiet {
        let sign_mismatch =
            (inp.di1_ma > 0 && inp.dphi11_nwb <= 0) || (inp.di1_ma < 0 && inp.dphi11_nwb >= 0);
        let kill_floor = (cfg.l_kill_uh as u32 as u64) * (abs_di1 as u64);
        let warn_floor = (cfg.l_warn_uh as u32 as u64) * (abs_di1 as u64);

        if sign_mismatch || (abs_p11 as u64) < kill_floor {
            sat_kill = true;
        } else if inp.eval_valid {
            let m_req_21 = (cfg.m_min_uh as u32 as u64) * (abs_di1 as u64);
            let m_req_12 = (cfg.m_min_uh as u32 as u64) * (abs_di2 as u64);
            let p21 = (inp.dphi21_nwb as i64) * (inp.di2_ma as i64);
            let p12 = (inp.dphi12_nwb as i64) * (inp.di1_ma as i64);
            let d_henry = p21 - p12;
            if (abs_p11 as u64) < warn_floor
                || (abs_p21 as u64) < m_req_21
                || (abs_p12 as u64) < m_req_12
                || d_henry > cfg.tau_rec
                || d_henry < -cfg.tau_rec
            {
                knee_or_asym = true;
            }
        }
    }

    let immediate_fault =
        inp.ext_kill_in || corrupt || cfg_bad || in_poison || overcurrent || sat_kill;
    let tick_ok = inp.seq_tick > r.last_tick_q;
    let l01_auth =
        l01_rise && (inp.l01_token == HENRY_L01_MAGIC) && tick_ok && coil_cooled && !immediate_fault;

    if immediate_fault {
        r.kill_latched_q = true;
        r.state_q = HENRY_GATE_KILL;
        r.reason_q = if inp.ext_kill_in || corrupt {
            HENRY_RSN_EXT_OR_STATE
        } else if cfg_bad || in_poison {
            HENRY_RSN_CFG_OR_POISON
        } else {
            HENRY_RSN_CORE_SAT_KILL
        };
    } else if r.kill_latched_q || r.trap_latched_q {
        let was_kill = r.kill_latched_q;
        if l01_auth && !inp.eval_valid {
            r.kill_latched_q = false;
            r.trap_latched_q = false;
            r.boot_verified_q = false;
            r.asym_streak_q = 0;
            r.last_tick_q = inp.seq_tick;
            r.state_q = HENRY_GATE_HOLD;
            r.reason_q = HENRY_RSN_L01_CLEARED;
        } else {
            r.state_q = if was_kill { HENRY_GATE_KILL } else { HENRY_GATE_TRAP };
            r.reason_q = if was_kill { HENRY_RSN_KILL_LATCHED } else { HENRY_RSN_TRAP_LATCHED };
        }
    } else if !inp.eval_valid {
        r.state_q = HENRY_GATE_HOLD;
        r.reason_q = HENRY_RSN_IDLE_HOLD;
    } else if !tick_ok {
        r.trap_latched_q = true;
        r.state_q = HENRY_GATE_TRAP;
        r.reason_q = HENRY_RSN_TICK_REPLAY;
    } else if dc_quiet {
        r.last_tick_q = inp.seq_tick;
        r.state_q = HENRY_GATE_HOLD;
        r.reason_q = HENRY_RSN_QUIET_DC_BLOCK;
    } else if knee_or_asym {
        let next_s = r.asym_streak_q.saturating_add(1);
        r.asym_streak_q = next_s;
        r.last_tick_q = inp.seq_tick;
        if next_s >= cfg.asym_trap_limit {
            r.trap_latched_q = true;
            r.state_q = HENRY_GATE_TRAP;
            r.reason_q = HENRY_RSN_TAMPER_TRAP;
        } else {
            r.state_q = HENRY_GATE_HOLD;
            r.reason_q = HENRY_RSN_KNEE_OR_ASYM_H;
        }
    } else {
        r.asym_streak_q = 0;
        r.last_tick_q = inp.seq_tick;
        if !r.boot_verified_q {
            r.boot_verified_q = true;
            r.state_q = HENRY_GATE_HOLD;
            r.reason_q = HENRY_RSN_BOOT_CAL_OK;
        } else if inp.wit_id == 0 || inp.cand_id == 0 || inp.wit_id == inp.cand_id {
            r.state_q = HENRY_GATE_HOLD;
            r.reason_q = HENRY_RSN_NO_WITNESS;
        } else {
            r.state_q = HENRY_GATE_OPEN;
            r.reason_q = HENRY_RSN_OPEN_COUPLED;
            r.commit_count_q = r.commit_count_q.saturating_add(1);
        }
    }

    r.l01_s1_q = next_s1;
    r.l01_s2_q = next_s2;
    r.l01_prev_q = next_prev;

    let is_kill_comb = immediate_fault || r.kill_latched_q || (r.state_q == HENRY_GATE_KILL);
    let live_ok = (r.state_q == HENRY_GATE_OPEN) && !is_kill_comb && state_valid(r.state_q);
    HenryBridgeOut {
        state_out: r.state_q,
        reason_out: r.reason_q,
        actuate_5v: live_ok,
        voltage_mv_out: if live_ok { 5000 } else { 0 },
        kill_latched: r.kill_latched_q,
        trap_latched: r.trap_latched_q,
        boot_verified: r.boot_verified_q,
        asym_streak: r.asym_streak_q,
        commit_count: r.commit_count_q,
    }
}
