//! CARBON 146 — test_c146_test.rs
//! Paritetsdriver som lenker mot frittstaende #![no_std]-kraten kpod_phase_mirror.

extern crate kpod_phase_mirror as sluice;

use sluice::{kpod_phase_mirror_step, KpodPhaseMirrorIn, KpodPhaseMirrorRegs};
use std::env;
use std::fs;

fn parse_u32_auto(s: &str, hex: bool) -> u32 {
    if hex {
        u32::from_str_radix(s, 16).expect("u32 hex")
    } else {
        s.parse::<u32>().expect("u32 dec")
    }
}

fn parse_i32_hex(s: &str) -> i32 {
    u32::from_str_radix(s, 16).expect("u32 hex") as i32
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let txt = fs::read_to_string(&args[1]).expect("les kpod_trace.txt");
    let mut regs = KpodPhaseMirrorRegs::por_init();

    for (cyc, line) in txt.lines().filter(|l| !l.trim().is_empty()).enumerate() {
        let p: Vec<&str> = line.split_whitespace().collect();
        let inp = KpodPhaseMirrorIn {
            ext_kill_in: parse_u32_auto(p[0], false) != 0,
            l01_key_raw: parse_u32_auto(p[1], false) != 0,
            l01_token: parse_u32_auto(p[2], true),
            eval_valid: parse_u32_auto(p[3], false) != 0,
            seq_tick: parse_u32_auto(p[4], false),
            capsule_anchor: parse_u32_auto(p[5], true),
            o2_ppb: parse_i32_hex(p[6]),
            h2o_ppb: parse_i32_hex(p[7]),
            delta_um_s: parse_i32_hex(p[8]),
            deq_um_s: parse_i32_hex(p[9]),
            hpis_ok: parse_u32_auto(p[10], false) != 0,
            wal_synced: parse_u32_auto(p[11], false) != 0,
            cand_id: parse_u32_auto(p[12], true),
            wit_id: parse_u32_auto(p[13], true),
        };
        let trap_lim = parse_u32_auto(p[14], false) as u8;
        let out = kpod_phase_mirror_step(&mut regs, &inp, trap_lim);
        println!(
            "KCYC={:02X} ST={:02X} RSN={:02X} KGS={:02X} ACT={} MV={:04X} PD={:08X} RD={:016X} PQ={:08X} RQ={:016X} KL={} TL={} CNT={:04X}",
            cyc,
            out.state_out,
            out.reason_out,
            out.kgs_dir_out,
            u8::from(out.actuate_5v),
            out.voltage_mv_out,
            out.p_delta_out as u32,
            out.r_delta_out as u64,
            out.p_deq_out as u32,
            out.r_deq_out as u64,
            u8::from(out.kill_latched),
            u8::from(out.trap_latched),
            out.commit_count
        );
    }
}
