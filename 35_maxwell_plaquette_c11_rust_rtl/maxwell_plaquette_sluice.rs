#![no_std]
#![forbid(unsafe_code)]

//! CARBON 144 — maxwell_plaquette_sluice.rs
//! #![no_std] Rust-tvilling for divisjonsfri Maxwell-rute (32 -> 33 -> 64 -> 65 bit).

pub const MAXW_GATE_KILL: u8 = 0x00;
pub const MAXW_GATE_HOLD: u8 = 0x3C;
pub const MAXW_GATE_TRAP: u8 = 0x5A;
pub const MAXW_GATE_OPEN: u8 = 0xA5;

pub const MAXW_RSN_BOOT_HOLD: u8 = 0x00;
pub const MAXW_RSN_OPEN_EXACT: u8 = 0x01;
pub const MAXW_RSN_L01_CLEARED: u8 = 0x02;
pub const MAXW_RSN_IDLE_HOLD: u8 = 0x03;
pub const MAXW_RSN_DEAD_FIELD: u8 = 0x04;
pub const MAXW_RSN_BOOT_CAL_OK: u8 = 0x05;
pub const MAXW_RSN_NO_WITNESS: u8 = 0x06;
pub const MAXW_RSN_CURL_HOLD: u8 = 0x07;
pub const MAXW_RSN_VORTEX_TRAP: u8 = 0x08;
pub const MAXW_RSN_TICK_REPLAY: u8 = 0x09;
pub const MAXW_RSN_TRAP_LATCHED: u8 = 0x0A;
pub const MAXW_RSN_KILL_LATCHED: u8 = 0x0B;
pub const MAXW_RSN_EXT_OR_STATE: u8 = 0x0C;
pub const MAXW_RSN_CFG_OR_POISON: u8 = 0x0D;
pub const MAXW_RSN_ZERO_AREA: u8 = 0x0E;

