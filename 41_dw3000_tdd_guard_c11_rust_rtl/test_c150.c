#if !defined(_POSIX_C_SOURCE) || _POSIX_C_SOURCE < 200809L
#undef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "dw3000_tdd_guard_sluice.h"
#include "dw3000_tdd_guard_wal.h"
#include "../39_omega_rm13_hexad_arbiter_c11_rust_rtl/omega_rm13_hexad_arbiter.h"

static dw3000_tdd_in_t make_nominal_uwb(uint32_t tick, uint64_t net_tof_ticks) {
    dw3000_tdd_in_t s;
    s.eval_valid             = true;
    s.ext_kill_in            = false;
    s.l01_key_raw            = false;
    s.tdd_phase              = TDD_PHASE_UL_RX;
    s.pa_tx_en               = false;
    s.lna_rx_en              = true;
    s.carrier_lock_ok        = true;
    s.sts_quality_ok         = true;
    s.aclr_db                = 50u;
    s.t_tx_ticks             = UINT64_C(10000);
    s.t_rx_ticks             = (s.t_tx_ticks + DW150_T_TURNAROUND_TICKS + net_tof_ticks) & DW150_TICK_MASK40;
    s.tdd_guard_ticks        = 12000u;
    s.tr_switch_ticks        = 1000u;
    s.min_standoff_ticks     = DW150_CAL_1M_STANDOFF_TICKS;
    s.max_flight_ticks       = DW150_NOM_20M_MAX_TICKS;
    s.hard_kill_flight_ticks = DW150_HARD_40M_KILL_TICKS;
    s.lease_cycles           = 3u;
    s.guard_trap_lim         = 2u;
    s.seq_tick               = tick;
    s.cand_id                = 10u;
    s.wit_id                 = 303u;
    return s;
}

static uint8_t pulse_l01(dw3000_tdd_ctx_t *ctx, const dw3000_tdd_in_t *base) {
    dw3000_tdd_in_t s = *base;
    s.eval_valid  = false;
    s.l01_key_raw = true;
    (void)dw3000_tdd_step(ctx, &s);
    (void)dw3000_tdd_step(ctx, &s);
    uint8_t st = dw3000_tdd_step(ctx, &s);
    s.l01_key_raw = false;
    (void)dw3000_tdd_step(ctx, &s);
    (void)dw3000_tdd_step(ctx, &s);
    return st;
}

