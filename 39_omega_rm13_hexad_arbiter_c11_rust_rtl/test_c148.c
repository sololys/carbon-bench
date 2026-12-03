#if !defined(_POSIX_C_SOURCE) || _POSIX_C_SOURCE < 200809L
#undef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

/* 1. Inkluder SAMTLIGE seks oppstrømssluser (CARBON 142-147) i samme kompilasjonsenhet! */
#include "../33_radial_shell_symmetry_c11_rust_rtl/radial_shell_sluice.h"
#include "../34_shock_horizon_gradient_c11_rust_rtl/shock_horizon_sluice.h"
#include "../35_maxwell_plaquette_c11_rust_rtl/maxwell_plaquette_sluice.h"
#include "../36_henry_mutual_inductance_c11_rust_rtl/henry_mutual_inductance_sluice.h"
#include "../37_kpod_phase_mirror_kgs_c11_rust_rtl/kpod_phase_mirror.h"
#include "../38_wave_law_mass_c11_rust_rtl/wave_law_mass_sluice.h"

/* 2. Inkluder CARBON 148 RM(1,3) sekstett-arbiter + Durable-First WAL */
#include "omega_rm13_hexad_arbiter.h"
#include "omega_rm13_hexad_wal.h"

static hexad_sample_t make_all_open_sample(uint32_t tick) {
    hexad_sample_t s;
    s.eval_valid  = true;
    s.ext_kill_in = false;
    s.l01_key_raw = false;
    s.wit_valid   = true;
    for (uint32_t i = 0u; i < 6u; ++i) {
        s.ch_states[i] = (uint8_t)RM13_GATE_OPEN;
    }
    s.seq_tick = tick;
    return s;
}

static rm13_gate_t pulse_l01(hexad_ctx_t *ctx, const hexad_sample_t *base) {
    hexad_sample_t s = *base;
    s.eval_valid  = false;
    s.l01_key_raw = true;
    (void)hexad_arbiter_step(ctx, &s);
    (void)hexad_arbiter_step(ctx, &s);
    rm13_gate_t out = hexad_arbiter_step(ctx, &s);
    s.l01_key_raw = false;
    (void)hexad_arbiter_step(ctx, &s);
    (void)hexad_arbiter_step(ctx, &s);
    return out;
}

static void test_exhaustive_256_rm13_codewords(void) {
    for (uint32_t ch = 0u; ch < 6u; ++ch) {
        for (uint32_t byte_val = 0u; byte_val < 256u; ++byte_val) {
            hexad_ctx_t ctx;
            hexad_arbiter_init(&ctx);

            /* Bring arbiter opp til OPEN (5000 mV) først */
            hexad_sample_t s1 = make_all_open_sample(1u);
            assert(hexad_arbiter_step(&ctx, &s1) == RM13_GATE_HOLD);
            hexad_sample_t s2 = make_all_open_sample(2u);
            assert(hexad_arbiter_step(&ctx, &s2) == RM13_GATE_OPEN);
            assert(ctx.voltage_mv == 5000u);

            /* Injiser byte_val på kanal ch (selv ved eval_valid = false for feilkoder!) */
            hexad_sample_t s3 = make_all_open_sample(3u);
            s3.ch_states[ch] = (uint8_t)byte_val;

            if (byte_val == 0xA5u) {
                assert(hexad_arbiter_step(&ctx, &s3) == RM13_GATE_OPEN);
                assert(ctx.voltage_mv == 5000u);
            } else if (byte_val == 0x3Cu) {
                assert(hexad_arbiter_step(&ctx, &s3) == RM13_GATE_HOLD);
                assert(ctx.voltage_mv == 0u && !ctx.kill_latched && !ctx.trap_latched);
            } else if (byte_val == 0x5Au) {
                s3.eval_valid = false; /* Bevis at TRAP låser også utenom eval_valid */
                assert(hexad_arbiter_step(&ctx, &s3) == RM13_GATE_TRAP);
                assert(ctx.trap_latched && ctx.voltage_mv == 0u);
            } else if (byte_val == 0x00u) {
                s3.eval_valid = false;
                assert(hexad_arbiter_step(&ctx, &s3) == RM13_GATE_KILL);
                assert(ctx.kill_latched && ctx.voltage_mv == 0u);
                assert(ctx.fault_mask == (uint8_t)(1u << ch));
            } else {
                /* Alle 252 ikke-RM(1,3)-kodeord -> umiddelbar KILL + bit 6 (0x40) + kanalbit! */
                s3.eval_valid = false;
                assert(hexad_arbiter_step(&ctx, &s3) == RM13_GATE_KILL);
                assert(ctx.kill_latched && ctx.voltage_mv == 0u);
                uint8_t expected_mask = (uint8_t)(0x40u | (1u << ch));
                assert(ctx.fault_mask == expected_mask);
            }
        }
    }
}

