// ============================================================================
// carbon-bench // Cell 28 — h2_vesta_ors.rs
// #![no_std] #![forbid(unsafe_code)] Rust Twin for H2-VESTA 9-Channel Sluice
// ============================================================================

#![no_std]
#![forbid(unsafe_code)]

pub const H2V_GATE_OPEN: u8 = 0xA5;
pub const H2V_GATE_HOLD: u8 = 0x3C;
pub const H2V_GATE_TRAP: u8 = 0x5A;
pub const H2V_GATE_KILL: u8 = 0x00;

pub const H2V_L01_MAGIC: u32 = 0x5249_534F;
pub const H2V_MAX_CHAN: i8 = 60;

pub const H2V_RSN_OPEN_ELECTROLYSIS: u8  = 0x01;
pub const H2V_RSN_L01_RECOVERED: u8      = 0x02;
pub const H2V_RSN_HOLD_DRIFT_BAND: u8    = 0x10;
pub const H2V_RSN_HOLD_THERMAL_WAIT: u8  = 0x11;
pub const H2V_RSN_HOLD_NO_WITNESS: u8    = 0x12;
pub const H2V_RSN_TRAP_SENSOR_DECOUP: u8 = 0x20;
pub const H2V_RSN_TRAP_LATCHED: u8       = 0x21;
pub const H2V_RSN_KILL_LATCHED: u8       = 0x30;
pub const H2V_RSN_KILL_EXT_ESTOP: u8     = 0x31;
pub const H2V_RSN_KILL_REPLAY_CLOCK: u8  = 0x32;
pub const H2V_RSN_KILL_HORIZON: u8       = 0x33;
pub const H2V_RSN_KILL_ENVELOPE_H: u8    = 0x34;
pub const H2V_RSN_KILL_CHAN_BOUND: u8    = 0x35;
pub const H2V_RSN_KILL_DRIFT_TAU2: u8    = 0x36;
pub const H2V_RSN_KILL_SELF_WITNESS: u8  = 0x37;
pub const H2V_RSN_KILL_BAD_PARAM: u8     = 0x38;

