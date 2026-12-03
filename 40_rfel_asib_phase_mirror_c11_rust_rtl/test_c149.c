#if !defined(_POSIX_C_SOURCE) || _POSIX_C_SOURCE < 200809L
#undef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "rfel_asib_phase_mirror_sluice.h"
#include "rfel_asib_phase_mirror_wal.h"
#include "../39_omega_rm13_hexad_arbiter_c11_rust_rtl/omega_rm13_hexad_arbiter.h"

static rfel_mirror_in_t make_nominal_asib(uint32_t tick) {
    rfel_mirror_in_t s;
    s.eval_valid         = true;
    s.ext_kill_in        = false;
    s.l01_key_raw        = false;
    s.bom_mass_sum_kg    = 1441u; /* 240+200+420+256+215+110 = 1 441 kg */
    s.declared_mass_kg   = 1441u;
    s.rated_energy_wh    = 50000u;
    s.claimed_wh_per_kg  = 34u;   /* 34 * 1441 = 48 994 <= 50 000 Wh */
    s.temp_min_mk        = 293150; /* +20,000 C */
    s.temp_max_mk        = 295150; /* +22,000 C */
    s.v_cell_min_mv      = 1400;
    s.v_cell_max_mv      = 1420;
    s.pressure_kpag      = 5u;
    s.spill_tray_wet     = false;
    s.drain_valve_closed = true;
    s.lid_bolts_torqued  = true;
    s.service_lockout_sw = false;
    s.contactor_prev     = false;
    s.bus_measured_mv    = 0u;
    s.precharge_ready    = true;
    s.wal_synced         = true;
    s.collar_trap_lim    = 2u;
    s.seq_tick           = tick;
    s.cand_id            = 10u;
    s.wit_id             = 202u;
    return s;
}

static uint8_t pulse_l01(rfel_mirror_ctx_t *ctx, const rfel_mirror_in_t *base) {
    rfel_mirror_in_t s = *base;
    s.eval_valid  = false;
    s.l01_key_raw = true;
    (void)rfel_mirror_step(ctx, &s);
    (void)rfel_mirror_step(ctx, &s);
    uint8_t st = rfel_mirror_step(ctx, &s);
    s.l01_key_raw = false;
    (void)rfel_mirror_step(ctx, &s);
    (void)rfel_mirror_step(ctx, &s);
    return st;
}

