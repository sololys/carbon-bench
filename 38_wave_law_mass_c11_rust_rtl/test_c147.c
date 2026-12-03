#if !defined(_POSIX_C_SOURCE) || _POSIX_C_SOURCE < 200809L
#undef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "wave_law_mass_sluice.h"
#include "wave_law_mass_wal.h"

static wave_sample_t make_valid_sample(uint32_t tick, int32_t m0, int32_t m1, int32_t m2, int32_t m3) {
    wave_sample_t s;
    s.eval_valid  = true;
    s.ext_kill_in = false;
    s.l01_key_raw = false;
    s.m0          = m0;
    s.m1          = m1;
    s.m2          = m2;
    s.m3          = m3;
    s.cut_1       = 0;
    s.cut_2       = 0;
    s.cut_3       = 0;
    s.cut_4       = 0;
    s.belnap_t    = 1u;
    s.belnap_f    = 0u;
    s.seq_tick    = tick;
    s.cand_id     = 10u;
    s.wit_id      = 101u;
    return s;
}

static gate_state_t pulse_l01_reset(wave_ctx_t *ctx, const wave_sample_t *base, const wave_cfg_t *cfg) {
    wave_sample_t s = *base;
    s.eval_valid  = false;
    s.l01_key_raw = true;
    (void)wave_sluice_step(ctx, &s, cfg);
    (void)wave_sluice_step(ctx, &s, cfg);
    gate_state_t out = wave_sluice_step(ctx, &s, cfg);
    s.l01_key_raw = false;
    (void)wave_sluice_step(ctx, &s, cfg);
    (void)wave_sluice_step(ctx, &s, cfg);
    return out;
}