#[derive(Clone, Copy, Debug)]
pub struct H2vFrame {
    pub z: [i8; 9],
    pub ext_kill: u8,
    pub commit_req: u8,
    pub ext_wit_ok: u8,
    pub cand_tag: u16,
    pub wit_tag: u16,
    pub n: u32,
    pub n_star: u32,
    pub n_h: i32,
    pub q_thermal: u16,
    pub tau_soec: u16,
    pub kref00: i16,
    pub kref01: i16,
    pub kref11: i16,
    pub d_ref: u16,
    pub n_tau1: u32,
    pub n_tau2: u32,
    pub d_tau: u16,
    pub l01_reset_stb: u8,
    pub l01_token: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct H2vState {
    pub z_prev: [i8; 9],
    pub has_prev: bool,
    pub last_n: u32,
    pub epoch_started: bool,
    pub reepoch_armed: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub commit_count: u16,
    pub wal_tag: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct H2vOut {
    pub gate: u8,
    pub reason: u8,
    pub u_h2_active: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub commit_count: u16,
    pub kg00: i16,
    pub kg01: i16,
    pub kg11: i16,
    pub n_drift: u64,
    pub wal_tag: u32,
    pub parity_word: u64,
}

impl H2vState {
    pub const fn new() -> Self {
        Self {
            z_prev: [0; 9],
            has_prev: false,
            last_n: 0,
            epoch_started: false,
            reepoch_armed: false,
            kill_latched: false,
            trap_latched: false,
            commit_count: 0,
            wal_tag: 0x4832_5653,
        }
    }
}

fn wal_advance(
    prev_wal: u32,
    n: u32,
    gate: u8,
    reason: u8,
    n_drift: u64,
    kg00: i16,
    kg01: i16,
    kg11: i16,
    is_l01_rec: bool,
) -> u32 {
    let u00 = (kg00 as u16) as u32;
    let u01 = (kg01 as u16) as u32;
    let u11 = (kg11 as u16) as u32;
    let mix_in = n
        ^ ((gate as u32) << 24)
        ^ ((reason as u32) << 16)
        ^ ((n_drift & 0xFFFF) as u32)
        ^ (u00 ^ u01.wrapping_shl(5) ^ u11.wrapping_shl(10))
        ^ (if is_l01_rec { H2V_L01_MAGIC } else { 0 });
    let sum_a = prev_wal.wrapping_add(0x9E37_79B9);
    let s32 = sum_a.wrapping_add(mix_in);
    s32.rotate_left(7) ^ (s32 >> 11)
}

fn pack_parity(
    gate: u8,
    reason: u8,
    u_act: bool,
    kill_l: bool,
    trap_l: bool,
    commit_cnt: u16,
    wal_tag: u32,
) -> u64 {
    let flags = ((u_act as u64) << 3) | ((kill_l as u64) << 2) | ((trap_l as u64) << 1);
    ((gate as u64) << 56)
        | ((reason as u64) << 48)
        | (flags << 44)
        | (((commit_cnt & 0x0FFF) as u64) << 32)
        | (wal_tag as u64)
}

fn make_out(
    st: &H2vState,
    gate: u8,
    reason: u8,
    u_act: bool,
    kg00: i16,
    kg01: i16,
    kg11: i16,
    n_drift: u64,
) -> H2vOut {
    H2vOut {
        gate,
        reason,
        u_h2_active: u_act,
        kill_latched: st.kill_latched,
        trap_latched: st.trap_latched,
        commit_count: st.commit_count,
        kg00,
        kg01,
        kg11,
        n_drift,
        wal_tag: st.wal_tag,
        parity_word: pack_parity(
            gate,
            reason,
            u_act,
            st.kill_latched,
            st.trap_latched,
            st.commit_count,
            st.wal_tag,
        ),
    }
}

pub fn h2v_ors_step(st: &mut H2vState, f: &H2vFrame) -> H2vOut {
    if f.ext_kill != 0 {
        st.kill_latched = true;
        st.wal_tag = wal_advance(st.wal_tag, f.n, H2V_GATE_KILL, H2V_RSN_KILL_EXT_ESTOP, 0, 0, 0, 0, false);
        return make_out(st, H2V_GATE_KILL, H2V_RSN_KILL_EXT_ESTOP, false, 0, 0, 0, 0);
    }

    let l01_valid = (f.l01_reset_stb != 0) && (f.l01_token == H2V_L01_MAGIC);
    if l01_valid {
        let mut clock_ok = false;
        if !st.epoch_started || f.n > st.last_n {
            clock_ok = true;
            st.reepoch_armed = f.n == 0xFFFF_FFFF;
        } else if st.last_n == 0xFFFF_FFFF && st.reepoch_armed && f.n == 0 {
            clock_ok = true;
            st.reepoch_armed = false;
        }
        if clock_ok {
            st.kill_latched = false;
            st.trap_latched = false;
            st.z_prev = [0; 9];
            st.has_prev = false;
            st.last_n = f.n;
            st.epoch_started = true;
            st.wal_tag = wal_advance(st.wal_tag, f.n, H2V_GATE_HOLD, H2V_RSN_L01_RECOVERED, 0, 0, 0, 0, true);
            return make_out(st, H2V_GATE_HOLD, H2V_RSN_L01_RECOVERED, false, 0, 0, 0, 0);
        }
    }

    if st.kill_latched {
        st.wal_tag = wal_advance(st.wal_tag, f.n, H2V_GATE_KILL, H2V_RSN_KILL_LATCHED, 0, 0, 0, 0, false);
        return make_out(st, H2V_GATE_KILL, H2V_RSN_KILL_LATCHED, false, 0, 0, 0, 0);
    }

    let mut chan_oob = false;
    let mut idx = 0usize;
    while idx < 9 {
        if f.z[idx] < -H2V_MAX_CHAN || f.z[idx] > H2V_MAX_CHAN {
            chan_oob = true;
        }
        idx += 1;
    }

    let mut kill_rsn = 0u8;
    if st.epoch_started && f.n <= st.last_n {
        kill_rsn = H2V_RSN_KILL_REPLAY_CLOCK;
    } else if f.n > f.n_star {
        kill_rsn = H2V_RSN_KILL_HORIZON;
    } else if f.d_ref == 0 || f.d_tau == 0 || f.n_tau1 == 0 || f.n_tau2 <= f.n_tau1 {
        kill_rsn = H2V_RSN_KILL_BAD_PARAM;
    } else if f.n_h <= 0 {
        kill_rsn = H2V_RSN_KILL_ENVELOPE_H;
    } else if chan_oob {
        kill_rsn = H2V_RSN_KILL_CHAN_BOUND;
    } else if f.wit_tag != 0 && f.wit_tag == f.cand_tag {
        kill_rsn = H2V_RSN_KILL_SELF_WITNESS;
    }

    if kill_rsn != 0 {
        st.kill_latched = true;
        st.wal_tag = wal_advance(st.wal_tag, f.n, H2V_GATE_KILL, kill_rsn, 0, 0, 0, 0, false);
        return make_out(st, H2V_GATE_KILL, kill_rsn, false, 0, 0, 0, 0);
    }

    st.last_n = f.n;
    st.epoch_started = true;
    st.reepoch_armed = false;

    if st.trap_latched {
        st.wal_tag = wal_advance(st.wal_tag, f.n, H2V_GATE_TRAP, H2V_RSN_TRAP_LATCHED, 0, 0, 0, 0, false);
        return make_out(st, H2V_GATE_TRAP, H2V_RSN_TRAP_LATCHED, false, 0, 0, 0, 0);
    }

    let abs_ekf = (f.z[6] as i16).abs();
    if abs_ekf >= 25 && f.z[2] == 0 && f.z[3] == 0 && f.z[7] == 0 {
        st.trap_latched = true;
        st.wal_tag = wal_advance(st.wal_tag, f.n, H2V_GATE_TRAP, H2V_RSN_TRAP_SENSOR_DECOUP, 0, 0, 0, 0, false);
        return make_out(st, H2V_GATE_TRAP, H2V_RSN_TRAP_SENSOR_DECOUP, false, 0, 0, 0, 0);
    }

    let zp = if st.has_prev { st.z_prev } else { f.z };
    let mut acc00: i32 = 0;
    let mut acc01: i32 = 0;
    let mut acc11: i32 = 0;
    let mut k = 0usize;
    while k < 9 {
        let a = zp[k] as i32;
        let b = f.z[k] as i32;
        acc00 += a * a;
        acc01 += a * b;
        acc11 += b * b;
        k += 1;
    }
    let kg00 = acc00 as i16;
    let kg01 = acc01 as i16;
    let kg11 = acc11 as i16;

    let d00 = (kg00 as i32) - (f.kref00 as i32);
    let d01 = (kg01 as i32) - (f.kref01 as i32);
    let d11 = (kg11 as i32) - (f.kref11 as i32);

    let e00 = d00.unsigned_abs() as u64;
    let e01 = d01.unsigned_abs() as u64;
    let e11 = d11.unsigned_abs() as u64;

    let n_drift = (e00 * e00) + 2 * (e01 * e01) + (e11 * e11);

    let lhs_d = n_drift * (f.d_tau as u64);
    let rhs_tau1 = (f.n_tau1 as u64) * (f.d_ref as u64);
    let rhs_tau2 = (f.n_tau2 as u64) * (f.d_ref as u64);

    if lhs_d >= rhs_tau2 {
        st.kill_latched = true;
        st.wal_tag = wal_advance(
            st.wal_tag, f.n, H2V_GATE_KILL, H2V_RSN_KILL_DRIFT_TAU2,
            n_drift, kg00, kg01, kg11, false,
        );
        return make_out(st, H2V_GATE_KILL, H2V_RSN_KILL_DRIFT_TAU2, false, kg00, kg01, kg11, n_drift);
    }

    st.z_prev = f.z;
    st.has_prev = true;

    let (gate, rsn, u_act) = if lhs_d >= rhs_tau1 {
        (H2V_GATE_HOLD, H2V_RSN_HOLD_DRIFT_BAND, false)
    } else if f.q_thermal < f.tau_soec {
        (H2V_GATE_HOLD, H2V_RSN_HOLD_THERMAL_WAIT, false)
    } else if f.commit_req == 0 || f.ext_wit_ok == 0 || f.wit_tag == 0 {
        (H2V_GATE_HOLD, H2V_RSN_HOLD_NO_WITNESS, false)
    } else {
        st.commit_count = st.commit_count.wrapping_add(1);
        (H2V_GATE_OPEN, H2V_RSN_OPEN_ELECTROLYSIS, true)
    };

    st.wal_tag = wal_advance(st.wal_tag, f.n, gate, rsn, n_drift, kg00, kg01, kg11, false);
    make_out(st, gate, rsn, u_act, kg00, kg01, kg11, n_drift)
}
