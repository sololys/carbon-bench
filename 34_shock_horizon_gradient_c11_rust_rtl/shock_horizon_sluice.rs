#![no_std]
#![forbid(unsafe_code)]

//! CARBON 143 — shock_horizon_sluice.rs
//! #![no_std] Rust-tvilling for 3-trinns sjokkhorisont- og gradienteksplosjonssluse.

pub const SHOCK_GATE_KILL: u8 = 0x00;
pub const SHOCK_GATE_HOLD: u8 = 0x3C;
pub const SHOCK_GATE_TRAP: u8 = 0x5A;
pub const SHOCK_GATE_OPEN: u8 = 0xA5;

pub const SHOCK_RSN_BOOT_HOLD: u8 = 0x00;
pub const SHOCK_RSN_OPEN_CLEAR: u8 = 0x01;
pub const SHOCK_RSN_L01_CLEARED: u8 = 0x02;
pub const SHOCK_RSN_IDLE_HOLD: u8 = 0x03;
pub const SHOCK_RSN_DEAD_LINE: u8 = 0x04;
pub const SHOCK_RSN_BOOT_CAL_OK: u8 = 0x05;
pub const SHOCK_RSN_NO_WITNESS: u8 = 0x06;
pub const SHOCK_RSN_HORIZON_HOLD: u8 = 0x07;
pub const SHOCK_RSN_HORIZON_TRAP: u8 = 0x08;
pub const SHOCK_RSN_TICK_REPLAY: u8 = 0x09;
pub const SHOCK_RSN_TRAP_LATCHED: u8 = 0x0A;
pub const SHOCK_RSN_KILL_LATCHED: u8 = 0x0B;
pub const SHOCK_RSN_EXT_OR_STATE: u8 = 0x0C;
pub const SHOCK_RSN_CFG_OR_POISON: u8 = 0x0D;
pub const SHOCK_RSN_SHOCK_1BEAT: u8 = 0x0E;

