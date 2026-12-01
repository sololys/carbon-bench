// ============================================================================
// carbon-bench // Cell 27 — kpphs_boundary_null.rs
// #![no_std] #![forbid(unsafe_code)] Rust Twin for KPPHS Boundary-Null Sluice
// Zero floating-point types or operations. Bit-exact parity with C11 & RTL.
// ============================================================================

#![no_std]
#![forbid(unsafe_code)]

pub const KPPHS_GATE_OPEN: u8 = 0xA5;
pub const KPPHS_GATE_HOLD: u8 = 0x3C;
pub const KPPHS_GATE_TRAP: u8 = 0x5A;
pub const KPPHS_GATE_KILL: u8 = 0x00;

pub const KPPHS_L01_MAGIC: u32 = 0x5249_534F;
pub const KPPHS_MAX_PHI: i16 = 180;

pub const KPPHS_RSN_OPEN_AUTH: u8          = 0x01;
pub const KPPHS_RSN_L01_RECOVERED: u8      = 0x02;
pub const KPPHS_RSN_HOLD_RELAXING: u8      = 0x10;
pub const KPPHS_RSN_HOLD_NO_WITNESS: u8    = 0x11;
pub const KPPHS_RSN_TRAP_DARK_SUBSPACE: u8 = 0x20;
pub const KPPHS_RSN_TRAP_LATCHED: u8       = 0x21;
pub const KPPHS_RSN_KILL_LATCHED: u8       = 0x30;
pub const KPPHS_RSN_KILL_EXT_ESTOP: u8     = 0x31;
pub const KPPHS_RSN_KILL_REPLAY_CLOCK: u8  = 0x32;
pub const KPPHS_RSN_KILL_HORIZON: u8       = 0x33;
pub const KPPHS_RSN_KILL_BARRIER_POLE: u8  = 0x34;
pub const KPPHS_RSN_KILL_INVOLUTION: u8    = 0x35;
pub const KPPHS_RSN_KILL_SELF_WITNESS: u8  = 0x36;
pub const KPPHS_RSN_KILL_BAD_PARAM: u8     = 0x37;
pub const KPPHS_RSN_KILL_BAD_L01: u8       = 0x38;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KpphsU128 {
    pub hi: u64,
    pub lo: u64,
}

pub fn kpphs_mul64_u128(a: u64, b: u64) -> KpphsU128 {
    let a_lo = a & 0xFFFF_FFFF;
    let a_hi = a >> 32;
    let b_lo = b & 0xFFFF_FFFF;
    let b_hi = b >> 32;

    let p0 = a_lo * b_lo;
    let p1 = a_lo * b_hi;
    let p2 = a_hi * b_lo;
    let p3 = a_hi * b_hi;

    let mid1 = (p0 >> 32) + (p1 & 0xFFFF_FFFF) + (p2 & 0xFFFF_FFFF);
    KpphsU128 {
        lo: (p0 & 0xFFFF_FFFF) | (mid1 << 32),
        hi: p3 + (p1 >> 32) + (p2 >> 32) + (mid1 >> 32),
    }
}

pub fn kpphs_rat64_le(n_lhs: u64, d_lhs: u64, n_rhs: u64, d_rhs: u64) -> bool {
    if d_lhs == 0 || d_rhs == 0 {
        return false;
    }
    let l = kpphs_mul64_u128(n_lhs, d_rhs);
    let r = kpphs_mul64_u128(n_rhs, d_lhs);
    if l.hi != r.hi {
        l.hi < r.hi
    } else {
        l.lo <= r.lo
    }
}

pub fn kpphs_step_s(k_cur: i16, k_target: i16, shift: u8) -> i16 {
    let diff = (k_target as i32) - (k_cur as i32);
    if diff == 0 {
        return k_cur;
    }
    let mag = if diff < 0 { (-diff) as u32 } else { diff as u32 };
    let sh = mag >> (shift as u32);
    let step = if sh == 0 { 1i32 } else { sh as i32 };
    let next = if diff < 0 {
        (k_cur as i32) - step
    } else {
        (k_cur as i32) + step
    };
    next as i16
}

