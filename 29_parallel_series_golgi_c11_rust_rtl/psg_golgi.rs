//! Cell 29 — psg_golgi.rs
//! `#![no_std]` `#![forbid(unsafe_code)]` Zero-Float Rust Twin for Parallel
//! Spindle Impedance & Series Golgi Consequence Sluice (`XOR == 0` with C11 & RTL).

#![no_std]
#![forbid(unsafe_code)]

pub const PSG_GATE_KILL: u8 = 0x00;
pub const PSG_GATE_HOLD: u8 = 0x3C;
pub const PSG_GATE_TRAP: u8 = 0x5A;
pub const PSG_GATE_OPEN: u8 = 0xA5;

pub const PSG_L01_MAGIC: u32 = 0x4C30_3152;
pub const PSG_GAMMA_INIT: u16 = 1000;
pub const PSG_GAMMA_MAX: u16 = 1000;
pub const PSG_WAL_GENESIS: u32 = 0x5053_4730;

pub const PSG_RSN_EXT_KILL: u8 = 0x01;
pub const PSG_RSN_L01_RECOVERED: u8 = 0x02;
pub const PSG_RSN_KILL_LATCHED: u8 = 0x03;
pub const PSG_RSN_REPLAY_CLOCK: u8 = 0x04;
pub const PSG_RSN_HORIZON_CLOCK: u8 = 0x05;
pub const PSG_RSN_SABOTAGE_LEAK: u8 = 0x06;
pub const PSG_RSN_GOLGI_OVERLOAD: u8 = 0x07;
pub const PSG_RSN_NOMOS_BREACH: u8 = 0x08;
pub const PSG_RSN_POINCARE_HORIZON: u8 = 0x09;
pub const PSG_RSN_SELF_WITNESS: u8 = 0x0A;
pub const PSG_RSN_ZERO_THRESHOLD: u8 = 0x0B;
pub const PSG_RSN_WAL_IO_FAIL: u8 = 0x0C;

pub const PSG_RSN_TRAP_LATCHED: u8 = 0x10;
pub const PSG_RSN_TRAP_HEX_DEFECT: u8 = 0x11;
pub const PSG_RSN_TRAP_DAMPING_EXH: u8 = 0x12;
pub const PSG_RSN_TRAP_GHOST_WIN: u8 = 0x13;

pub const PSG_RSN_HOLD_PARALLEL_IMP: u8 = 0x20;
pub const PSG_RSN_HOLD_AIRLOCK_DWELL: u8 = 0x21;
pub const PSG_RSN_HOLD_NO_COMMIT_REQ: u8 = 0x22;
pub const PSG_RSN_HOLD_NO_WITNESS: u8 = 0x23;

pub const PSG_RSN_OPEN_AUTHORIZED: u8 = 0xA5;

