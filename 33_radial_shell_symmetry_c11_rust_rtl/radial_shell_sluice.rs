#![no_std]
#![forbid(unsafe_code)]

//! CARBON 142 — radial_shell_sluice.rs
//! #![no_std] Rust-tvilling med bit-eksakt paritet (XOR == 0) mot C11 og RTL.

pub const SHELL_GATE_KILL: u8 = 0x00;
pub const SHELL_GATE_HOLD: u8 = 0x3C;
pub const SHELL_GATE_TRAP: u8 = 0x5A;
pub const SHELL_GATE_OPEN: u8 = 0xA5;

pub const SHELL_RSN_BOOT_HOLD: u8 = 0x00;
pub const SHELL_RSN_OPEN_VERIFIED: u8 = 0x01;
pub const SHELL_RSN_L01_CLEARED: u8 = 0x02;
pub const SHELL_RSN_IDLE_HOLD: u8 = 0x03;
pub const SHELL_RSN_DEAD_SENSOR: u8 = 0x04;
pub const SHELL_RSN_BOOT_CAL_OK: u8 = 0x05;
pub const SHELL_RSN_NO_WITNESS: u8 = 0x06;
pub const SHELL_RSN_ASYM_HOLD: u8 = 0x07;
pub const SHELL_RSN_ASYM_TRAP: u8 = 0x08;
pub const SHELL_RSN_TICK_REPLAY: u8 = 0x09;
pub const SHELL_RSN_TRAP_LATCHED: u8 = 0x0A;
pub const SHELL_RSN_KILL_LATCHED: u8 = 0x0B;
pub const SHELL_RSN_EXT_OR_CORRUPT: u8 = 0x0C;
pub const SHELL_RSN_CFG_OR_POISON: u8 = 0x0D;
pub const SHELL_RSN_FLOOR_OR_SCALE: u8 = 0x0E;