int main(void) {
    wave_cfg_t cfg = { .cut_trap_lim = 2u };
    wave_ctx_t ctx;
    wave_sluice_init(&ctx);

    /* 1. Død-bølge-sperre ved oppstart -> HOLD_DEAD_WAVE uten å sette boot_verified */
    wave_sample_t s_dead = make_valid_sample(1u, 0, 0, 0, 0);
    assert(wave_sluice_step(&ctx, &s_dead, &cfg) == GATE_HOLD);
    assert(!ctx.boot_verified && ctx.voltage_mv == 0u);

    /* 2. Første gyldige ramme M^2 = 36 - 25 = 11 > 0 -> obligatorisk oppstarts-HOLD */
    wave_sample_t s_ok1 = make_valid_sample(2u, 5, 6, 0, 0);
    assert(wave_sluice_step(&ctx, &s_ok1, &cfg) == GATE_HOLD);
    assert(ctx.boot_verified && ctx.m2_sign == 1u && ctx.m2_mag == 11ULL && ctx.voltage_mv == 0u);

    /* 3. Andre gyldige ramme med alle 4 kutt == 0 + Belnap TRUE + eksternt vitne -> OPEN (5000 mV) */
    wave_sample_t s_ok2 = make_valid_sample(3u, 5, 6, 0, 0);
    assert(wave_sluice_step(&ctx, &s_ok2, &cfg) == GATE_OPEN);
    assert(ctx.voltage_mv == 5000u && ctx.m2_mag == 11ULL);

    /* 4. Lyskjegle M^2 == 0 (3^2 + 4^2 - 5^2 == 0) -> HOLD (0 mV) */
    wave_sample_t s_lc = make_valid_sample(4u, 5, 3, 4, 0);
    assert(wave_sluice_step(&ctx, &s_lc, &cfg) == GATE_HOLD);
    assert(ctx.m2_sign == 0u && ctx.m2_mag == 0ULL && ctx.voltage_mv == 0u);

    /* 5. Maksimal 65-bits positiv M^2 = 3 * INT32_MAX^2 (> INT64_MAX) uten wraparound -> OPEN */
    wave_sample_t s_max = make_valid_sample(5u, 0, INT32_MAX, INT32_MAX, INT32_MAX);
    uint64_t expected_max = 3ULL * (uint64_t)INT32_MAX * (uint64_t)INT32_MAX;
    assert(wave_sluice_step(&ctx, &s_max, &cfg) == GATE_OPEN);
    assert(ctx.m2_sign == 1u && ctx.m2_mag == expected_max && ctx.voltage_mv == 5000u);

    /* 6. Død bølge mellomsyklus hvitvasker IKKE cut_streak før TRAP */
    wave_sample_t s_cut1 = make_valid_sample(6u, 5, 6, 0, 0);
    s_cut1.cut_2 = 1;
    assert(wave_sluice_step(&ctx, &s_cut1, &cfg) == GATE_HOLD);
    assert(ctx.cut_streak == 1u);

    wave_sample_t s_dead2 = make_valid_sample(7u, 0, 0, 0, 0);
    assert(wave_sluice_step(&ctx, &s_dead2, &cfg) == GATE_HOLD);
    assert(ctx.cut_streak == 1u);

    wave_sample_t s_cut2 = make_valid_sample(8u, 5, 6, 0, 0);
    s_cut2.cut_4 = -1;
    assert(wave_sluice_step(&ctx, &s_cut2, &cfg) == GATE_TRAP);
    assert(ctx.trap_latched && ctx.voltage_mv == 0u);

    /* Klebrig TRAP lar seg ikke apnes av gyldig ramme uten L01-reset */
    wave_sample_t s_after_trap = make_valid_sample(9u, 5, 6, 0, 0);
    assert(wave_sluice_step(&ctx, &s_after_trap, &cfg) == GATE_TRAP);

    /* 7. Trip-free L01-reset mens INT32_MIN står ved eval_valid=0 nekter å nullstille! */
    wave_sample_t s_poison_idle = make_valid_sample(10u, INT32_MIN, 6, 0, 0);
    s_poison_idle.eval_valid = false;
    assert(pulse_l01_reset(&ctx, &s_poison_idle, &cfg) == GATE_KILL);
    assert(ctx.kill_latched);

    /* 8. Fjerner feilen og kjører gyldig 2-FF L01-reset -> kald oppstarts-HOLD */
    wave_sample_t s_clean = make_valid_sample(10u, 5, 6, 0, 0);
    assert(pulse_l01_reset(&ctx, &s_clean, &cfg) == GATE_HOLD);
    assert(!ctx.kill_latched && !ctx.trap_latched && !ctx.boot_verified);

    /* 9. Takyonisk M^2 < 0 -> KILL_PARADOX, og aktiv M^2 < 0 blokkerer L01-reset! */
    wave_sample_t s_tach = make_valid_sample(11u, 10, 3, 4, 5);
    assert(wave_sluice_step(&ctx, &s_tach, &cfg) == GATE_KILL);
    assert(ctx.kill_latched && ctx.m2_sign == 2u && ctx.m2_mag == 50ULL);
    wave_sample_t s_tach_l01 = s_tach;
    s_tach_l01.l01_key_raw = true;
    (void)wave_sluice_step(&ctx, &s_tach_l01, &cfg);
    (void)wave_sluice_step(&ctx, &s_tach_l01, &cfg);
    assert(wave_sluice_step(&ctx, &s_tach_l01, &cfg) == GATE_KILL);
    assert(ctx.kill_latched);
    s_tach_l01.l01_key_raw = false;
    s_tach_l01.eval_valid  = false;
    (void)wave_sluice_step(&ctx, &s_tach_l01, &cfg);
    (void)wave_sluice_step(&ctx, &s_tach_l01, &cfg);
    assert(pulse_l01_reset(&ctx, &s_clean, &cfg) == GATE_HOLD);

    /* 9b. Replay-angrep på første ramme etter L01-reset (seq_tick == 5 <= last_tick == 8) -> TRAP! */
    wave_sample_t s_replay_post_l01 = make_valid_sample(5u, 5, 6, 0, 0);
    assert(wave_sluice_step(&ctx, &s_replay_post_l01, &cfg) == GATE_TRAP);
    assert(ctx.trap_latched && ctx.last_tick == 8u);
    assert(pulse_l01_reset(&ctx, &s_clean, &cfg) == GATE_HOLD);

    /* 10. Durable-first POSIX WAL mot midlertidig fil OG /dev/full ENOSPC */
    char tmp_template[] = "/tmp/c147_wal_XXXXXX";
    int tfd = mkstemp(tmp_template);
    assert(tfd >= 0);
    assert(close(tfd) == 0);

    wave_wal_record_t rec;
    wave_sample_t s_w1 = make_valid_sample(20u, 5, 6, 0, 0);
    assert(wave_sluice_step_durable(tmp_template, &ctx, &s_w1, &cfg, &rec) == GATE_HOLD);
    assert(ctx.boot_verified && ctx.last_tick == 20u);

    wave_sample_t s_w2 = make_valid_sample(21u, 5, 6, 0, 0);
    assert(wave_sluice_step_durable(tmp_template, &ctx, &s_w2, &cfg, &rec) == GATE_OPEN);
    assert(ctx.last_tick == 21u && ctx.voltage_mv == 5000u && rec.voltage_mv == 5000u);

    uint32_t saved_head = ctx.wal_crc_head;
    uint32_t chain_cnt = 0u, chain_head = 0u;
    assert(wave_wal_verify_chain(tmp_template, &chain_cnt, &chain_head));
    assert(chain_cnt == 2u && chain_head == saved_head);

    if (access("/dev/full", W_OK) == 0) {
        wave_sample_t s_w3 = make_valid_sample(22u, 5, 6, 0, 0);
        gate_state_t full_st = wave_sluice_step_durable("/dev/full", &ctx, &s_w3, &cfg, &rec);
        assert(full_st == GATE_KILL);
        /* Kritisk bevis: verken last_tick eller wal_crc_head i RAM ble fremskrevet ved ENOSPC! */
        assert(ctx.last_tick == 21u && ctx.wal_crc_head == saved_head);
        assert(ctx.kill_latched && ctx.voltage_mv == 0u);
    }

    /* Sletting av post #1 (kun post #2 står igjen) bryter kjedet CRC-32 umiddelbart! */
    uint8_t all_bytes[64];
    int rfd = open(tmp_template, O_RDONLY);
    assert(rfd >= 0 && read(rfd, all_bytes, 64u) == 64);
    assert(close(rfd) == 0);
    int wfd = open(tmp_template, O_WRONLY | O_TRUNC);
    assert(wfd >= 0 && write(wfd, &all_bytes[32], 32u) == 32);
    assert(close(wfd) == 0);
    assert(!wave_wal_verify_chain(tmp_template, &chain_cnt, &chain_head));
    (void)unlink(tmp_template);

    printf("CARBON 147 C11 + DURABLE WAL SELF-TEST: PASS\n");
    return 0;
}
