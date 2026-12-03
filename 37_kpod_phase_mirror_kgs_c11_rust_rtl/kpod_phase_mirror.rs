#![no_std]
#![forbid(unsafe_code)]

//! CARBON 146 — kpod_phase_mirror.rs
//! #![no_std] Rust-tvilling for 2D involutivt fasespeil R(p, e) = (p, -e) & KGS-1..4.

pub const KPOD_GATE_KILL: u8 = 0x00;
pub const KPOD_GATE_HOLD: u8 = 0x3C;
pub const KPOD_GATE_TRAP: u8 = 0x5A;
pub const KPOD_GATE_OPEN: u8 = 0xA5;

pub const KGS_DIR_NONE: u8 = 0x00;
pub const KGS_DIR_1_NHC: u8 = 0x01;
pub const KGS_DIR_2_OME: u8 = 0x02;
pub const KGS_DIR_3_CF3: u8 = 0x03;
pub const KGS_DIR_4_PHOS: u8 = 0x04;

pub const KPOD_RSN_BOOT_HOLD: u8 = 0x00;
pub const KPOD_RSN_OPEN_LOCKED: u8 = 0x01;
pub const KPOD_RSN_L01_CLEARED: u8 = 0x02;
pub const KPOD_RSN_IDLE_HOLD: u8 = 0x03;
pub const KPOD_RSN_BOOT_CAL_OK: u8 = 0x05;
pub const KPOD_RSN_AWAIT_HPIS_WAL: u8 = 0x06;
pub const KPOD_RSN_MB_MIRROR_HOLD: u8 = 0x07;
pub const KPOD_RSN_MB_MIRROR_TRAP: u8 = 0x08;
pub const KPOD_RSN_TICK_REPLAY: u8 = 0x09;
pub const KPOD_RSN_TRAP_LATCHED: u8 = 0x0A;
pub const KPOD_RSN_KILL_LATCHED: u8 = 0x0B;
pub const KPOD_RSN_EXT_OR_CAPSULE: u8 = 0x0C;
pub const KPOD_RSN_POISON_INPUT: u8 = 0x0D;
pub const KPOD_RSN_O2_H2O_BREACH: u8 = 0x0E;

pub const KPOD_CAPSULE_205B_MAGIC: u32 = 0x783D_988B;
pub const KPOD_L01_MAGIC: u32 = 0x4B50_4F44;
const POISON_I32: u32 = 0x8000_0000;