pub const MAXW_L01_MAGIC: u32 = 0x4D41_5835;
const POISON_I32: u32 = 0x8000_0000;
const POISON_I64: u64 = 0x8000_0000_0000_0000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MaxwellPlaquetteIn {
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub l01_token: u32,
    pub eval_valid: bool,
    pub seq_tick: u32,
    pub x1: i32,
    pub x2: i32,
    pub y1: i32,
    pub y2: i32,
    pub dx: i32,
    pub dy: i32,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MaxwellPlaquetteCfg {
    pub dx_min: i32,
    pub dy_min: i32,
    pub f_min_active: i32,
    pub tau_int: i64,
    pub curl_trap_limit: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MaxwellPlaquetteRegs {
    pub state_q: u8,
    pub reason_q: u8,
    pub kill_latched_q: bool,
    pub trap_latched_q: bool,
    pub boot_verified_q: bool,
    pub curl_streak_q: u8,
    pub commit_count_q: u16,
    pub last_tick_q: u32,
    pub l01_s1_q: bool,
    pub l01_s2_q: bool,
    pub l01_prev_q: bool,
}

impl MaxwellPlaquetteRegs {
    pub const fn por_init() -> Self {
        Self {
            state_q: MAXW_GATE_HOLD,
            reason_q: MAXW_RSN_BOOT_HOLD,
            kill_latched_q: false,
            trap_latched_q: false,
            boot_verified_q: false,
            curl_streak_q: 0,
            commit_count_q: 0,
            last_tick_q: 0,
            l01_s1_q: false,
            l01_s2_q: false,
            l01_prev_q: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MaxwellPlaquetteOut {
    pub state_out: u8,
    pub reason_out: u8,
    pub actuate_5v: bool,
    pub voltage_mv_out: u16,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub boot_verified: bool,
    pub curl_streak: u8,
    pub commit_count: u16,
}

#[inline]
fn state_valid(st: u8) -> bool {
    matches!(st, MAXW_GATE_KILL | MAXW_GATE_HOLD | MAXW_GATE_TRAP | MAXW_GATE_OPEN)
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

#[inline]
fn curl_within_tau(px: i64, py: i64, tau_int: i64) -> bool {
    let ua = px as u64;
    let ub = (-py) as u64;
    let diff_lo = ua.wrapping_add(ub);
    let same_sign_ovf = ((ua ^ !ub) & (ua ^ diff_lo)) >> 63;
    if same_sign_ovf != 0 || diff_lo == POISON_I64 {
        return false;
    }
    let d_maxwell = diff_lo as i64;
    d_maxwell <= tau_int && d_maxwell >= -tau_int
}

pub fn maxwell_plaquette_step(
    r: &mut MaxwellPlaquetteRegs,
    inp: &MaxwellPlaquetteIn,
    cfg: &MaxwellPlaquetteCfg,
) -> MaxwellPlaquetteOut {
    let l01_rise = r.l01_s2_q && !r.l01_prev_q;
    let next_s1 = inp.l01_key_raw;
    let next_s2 = r.l01_s1_q;
    let next_prev = r.l01_s2_q;

    let corrupt = !state_valid(r.state_q);
    let cfg_poison = is_poison_i32(cfg.dx_min)
        || is_poison_i32(cfg.dy_min)
        || is_poison_i32(cfg.f_min_active)
        || (cfg.tau_int as u64) == POISON_I64;

    let mut cfg_bad = cfg_poison
        || cfg.dx_min <= 0
        || cfg.dy_min <= 0
        || cfg.f_min_active <= 0
        || cfg.tau_int < 0
        || cfg.curl_trap_limit == 0;
    if !cfg_bad {
        let min_arm_x = (cfg.f_min_active as i64) * (cfg.dx_min as i64);
        let min_arm_y = (cfg.f_min_active as i64) * (cfg.dy_min as i64);
        if cfg.tau_int >= min_arm_x || cfg.tau_int >= min_arm_y {
            cfg_bad = true;
        }
    }

    let poison = is_poison_i32(inp.x1)
        || is_poison_i32(inp.x2)
        || is_poison_i32(inp.y1)
        || is_poison_i32(inp.y2)
        || is_poison_i32(inp.dx)
        || is_poison_i32(inp.dy);
    let area_fail = !cfg_bad && !poison && (inp.dx < cfg.dx_min || inp.dy < cfg.dy_min);

    let mut max_f: u32 = 0;
    let mut curl_fail = false;
    if inp.eval_valid && !cfg_bad && !poison && !area_fail {
        for v in [inp.x1, inp.x2, inp.y1, inp.y2] {
            let m = abs_nonpoison_i32(v);
            if m > max_f {
                max_f = m;
            }
        }
        let delta_x_f = (inp.x2 as i64) - (inp.x1 as i64);
        let delta_y_f = (inp.y2 as i64) - (inp.y1 as i64);
        let prod_x = delta_x_f * (inp.dx as i64);
        let prod_y = delta_y_f * (inp.dy as i64);
        if !curl_within_tau(prod_x, prod_y, cfg.tau_int) {
            curl_fail = true;
        }
    }

    let immediate_fault = inp.ext_kill_in || corrupt || cfg_bad || poison || area_fail;
    let tick_ok = inp.seq_tick > r.last_tick_q;
    let l01_auth = l01_rise && (inp.l01_token == MAXW_L01_MAGIC) && tick_ok && !immediate_fault;

    if immediate_fault {
        r.kill_latched_q = true;
        r.state_q = MAXW_GATE_KILL;
        r.reason_q = if inp.ext_kill_in || corrupt {
            MAXW_RSN_EXT_OR_STATE
        } else if cfg_bad || poison {
            MAXW_RSN_CFG_OR_POISON
        } else {
            MAXW_RSN_ZERO_AREA
        };
    } else if r.kill_latched_q || r.trap_latched_q {
        let was_kill = r.kill_latched_q;
        if l01_auth && !inp.eval_valid {
            r.kill_latched_q = false;
            r.trap_latched_q = false;
            r.boot_verified_q = false;
            r.curl_streak_q = 0;
            r.last_tick_q = inp.seq_tick;
            r.state_q = MAXW_GATE_HOLD;
            r.reason_q = MAXW_RSN_L01_CLEARED;
        } else {
            r.state_q = if was_kill { MAXW_GATE_KILL } else { MAXW_GATE_TRAP };
            r.reason_q = if was_kill { MAXW_RSN_KILL_LATCHED } else { MAXW_RSN_TRAP_LATCHED };
        }
    } else if !inp.eval_valid {
        r.state_q = MAXW_GATE_HOLD;
        r.reason_q = MAXW_RSN_IDLE_HOLD;
    } else if !tick_ok {
        r.trap_latched_q = true;
        r.state_q = MAXW_GATE_TRAP;
        r.reason_q = MAXW_RSN_TICK_REPLAY;
    } else if curl_fail {
        let next_s = r.curl_streak_q.saturating_add(1);
        r.curl_streak_q = next_s;
        r.last_tick_q = inp.seq_tick;
        if next_s >= cfg.curl_trap_limit {
            r.trap_latched_q = true;
            r.state_q = MAXW_GATE_TRAP;
            r.reason_q = MAXW_RSN_VORTEX_TRAP;
        } else {
            r.state_q = MAXW_GATE_HOLD;
            r.reason_q = MAXW_RSN_CURL_HOLD;
        }
    } else if max_f < (cfg.f_min_active as u32) {
        r.last_tick_q = inp.seq_tick;
        r.state_q = MAXW_GATE_HOLD;
        r.reason_q = MAXW_RSN_DEAD_FIELD;
    } else {
        r.curl_streak_q = 0;
        r.last_tick_q = inp.seq_tick;
        if !r.boot_verified_q {
            r.boot_verified_q = true;
            r.state_q = MAXW_GATE_HOLD;
            r.reason_q = MAXW_RSN_BOOT_CAL_OK;
        } else if inp.wit_id == 0 || inp.cand_id == 0 || inp.wit_id == inp.cand_id {
            r.state_q = MAXW_GATE_HOLD;
            r.reason_q = MAXW_RSN_NO_WITNESS;
        } else {
            r.state_q = MAXW_GATE_OPEN;
            r.reason_q = MAXW_RSN_OPEN_EXACT;
            r.commit_count_q = r.commit_count_q.saturating_add(1);
        }
    }

    r.l01_s1_q = next_s1;
    r.l01_s2_q = next_s2;
    r.l01_prev_q = next_prev;

    let is_kill_comb = immediate_fault || r.kill_latched_q || (r.state_q == MAXW_GATE_KILL);
    let live_ok = (r.state_q == MAXW_GATE_OPEN) && !is_kill_comb && state_valid(r.state_q);
    MaxwellPlaquetteOut {
        state_out: r.state_q,
        reason_out: r.reason_q,
        actuate_5v: live_ok,
        voltage_mv_out: if live_ok { 5000 } else { 0 },
        kill_latched: r.kill_latched_q,
        trap_latched: r.trap_latched_q,
        boot_verified: r.boot_verified_q,
        curl_streak: r.curl_streak_q,
        commit_count: r.commit_count_q,
    }
}
