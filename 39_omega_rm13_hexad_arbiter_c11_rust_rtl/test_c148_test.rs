#![forbid(unsafe_code)]

#[path = "omega_rm13_hexad_arbiter.rs"]
mod arbiter;

use arbiter::{HexadCtx, HexadSample, GATE_HOLD, GATE_KILL, GATE_OPEN, GATE_TRAP};

fn all_open(tick: u32) -> HexadSample {
    HexadSample {
        eval_valid: true,
        ext_kill_in: false,
        l01_key_raw: false,
        wit_valid: true,
        ch_states: [GATE_OPEN; 6],
        seq_tick: tick,
    }
}

#[test]
fn exhaustive_1536_rm13_codewords_and_priority() {
    let mut ch: usize = 0;
    while ch < 6 {
        let mut b: u16 = 0;
        while b < 256 {
            let code = b as u8;
            let mut ctx = HexadCtx::new();
            assert_eq!(ctx.step(&all_open(1)), GATE_HOLD);
            assert_eq!(ctx.step(&all_open(2)), GATE_OPEN);
            assert_eq!(ctx.voltage_mv, 5000);

            let mut s = all_open(3);
            s.ch_states[ch] = code;
            match code {
                GATE_OPEN => {
                    assert_eq!(ctx.step(&s), GATE_OPEN);
                    assert_eq!(ctx.voltage_mv, 5000);
                }
                GATE_HOLD => {
                    assert_eq!(ctx.step(&s), GATE_HOLD);
                    assert_eq!(ctx.voltage_mv, 0);
                }
                GATE_TRAP => {
                    s.eval_valid = false;
                    assert_eq!(ctx.step(&s), GATE_TRAP);
                    assert!(ctx.trap_latched);
                }
                GATE_KILL => {
                    s.eval_valid = false;
                    assert_eq!(ctx.step(&s), GATE_KILL);
                    assert_eq!(ctx.fault_mask, 1u8 << ch);
                }
                _ => {
                    s.eval_valid = false;
                    assert_eq!(ctx.step(&s), GATE_KILL);
                    assert_eq!(ctx.fault_mask, 0x40u8 | (1u8 << ch));
                }
            }
            b += 1;
        }
        ch += 1;
    }
}