static void test_live_six_cell_cascade_c142_to_c147(void) {
    /* Instansier alle seks ekte oppstrømssluser + CARBON 148 hovedarbiter */
    radial_shell_regs_t r142;
    radial_shell_por_init(&r142);
    radial_shell_cfg_t cfg142 = { .xi_min = 100, .xi_max = 1000, .pi_tol = 0, .f_min_active = 10, .radial_shift_k = 0u, .asym_trap_limit = 2u };

    shock_horizon_regs_t r143;
    shock_horizon_por_init(&r143);
    shock_horizon_cfg_t cfg143 = { .delta_x = 1000, .j_min = 200, .c_min_active = 10, .k_horizon = 4u, .comp_trap_limit = 2u };

    maxwell_plaquette_regs_t r144;
    maxwell_plaquette_por_init(&r144);
    maxwell_plaquette_cfg_t cfg144 = { .dx_min = 10, .dy_min = 10, .f_min_active = 5, .tau_int = 0, .curl_trap_limit = 2u };

    henry_bridge_regs_t r145;
    henry_bridge_por_init(&r145);
    henry_bridge_cfg_t cfg145 = {
        .i_sat_max_ma = 5000, .i_bleed_max_ma = 50, .di_min_ma = 100,
        .l_kill_uh = 10, .l_warn_uh = 20, .m_min_uh = 15, .tau_rec = 100, .asym_trap_limit = 2u
    };

    kpod_phase_mirror_regs_t r146;
    kpod_phase_mirror_por_init(&r146);

    wave_ctx_t r147;
    wave_sluice_init(&r147);
    wave_cfg_t cfg147 = { .cut_trap_lim = 2u };

    hexad_ctx_t arb;
    hexad_arbiter_init(&arb);

    /* Kjør 3 grønne klokkeslag gjennom hele sekstetten:
     *   Slag 1: alle 6 oppstrømssluser + arbiter i oppstarts-HOLD (0 mV)
     *   Slag 2: alle 6 oppstrømssluser går til OPEN (0xA5), arbiter er nå boot_verified -> OPEN (5000 mV)! */
    for (uint32_t t = 1u; t <= 2u; ++t) {
        radial_shell_in_t in142 = {
            .ext_kill_in = false, .l01_key_raw = false, .l01_token = 0u, .eval_valid = true, .seq_tick = t,
            .xi = 500, .f_pos = {100, 200, 300}, .f_neg = {-100, -200, -300}, .cand_id = 10u, .wit_id = 99u
        };
        shock_horizon_in_t in143 = {
            .ext_kill_in = false, .l01_key_raw = false, .l01_token = 0u, .eval_valid = true, .seq_tick = t,
            .c_prof = {100, 100, 100, 100}, .cand_id = 10u, .wit_id = 99u
        };
        maxwell_plaquette_in_t in144 = {
            .ext_kill_in = false, .l01_key_raw = false, .l01_token = 0u, .eval_valid = true, .seq_tick = t,
            .x1 = 50, .x2 = 70, .y1 = 50, .y2 = 70, .dx = 20, .dy = 20, .cand_id = 10u, .wit_id = 99u
        };
        henry_bridge_in_t in145 = {
            .ext_kill_in = false, .l01_key_raw = false, .l01_token = 0u, .eval_valid = true, .seq_tick = t,
            .i1_ma = 500, .i2_ma = 500, .di1_ma = 200, .di2_ma = 200,
            .dphi11_nwb = 6000, .dphi21_nwb = 4000, .dphi12_nwb = 4000, .cand_id = 10u, .wit_id = 99u
        };
        kpod_phase_mirror_in_t in146 = {
            .ext_kill_in = false, .l01_key_raw = false, .l01_token = 0u, .eval_valid = true, .seq_tick = t,
            .capsule_anchor = KPOD_CAPSULE_205B_MAGIC, .o2_ppb = 100, .h2o_ppb = 100,
            .delta_um_s = 450, .deq_um_s = 2100, .hpis_ok = true, .wal_synced = true, .cand_id = 10u, .wit_id = 99u
        };
        wave_sample_t in147 = {
            .eval_valid = true, .ext_kill_in = false, .l01_key_raw = false,
            .m0 = 5, .m1 = 6, .m2 = 0, .m3 = 0, .cut_1 = 0, .cut_2 = 0, .cut_3 = 0, .cut_4 = 0,
            .belnap_t = 1u, .belnap_f = 0u, .seq_tick = t, .cand_id = 10u, .wit_id = 99u
        };

        radial_shell_out_t      o142 = radial_shell_step(&r142, &in142, &cfg142);
        shock_horizon_out_t     o143 = shock_horizon_step(&r143, &in143, &cfg143);
        maxwell_plaquette_out_t o144 = maxwell_plaquette_step(&r144, &in144, &cfg144);
        henry_bridge_out_t      o145 = henry_bridge_step(&r145, &in145, &cfg145);
        kpod_phase_mirror_out_t o146 = kpod_phase_mirror_step(&r146, &in146, 2u);
        gate_state_t            o147 = wave_sluice_step(&r147, &in147, &cfg147);

        hexad_sample_t hs = {
            .eval_valid = true, .ext_kill_in = false, .l01_key_raw = false, .wit_valid = true,
            .ch_states = { o142.state_out, o143.state_out, o144.state_out, o145.state_out, o146.state_out, (uint8_t)o147 },
            .seq_tick = t
        };
        rm13_gate_t ast = hexad_arbiter_step(&arb, &hs);
        if (t == 1u) {
            assert(ast == RM13_GATE_HOLD && arb.voltage_mv == 0u);
        } else {
            assert(ast == RM13_GATE_OPEN && arb.voltage_mv == 5000u);
        }
    }

    /* Slag 3: O2-gjennombrudd (1500 ppb > 1000 ppb) KUN i CARBON 146 mens 142,143,144,145,147 står i OPEN! */
    kpod_phase_mirror_in_t fault146 = {
        .ext_kill_in = false, .l01_key_raw = false, .l01_token = 0u, .eval_valid = true, .seq_tick = 3u,
        .capsule_anchor = KPOD_CAPSULE_205B_MAGIC, .o2_ppb = 1500, .h2o_ppb = 100,
        .delta_um_s = 450, .deq_um_s = 2100, .hpis_ok = true, .wal_synced = true, .cand_id = 10u, .wit_id = 99u
    };
    kpod_phase_mirror_out_t o146_kill = kpod_phase_mirror_step(&r146, &fault146, 2u);
    assert(o146_kill.state_out == KPOD_GATE_KILL && o146_kill.kgs_dir_out == KGS_DIR_NONE);

    hexad_sample_t hs_kill = {
        .eval_valid = true, .ext_kill_in = false, .l01_key_raw = false, .wit_valid = true,
        .ch_states = { 0xA5u, 0xA5u, 0xA5u, 0xA5u, o146_kill.state_out, 0xA5u },
        .seq_tick = 3u
    };
    assert(hexad_arbiter_step(&arb, &hs_kill) == RM13_GATE_KILL);
    assert(arb.kill_latched && arb.voltage_mv == 0u && arb.fault_mask == (uint8_t)(1u << 4u));

    /* Trip-free L01 mens ch[4] fortsatt rapporterer KILL nekter å åpne! */
    assert(pulse_l01(&arb, &hs_kill) == RM13_GATE_KILL);
    assert(arb.kill_latched);

    /* Trip-free TRAP ved L01: mens ch[1] fortsatt står i TRAP (0x5A), slipper L01 kill_latched men LÅSER trap_latched! */
    hexad_sample_t hs_trap_active = {
        .eval_valid = false, .ext_kill_in = false, .l01_key_raw = false, .wit_valid = false,
        .ch_states = { 0x3Cu, 0x5Au, 0x3Cu, 0x3Cu, 0x3Cu, 0x3Cu },
        .seq_tick = 3u
    };
    assert(pulse_l01(&arb, &hs_trap_active) == RM13_GATE_TRAP);
    assert(!arb.kill_latched && arb.trap_latched);

    /* Etter at alle 6 kanaler hviler i HOLD (0x3C), returnerer 2-FF L01 til kald oppstarts-HOLD */
    hexad_sample_t hs_hold = {
        .eval_valid = false, .ext_kill_in = false, .l01_key_raw = false, .wit_valid = false,
        .ch_states = { 0x3Cu, 0x3Cu, 0x3Cu, 0x3Cu, 0x3Cu, 0x3Cu },
        .seq_tick = 3u
    };
    assert(pulse_l01(&arb, &hs_hold) == RM13_GATE_HOLD);
    assert(!arb.kill_latched && !arb.trap_latched && !arb.boot_verified && arb.voltage_mv == 0u);

    /* Replay på første ramme etter L01 (seq_tick == 1 <= last_tick == 2) -> klebrig TRAP! */
    hexad_sample_t hs_replay = make_all_open_sample(1u);
    assert(hexad_arbiter_step(&arb, &hs_replay) == RM13_GATE_TRAP);
    assert(arb.trap_latched && (arb.fault_mask & 0x80u) != 0u);
}