int main(void) {
    rfel_mirror_ctx_t ctx;
    rfel_mirror_init(&ctx);

    /* 1. Oppstarts-HOLD -> OPEN (5000 mV, BMS_DIR_NONE) */
    rfel_mirror_in_t s1 = make_nominal_asib(1u);
    assert(rfel_mirror_step(&ctx, &s1) == RFEL149_GATE_HOLD);
    rfel_mirror_in_t s2 = make_nominal_asib(2u);
    assert(rfel_mirror_step(&ctx, &s2) == RFEL149_GATE_OPEN);
    assert(ctx.voltage_mv == 5000u && ctx.bms_dir == BMS_DIR_NONE);

    /* 2. Glaubersalt-krage (+3,000 C = 276 150 mK < 278 150 mK):
     *    p_T = 278 150, r_T = +2 000 mK -> HOLD + BMS_DIR_3_MIRABILITE_HEAT (0 mV kontaktor!) */
    rfel_mirror_in_t s_cold = make_nominal_asib(3u);
    s_cold.temp_min_mk = 276150;
    assert(rfel_mirror_step(&ctx, &s_cold) == RFEL149_GATE_HOLD);
    assert(ctx.p_temp_mk == 278150 && ctx.r_temp_mk == 2000 && ctx.bms_dir == BMS_DIR_3_MIRABILITE_HEAT);
    assert(ctx.voltage_mv == 0u);

    /* 3. Samtidig 2D kragekonflikt: +3,000 C (|e_T|=2000) OG V_max=1760 mV (|e_V|=40 -> 40<<6 = 2560 >= 2000):
     *    Spenningsaksen vinner -> BMS_DIR_1_CHARGE_TAPER + eskalerer til klebrig TRAP på 2. krageslag! */
    rfel_mirror_in_t s_taper = make_nominal_asib(4u);
    s_taper.temp_min_mk   = 276150;
    s_taper.v_cell_min_mv = 1710;
    s_taper.v_cell_max_mv = 1760; /* spread = 50 <= 80 mV */
    assert(rfel_mirror_step(&ctx, &s_taper) == RFEL149_GATE_TRAP);
    assert(ctx.bms_dir == BMS_DIR_1_CHARGE_TAPER && ctx.r_volt_mv == -40 && ctx.trap_latched);

    /* 4. BOM Wh/kg-bløff (35 Wh/kg * 1 441 kg = 50 435 Wh > 50 000 Wh) ved eval_valid=false:
     *    Kutter umiddelbart til KILL og tømmer bms_dir til BMS_DIR_NONE! */
    rfel_mirror_in_t s_bom_bluff = make_nominal_asib(5u);
    s_bom_bluff.eval_valid        = false;
    s_bom_bluff.claimed_wh_per_kg = 35u;
    assert(rfel_mirror_step(&ctx, &s_bom_bluff) == RFEL149_GATE_KILL);
    assert(ctx.kill_latched && ctx.bms_dir == BMS_DIR_NONE && ctx.voltage_mv == 0u);

    /* Trip-free L01 mens BOM-bløffen står på linjen nekter å nullstille */
    assert(pulse_l01(&ctx, &s_bom_bluff) == RFEL149_GATE_KILL);

    /* Trip-free service-TRAP ved L01: åpne lokkbolter uten servicelås lar IKKE trap_latched slippe! */
    rfel_mirror_in_t s_unbolted = make_nominal_asib(6u);
    s_unbolted.lid_bolts_torqued = false;
    assert(pulse_l01(&ctx, &s_unbolted) == RFEL149_GATE_TRAP);
    assert(!ctx.kill_latched && ctx.trap_latched);

    /* Korriger BOM + trekk til lokkbolter -> 2-FF L01 returnerer til kald HOLD */
    rfel_mirror_in_t s_clean = make_nominal_asib(6u);
    assert(pulse_l01(&ctx, &s_clean) == RFEL149_GATE_HOLD);
    assert(!ctx.kill_latched && !ctx.trap_latched && !ctx.boot_verified);

    /* Replay-angrep på første ramme etter L01 (seq_tick == 2 <= last_tick == 4) -> klebrig TRAP! */
    rfel_mirror_in_t s_replay = make_nominal_asib(2u);
    assert(rfel_mirror_step(&ctx, &s_replay) == RFEL149_GATE_TRAP);
    assert(ctx.trap_latched && ctx.last_tick == 4u);
    assert(pulse_l01(&ctx, &s_clean) == RFEL149_GATE_HOLD);

    /* 5. Verifiser at CARBON 149 RM(1,3)-utgang mater rett inn i CARBON 148 Hexad Arbiter */
    assert(rm13_is_valid_codeword(ctx.state));

    /* 6. Durable-First POSIX WAL + /dev/full ENOSPC */
    char tmp_template[] = "/tmp/c149_wal_XXXXXX";
    int tfd = mkstemp(tmp_template);
    assert(tfd >= 0);
    assert(close(tfd) == 0);

    rfel_mirror_wal_record_t rec;
    rfel_mirror_in_t w1 = make_nominal_asib(20u);
    assert(rfel_mirror_step_durable(tmp_template, &ctx, &w1, &rec) == RFEL149_GATE_HOLD);
    rfel_mirror_in_t w2 = make_nominal_asib(21u);
    assert(rfel_mirror_step_durable(tmp_template, &ctx, &w2, &rec) == RFEL149_GATE_OPEN);
    assert(ctx.last_tick == 21u && ctx.voltage_mv == 5000u);

    uint32_t saved_head = ctx.wal_crc_head;
    uint32_t chain_cnt = 0u, chain_head = 0u;
    assert(rfel_wal_verify_chain(tmp_template, &chain_cnt, &chain_head));
    assert(chain_cnt == 2u && chain_head == saved_head);

    if (access("/dev/full", W_OK) == 0) {
        rfel_mirror_in_t w3 = make_nominal_asib(22u);
        assert(rfel_mirror_step_durable("/dev/full", &ctx, &w3, &rec) == RFEL149_GATE_KILL);
        assert(ctx.last_tick == 21u && ctx.wal_crc_head == saved_head);
        assert(ctx.kill_latched && ctx.bms_dir == BMS_DIR_NONE);
    }

    uint8_t all_bytes[80];
    int rfd = open(tmp_template, O_RDONLY);
    assert(rfd >= 0 && read(rfd, all_bytes, 80u) == 80);
    assert(close(rfd) == 0);
    int wfd = open(tmp_template, O_WRONLY | O_TRUNC);
    assert(wfd >= 0 && write(wfd, &all_bytes[40], 40u) == 40);
    assert(close(wfd) == 0);
    assert(!rfel_wal_verify_chain(tmp_template, &chain_cnt, &chain_head));
    (void)unlink(tmp_template);

    printf("CARBON 149 R-FEL ASIB + 2D PHASE MIRROR + WAL SELF-TEST: PASS\n");
    return 0;
}
