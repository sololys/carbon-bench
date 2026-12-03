#![no_std]
#![forbid(unsafe_code)]

//! CARBON 142 — radial_lifo_sluice.rs
//! #![no_std] Rust-tvilling for 1-kanals LIFO + 4-slags klokke-som-koordinat fasespeil.

pub const LIFO_MAX_SHELLS: usize = 24;

pub const LIFO_OP_IDLE: u8 = 0;
pub const LIFO_OP_PUSH_IN: u8 = 1;
pub const LIFO_OP_HINGE: u8 = 2;
pub const LIFO_OP_POP_OUT: u8 = 3;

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
pub const SHELL_RSN_ASYM_TRAP: u8 = 0x08;
pub const SHELL_RSN_TICK_REPLAY: u8 = 0x09;
pub const SHELL_RSN_TRAP_LATCHED: u8 = 0x0A;
pub const SHELL_RSN_KILL_LATCHED: u8 = 0x0B;
pub const SHELL_RSN_EXT_OR_CORRUPT: u8 = 0x0C;
pub const SHELL_RSN_CFG_OR_POISON: u8 = 0x0D;
pub const SHELL_RSN_FLOOR_OR_SCALE: u8 = 0x0E;

pub const SHELL_L01_MAGIC: u32 = 0x5241_4435;
const POISON_BITS: u64 = 0x8000_0000_0000_0000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RadialLifoIn {
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub l01_token: u32,
    pub op_mode: u8,
    pub phase_tag_in: u8,
    pub seq_tick: u32,
    pub theta_sample: i64,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RadialLifoCfg {
    pub c0_bound: i64,
    pub pi_tol: i64,
    pub f_min_peak: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RadialLifoRegs {
    pub stack_mem: [i64; LIFO_MAX_SHELLS],
    pub sp_q: u8,
    pub hinge_depth_q: u8,
    pub hinge_locked_q: bool,
    pub peak_seen_q: bool,
    pub phase_expect_q: u8,
    pub state_q: u8,
    pub reason_q: u8,
    pub kill_latched_q: bool,
    pub trap_latched_q: bool,
    pub boot_verified_q: bool,
    pub commit_count_q: u16,
    pub last_tick_q: u32,
    pub l01_s1_q: bool,
    pub l01_s2_q: bool,
    pub l01_prev_q: bool,
}

impl RadialLifoRegs {
    pub const fn por_init() -> Self {
        Self {
            stack_mem: [0i64; LIFO_MAX_SHELLS],
            sp_q: 0,
            hinge_depth_q: 0,
            hinge_locked_q: false,
            peak_seen_q: false,
            phase_expect_q: 0,
            state_q: SHELL_GATE_HOLD,
            reason_q: SHELL_RSN_BOOT_HOLD,
            kill_latched_q: false,
            trap_latched_q: false,
            boot_verified_q: false,
            commit_count_q: 0,
            last_tick_q: 0,
            l01_s1_q: false,
            l01_s2_q: false,
            l01_prev_q: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RadialLifoOut {
    pub state_out: u8,
    pub reason_out: u8,
    pub actuate_5v: bool,
    pub voltage_mv_out: u16,
    pub sp_out: u8,
    pub kill_latched: bool,
    pub trap_latched: bool,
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
fn shift_safe(v: i64, j_shell: u8) -> Option<i64> {
    if is_poison(v) || j_shell == 0 || j_shell > 31 {
        return None;
    }
    let s = (j_shell as u32) * 2;
    let uv = v as u64;
    let sh_u = uv << s;
    if sh_u == POISON_BITS {
        return None;
    }
    let sign_fill = if (sh_u >> 63) != 0 { !0u64 << (64 - s) } else { 0u64 };
    let roundtrip_u = (sh_u >> s) | sign_fill;
    if roundtrip_u != uv {
        return None;
    }
    Some(sh_u as i64)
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

pub fn radial_lifo_step(
    r: &mut RadialLifoRegs,
    inp: &RadialLifoIn,
    cfg: &RadialLifoCfg,
) -> RadialLifoOut {
    let l01_rise = r.l01_s2_q && !r.l01_prev_q;
    let next_s1 = inp.l01_key_raw;
    let next_s2 = r.l01_s1_q;
    let next_prev = r.l01_s2_q;

    let active_op = inp.op_mode != LIFO_OP_IDLE;
    let corrupt = !state_valid(r.state_q) || inp.op_mode > LIFO_OP_POP_OUT;
    let cfg_poison =
        is_poison(cfg.c0_bound) || is_poison(cfg.pi_tol) || is_poison(cfg.f_min_peak);
    let cfg_bad = cfg_poison
        || cfg.c0_bound <= 0
        || cfg.pi_tol < 0
        || cfg.f_min_peak <= 0
        || cfg.pi_tol >= cfg.f_min_peak;
    let poison = is_poison(inp.theta_sample);

    let sample_mag = if !poison { abs_nonpoison(inp.theta_sample) } else { 0 };
    let bound_exceed = !cfg_bad && !poison && sample_mag > (cfg.c0_bound as u64);
    let stack_ovf = inp.op_mode == LIFO_OP_PUSH_IN && (r.sp_q as usize) >= LIFO_MAX_SHELLS;

    let j_shell: u8 = if r.hinge_depth_q >= r.sp_q && r.sp_q > 0 {
        (r.hinge_depth_q - r.sp_q) + 1
    } else {
        1
    };
    let mut theta_ut_shifted: i64 = 0;
    let mut pop_shift_ovf = false;
    if inp.op_mode == LIFO_OP_POP_OUT && r.hinge_locked_q && r.sp_q > 0 && !poison && !cfg_bad {
        match shift_safe(inp.theta_sample, j_shell) {
            Some(sh) if abs_nonpoison(sh) <= (cfg.c0_bound as u64) => theta_ut_shifted = sh,
            _ => pop_shift_ovf = true,
        }
    }

    let immediate_fault = inp.ext_kill_in
        || corrupt
        || cfg_bad
        || poison
        || bound_exceed
        || stack_ovf
        || pop_shift_ovf;
    let tick_ok = inp.seq_tick > r.last_tick_q;
    let l01_auth = l01_rise && (inp.l01_token == SHELL_L01_MAGIC) && tick_ok && !immediate_fault;

    if immediate_fault {
        r.kill_latched_q = true;
        r.state_q = SHELL_GATE_KILL;
        r.reason_q = if inp.ext_kill_in || corrupt {
            SHELL_RSN_EXT_OR_CORRUPT
        } else if cfg_bad || poison {
            SHELL_RSN_CFG_OR_POISON
        } else {
            SHELL_RSN_FLOOR_OR_SCALE
        };
    } else if r.kill_latched_q || r.trap_latched_q {
        let was_kill = r.kill_latched_q;
        if l01_auth && !active_op {
            r.kill_latched_q = false;
            r.trap_latched_q = false;
            r.boot_verified_q = false;
            r.sp_q = 0;
            r.hinge_depth_q = 0;
            r.hinge_locked_q = false;
            r.peak_seen_q = false;
            r.phase_expect_q = 0;
            r.last_tick_q = inp.seq_tick;
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_L01_CLEARED;
        } else {
            r.state_q = if was_kill { SHELL_GATE_KILL } else { SHELL_GATE_TRAP };
            r.reason_q = if was_kill { SHELL_RSN_KILL_LATCHED } else { SHELL_RSN_TRAP_LATCHED };
        }
    } else if !active_op {
        if r.sp_q != 0 || r.hinge_locked_q {
            r.sp_q = 0;
            r.hinge_depth_q = 0;
            r.hinge_locked_q = false;
            r.peak_seen_q = false;
            r.phase_expect_q = 0;
            r.trap_latched_q = true;
            r.state_q = SHELL_GATE_TRAP;
            r.reason_q = SHELL_RSN_ASYM_TRAP;
        } else {
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_IDLE_HOLD;
        }
    } else if !tick_ok || ((inp.phase_tag_in & 3) != (r.phase_expect_q & 3)) {
        r.trap_latched_q = true;
        r.state_q = SHELL_GATE_TRAP;
        r.reason_q = SHELL_RSN_TICK_REPLAY;
    } else if inp.op_mode == LIFO_OP_PUSH_IN {
        let even_node_bad = ((inp.phase_tag_in & 1) == 0) && sample_mag > (cfg.pi_tol as u64);
        if r.hinge_locked_q || even_node_bad {
            r.trap_latched_q = true;
            r.state_q = SHELL_GATE_TRAP;
            r.reason_q = SHELL_RSN_ASYM_TRAP;
        } else {
            r.stack_mem[r.sp_q as usize] = inp.theta_sample;
            r.sp_q += 1;
            r.phase_expect_q = (r.phase_expect_q + 1) & 3;
            r.last_tick_q = inp.seq_tick;
            if sample_mag >= (cfg.f_min_peak as u64) {
                r.peak_seen_q = true;
            }
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_IDLE_HOLD;
        }
    } else if inp.op_mode == LIFO_OP_HINGE {
        if r.sp_q == 0 || r.hinge_locked_q || sample_mag > (cfg.pi_tol as u64) {
            r.trap_latched_q = true;
            r.state_q = SHELL_GATE_TRAP;
            r.reason_q = SHELL_RSN_ASYM_TRAP;
        } else {
            r.hinge_locked_q = true;
            r.hinge_depth_q = r.sp_q;
            r.phase_expect_q = (r.phase_expect_q + 1) & 3;
            r.last_tick_q = inp.seq_tick;
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_IDLE_HOLD;
        }
    } else if !r.hinge_locked_q || r.sp_q == 0 {
        r.trap_latched_q = true;
        r.state_q = SHELL_GATE_TRAP;
        r.reason_q = SHELL_RSN_ASYM_TRAP;
    } else {
        let top_idx = r.sp_q - 1;
        let theta_inn = r.stack_mem[top_idx as usize];
        r.sp_q = top_idx;
        r.phase_expect_q = (r.phase_expect_q + 1) & 3;
        r.last_tick_q = inp.seq_tick;

        if !sum_within_tol(theta_ut_shifted, theta_inn, cfg.pi_tol) {
            r.trap_latched_q = true;
            r.state_q = SHELL_GATE_TRAP;
            r.reason_q = SHELL_RSN_ASYM_TRAP;
        } else if top_idx > 0 {
            r.state_q = SHELL_GATE_HOLD;
            r.reason_q = SHELL_RSN_IDLE_HOLD;
        } else {
            let had_peak = r.peak_seen_q;
            r.hinge_locked_q = false;
            r.hinge_depth_q = 0;
            r.peak_seen_q = false;
            r.phase_expect_q = 0;
            finalize_lifo_round(r, inp, had_peak);
        }
    }

    r.l01_s1_q = next_s1;
    r.l01_s2_q = next_s2;
    r.l01_prev_q = next_prev;

    let is_kill_comb = immediate_fault || r.kill_latched_q || (r.state_q == SHELL_GATE_KILL);
    let live_ok = (r.state_q == SHELL_GATE_OPEN) && !is_kill_comb && state_valid(r.state_q);
    RadialLifoOut {
        state_out: r.state_q,
        reason_out: r.reason_q,
        actuate_5v: live_ok,
        voltage_mv_out: if live_ok { 5000 } else { 0 },
        sp_out: r.sp_q,
        kill_latched: r.kill_latched_q,
        trap_latched: r.trap_latched_q,
        commit_count: r.commit_count_q,
    }
}

#[inline]
fn finalize_lifo_round(r: &mut RadialLifoRegs, inp: &RadialLifoIn, had_peak: bool) {
    if !had_peak {
        r.state_q = SHELL_GATE_HOLD;
        r.reason_q = SHELL_RSN_DEAD_SENSOR;
    } else if !r.boot_verified_q {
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