pub const SHELL_L01_MAGIC: u32 = 0x5241_4435;
const POISON_BITS: u64 = 0x8000_0000_0000_0000;
const MAX_I64_BITS: u64 = 0x7FFF_FFFF_FFFF_FFFF;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RadialShellIn {
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub l01_token: u32,
    pub eval_valid: bool,
    pub seq_tick: u32,
    pub xi: i64,
    pub f_pos: [i64; 3],
    pub f_neg: [i64; 3],
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RadialShellCfg {
    pub xi_min: i64,
    pub xi_max: i64,
    pub pi_tol: i64,
    pub f_min_active: i64,
    pub radial_shift_k: u8,
    pub asym_trap_limit: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RadialShellRegs {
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

impl RadialShellRegs {
    pub const fn por_init() -> Self {
        Self {
            state_q: SHELL_GATE_HOLD,
            reason_q: SHELL_RSN_BOOT_HOLD,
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
pub struct RadialShellOut {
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
    matches!(st, SHELL_GATE_KILL | SHELL_GATE_HOLD | SHELL_GATE_TRAP | SHELL_GATE_OPEN)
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
fn sum_within_tol(a: i64, b: i64, tol: i64) -> bool {
    let ua = a as u64;
    let ub = b as u64;
    let sum_lo = ua.wrapping_add(ub);
    let same_sign_ovf = ((ua ^ !ub) & (ua ^ sum_lo)) >> 63;
    if same_sign_ovf != 0 || sum_lo == POISON_BITS {
        return false;
    }
    let pi = sum_lo as i64;
    pi <= tol && pi >= -tol
}

pub fn radial_shell_step(
    r: &mut RadialShellRegs,
    inp: &RadialShellIn,
    cfg: &RadialShellCfg,
) -> RadialShellOut {
    let l01_rise = r.l01_s2_q && !r.l01_prev_q;
    let next_s1 = inp.l01_key_raw;
    let next_s2 = r.l01_s1_q;
    let next_prev = r.l01_s2_q;

    let corrupt_state = !state_valid(r.state_q);
    let cfg_poison = is_poison(cfg.xi_min)
        || is_poison(cfg.xi_max)
        || is_poison(cfg.pi_tol)
        || is_poison(cfg.f_min_active);
    let cfg_bad = cfg_poison
        || cfg.xi_min <= 0
        || cfg.xi_max < cfg.xi_min
        || cfg.pi_tol < 0
        || cfg.f_min_active <= 0
        || cfg.pi_tol >= cfg.f_min_active
        || cfg.radial_shift_k > 31
        || cfg.asym_trap_limit == 0;

    let mut poison_hit = is_poison(inp.xi);
    let mut j = 0;
    while j < 3 {
        if is_poison(inp.f_pos[j]) || is_poison(inp.f_neg[j]) {
            poison_hit = true;
        }
        j += 1;
    }

    let shift_bits: u32 = if cfg.radial_shift_k <= 31 {
        (cfg.radial_shift_k as u32) * 2
    } else {
        0
    };
    let scale_cap = MAX_I64_BITS >> shift_bits;
    let mut scale_ovf = false;
    let mut f_pos_scaled = [0i64; 3];
    let mut max_mag: u64 = 0;

    if !poison_hit && !cfg_bad {
        let mut k = 0;
        while k < 3 {
            let mag_p = abs_nonpoison(inp.f_pos[k]);
            let mag_n = abs_nonpoison(inp.f_neg[k]);
            if mag_p > scale_cap {
                scale_ovf = true;
            } else {
                let shifted_u = (inp.f_pos[k] as u64) << shift_bits;
                f_pos_scaled[k] = shifted_u as i64;
                let mag_ps = mag_p << shift_bits;
                if mag_ps > max_mag {
                    max_mag = mag_ps;
                }
            }
            if mag_n > max_mag {
                max_mag = mag_n;
            }
            k += 1;
        }
    }

    let floor_fail =
        !cfg_bad && !poison_hit && (inp.xi < cfg.xi_min || inp.xi > cfg.xi_max || scale_ovf);
    let immediate_fault = inp.ext_kill_in || corrupt_state || cfg_bad || poison_hit || floor_fail;

    let mut sym_fail = false;
    if inp.eval_valid && !immediate_fault {
        let mut m = 0;
        while m < 3 {
            if !sum_within_tol(f_pos_scaled[m], inp.f_neg[m], cfg.pi_tol) {
                sym_fail = true;
            }
            m += 1;
        }
    }

    let tick_ok = inp.seq_tick > r.last_tick_q;
    let l01_auth = l01_rise && (inp.l01_token == SHELL_L01_MAGIC) && tick_ok && !immediate_fault;

    if immediate_fault {
        r.kill_latched_q = true;
        r.state_q = SHELL_GATE_KILL;
        if inp.ext_kill_in || corrupt_state {
            r.reason_q = SHELL_RSN_EXT_OR_CORRUPT;
        } else if cfg_bad || poison_hit {
            r.reason_q = SHELL_RSN_CFG_OR_POISON;
        } else {
            r.reason_q = SHELL_RSN_FLOOR_OR_SCALE;
        }
    } else if r.kill_latched_q || r.trap_latched_q {
        let was_kill = r.kill_latched_q;
        if l01_auth && !inp.eval_valid {
            r.kill_latched_q = false;
            r.trap_latched_q = false;
            r.boot_verified_q = false;
            r.asym_streak_q = 0;
            r.last_tick_q = inp.seq_tick;
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_L01_CLEARED;
        } else {
            r.state_q = if was_kill { SHELL_GATE_KILL } else { SHELL_GATE_TRAP };
            r.reason_q = if was_kill { SHELL_RSN_KILL_LATCHED } else { SHELL_RSN_TRAP_LATCHED };
        }
    } else if !inp.eval_valid {
        r.state_q = SHELL_GATE_HOLD;
        r.reason_q = SHELL_RSN_IDLE_HOLD;
    } else if !tick_ok {
        r.trap_latched_q = true;
        r.state_q = SHELL_GATE_TRAP;
        r.reason_q = SHELL_RSN_TICK_REPLAY;
    } else if sym_fail {
        let next_s = r.asym_streak_q.saturating_add(1);
        r.asym_streak_q = next_s;
        r.last_tick_q = inp.seq_tick;
        if next_s >= cfg.asym_trap_limit {
            r.trap_latched_q = true;
            r.state_q = SHELL_GATE_TRAP;
            r.reason_q = SHELL_RSN_ASYM_TRAP;
        } else {
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_ASYM_HOLD;
        }
    } else if max_mag < (cfg.f_min_active as u64) {
        r.last_tick_q = inp.seq_tick;
        r.state_q = SHELL_GATE_HOLD;
        r.reason_q = SHELL_RSN_DEAD_SENSOR;
    } else {
        r.asym_streak_q = 0;
        r.last_tick_q = inp.seq_tick;
        if !r.boot_verified_q {
            r.boot_verified_q = true;
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_BOOT_CAL_OK;
        } else if inp.wit_id == 0 || inp.cand_id == 0 || inp.wit_id == inp.cand_id {
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_NO_WITNESS;
        } else {
            r.state_q = SHELL_GATE_OPEN;
            r.reason_q = SHELL_RSN_OPEN_VERIFIED;
            r.commit_count_q = r.commit_count_q.saturating_add(1);
        }
    }

    r.l01_s1_q = next_s1;
    r.l01_s2_q = next_s2;
    r.l01_prev_q = next_prev;

    let is_kill_comb = immediate_fault || r.kill_latched_q || (r.state_q == SHELL_GATE_KILL);
    let live_ok = (r.state_q == SHELL_GATE_OPEN) && !is_kill_comb && state_valid(r.state_q);
    RadialShellOut {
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