#[derive(Clone, Copy, Debug)]
pub struct KpphsFrame {
    pub phi0: i16,
    pub phi1: i16,
    pub shift: u8,
    pub ext_kill: u8,
    pub commit_req: u8,
    pub ext_wit_ok: u8,
    pub cand_tag: u16,
    pub wit_tag: u16,
    pub inv_defect: u16,
    pub comm_norm: u16,
    pub n: u32,
    pub n_star: u32,
    pub n_h: i32,
    pub d_h: u16,
    pub d_o: u16,
    pub n_tol: u32,
    pub d_tol: u16,
    pub n_alpha: u16,
    pub d_alpha: u16,
    pub l01_reset_stb: u8,
    pub l01_token: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct KpphsState {
    pub k00: i16,
    pub k01: i16,
    pub k11: i16,
    pub last_n: u32,
    pub epoch_started: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub commit_count: u16,
    pub wal_tag: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KpphsOut {
    pub gate: u8,
    pub reason: u8,
    pub committed: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub null_dom: bool,
    pub commit_count: u16,
    pub k00: i16,
    pub k01: i16,
    pub k11: i16,
    pub n_o: u64,
    pub w_pass: u64,
    pub w_perp: u64,
    pub w_tot: u64,
    pub wal_tag: u32,
    pub parity_word: u64,
}

impl KpphsState {
    pub const fn new() -> Self {
        Self {
            k00: 0,
            k01: 0,
            k11: 0,
            last_n: 0,
            epoch_started: false,
            kill_latched: false,
            trap_latched: false,
            commit_count: 0,
            wal_tag: 0x4B50_5048,
        }
    }
}

fn wal_advance(
    prev_wal: u32,
    n: u32,
    gate: u8,
    reason: u8,
    n_o: u64,
    k00: i16,
    k01: i16,
    k11: i16,
    is_l01_rec: bool,
) -> u32 {
    let ku00 = (k00 as u16) as u32;
    let ku01 = (k01 as u16) as u32;
    let ku11 = (k11 as u16) as u32;
    let mix_in = n
        ^ ((gate as u32) << 24)
        ^ ((reason as u32) << 16)
        ^ ((n_o & 0xFFFF) as u32)
        ^ (ku00 ^ (ku01.wrapping_shl(5)) ^ (ku11.wrapping_shl(10)))
        ^ (if is_l01_rec { KPPHS_L01_MAGIC } else { 0 });
    let sum_a = prev_wal.wrapping_add(0x9E37_79B9);
    let s32 = sum_a.wrapping_add(mix_in);
    let rot7 = s32.rotate_left(7);
    rot7 ^ (s32 >> 11)
}

fn pack_parity(
    gate: u8,
    reason: u8,
    committed: bool,
    kill_l: bool,
    trap_l: bool,
    null_dom: bool,
    commit_cnt: u16,
    wal_tag: u32,
) -> u64 {
    let flags = ((committed as u64) << 3)
        | ((kill_l as u64) << 2)
        | ((trap_l as u64) << 1)
        | (null_dom as u64);
    ((gate as u64) << 56)
        | ((reason as u64) << 48)
        | (flags << 44)
        | (((commit_cnt & 0x0FFF) as u64) << 32)
        | (wal_tag as u64)
}

fn make_out(
    st: &KpphsState,
    gate: u8,
    reason: u8,
    committed: bool,
    null_dom: bool,
    n_o: u64,
    w_pass: u64,
    w_perp: u64,
    w_tot: u64,
) -> KpphsOut {
    KpphsOut {
        gate,
        reason,
        committed,
        kill_latched: st.kill_latched,
        trap_latched: st.trap_latched,
        null_dom,
        commit_count: st.commit_count,
        k00: st.k00,
        k01: st.k01,
        k11: st.k11,
        n_o,
        w_pass,
        w_perp,
        w_tot,
        wal_tag: st.wal_tag,
        parity_word: pack_parity(
            gate,
            reason,
            committed,
            st.kill_latched,
            st.trap_latched,
            null_dom,
            st.commit_count,
            st.wal_tag,
        ),
    }
}

pub fn kpphs_boundary_null_step(st: &mut KpphsState, f: &KpphsFrame) -> KpphsOut {
    if f.ext_kill != 0 {
        st.kill_latched = true;
        st.wal_tag = wal_advance(
            st.wal_tag, f.n, KPPHS_GATE_KILL, KPPHS_RSN_KILL_EXT_ESTOP,
            0, st.k00, st.k01, st.k11, false,
        );
        return make_out(st, KPPHS_GATE_KILL, KPPHS_RSN_KILL_EXT_ESTOP, false, false, 0, 0, 0, 0);
    }

    if f.l01_reset_stb != 0 {
        let l01_ok = (f.l01_token == KPPHS_L01_MAGIC)
            && (!st.epoch_started || f.n > st.last_n)
            && (f.n <= f.n_star)
            && (f.n_h > 0)
            && (f.d_h != 0);
        if l01_ok {
            st.kill_latched = false;
            st.trap_latched = false;
            st.k00 = 0;
            st.k01 = 0;
            st.k11 = 0;
            st.last_n = f.n;
            st.epoch_started = true;
            st.wal_tag = wal_advance(
                st.wal_tag, f.n, KPPHS_GATE_HOLD, KPPHS_RSN_L01_RECOVERED,
                0, 0, 0, 0, true,
            );
            return make_out(st, KPPHS_GATE_HOLD, KPPHS_RSN_L01_RECOVERED, false, false, 0, 0, 0, 0);
        }
        st.kill_latched = true;
        st.wal_tag = wal_advance(
            st.wal_tag, f.n, KPPHS_GATE_KILL, KPPHS_RSN_KILL_BAD_L01,
            0, st.k00, st.k01, st.k11, false,
        );
        return make_out(st, KPPHS_GATE_KILL, KPPHS_RSN_KILL_BAD_L01, false, false, 0, 0, 0, 0);
    }

    if st.kill_latched {
        st.wal_tag = wal_advance(
            st.wal_tag, f.n, KPPHS_GATE_KILL, KPPHS_RSN_KILL_LATCHED,
            0, st.k00, st.k01, st.k11, false,
        );
        return make_out(st, KPPHS_GATE_KILL, KPPHS_RSN_KILL_LATCHED, false, false, 0, 0, 0, 0);
    }

    let mut kill_rsn = 0u8;
    if st.epoch_started && f.n <= st.last_n {
        kill_rsn = KPPHS_RSN_KILL_REPLAY_CLOCK;
    } else if f.n > f.n_star {
        kill_rsn = KPPHS_RSN_KILL_HORIZON;
    } else if f.shift == 0
        || f.shift > 7
        || f.d_o == 0
        || f.d_tol == 0
        || f.d_alpha == 0
        || f.d_h == 0
        || f.phi0 < -KPPHS_MAX_PHI
        || f.phi0 > KPPHS_MAX_PHI
        || f.phi1 < -KPPHS_MAX_PHI
        || f.phi1 > KPPHS_MAX_PHI
    {
        kill_rsn = KPPHS_RSN_KILL_BAD_PARAM;
    } else if f.n_h <= 0 {
        kill_rsn = KPPHS_RSN_KILL_BARRIER_POLE;
    } else if f.inv_defect != 0 {
        kill_rsn = KPPHS_RSN_KILL_INVOLUTION;
    } else if f.wit_tag != 0 && f.wit_tag == f.cand_tag {
        kill_rsn = KPPHS_RSN_KILL_SELF_WITNESS;
    }

    if kill_rsn != 0 {
        st.kill_latched = true;
        st.wal_tag = wal_advance(
            st.wal_tag, f.n, KPPHS_GATE_KILL, kill_rsn,
            0, st.k00, st.k01, st.k11, false,
        );
        return make_out(st, KPPHS_GATE_KILL, kill_rsn, false, false, 0, 0, 0, 0);
    }

    st.last_n = f.n;
    st.epoch_started = true;

    if st.trap_latched {
        st.wal_tag = wal_advance(
            st.wal_tag, f.n, KPPHS_GATE_TRAP, KPPHS_RSN_TRAP_LATCHED,
            0, st.k00, st.k01, st.k11, false,
        );
        return make_out(st, KPPHS_GATE_TRAP, KPPHS_RSN_TRAP_LATCHED, false, false, 0, 0, 0, 0);
    }

    let g00 = ((f.phi0 as i32) * (f.phi0 as i32)) as i16;
    let g01 = ((f.phi0 as i32) * (f.phi1 as i32)) as i16;
    let g11 = ((f.phi1 as i32) * (f.phi1 as i32)) as i16;

    let kc00 = kpphs_step_s(st.k00, g00, f.shift);
    let kc01 = kpphs_step_s(st.k01, g01, f.shift);
    let kc11 = kpphs_step_s(st.k11, g11, f.shift);

    let d00 = (kc00 as i32) - (g00 as i32);
    let d01 = (kc01 as i32) - (g01 as i32);
    let d11 = (kc11 as i32) - (g11 as i32);

    let e00 = d00.unsigned_abs() as u64;
    let e01 = d01.unsigned_abs() as u64;
    let e11 = d11.unsigned_abs() as u64;

    let n_o = (e00 * e00) + 2 * (e01 * e01) + (e11 * e11);

    let w_pass = (f.d_alpha as u64) * (f.d_o as u64);
    let w_perp = n_o * (f.n_alpha as u64);
    let w_tot = w_pass + w_perp;
    let null_dom = w_perp > w_pass;

    if n_o > 0 && f.comm_norm == 0 {
        st.trap_latched = true;
        st.wal_tag = wal_advance(
            st.wal_tag, f.n, KPPHS_GATE_TRAP, KPPHS_RSN_TRAP_DARK_SUBSPACE,
            n_o, st.k00, st.k01, st.k11, false,
        );
        return make_out(
            st, KPPHS_GATE_TRAP, KPPHS_RSN_TRAP_DARK_SUBSPACE, false, null_dom,
            n_o, w_pass, w_perp, w_tot,
        );
    }

    st.k00 = kc00;
    st.k01 = kc01;
    st.k11 = kc11;

    let tol_ok = kpphs_rat64_le(n_o, f.d_o as u64, f.n_tol as u64, f.d_tol as u64);

    let (gate, rsn, com) = if !tol_ok {
        (KPPHS_GATE_HOLD, KPPHS_RSN_HOLD_RELAXING, false)
    } else if f.commit_req == 0 || f.ext_wit_ok == 0 || f.wit_tag == 0 || st.commit_count == 0xFFFF {
        (KPPHS_GATE_HOLD, KPPHS_RSN_HOLD_NO_WITNESS, false)
    } else {
        st.commit_count += 1;
        (KPPHS_GATE_OPEN, KPPHS_RSN_OPEN_AUTH, true)
    };

    st.wal_tag = wal_advance(
        st.wal_tag, f.n, gate, rsn, n_o, st.k00, st.k01, st.k11, false,
    );
    make_out(st, gate, rsn, com, null_dom, n_o, w_pass, w_perp, w_tot)
}
