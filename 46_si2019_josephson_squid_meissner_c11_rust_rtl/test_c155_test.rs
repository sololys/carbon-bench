extern crate jsm155;

use jsm155::*;

fn main() {
    let mut ctx = Jsm155Ctx::new();
    assert_eq!(ctx.state, STATE_HOLD);

    let mut inp = Jsm155Input {
        seq_tick: 1,
        temp_uk: 10_000,
        freq_khz: 10_000_000,
        shapiro_pv: 20_678_338,
        loop_ph: 400,
        ic_na: 1_200,
        bias_na: 300,
        dphi_awb_ns: 25,
        shapiro_n: 1,
        flags: FLAG_ZFC_INNER_OK | FLAG_RDUMP_RELIEF_OK | FLAG_W_EXT_VALID | FLAG_HPIS_PERMIT | FLAG_CLAIM_OPEN,
    };

    let o1 = jsm155_step(&mut ctx, &inp);
    assert_eq!(o1.state, STATE_OPEN);
    assert_eq!(o1.voltage_mv, 5000);
    assert_eq!(o1.pi_comb, 0);

    // Single-bowl beta_L <= 1 (200 pH * 1200 nA = 240_000 < 329_107) without claim_open -> HOLD
    inp.seq_tick = 2;
    inp.loop_ph = 200;
    inp.flags = FLAG_ZFC_INNER_OK | FLAG_RDUMP_RELIEF_OK | FLAG_W_EXT_VALID | FLAG_HPIS_PERMIT;
    let o2 = jsm155_step(&mut ctx, &inp);
    assert_eq!(o2.state, STATE_HOLD);
    assert_eq!(o2.voltage_mv, 0);
    assert_ne!(o2.pi_comb & RES_NO_DOUBLE_WELL, 0);

    // Thermal R breach (16_000 uK > 15_000 uK) -> sticky KILL
    inp.seq_tick = 3;
    inp.loop_ph = 400;
    inp.temp_uk = 16_000;
    let o3 = jsm155_step(&mut ctx, &inp);
    assert_eq!(o3.state, STATE_KILL);
    assert_eq!(o3.crowbar_active, 1);

    // Rising-edge L01 reset while still hot (16_000 uK) -> rejected (trip-free)
    inp.seq_tick = 4;
    inp.flags |= FLAG_L01_RESET;
    let o4 = jsm155_step(&mut ctx, &inp);
    assert_eq!(o4.state, STATE_KILL);

    // Drop reset line, cool to 10_000 uK, then rising-edge L01 reset -> strictly HOLD (0 mV)
    inp.seq_tick = 5;
    inp.temp_uk = 10_000;
    inp.flags &= !FLAG_L01_RESET;
    let _ = jsm155_step(&mut ctx, &inp);

    inp.seq_tick = 6;
    inp.flags = FLAG_ZFC_INNER_OK | FLAG_RDUMP_RELIEF_OK | FLAG_L01_RESET;
    let o6 = jsm155_step(&mut ctx, &inp);
    assert_eq!(o6.state, STATE_HOLD);
    assert_eq!(o6.voltage_mv, 0);
}
