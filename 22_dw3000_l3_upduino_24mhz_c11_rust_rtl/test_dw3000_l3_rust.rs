//! carbon-bench // Cell 22 — test_dw3000_l3_rust.rs
//! Lockstep 18-vector verification against `test_dw3000_l3_c11.c` (`diff -u == 0`).

extern crate dw3000_l3_gate;

use dw3000_l3_gate::{
    crc16_ccitt, Dw3000L3Input, Dw3000L3State, DW3000_TICK_MASK40,
    DW3000_T_TURNAROUND_TICKS, DW3000_VERDICT_OPEN,
};

struct TestVec {
    id: &'static str,
    inp: Dw3000L3Input,
    exp_verdict: u8,
    exp_mask: u8,
    exp_ticks: u64,
    exp_epoch: u64,
    exp_cnt: u32,
}

fn main() {
    assert_eq!(crc16_ccitt(b"123456789"), 0x29B1);

    let mut st = Dw3000L3State::new(2);
    let turn = DW3000_T_TURNAROUND_TICKS;
    let wrap_tx: u64 = 0x0000_00FF_FFFF_F000;
    let wrap_rx: u64 = wrap_tx.wrapping_add(turn).wrapping_add(426) & DW3000_TICK_MASK40;

    let vecs: [TestVec; 18] = [
        TestVec { id: "D01", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 1000,    t_rx_ticks: 1000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 1, w_ext_tag: 0xA5 }, exp_verdict: 0xA5, exp_mask: 0x1, exp_ticks: 426,  exp_epoch: 1, exp_cnt: 1  },
        TestVec { id: "D02", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 5000,    t_rx_ticks: 5000 + turn + 8525, sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 2, w_ext_tag: 0xA5 }, exp_verdict: 0xA5, exp_mask: 0x1, exp_ticks: 8525, exp_epoch: 2, exp_cnt: 2  },
        TestVec { id: "D03", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: wrap_tx, t_rx_ticks: wrap_rx,            sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 3, w_ext_tag: 0xA5 }, exp_verdict: 0xA5, exp_mask: 0x1, exp_ticks: 426,  exp_epoch: 3, exp_cnt: 3  },
        TestVec { id: "D04", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 3, w_ext_tag: 0xA5 }, exp_verdict: 0x3C, exp_mask: 0x0, exp_ticks: 426,  exp_epoch: 3, exp_cnt: 4  },
        TestVec { id: "D05", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 4, w_ext_tag: 0x00 }, exp_verdict: 0x3C, exp_mask: 0x0, exp_ticks: 426,  exp_epoch: 3, exp_cnt: 5  },
        TestVec { id: "D06", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 4, w_ext_tag: 0xA5 }, exp_verdict: 0xA5, exp_mask: 0x1, exp_ticks: 426,  exp_epoch: 4, exp_cnt: 6  },
        TestVec { id: "D07", inp: Dw3000L3Input { measurement_valid: false, spi_frame_err: true,  async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 0,       t_rx_ticks: 0,                  sts_auth_ok: false, phase_b_sig_ok: false, epoch_in: 0, w_ext_tag: 0x00 }, exp_verdict: 0x3C, exp_mask: 0x0, exp_ticks: 426,  exp_epoch: 4, exp_cnt: 6  },
        TestVec { id: "D08", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 5, w_ext_tag: 0xA5 }, exp_verdict: 0xA5, exp_mask: 0x1, exp_ticks: 426,  exp_epoch: 5, exp_cnt: 7  },
        TestVec { id: "D09", inp: Dw3000L3Input { measurement_valid: false, spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 0,       t_rx_ticks: 0,                  sts_auth_ok: false, phase_b_sig_ok: false, epoch_in: 0, w_ext_tag: 0x00 }, exp_verdict: 0xA5, exp_mask: 0x1, exp_ticks: 426,  exp_epoch: 5, exp_cnt: 7  },
        TestVec { id: "D10", inp: Dw3000L3Input { measurement_valid: false, spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 0,       t_rx_ticks: 0,                  sts_auth_ok: false, phase_b_sig_ok: false, epoch_in: 0, w_ext_tag: 0x00 }, exp_verdict: 0x3C, exp_mask: 0x0, exp_ticks: 426,  exp_epoch: 5, exp_cnt: 7  },
        TestVec { id: "D11", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 8526, sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 6, w_ext_tag: 0xA5 }, exp_verdict: 0x00, exp_mask: 0x6, exp_ticks: 8526, exp_epoch: 5, exp_cnt: 8  },
        TestVec { id: "D12", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: true,  t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 7, w_ext_tag: 0xA5 }, exp_verdict: 0x5A, exp_mask: 0x6, exp_ticks: 426,  exp_epoch: 5, exp_cnt: 9  },
        TestVec { id: "D13", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: true,  key_clear_req: true,  t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 7, w_ext_tag: 0xA5 }, exp_verdict: 0x3C, exp_mask: 0x0, exp_ticks: 426,  exp_epoch: 5, exp_cnt: 10 },
        TestVec { id: "D14", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 7, w_ext_tag: 0xA5 }, exp_verdict: 0xA5, exp_mask: 0x1, exp_ticks: 426,  exp_epoch: 7, exp_cnt: 11 },
        TestVec { id: "D15", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn,        sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 8, w_ext_tag: 0xA5 }, exp_verdict: 0x00, exp_mask: 0x6, exp_ticks: 0,    exp_epoch: 7, exp_cnt: 12 },
        TestVec { id: "D16", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: true,  key_clear_req: true,  t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn + 426,  sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 8, w_ext_tag: 0xA5 }, exp_verdict: 0x3C, exp_mask: 0x0, exp_ticks: 426,  exp_epoch: 7, exp_cnt: 13 },
        TestVec { id: "D17", inp: Dw3000L3Input { measurement_valid: true,  spi_frame_err: false, async_kill_n: true,  l01_hw_key_clear: false, key_clear_req: false, t_tx_ticks: 9000,    t_rx_ticks: 9000 + turn - 1,    sts_auth_ok: true,  phase_b_sig_ok: true,  epoch_in: 8, w_ext_tag: 0xA5 }, exp_verdict: 0x00, exp_mask: 0x6, exp_ticks: 0,    exp_epoch: 7, exp_cnt: 14 },
        TestVec { id: "D18", inp: Dw3000L3Input { measurement_valid: false, spi_frame_err: false, async_kill_n: false, l01_hw_key_clear: true,  key_clear_req: true,  t_tx_ticks: 0,       t_rx_ticks: 0,                  sts_auth_ok: false, phase_b_sig_ok: false, epoch_in: 0, w_ext_tag: 0x00 }, exp_verdict: 0x00, exp_mask: 0x6, exp_ticks: 0,    exp_epoch: 7, exp_cnt: 14 },
    ];

    let mut xor_acc: u32 = 0;
    for v in &vecs {
        let witness = st.step(&v.inp);
        if v.inp.measurement_valid && v.exp_verdict == DW3000_VERDICT_OPEN {
            let w = witness.expect("OPEN measurement must mint Dw3000OpenWitness");
            assert_eq!(w.epoch(), v.exp_epoch);
            assert_eq!(w.net_flight_ticks(), v.exp_ticks);
            assert_ne!(w.w_ext_tag(), 0);
        } else {
            assert!(witness.is_none());
        }

        let got_mask = st.pack_mask();
        let mut diff = ((st.verdict_out ^ v.exp_verdict) as u32)
            | (((got_mask ^ v.exp_mask) as u32) << 8);
        if st.net_flight_ticks_out != v.exp_ticks {
            diff |= 1 << 16;
        }
        if st.last_epoch != v.exp_epoch {
            diff |= 1 << 17;
        }
        if st.valid_frame_cnt != v.exp_cnt {
            diff |= 1 << 18;
        }
        xor_acc |= diff;

        println!(
            "{} verdict=0x{:02x} mask=0x{:x} ticks={} ep={} cnt={} xor=0x{:x}",
            v.id,
            st.verdict_out,
            got_mask,
            st.net_flight_ticks_out,
            st.last_epoch,
            st.valid_frame_cnt,
            diff
        );
    }

    assert_eq!(xor_acc, 0);
}