pub const SHOCK_L01_MAGIC: u32 = 0x5348_4B35;
const POISON_BITS: u64 = 0x8000_0000_0000_0000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ShockHorizonIn {
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub l01_token: u32,
    pub eval_valid: bool,
    pub seq_tick: u32,
    pub c_prof: [i64; 4],
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ShockHorizonCfg {
    pub delta_x: i64,
    pub j_min: i64,
    pub c_min_active: i64,
    pub k_horizon: u8,
    pub comp_trap_limit: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ShockHorizonRegs {
    pub state_q: u8,
    pub reason_q: u8,
    pub kill_latched_q: bool,
    pub trap_latched_q: bool,
    pub boot_verified_q: bool,
    pub comp_streak_q: u8,
    pub commit_count_q: u16,
    pub last_tick_q: u32,
    pub l01_s1_q: bool,
    pub l01_s2_q: bool,
    pub l01_prev_q: bool,
}

impl ShockHorizonRegs {
    pub const fn por_init() -> Self {
        Self {
            state_q: SHOCK_GATE_HOLD,
            reason_q: SHOCK_RSN_BOOT_HOLD,
            kill_latched_q: false,
            trap_latched_q: false,
            boot_verified_q: false,
            comp_streak_q: 0,
            commit_count_q: 0,
            last_tick_q: 0,
            l01_s1_q: false,
            l01_s2_q: false,
            l01_prev_q: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ShockHorizonOut {
    pub state_out: u8,
    pub reason_out: u8,
    pub actuate_5v: bool,
    pub voltage_mv_out: u16,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub boot_verified: bool,
    pub comp_streak: u8,
    pub commit_count: u16,
}

#[inline]
fn state_valid(st: u8) -> bool {
    matches!(st, SHOCK_GATE_KILL | SHOCK_GATE_HOLD | SHOCK_GATE_TRAP | SHOCK_GATE_OPEN)
}

#[inline]
fn is_poison(v: i64) -> bool {
    (v as u64) == POISON_BITS
}

#[inline]
fn abs_nonpoison(v: i64) -> u64 {
    let u = v as u64;
    if v < 0 { 0u64.wrapping_sub(u) } else { u }
}

#[inline]
fn k_dc_exceeds_margin(dc: u64, k_h: u8, margin_cap: u64) -> bool {
    let kh = k_h as u64;
    let lo = (dc & 0xFFFF_FFFF) * kh;
    let hi = (dc >> 32) * kh + (lo >> 32);
    if (hi >> 32) != 0 {
        return true;
    }
    let prod64 = (hi << 32) | (lo & 0xFFFF_FFFF);
    prod64 > margin_cap
}

pub fn shock_horizon_step(
    r: &mut ShockHorizonRegs,
    inp: &ShockHorizonIn,
    cfg: &ShockHorizonCfg,
) -> ShockHorizonOut {
    let l01_rise = r.l01_s2_q && !r.l01_prev_q;
    let next_s1 = inp.l01_key_raw;
    let next_s2 = r.l01_s1_q;
    let next_prev = r.l01_s2_q;

    let corrupt = !state_valid(r.state_q);
    let cfg_poison =
        is_poison(cfg.delta_x) || is_poison(cfg.j_min) || is_poison(cfg.c_min_active);
    let cfg_bad = cfg_poison
        || cfg.delta_x <= 0
        || cfg.j_min < 1
        || cfg.j_min > cfg.delta_x
        || cfg.c_min_active <= 0
        || cfg.k_horizon == 0
        || cfg.comp_trap_limit == 0;

    let mut poison = false;
    let mut max_c_mag: u64 = 0;
    let mut i = 0;
    while i < 4 {
        if is_poison(inp.c_prof[i]) {
            poison = true;
        } else {
            let m = abs_nonpoison(inp.c_prof[i]);
            if m > max_c_mag {
                max_c_mag = m;
            }
        }
        i += 1;
    }

    let mut shock_1beat = false;
    let mut horizon_warn = false;
    if !cfg_bad && !poison {
        let dx_u = cfg.delta_x as u64;
        let margin_cap = dx_u - (cfg.j_min as u64);
        let mut g = 0;
        while g < 3 {
            if inp.c_prof[g] > inp.c_prof[g + 1] {
                let dc = (inp.c_prof[g] as u64).wrapping_sub(inp.c_prof[g + 1] as u64);
                if dc >= dx_u {
                    shock_1beat = true;
                } else if inp.eval_valid && k_dc_exceeds_margin(dc, cfg.k_horizon, margin_cap) {
                    horizon_warn = true;
                }
            }
            g += 1;
        }
    }

    let immediate_fault = inp.ext_kill_in || corrupt || cfg_bad || poison || shock_1beat;
    let tick_ok = inp.seq_tick > r.last_tick_q;
    let l01_auth = l01_rise && (inp.l01_token == SHOCK_L01_MAGIC) && tick_ok && !immediate_fault;

    if immediate_fault {
        r.kill_latched_q = true;
        r.state_q = SHOCK_GATE_KILL;
        r.reason_q = if inp.ext_kill_in || corrupt {
            SHOCK_RSN_EXT_OR_STATE
        } else if cfg_bad || poison {
            SHOCK_RSN_CFG_OR_POISON
        } else {
            SHOCK_RSN_SHOCK_1BEAT
        };
    } else if r.kill_latched_q || r.trap_latched_q {
        let was_kill = r.kill_latched_q;
        if l01_auth && !inp.eval_valid {
            r.kill_latched_q = false;
            r.trap_latched_q = false;
            r.boot_verified_q = false;
            r.comp_streak_q = 0;
            r.last_tick_q = inp.seq_tick;
            r.state_q = SHOCK_GATE_HOLD;
            r.reason_q = SHOCK_RSN_L01_CLEARED;
        } else {
            r.state_q = if was_kill { SHOCK_GATE_KILL } else { SHOCK_GATE_TRAP };
            r.reason_q = if was_kill { SHOCK_RSN_KILL_LATCHED } else { SHOCK_RSN_TRAP_LATCHED };
        }
    } else if !inp.eval_valid {
        r.state_q = SHOCK_GATE_HOLD;
        r.reason_q = SHOCK_RSN_IDLE_HOLD;
    } else if !tick_ok {
        r.trap_latched_q = true;
        r.state_q = SHOCK_GATE_TRAP;
        r.reason_q = SHOCK_RSN_TICK_REPLAY;
    } else if horizon_warn {
        let next_s = r.comp_streak_q.saturating_add(1);
        r.comp_streak_q = next_s;
        r.last_tick_q = inp.seq_tick;
        if next_s >= cfg.comp_trap_limit {
            r.trap_latched_q = true;
            r.state_q = SHOCK_GATE_TRAP;
            r.reason_q = SHOCK_RSN_HORIZON_TRAP;
        } else {
            r.state_q = SHOCK_GATE_HOLD;
            r.reason_q = SHOCK_RSN_HORIZON_HOLD;
        }
    } else if max_c_mag < (cfg.c_min_active as u64) {
        r.last_tick_q = inp.seq_tick;
        r.state_q = SHOCK_GATE_HOLD;
        r.reason_q = SHOCK_RSN_DEAD_LINE;
    } else {
        r.comp_streak_q = 0;
        r.last_tick_q = inp.seq_tick;
        if !r.boot_verified_q {
            r.boot_verified_q = true;
            r.state_q = SHOCK_GATE_HOLD;
            r.reason_q = SHOCK_RSN_BOOT_CAL_OK;
        } else if inp.wit_id == 0 || inp.cand_id == 0 || inp.wit_id == inp.cand_id {
            r.state_q = SHOCK_GATE_HOLD;
            r.reason_q = SHOCK_RSN_NO_WITNESS;
        } else {
            r.state_q = SHOCK_GATE_OPEN;
            r.reason_q = SHOCK_RSN_OPEN_CLEAR;
            r.commit_count_q = r.commit_count_q.saturating_add(1);
        }
    }

    r.l01_s1_q = next_s1;
    r.l01_s2_q = next_s2;
    r.l01_prev_q = next_prev;

    let is_kill_comb = immediate_fault || r.kill_latched_q || (r.state_q == SHOCK_GATE_KILL);
    let live_ok = (r.state_q == SHOCK_GATE_OPEN) && !is_kill_comb && state_valid(r.state_q);
    ShockHorizonOut {
        state_out: r.state_q,
        reason_out: r.reason_q,
        actuate_5v: live_ok,
        voltage_mv_out: if live_ok { 5000 } else { 0 },
        kill_latched: r.kill_latched_q,
        trap_latched: r.trap_latched_q,
        boot_verified: r.boot_verified_q,
        comp_streak: r.comp_streak_q,
        commit_count: r.commit_count_q,
    }
}
