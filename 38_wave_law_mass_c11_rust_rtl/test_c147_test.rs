#![forbid(unsafe_code)]

#[path = "wave_law_mass_sluice.rs"]
mod sluice;

use sluice::{WaveCfg, WaveCtx, WaveSample, GATE_HOLD, GATE_KILL, GATE_OPEN, GATE_TRAP};

fn valid_sample(tick: u32, m0: i32, m1: i32, m2: i32, m3: i32) -> WaveSample {
    WaveSample {
        eval_valid: true,
        ext_kill_in: false,
        l01_key_raw: false,
        m0,
        m1,
        m2,
        m3,
        cut_1: 0,
        cut_2: 0,
        cut_3: 0,
        cut_4: 0,
        belnap_t: 1,
        belnap_f: 0,
        seq_tick: tick,
        cand_id: 10,
        wit_id: 101,
    }
}

#[test]
fn c147_rust_full_invariants() {
    let cfg = WaveCfg { cut_trap_lim: 2 };
    let mut ctx = WaveCtx::new();

    assert_eq!(ctx.step(&valid_sample(1, 0, 0, 0, 0), &cfg), GATE_HOLD);
    assert!(!ctx.boot_verified);

    assert_eq!(ctx.step(&valid_sample(2, 5, 6, 0, 0), &cfg), GATE_HOLD);
    assert!(ctx.boot_verified);

    assert_eq!(ctx.step(&valid_sample(3, 5, 6, 0, 0), &cfg), GATE_OPEN);
    assert_eq!(ctx.voltage_mv, 5000);

    // 65-bits positiv ekstremverdi (3 * i32::MAX^2) uten wraparound
    let max_pos = valid_sample(4, 0, i32::MAX, i32::MAX, i32::MAX);
    assert_eq!(ctx.step(&max_pos, &cfg), GATE_OPEN);
    assert_eq!(ctx.m2_mag, 3u64 * (i32::MAX as u64) * (i32::MAX as u64));

    // Død bølge hvitvasker ikke cut_streak
    let mut c1 = valid_sample(5, 5, 6, 0, 0);
    c1.cut_1 = 7;
    assert_eq!(ctx.step(&c1, &cfg), GATE_HOLD);
    assert_eq!(ctx.cut_streak, 1);

    assert_eq!(ctx.step(&valid_sample(6, 0, 0, 0, 0), &cfg), GATE_HOLD);
    assert_eq!(ctx.cut_streak, 1);

    let mut c2 = valid_sample(7, 5, 6, 0, 0);
    c2.cut_3 = -3;
    assert_eq!(ctx.step(&c2, &cfg), GATE_TRAP);
    assert!(ctx.trap_latched);

    // INT32_MIN-gift ved eval_valid = false -> umiddelbar KILL
    let mut poison = valid_sample(8, 5, 6, 0, 0);
    poison.eval_valid = false;
    poison.cut_4 = i32::MIN;
    assert_eq!(ctx.step(&poison, &cfg), GATE_KILL);
    assert!(ctx.kill_latched);
}