pub const KPOD_DELTA_MIN_UM_S: i32 = 420;
pub const KPOD_DELTA_MAX_UM_S: i32 = 480;
pub const KPOD_DEQ_MIN_UM_S: i32 = 1950;
pub const KPOD_DEQ_MAX_UM_S: i32 = 2250;
pub const KPOD_MAX_O2_PPB: i32 = 1000;
pub const KPOD_MAX_H2O_PPB: i32 = 1000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KpodMirror2d {
    pub p_delta: i32,
    pub r_delta: i64,
    pub p_deq: i32,
    pub r_deq: i64,
    pub kgs_code: u8,
    pub poison: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KpodPhaseMirrorIn {
    pub ext_kill_in: bool,
    pub l01_key_raw: bool,
    pub l01_token: u32,
    pub eval_valid: bool,
    pub seq_tick: u32,
    pub capsule_anchor: u32,
    pub o2_ppb: i32,
    pub h2o_ppb: i32,
    pub delta_um_s: i32,
    pub deq_um_s: i32,
    pub hpis_ok: bool,
    pub wal_synced: bool,
    pub cand_id: u32,
    pub wit_id: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KpodPhaseMirrorRegs {
    pub state_q: u8,
    pub reason_q: u8,
    pub kill_latched_q: bool,
    pub trap_latched_q: bool,
    pub boot_verified_q: bool,
    pub mb_streak_q: u8,
    pub commit_count_q: u16,
    pub last_tick_q: u32,
    pub l01_s1_q: bool,
    pub l01_s2_q: bool,
    pub l01_prev_q: bool,
}

impl KpodPhaseMirrorRegs {
    pub const fn por_init() -> Self {
        Self {
            state_q: KPOD_GATE_HOLD,
            reason_q: KPOD_RSN_BOOT_HOLD,
            kill_latched_q: false,
            trap_latched_q: false,
            boot_verified_q: false,
            mb_streak_q: 0,
            commit_count_q: 0,
            last_tick_q: 0,
            l01_s1_q: false,
            l01_s2_q: false,
            l01_prev_q: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KpodPhaseMirrorOut {
    pub state_out: u8,
    pub reason_out: u8,
    pub kgs_dir_out: u8,
    pub actuate_5v: bool,
    pub voltage_mv_out: u16,
    pub p_delta_out: i32,
    pub r_delta_out: i64,
    pub p_deq_out: i32,
    pub r_deq_out: i64,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub commit_count: u16,
}

#[inline]
fn is_poison_i32(v: i32) -> bool {
    (v as u32) == POISON_I32
}

#[inline]
fn state_valid(st: u8) -> bool {
    matches!(st, KPOD_GATE_KILL | KPOD_GATE_HOLD | KPOD_GATE_TRAP | KPOD_GATE_OPEN)
}

pub fn phase_mirror_kgs_2d(delta_um_s: i32, deq_um_s: i32) -> KpodMirror2d {
    if is_poison_i32(delta_um_s) || is_poison_i32(deq_um_s) {
        return KpodMirror2d {
            p_delta: 0,
            r_delta: 0,
            p_deq: 0,
            r_deq: 0,
            kgs_code: KGS_DIR_NONE,
            poison: true,
        };
    }

    let p_delta = delta_um_s.clamp(KPOD_DELTA_MIN_UM_S, KPOD_DELTA_MAX_UM_S);
    let p_deq = deq_um_s.clamp(KPOD_DEQ_MIN_UM_S, KPOD_DEQ_MAX_UM_S);
    let e_d = (delta_um_s as i64) - (p_delta as i64);
    let e_q = (deq_um_s as i64) - (p_deq as i64);
    let r_delta = -e_d;
    let r_deq = -e_q;

    let abs_ed = e_d.unsigned_abs();
    let abs_eq = e_q.unsigned_abs();
    if abs_ed == 0 && abs_eq == 0 {
        return KpodMirror2d {
            p_delta,
            r_delta,
            p_deq,
            r_deq,
            kgs_code: KGS_DIR_NONE,
            poison: false,
        };
    }

    let five_abs_ed = (abs_ed << 2) + abs_ed;
    let kgs_code = if five_abs_ed >= abs_eq {
        if r_delta < -70 {
            KGS_DIR_1_NHC
        } else if r_delta < 0 {
            KGS_DIR_2_OME
        } else if r_delta <= 20 {
            KGS_DIR_3_CF3
        } else {
            KGS_DIR_4_PHOS
        }
    } else if r_deq < -350 {
        KGS_DIR_1_NHC
    } else if r_deq < 0 {
        KGS_DIR_3_CF3
    } else if r_deq <= 100 {
        KGS_DIR_2_OME
    } else {
        KGS_DIR_4_PHOS
    };

    KpodMirror2d { p_delta, r_delta, p_deq, r_deq, kgs_code, poison: false }
}

pub fn kpod_phase_mirror_step(
    r: &mut KpodPhaseMirrorRegs,
    inp: &KpodPhaseMirrorIn,
    mb_trap_limit: u8,
) -> KpodPhaseMirrorOut {
    let l01_rise = r.l01_s2_q && !r.l01_prev_q;
    let next_s1 = inp.l01_key_raw;
    let next_s2 = r.l01_s1_q;
    let next_prev = r.l01_s2_q;

    let corrupt = !state_valid(r.state_q) || mb_trap_limit == 0;
    let mir = phase_mirror_kgs_2d(inp.delta_um_s, inp.deq_um_s);
    let poison = mir.poison || is_poison_i32(inp.o2_ppb) || is_poison_i32(inp.h2o_ppb);

    let capsule_bad = inp.capsule_anchor != KPOD_CAPSULE_205B_MAGIC;
    let o2_breach = !poison
        && (inp.o2_ppb < 0
            || inp.o2_ppb > KPOD_MAX_O2_PPB
            || inp.h2o_ppb < 0
            || inp.h2o_ppb > KPOD_MAX_H2O_PPB);

    let immediate_fault = inp.ext_kill_in || corrupt || poison || capsule_bad || o2_breach;
    let tick_ok = inp.seq_tick > r.last_tick_q;
    let l01_auth = l01_rise && (inp.l01_token == KPOD_L01_MAGIC) && tick_ok && !immediate_fault;

    let mut kgs_candidate: u8 = KGS_DIR_NONE;
    let mut expose_mirror = false;

    if immediate_fault {
        r.kill_latched_q = true;
        r.state_q = KPOD_GATE_KILL;
        r.reason_q = if inp.ext_kill_in || corrupt || (capsule_bad && !poison) {
            KPOD_RSN_EXT_OR_CAPSULE
        } else if poison {
            KPOD_RSN_POISON_INPUT
        } else {
            KPOD_RSN_O2_H2O_BREACH
        };
    } else if r.kill_latched_q || r.trap_latched_q {
        let was_kill = r.kill_latched_q;
        if l01_auth && !inp.eval_valid {
            r.kill_latched_q = false;
            r.trap_latched_q = false;
            r.boot_verified_q = false;
            r.mb_streak_q = 0;
            r.last_tick_q = inp.seq_tick;
            r.state_q = KPOD_GATE_HOLD;
            r.reason_q = KPOD_RSN_L01_CLEARED;
        } else {
            r.state_q = if was_kill { KPOD_GATE_KILL } else { KPOD_GATE_TRAP };
            r.reason_q = if was_kill { KPOD_RSN_KILL_LATCHED } else { KPOD_RSN_TRAP_LATCHED };
            if !was_kill && inp.eval_valid {
                kgs_candidate = mir.kgs_code;
                expose_mirror = true;
            }
        }
    } else if !inp.eval_valid {
        r.state_q = KPOD_GATE_HOLD;
        r.reason_q = KPOD_RSN_IDLE_HOLD;
    } else if !tick_ok {
        r.trap_latched_q = true;
        r.state_q = KPOD_GATE_TRAP;
        r.reason_q = KPOD_RSN_TICK_REPLAY;
    } else if mir.kgs_code != KGS_DIR_NONE {
        kgs_candidate = mir.kgs_code;
        expose_mirror = true;
        let next_s = r.mb_streak_q.saturating_add(1);
        r.mb_streak_q = next_s;
        r.last_tick_q = inp.seq_tick;
        if next_s >= mb_trap_limit {
            r.trap_latched_q = true;
            r.state_q = KPOD_GATE_TRAP;
            r.reason_q = KPOD_RSN_MB_MIRROR_TRAP;
        } else {
            r.state_q = KPOD_GATE_HOLD;
            r.reason_q = KPOD_RSN_MB_MIRROR_HOLD;
        }
    } else {
        expose_mirror = true;
        r.mb_streak_q = 0;
        r.last_tick_q = inp.seq_tick;
        if !r.boot_verified_q {
            r.boot_verified_q = true;
            r.state_q = KPOD_GATE_HOLD;
            r.reason_q = KPOD_RSN_BOOT_CAL_OK;
        } else if !inp.hpis_ok
            || !inp.wal_synced
            || inp.wit_id == 0
            || inp.cand_id == 0
            || inp.wit_id == inp.cand_id
        {
            r.state_q = KPOD_GATE_HOLD;
            r.reason_q = KPOD_RSN_AWAIT_HPIS_WAL;
        } else {
            r.state_q = KPOD_GATE_OPEN;
            r.reason_q = KPOD_RSN_OPEN_LOCKED;
            r.commit_count_q = r.commit_count_q.saturating_add(1);
        }
    }

    r.l01_s1_q = next_s1;
    r.l01_s2_q = next_s2;
    r.l01_prev_q = next_prev;

    let is_kill_comb = immediate_fault || r.kill_latched_q || (r.state_q == KPOD_GATE_KILL);
    let live_ok = (r.state_q == KPOD_GATE_OPEN) && !is_kill_comb && state_valid(r.state_q);
    let bus_ok = expose_mirror && !is_kill_comb;

    KpodPhaseMirrorOut {
        state_out: r.state_q,
        reason_out: r.reason_q,
        kgs_dir_out: if is_kill_comb { KGS_DIR_NONE } else { kgs_candidate },
        actuate_5v: live_ok,
        voltage_mv_out: if live_ok { 5000 } else { 0 },
        p_delta_out: if bus_ok { mir.p_delta } else { 0 },
        r_delta_out: if bus_ok { mir.r_delta } else { 0 },
        p_deq_out: if bus_ok { mir.p_deq } else { 0 },
        r_deq_out: if bus_ok { mir.r_deq } else { 0 },
        kill_latched: r.kill_latched_q,
        trap_latched: r.trap_latched_q,
        commit_count: r.commit_count_q,
    }
}
