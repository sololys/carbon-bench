//! carbon-bench // Cell 26 — test_acc_gate_v03_rust.rs
//! 24-Vector Lockstep Runner for `#![no_std]` `acc_gate_v03` crate.

extern crate acc_gate_v03;

use acc_gate_v03::{
    AccFrameV03, AccSluice, ACC_L01_TOKEN_MAGIC, ACC_STATE_HOLD,
};

fn make_nominal(n: u32) -> AccFrameV03 {
    AccFrameV03 {
        id_chain_valid: 1,
        ext_wit_prefix: 1,
        commit_req: 1,
        breach_action: ACC_STATE_HOLD,
        cand_tag: 0x0101,
        subj_tag: 0x0202,
        wit_tag: 0x0909,
        val: -4123,
        n,
        n0: 100,
        na: 5,
        dt: 1,
        dt_min: 1,
        dt_max: 4,
        limit: 30000,
        mrn_shift: 2,
        drift_num: 66,
        drift_den: 10000,
        gain_num: 6,
        gain_den: 1,
        noise_num: 6,
        noise_den: 1000,
        tau_num: 10,
        tau_den: 1000,
        decl_c: 800,
        decl_a: 600,
        decl_e: 1000,
        meas_c: 790,
        meas_a: 600,
        meas_e: 1000,
        tol_k: 50,
        l01_reset_stb: 0,
        l01_token: 0,
    }
}

fn main() {
    let mut vecs: [AccFrameV03; 24] = core::array::from_fn(|i| make_nominal(102 + (i as u32)));

    vecs[0].n = 102;

    vecs[1].n = 105;
    vecs[1].ext_wit_prefix = 0;
    vecs[1].wit_tag = 0;

    vecs[2].n = 106;
    vecs[2].subj_tag = 0;

    vecs[3].n = 107;

    vecs[4].n = 108;
    vecs[4].val = 4123;

    vecs[5].n = 109;
    vecs[5].gain_num = 394;

    vecs[6].n = 110;
    vecs[6].gain_num = 393;

    vecs[7].n = 111;
    vecs[7].drift_num = 100;

    vecs[8].n = 112;
    vecs[8].decl_c = 900; vecs[8].decl_a = 800; vecs[8].decl_e = 1000;
    vecs[8].meas_c = 100; vecs[8].meas_a = 0;   vecs[8].meas_e = 0;

    vecs[9].n = 113;

    vecs[10].n = 114;
    vecs[10].l01_reset_stb = 1;
    vecs[10].l01_token = 0xDEAD_BEEF;

    vecs[11].n = 115;
    vecs[11].l01_reset_stb = 1;
    vecs[11].l01_token = ACC_L01_TOKEN_MAGIC;

    vecs[12].n = 116;
    vecs[12].val = i32::MIN;
    vecs[12].limit = i32::MAX;

    vecs[13].n = 117;
    vecs[13].wit_tag = 0x0101;

    vecs[14].n = 118;

    vecs[15].n = 110;
    vecs[15].l01_reset_stb = 1;
    vecs[15].l01_token = ACC_L01_TOKEN_MAGIC;

    vecs[16].n = 119;
    vecs[16].l01_reset_stb = 1;
    vecs[16].l01_token = ACC_L01_TOKEN_MAGIC;

    vecs[17].n = 120;
    vecs[17].decl_c = 1200;

    vecs[18].n = 121;
    vecs[18].l01_reset_stb = 1;
    vecs[18].l01_token = ACC_L01_TOKEN_MAGIC;

    vecs[19].n = 122;
    vecs[19].dt = 9;

    vecs[20].n = 123;
    vecs[20].l01_reset_stb = 1;
    vecs[20].l01_token = ACC_L01_TOKEN_MAGIC;

    vecs[21].n = 0xFFFF_FFFF;
    vecs[21].n0 = 0xFFFF_FFF0;

    vecs[22].n = 0xFFFF_FFFF;
    vecs[22].n0 = 0xFFFF_FFF0;

    vecs[23].n = 1;
    vecs[23].n0 = 1;
    vecs[23].l01_reset_stb = 1;
    vecs[23].l01_token = ACC_L01_TOKEN_MAGIC;

    let mut sl = AccSluice::new();
    for (idx, v) in vecs.iter().enumerate() {
        let out = sl.step(v);
        println!(
            "V{:02} state=0x{:02x} q=0x{:02x} rsn=0x{:02x} c={} kl={} tl={} cnt={} sbar={} l1={} wal=0x{:08x} pw=0x{:016x}",
            idx + 1,
            out.gate,
            out.q_n,
            out.reason,
            out.commit,
            out.kill_latched,
            out.trap_latched,
            out.commit_count,
            out.s_bar,
            out.profile_l1,
            out.wal_tag,
            out.parity_word
        );
    }
}