int main(void) {
    dw3000_tdd_ctx_t ctx;
    dw3000_tdd_init(&ctx);

    /* 1. 40-bits wraparound -> oppstarts-HOLD -> OPEN (med lease_cycles = 3) */
    dw3000_tdd_in_t s1 = make_nominal_uwb(1u, 2130ULL);
    s1.t_tx_ticks = UINT64_C(0xFFFFF00000);
    s1.t_rx_ticks = (s1.t_tx_ticks + DW150_T_TURNAROUND_TICKS + 2130ULL) & DW150_TICK_MASK40;
    assert(dw3000_tdd_step(&ctx, &s1) == DW150_GATE_HOLD);

    dw3000_tdd_in_t s2 = make_nominal_uwb(2u, 2130ULL);
    assert(dw3000_tdd_step(&ctx, &s2) == DW150_GATE_OPEN);
    assert(ctx.voltage_mv == 5000u && ctx.lease_rem == 3u);

    /* 2. Radiosillhet / kabelkutt (!eval_valid): lease_rem teller ned 3 -> 2 -> 1 -> 0 (HOLD, 0 mV!) */
    dw3000_tdd_in_t idle = make_nominal_uwb(2u, 2130ULL);
    idle.eval_valid = false;
    assert(dw3000_tdd_step(&ctx, &idle) == DW150_GATE_OPEN && ctx.voltage_mv == 5000u && ctx.lease_rem == 2u);
    assert(dw3000_tdd_step(&ctx, &idle) == DW150_GATE_OPEN && ctx.voltage_mv == 5000u && ctx.lease_rem == 1u);
    assert(dw3000_tdd_step(&ctx, &idle) == DW150_GATE_HOLD && ctx.voltage_mv == 0u && ctx.lease_rem == 0u);

    /* 3. Ingen hvitvasking av guard_streak via GUARD_G-mellomsyklus! */
    dw3000_tdd_in_t s_spill = make_nominal_uwb(3u, 6000ULL);
    s_spill.tdd_guard_ticks = 6000u;
    assert(dw3000_tdd_step(&ctx, &s_spill) == DW150_GATE_HOLD && ctx.guard_streak == 1u);

    dw3000_tdd_in_t s_mid_g = make_nominal_uwb(4u, 2000ULL);
    s_mid_g.tdd_phase = TDD_PHASE_GUARD_G;
    s_mid_g.lna_rx_en = false;
    assert(dw3000_tdd_step(&ctx, &s_mid_g) == DW150_GATE_HOLD && ctx.guard_streak == 1u);

    dw3000_tdd_in_t s_close = make_nominal_uwb(5u, 200ULL);
    assert(dw3000_tdd_step(&ctx, &s_close) == DW150_GATE_TRAP && ctx.trap_latched);

    /* 4. PA aktiv midt i beskyttelsesintervallet G (pa_tx_en=true, phase=GUARD_G) -> umiddelbar KILL! */
    dw3000_tdd_in_t s_pa_in_g = make_nominal_uwb(6u, 2000ULL);
    s_pa_in_g.eval_valid = false;
    s_pa_in_g.tdd_phase  = TDD_PHASE_GUARD_G;
    s_pa_in_g.pa_tx_en   = true;
    s_pa_in_g.lna_rx_en  = false;
    assert(dw3000_tdd_step(&ctx, &s_pa_in_g) == DW150_GATE_KILL && ctx.kill_latched);

    /* 5. Trip-free ACLR=40 dB ved L01 -> låser TRAP; ACLR=50 dB -> kald HOLD; post-L01 replay -> TRAP! */
    dw3000_tdd_in_t s_aclr_warn = make_nominal_uwb(6u, 2000ULL);
    s_aclr_warn.aclr_db = 40u;
    assert(pulse_l01(&ctx, &s_aclr_warn) == DW150_GATE_TRAP && !ctx.kill_latched && ctx.trap_latched);

    dw3000_tdd_in_t s_clean = make_nominal_uwb(6u, 2000ULL);
    assert(pulse_l01(&ctx, &s_clean) == DW150_GATE_HOLD && !ctx.trap_latched);

    dw3000_tdd_in_t s_replay = make_nominal_uwb(2u, 2000ULL);
    assert(dw3000_tdd_step(&ctx, &s_replay) == DW150_GATE_TRAP && ctx.last_tick == 5u);
    assert(pulse_l01(&ctx, &s_clean) == DW150_GATE_HOLD);
    assert(rm13_is_valid_codeword(ctx.state));

    /* 6. 36-byte kjedet POSIX WAL (med BÅDE cand_id og wit_id) + /dev/full + manipulasjonstest */
    char tmp_template[] = "/tmp/c150_wal_XXXXXX";
    int tfd = mkstemp(tmp_template);
    assert(tfd >= 0 && close(tfd) == 0);

    dw3000_tdd_wal_record_t rec;
    dw3000_tdd_in_t w1 = make_nominal_uwb(20u, 2130ULL);
    assert(dw3000_tdd_step_durable(tmp_template, &ctx, &w1, &rec) == DW150_GATE_HOLD);
    dw3000_tdd_in_t w2 = make_nominal_uwb(21u, 2130ULL);
    assert(dw3000_tdd_step_durable(tmp_template, &ctx, &w2, &rec) == DW150_GATE_OPEN);
    assert(rec.cand_id == 10u && rec.wit_id == 303u && ctx.voltage_mv == 5000u);

    uint32_t saved_head = ctx.wal_crc_head;
    uint32_t chain_cnt = 0u, chain_head = 0u;
    assert(dw3000_tdd_wal_verify_chain(tmp_template, &chain_cnt, &chain_head));
    assert(chain_cnt == 2u && chain_head == saved_head);

    if (access("/dev/full", W_OK) == 0) {
        dw3000_tdd_in_t w3 = make_nominal_uwb(22u, 2130ULL);
        assert(dw3000_tdd_step_durable("/dev/full", &ctx, &w3, &rec) == DW150_GATE_KILL);
        assert(ctx.last_tick == 21u && ctx.wal_crc_head == saved_head && ctx.kill_latched);
    }

    uint8_t all_bytes[72];
    int rfd = open(tmp_template, O_RDONLY);
    assert(rfd >= 0 && read(rfd, all_bytes, 72u) == 72 && close(rfd) == 0);
    int wfd = open(tmp_template, O_WRONLY | O_TRUNC);
    assert(wfd >= 0 && write(wfd, &all_bytes[36], 36u) == 36 && close(wfd) == 0);
    assert(!dw3000_tdd_wal_verify_chain(tmp_template, &chain_cnt, &chain_head));
    (void)unlink(tmp_template);

    printf("CARBON 150 v1.1 DW3000 UWB + 5G TDD GUARD + LEASE + CHAINED WAL: PASS\n");
    return 0;
}