#[derive(Clone, Copy, Debug)]
pub struct PsgFrame {
    pub q1: i16,
    pub q2: i16,
    pub q3: i16,
    pub box_lim: u16,
    pub k_imp: u8,
    pub f_series: u32,
    pub f_golgi_max: u32,
    pub i_act: u16,
    pub i_leak_max: u16,
    pub r_sq_max: u32,
    pub u_gain: i16,
    pub c_cost: u16,
    pub noise_load: u16,
    pub rest_gain: u16,
    pub gamma_min: u16,
    pub airlock_step: u16,
    pub airlock_req: u16,
    pub ext_kill: u8,
    pub nomos_flag: u8,
    pub commit_req: u8,
    pub ext_wit_ok: u8,
    pub cand_tag: u16,
    pub wit_tag: u16,
    pub n: u32,
    pub n_star: u32,
    pub l01_reset_stb: u8,
    pub l01_token: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct PsgState {
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub has_last_n: bool,
    pub prev_gate: u8,
    pub last_n: u32,
    pub gamma: u16,
    pub commit_count: u16,
    pub airlock_acc: u32,
    pub wal_chain: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct PsgOut {
    pub gate: u8,
    pub reason: u8,
    pub u_act_mv: u16,
    pub r_sigma: u32,
    pub f_haptic: u32,
    pub r_sq: u32,
    pub hex_defect: u32,
    pub u_net: i32,
    pub gamma_out: u16,
    pub commit_count: u16,
    pub wal_tag: u32,
    pub parity_word: u64,
}

impl PsgState {
    pub const fn new() -> Self {
        Self {
            kill_latched: false,
            trap_latched: false,
            has_last_n: false,
            prev_gate: PSG_GATE_HOLD,
            last_n: 0,
            gamma: PSG_GAMMA_INIT,
            commit_count: 0,
            airlock_acc: 0,
            wal_chain: PSG_WAL_GENESIS,
        }
    }
}

#[inline]
pub const fn verify_hex_involutions(q1: i16, q2: i16, q3: i16) -> bool {
    let (r1a, r1b, r1c) = (q1, q3, q2);
    let (r1_2a, r1_2b, r1_2c) = (r1a, r1c, r1b);

    let (r2a, r2b, r2c) = (q3, q2, q1);
    let (r2_2a, r2_2b, r2_2c) = (r2c, r2b, r2a);

    let (r3a, r3b, r3c) = (q2, q1, q3);
    let (r3_2a, r3_2b, r3_2c) = (r3b, r3a, r3c);

    (r1_2a == q1 && r1_2b == q2 && r1_2c == q3)
        && (r2_2a == q1 && r2_2b == q2 && r2_2c == q3)
        && (r3_2a == q1 && r3_2b == q2 && r3_2c == q3)
}

#[inline]
const fn box_excursion(q: i16, box_lim: u16) -> u32 {
    let wq = q as i32;
    let wb = box_lim as i32;
    if wq > wb {
        (wq - wb) as u32
    } else if wq < -wb {
        ((-wb) - wq) as u32
    } else {
        0
    }
}

#[inline]
const fn abs16_u32(q: i16) -> u32 {
    let wq = q as i32;
    if wq < 0 { (-wq) as u32 } else { wq as u32 }
}

pub fn psg_golgi_step(st: &mut PsgState, f: &PsgFrame) -> PsgOut {
    let ex1 = box_excursion(f.q1, f.box_lim);
    let ex2 = box_excursion(f.q2, f.box_lim);
    let ex3 = box_excursion(f.q3, f.box_lim);
    let mut r_sigma = ex1;
    if ex2 > r_sigma {
        r_sigma = ex2;
    }
    if ex3 > r_sigma {
        r_sigma = ex3;
    }

    let f_haptic = r_sigma.wrapping_mul(f.k_imp as u32);

    let aq1 = abs16_u32(f.q1);
    let aq2 = abs16_u32(f.q2);
    let aq3 = abs16_u32(f.q3);
    let r_sq = aq1
        .wrapping_mul(aq1)
        .wrapping_add(aq2.wrapping_mul(aq2))
        .wrapping_add(aq3.wrapping_mul(aq3));

    let hex_sum = (f.q1 as i32) + (f.q2 as i32) + (f.q3 as i32);
    let hex_def = if hex_sum < 0 {
        (-hex_sum) as u32
    } else {
        hex_sum as u32
    };
    let inv_ok = verify_hex_involutions(f.q1, f.q2, f.q3);
    let u_net = (f.u_gain as i32) - (f.c_cost as i32);

    /* Degenerate zero-threshold detector (box_lim == 0 point-box allowed) */
    let zero_thresh = f.k_imp == 0
        || f.gamma_min == 0
        || f.airlock_req == 0
        || f.f_golgi_max == 0
        || f.r_sq_max == 0;

    let gate: u8;
    let reason: u8;
    let mut u_mv: u16 = 0;

    if f.ext_kill != 0 {
        st.kill_latched = true;
        st.airlock_acc = 0;
        gate = PSG_GATE_KILL;
        reason = PSG_RSN_EXT_KILL;
    } else if (st.kill_latched || st.trap_latched)
        && f.l01_reset_stb != 0
        && f.l01_token == PSG_L01_MAGIC
    {
        if st.has_last_n && f.n <= st.last_n {
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_REPLAY_CLOCK;
        } else if zero_thresh {
            st.has_last_n = true;
            st.last_n = f.n;
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_ZERO_THRESHOLD;
        } else {
            st.has_last_n = true;
            st.last_n = f.n;
            st.kill_latched = false;
            st.trap_latched = false;
            st.gamma = PSG_GAMMA_INIT;
            st.airlock_acc = 0;
            gate = PSG_GATE_HOLD;
            reason = PSG_RSN_L01_RECOVERED;
        }
    } else if st.kill_latched {
        st.airlock_acc = 0;
        gate = PSG_GATE_KILL;
        reason = PSG_RSN_KILL_LATCHED;
    } else if st.has_last_n && f.n <= st.last_n {
        st.kill_latched = true;
        st.airlock_acc = 0;
        gate = PSG_GATE_KILL;
        reason = PSG_RSN_REPLAY_CLOCK;
    } else {
        st.has_last_n = true;
        st.last_n = f.n;

        if zero_thresh {
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_ZERO_THRESHOLD;
        } else if f.n > f.n_star {
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_HORIZON_CLOCK;
        } else if st.prev_gate != PSG_GATE_OPEN && f.i_act > f.i_leak_max {
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_SABOTAGE_LEAK;
        } else if f.f_series >= f.f_golgi_max {
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_GOLGI_OVERLOAD;
        } else if f.nomos_flag != 0 {
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_NOMOS_BREACH;
        } else if r_sq >= f.r_sq_max {
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_POINCARE_HORIZON;
        } else if f.wit_tag != 0 && f.wit_tag == f.cand_tag {
            st.kill_latched = true;
            st.airlock_acc = 0;
            gate = PSG_GATE_KILL;
            reason = PSG_RSN_SELF_WITNESS;
        } else if st.trap_latched {
            st.airlock_acc = 0;
            gate = PSG_GATE_TRAP;
            reason = PSG_RSN_TRAP_LATCHED;
        } else {
            let mut g_next = (st.gamma as i32) - (f.noise_load as i32) + (f.rest_gain as i32);
            if g_next < 0 {
                g_next = 0;
            }
            if g_next > (PSG_GAMMA_MAX as i32) {
                g_next = PSG_GAMMA_MAX as i32;
            }
            st.gamma = g_next as u16;

            if hex_def != 0 || !inv_ok {
                st.trap_latched = true;
                st.airlock_acc = 0;
                gate = PSG_GATE_TRAP;
                reason = PSG_RSN_TRAP_HEX_DEFECT;
            } else if st.gamma < f.gamma_min {
                st.trap_latched = true;
                st.airlock_acc = 0;
                gate = PSG_GATE_TRAP;
                reason = PSG_RSN_TRAP_DAMPING_EXH;
            } else if u_net < 0 {
                st.trap_latched = true;
                st.airlock_acc = 0;
                gate = PSG_GATE_TRAP;
                reason = PSG_RSN_TRAP_GHOST_WIN;
            } else if r_sigma > 0 {
                st.airlock_acc = 0;
                gate = PSG_GATE_HOLD;
                reason = PSG_RSN_HOLD_PARALLEL_IMP;
            } else {
                st.airlock_acc = st.airlock_acc.saturating_add(f.airlock_step as u32);
                if st.airlock_acc < (f.airlock_req as u32) {
                    gate = PSG_GATE_HOLD;
                    reason = PSG_RSN_HOLD_AIRLOCK_DWELL;
                } else if f.commit_req == 0 {
                    gate = PSG_GATE_HOLD;
                    reason = PSG_RSN_HOLD_NO_COMMIT_REQ;
                } else if f.ext_wit_ok == 0 || f.wit_tag == 0 {
                    gate = PSG_GATE_HOLD;
                    reason = PSG_RSN_HOLD_NO_WITNESS;
                } else {
                    gate = PSG_GATE_OPEN;
                    reason = PSG_RSN_OPEN_AUTHORIZED;
                    u_mv = 5000;
                    st.commit_count = st.commit_count.saturating_add(1);
                }
            }
        }
    }

    st.prev_gate = gate;

    let mut mix = st.wal_chain;
    mix = mix.rotate_left(7) ^ f.n;
    mix = mix.rotate_left(11) ^ f.f_series;
    mix = mix.rotate_left(5) ^ f_haptic;
    mix ^= ((gate as u32) << 24) | ((reason as u32) << 16) | (st.gamma as u32);
    mix ^= 0x9E37_79B9;
    st.wal_chain = mix;

    let pword = ((st.wal_chain as u64) << 32)
        | ((gate as u64) << 24)
        | ((reason as u64) << 16)
        | (st.commit_count as u64);

    PsgOut {
        gate,
        reason,
        u_act_mv: u_mv,
        r_sigma,
        f_haptic,
        r_sq,
        hex_defect: hex_def,
        u_net,
        gamma_out: st.gamma,
        commit_count: st.commit_count,
        wal_tag: st.wal_chain,
        parity_word: pword,
    }
}