static void test_durable_wal_and_dev_full(void) {
    char tmp_template[] = "/tmp/c148_wal_XXXXXX";
    int tfd = mkstemp(tmp_template);
    assert(tfd >= 0);
    assert(close(tfd) == 0);

    hexad_ctx_t ctx;
    hexad_arbiter_init(&ctx);
    hexad_wal_record_t rec;

    hexad_sample_t s1 = make_all_open_sample(10u);
    assert(hexad_arbiter_step_durable(tmp_template, &ctx, &s1, &rec) == RM13_GATE_HOLD);
    hexad_sample_t s2 = make_all_open_sample(11u);
    assert(hexad_arbiter_step_durable(tmp_template, &ctx, &s2, &rec) == RM13_GATE_OPEN);
    assert(ctx.last_tick == 11u && ctx.voltage_mv == 5000u && rec.voltage_mv == 5000u);

    uint32_t saved_head = ctx.wal_crc_head;
    uint32_t chain_cnt = 0u, chain_head = 0u;
    assert(hexad_wal_verify_chain(tmp_template, &chain_cnt, &chain_head));
    assert(chain_cnt == 2u && chain_head == saved_head);

    if (access("/dev/full", W_OK) == 0) {
        hexad_sample_t s3 = make_all_open_sample(12u);
        assert(hexad_arbiter_step_durable("/dev/full", &ctx, &s3, &rec) == RM13_GATE_KILL);
        assert(ctx.last_tick == 11u && ctx.wal_crc_head == saved_head);
        assert(ctx.kill_latched && ctx.voltage_mv == 0u);
    }

    uint8_t all_bytes[48];
    int rfd = open(tmp_template, O_RDONLY);
    assert(rfd >= 0 && read(rfd, all_bytes, 48u) == 48);
    assert(close(rfd) == 0);
    int wfd = open(tmp_template, O_WRONLY | O_TRUNC);
    assert(wfd >= 0 && write(wfd, &all_bytes[24], 24u) == 24);
    assert(close(wfd) == 0);
    assert(!hexad_wal_verify_chain(tmp_template, &chain_cnt, &chain_head));
    (void)unlink(tmp_template);
}

int main(void) {
    test_exhaustive_256_rm13_codewords();
    test_live_six_cell_cascade_c142_to_c147();
    test_durable_wal_and_dev_full();
    printf("CARBON 148 EXHAUSTIVE 256-RM13 + 6-CELL CASCADE + WAL SELF-TEST: PASS\n");
    return 0;
}
