//! CARBON 142 — test_c142_test.rs
//! Paritetsdriver som lenker mot frittstaende #![no_std]-krater for shell + lifo.

extern crate radial_lifo_sluice as lifo;
extern crate radial_shell_sluice as sluice;

use lifo::{radial_lifo_step, RadialLifoCfg, RadialLifoIn, RadialLifoRegs};
use sluice::{radial_shell_step, RadialShellCfg, RadialShellIn, RadialShellRegs};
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
    let txt = fs::read_to_string(&args[1]).expect("les shell trace");
    let mut regs = RadialShellRegs::por_init();

    for (cyc, line) in txt.lines().filter(|l| !l.trim().is_empty()).enumerate() {
        let p: Vec<&str> = line.split_whitespace().collect();
        let inp = RadialShellIn {
            ext_kill_in: parse_u32_auto(p[0], false) != 0,
            l01_key_raw: parse_u32_auto(p[1], false) != 0,
            l01_token: parse_u32_auto(p[2], true),
            eval_valid: parse_u32_auto(p[3], false) != 0,
            seq_tick: parse_u32_auto(p[4], false),
            xi: parse_i64_hex(p[5]),
            f_pos: [parse_i64_hex(p[6]), parse_i64_hex(p[7]), parse_i64_hex(p[8])],
            f_neg: [parse_i64_hex(p[9]), parse_i64_hex(p[10]), parse_i64_hex(p[11])],
            cand_id: parse_u32_auto(p[12], true),
            wit_id: parse_u32_auto(p[13], true),
        };
        let cfg = RadialShellCfg {
            xi_min: parse_i64_hex(p[14]),
            xi_max: parse_i64_hex(p[15]),
            pi_tol: parse_i64_hex(p[16]),
            f_min_active: parse_i64_hex(p[17]),
            radial_shift_k: parse_u32_auto(p[18], false) as u8,
            asym_trap_limit: parse_u32_auto(p[19], false) as u8,
        };
        let out = radial_shell_step(&mut regs, &inp, &cfg);
        println!(
            "CYC={:02X} ST={:02X} RSN={:02X} ACT={} MV={:04X} KL={} TL={} BV={} STR={:02X} CNT={:04X}",
            cyc, out.state_out, out.reason_out, u8::from(out.actuate_5v),
            out.voltage_mv_out, u8::from(out.kill_latched), u8::from(out.trap_latched),
            u8::from(out.boot_verified), out.asym_streak, out.commit_count
        );
    }

    let ltxt = fs::read_to_string(&args[2]).expect("les lifo trace");
    let mut lregs = RadialLifoRegs::por_init();
    for (cyc, line) in ltxt.lines().filter(|l| !l.trim().is_empty()).enumerate() {
        let p: Vec<&str> = line.split_whitespace().collect();
        let inp = RadialLifoIn {
            ext_kill_in: parse_u32_auto(p[0], false) != 0,
            l01_key_raw: parse_u32_auto(p[1], false) != 0,
            l01_token: parse_u32_auto(p[2], true),
            op_mode: parse_u32_auto(p[3], false) as u8,
            phase_tag_in: parse_u32_auto(p[4], false) as u8,
            seq_tick: parse_u32_auto(p[5], false),
            theta_sample: parse_i64_hex(p[6]),
            cand_id: parse_u32_auto(p[7], true),
            wit_id: parse_u32_auto(p[8], true),
        };
        let cfg = RadialLifoCfg {
            c0_bound: parse_i64_hex(p[9]),
            pi_tol: parse_i64_hex(p[10]),
            f_min_peak: parse_i64_hex(p[11]),
        };
        let out = radial_lifo_step(&mut lregs, &inp, &cfg);
        println!(
            "LCYC={:02X} ST={:02X} RSN={:02X} ACT={} MV={:04X} SP={:02X} KL={} TL={} CNT={:04X}",
            cyc, out.state_out, out.reason_out, u8::from(out.actuate_5v),
            out.voltage_mv_out, out.sp_out, u8::from(out.kill_latched),
            u8::from(out.trap_latched), out.commit_count
        );
    }
}
