//! CARBON 140 — `test_nlk_proth_rust.rs`
//! 36-Vector Canonical Parity Runner against `nlk_proth_swar.rs` (`#![no_std]`).

extern crate nlk_proth_swar;
use nlk_proth_swar::*;

const PRIMES_W0: u64 = 0x2820_8A20_A08A_28AC;
const PRIMES_W1: u64 = 0x8002_28A2_0208_8288;
const PRIMES_W2: u64 = 0x8028_2088_20A0_0A08;
const PRIMES_W3: u64 = 0x0802_8228_8008_00A2;

fn make_zero_in() -> NlkProthIn {
    NlkProthIn {
        ext_kill: 0,
        l01_reset_stb: 0,
        l01_token: 0,
        selftest_ok: 0,
        gap_mode: 0,
        bf_u_in: 0,
        bf_v_in: 0,
        bf_w_in: 0,
        cand_bf_u: 0,
        cand_bf_v: 0,
        a_bits: [0; 4],
        b_bits: [0; 4],
        probe_idx: 0,
        ntt_conv_val: 0,
        y_cand_conv: 0,
        seq_num: 0,
        meas_en: 0,
        meas_stale: 0,
        e_err: 0,
        sigma_ref: 0,
        bits_erased: 0,
        q_diss_rj: 0,
        hash_valid: 0,
        wal_ready: 0,
        crash_inject: 0,
        l2_profile: 0,
        hw_verified: 0,
        ext_wit_ok: 0,
        cand_tag: 0,
        wit_tag: 0,
    }
}

fn make_nominal(u: u32, v: u32, w: u32, probe_idx: u8, gap_mode: u8, seq: u32) -> NlkProthIn {
    let (cand_u, cand_v) = proth_butterfly(u, v, w);
    let mut a = [PRIMES_W0, PRIMES_W1, 0, 0];
    let mut b = [PRIMES_W0, PRIMES_W1, 0, 0];
    if gap_mode != 0 {
        a[2] = PRIMES_W2;
        a[3] = PRIMES_W3;
        b[2] = PRIMES_W2;
        b[3] = PRIMES_W3;
    }
    let c = swar_eval256(&a, &b, probe_idx, gap_mode);
    NlkProthIn {
        ext_kill: 0,
        l01_reset_stb: 0,
        l01_token: 0,
        selftest_ok: 0,
        gap_mode,
        bf_u_in: u,
        bf_v_in: v,
        bf_w_in: w,
        cand_bf_u: cand_u,
        cand_bf_v: cand_v,
        a_bits: a,
        b_bits: b,
        probe_idx,
        ntt_conv_val: c,
        y_cand_conv: c,
        seq_num: seq,
        meas_en: 1,
        meas_stale: 0,
        e_err: 2,
        sigma_ref: 10,
        bits_erased: 0,
        q_diss_rj: 0,
        hash_valid: 1,
        wal_ready: 1,
        crash_inject: 0,
        l2_profile: 1,
        hw_verified: 1,
        ext_wit_ok: 1,
        cand_tag: 0x0140,
        wit_tag: 0xBEEF,
    }
}

fn print_vec(idx: u32, s: &NlkProthState) {
    println!(
        "VEC {:02}: {:016X}:0x{:02X}:0x{:02X}:{}:{}:{:09}:{:09}",
        idx,
        s.parity_word(),
        s.gate,
        s.reason,
        s.u_act_mv,
        s.y_out,
        s.bf_u_out,
        s.bf_v_out
    );
}

fn l01_cmd(seq: u32, selftest_ok: u8) -> NlkProthIn {
    let mut inp = make_zero_in();
    inp.l01_reset_stb = 1;
    inp.l01_token = NLK_L01_TOKEN_MAGIC;
    inp.selftest_ok = selftest_ok;
    inp.seq_num = seq;
    inp
}

