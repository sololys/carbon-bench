//! CARBON 143 — test_c143_test.rs
//! Paritetsdriver som lenker mot frittstaende #![no_std]-kraten shock_horizon_sluice.

extern crate shock_horizon_sluice as sluice;

use sluice::{shock_horizon_step, ShockHorizonCfg, ShockHorizonIn, ShockHorizonRegs};
use std::env;
use std::fs;

fn parse_u32_auto(s: &str, hex: bool) -> u32 {
    if hex {
        u32::from_str_radix(s, 16).expect("u32 hex")
    } else {
        s.parse::<u32>().expect("u32 dec")
    }
}

fn parse_i64_hex(s: &str) -> i64 {
    u64::from_str_radix(s, 16).expect("u64 hex") as i64
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let txt = fs::read_to_string(&args[1]).expect("les shock_trace.txt");
    let mut regs = ShockHorizonRegs::por_init();

    for (cyc, line) in txt.lines().filter(|l| !l.trim().is_empty()).enumerate() {
        let p: Vec<&str> = line.split_whitespace().collect();
        let inp = ShockHorizonIn {
            ext_kill_in: parse_u32_auto(p[0], false) != 0,
            l01_key_raw: parse_u32_auto(p[1], false) != 0,
            l01_token: parse_u32_auto(p[2], true),
            eval_valid: parse_u32_auto(p[3], false) != 0,
            seq_tick: parse_u32_auto(p[4], false),
            c_prof: [
                parse_i64_hex(p[5]),
                parse_i64_hex(p[6]),
                parse_i64_hex(p[7]),
                parse_i64_hex(p[8]),
            ],
            cand_id: parse_u32_auto(p[9], true),
            wit_id: parse_u32_auto(p[10], true),
        };
        let cfg = ShockHorizonCfg {
            delta_x: parse_i64_hex(p[11]),
            j_min: parse_i64_hex(p[12]),
            c_min_active: parse_i64_hex(p[13]),
            k_horizon: parse_u32_auto(p[14], false) as u8,
            comp_trap_limit: parse_u32_auto(p[15], false) as u8,
        };
        let out = shock_horizon_step(&mut regs, &inp, &cfg);
        println!(
            "SCYC={:02X} ST={:02X} RSN={:02X} ACT={} MV={:04X} KL={} TL={} BV={} STR={:02X} CNT={:04X}",
            cyc, out.state_out, out.reason_out, u8::from(out.actuate_5v),
            out.voltage_mv_out, u8::from(out.kill_latched), u8::from(out.trap_latched),
            u8::from(out.boot_verified), out.comp_streak, out.commit_count
        );
    }
}
