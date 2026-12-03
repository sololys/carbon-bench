//! CARBON 144 — test_c144_test.rs
//! Paritetsdriver som lenker mot frittstaende #![no_std]-kraten maxwell_plaquette_sluice.

extern crate maxwell_plaquette_sluice as sluice;

use sluice::{maxwell_plaquette_step, MaxwellPlaquetteCfg, MaxwellPlaquetteIn, MaxwellPlaquetteRegs};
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
    let txt = fs::read_to_string(&args[1]).expect("les maxwell_trace.txt");
    let mut regs = MaxwellPlaquetteRegs::por_init();

    for (cyc, line) in txt.lines().filter(|l| !l.trim().is_empty()).enumerate() {
        let p: Vec<&str> = line.split_whitespace().collect();
        let inp = MaxwellPlaquetteIn {
            ext_kill_in: parse_u32_auto(p[0], false) != 0,
            l01_key_raw: parse_u32_auto(p[1], false) != 0,
            l01_token: parse_u32_auto(p[2], true),
            eval_valid: parse_u32_auto(p[3], false) != 0,
            seq_tick: parse_u32_auto(p[4], false),
            x1: parse_i32_hex(p[5]),
            x2: parse_i32_hex(p[6]),
            y1: parse_i32_hex(p[7]),
            y2: parse_i32_hex(p[8]),
            dx: parse_i32_hex(p[9]),
            dy: parse_i32_hex(p[10]),
            cand_id: parse_u32_auto(p[11], true),
            wit_id: parse_u32_auto(p[12], true),
        };
        let cfg = MaxwellPlaquetteCfg {
            dx_min: parse_i32_hex(p[13]),
            dy_min: parse_i32_hex(p[14]),
            f_min_active: parse_i32_hex(p[15]),
            tau_int: parse_i64_hex(p[16]),
            curl_trap_limit: parse_u32_auto(p[17], false) as u8,
        };
        let out = maxwell_plaquette_step(&mut regs, &inp, &cfg);
        println!(
            "MCYC={:02X} ST={:02X} RSN={:02X} ACT={} MV={:04X} KL={} TL={} BV={} STR={:02X} CNT={:04X}",
            cyc, out.state_out, out.reason_out, u8::from(out.actuate_5v),
            out.voltage_mv_out, u8::from(out.kill_latched), u8::from(out.trap_latched),
            u8::from(out.boot_verified), out.curl_streak, out.commit_count
        );
    }
}