fn main() {
    let mut s = NlkProthState::new();
    let mut inp: NlkProthIn;

    inp = make_nominal(NLK_PROTH_P - 1, NLK_PROTH_P - 1, NLK_PROTH_P - 1, 30, 0, 1);
    s.step(&inp); print_vec(1, &s);

    inp = make_nominal(NLK_PROTH_P - 1, NLK_PROTH_P - 1, NLK_PROTH_P - 1, 30, 0, 2);
    s.step(&inp); print_vec(2, &s);

    inp = make_nominal(123_456_789, 876_543_210, NLK_PROTH_W8, 63, 0, 3);
    s.step(&inp); print_vec(3, &s);

    inp = make_nominal(555_555_555, 777_777_777, NLK_PROTH_P - 2, 127, 0, 4);
    s.step(&inp); print_vec(4, &s);

    inp = make_nominal(0, NLK_PROTH_P - 1, NLK_PROTH_W8, 128, 0, 5);
    s.step(&inp); print_vec(5, &s);

    inp = make_nominal(314_159_265, 271_828_182, NLK_PROTH_W8, 2, 1, 6);
    s.step(&inp); print_vec(6, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 6, 1, 7);
    s.step(&inp); print_vec(7, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 8);
    inp.a_bits[2] = 1;
    s.step(&inp); print_vec(8, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 9);
    s.step(&inp); print_vec(9, &s);

    s.warm_reset();
    print_vec(10, &s);

    inp = l01_cmd(10, 0);
    s.step(&inp); print_vec(11, &s);

    inp.selftest_ok = 1; inp.seq_num = 11;
    s.step(&inp); print_vec(12, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 11);
    s.step(&inp); print_vec(13, &s);

    inp = l01_cmd(7, 1);
    s.step(&inp); print_vec(14, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 11);
    s.step(&inp);
    inp = l01_cmd(12, 1);
    s.step(&inp); print_vec(15, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 13);
    inp.bf_u_in = NLK_PROTH_P;
    s.step(&inp); print_vec(16, &s);

    inp = l01_cmd(14, 1);
    s.step(&inp);
    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 15);
    inp.cand_bf_v ^= 1;
    s.step(&inp); print_vec(17, &s);

    inp = l01_cmd(16, 1);
    s.step(&inp);
    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 17);
    inp.ntt_conv_val += 1;
    s.step(&inp); print_vec(18, &s);

    inp = l01_cmd(18, 1);
    s.step(&inp);
    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 19);
    inp.bits_erased = 3;
    inp.q_diss_rj = 3 * NLK_LANDAUER_RJ_PER_BIT - 1;
    s.step(&inp); print_vec(19, &s);

    inp = l01_cmd(20, 1);
    s.step(&inp);
    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 21);
    inp.meas_en = 1; inp.sigma_ref = 0;
    s.step(&inp); print_vec(20, &s);

    inp = l01_cmd(22, 1);
    inp.ext_kill = 1;
    s.step(&inp); print_vec(21, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 22);
    s.step(&inp);
    inp = l01_cmd(23, 1);
    s.step(&inp);
    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 24);
    s.step(&inp); print_vec(22, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 25);
    inp.bits_erased = 3;
    inp.q_diss_rj = 3 * NLK_LANDAUER_RJ_PER_BIT;
    s.step(&inp); print_vec(23, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 26);
    inp.wit_tag = inp.cand_tag;
    s.step(&inp); print_vec(24, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 26);
    inp.wit_tag = 0;
    s.step(&inp); print_vec(25, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 26);
    inp.hw_verified = 0;
    s.step(&inp); print_vec(26, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 26);
    inp.wal_ready = 0;
    s.step(&inp); print_vec(27, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 26);
    inp.e_err = 9; inp.sigma_ref = 10;
    s.step(&inp); print_vec(28, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 26);
    inp.crash_inject = 1;
    s.step(&inp); print_vec(29, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 27);
    s.step(&inp); print_vec(30, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 28);
    inp.e_err = 15_001; inp.sigma_ref = 10_000;
    s.step(&inp); print_vec(31, &s);

    inp = l01_cmd(29, 1);
    s.step(&inp);
    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 30);
    s.step(&inp);
    inp = make_nominal(42, 137, NLK_PROTH_W8, 210, 0, 31);
    s.step(&inp); print_vec(32, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 32);
    inp.meas_en = 0;
    s.step(&inp); print_vec(33, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 32);
    inp.e_err = 0x0100_0000; inp.sigma_ref = 0x1000_0000;
    s.step(&inp); print_vec(34, &s);

    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 33);
    inp.e_err = 0x1800_0001; inp.sigma_ref = 0x1000_0000;
    s.step(&inp); print_vec(35, &s);

    inp = l01_cmd(34, 1);
    s.step(&inp);
    inp = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 35);
    inp.bf_u_in = 0x3FFF_FFFF; inp.bf_v_in = 0x3FFF_FFFF; inp.bf_w_in = 0x3FFF_FFFF;
    s.step(&inp); print_vec(36, &s);

    // Hostile u32::MAX check (must NOT panic even in debug builds!)
    let mut s_max = NlkProthState::new();
    let mut in_max = make_nominal(10, 20, NLK_PROTH_W8, 30, 0, 1);
    in_max.bf_u_in = u32::MAX;
    in_max.bf_v_in = u32::MAX;
    in_max.bf_w_in = u32::MAX;
    s_max.step(&in_max);
    assert_eq!(s_max.gate, NLK_GATE_KILL);
    assert_eq!(s_max.kill_latched, 1);
    assert_eq!(s_max.u_act_mv, 0);
}
