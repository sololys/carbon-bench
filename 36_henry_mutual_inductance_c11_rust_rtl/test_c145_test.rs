//! CARBON 145 — test_c145_test.rs
//! Paritetsdriver som lenker mot frittstaende #![no_std]-kraten henry_mutual_inductance_sluice.

extern crate henry_mutual_inductance_sluice as sluice;

use sluice::{henry_bridge_step, HenryBridgeCfg, HenryBridgeIn, HenryBridgeRegs};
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

fn parse_i64_hex(s: &str) -> i64 {
    u64::from_str_radix(s, 16).expect("u64 hex") as i64
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let txt = fs::read_to_string(&args[1]).expect("les henry_trace.txt");
    let mut regs = HenryBridgeRegs::por_init();

    for (cyc, line) in txt.lines().filter(|l| !l.trim().is_empty()).enumerate() {
        let p: Vec<&str> = line.split_whitespace().collect();
        let inp = HenryBridgeIn {
            ext_kill_in: parse_u32_auto(p[0], false) != 0,
            l01_key_raw: parse_u32_auto(p[1], false) != 0,
            l01_token: parse_u32_auto(p[2], true),
            eval_valid: parse_u32_auto(p[3], false) != 0,
            seq_tick: parse_u32_auto(p[4], false),
            i1_ma: parse_i32_hex(p[5]),
            i2_ma: parse_i32_hex(p[6]),
            di1_ma: parse_i32_hex(p[7]),
            di2_ma: parse_i32_hex(p[8]),
            dphi11_nwb: parse_i32_hex(p[9]),
            dphi21_nwb: parse_i32_hex(p[10]),
            dphi12_nwb: parse_i32_hex(p[11]),
            cand_id: parse_u32_auto(p[12], true),
            wit_id: parse_u32_auto(p[13], true),
        };
        let cfg = HenryBridgeCfg {
            i_sat_max_ma: parse_i32_hex(p[14]),
            i_bleed_max_ma: parse_i32_hex(p[15]),
            di_min_ma: parse_i32_hex(p[16]),
            l_kill_uh: parse_i32_hex(p[17]),
            l_warn_uh: parse_i32_hex(p[18]),
            m_min_uh: parse_i32_hex(p[19]),
            tau_rec: parse_i64_hex(p[20]),
            asym_trap_limit: parse_u32_auto(p[21], false) as u8,
        };
        let out = henry_bridge_step(&mut regs, &inp, &cfg);
        println!(
            "HCYC={:02X} ST={:02X} RSN={:02X} ACT={} MV={:04X} KL={} TL={} BV={} STR={:02X} CNT={:04X}",
            cyc, out.state_out, out.reason_out, u8::from(out.actuate_5v),
            out.voltage_mv_out, u8::from(out.kill_latched), u8::from(out.trap_latched),
            u8::from(out.boot_verified), out.asym_streak, out.commit_count
        );
    }
}
