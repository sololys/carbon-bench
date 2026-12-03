#if !defined(_POSIX_C_SOURCE) || _POSIX_C_SOURCE < 200809L
#undef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <assert.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "gf256_zi_coupled_sluice.h"
#include "gf256_zi_coupled_wal.h"

static gf256_zi_coupled_in_t make_nominal(uint32_t tick, bool beat, bool claim_open) {
    gf256_zi_coupled_in_t s;
    s.eval_valid    = true;
    s.ext_kill_in   = false;
    s.l01_key_raw   = false;
    s.link_lock_ok  = true;
    s.rfm_beat      = beat;
    s.claim_open    = claim_open;
    s.wal_committed = true;
    s.xor_a         = true;
    s.xor_b         = false;
    s.np_xor_prop   = true;
    s.np_gf_cand    = 0x53u;
    s.p_gf_inv_key  = 0xCAu;
    s.trap_lim      = 2u;
    s.zi_min_l1     = 50u;
    s.return_mask   = GFZ152_MASK_FROZEN;
    s.lease_cycles  = 3u;
    s.z_tx_re       = 120;
    s.z_tx_im       = -45;
    s.z_rx_re       = -120;
    s.z_rx_im       = 45;
    s.cand_state    = GFZ152_CANONICAL_STATE;
    s.j_coupling    = 16u;
    s.delta_omega   = 85u;
    s.seq_tick      = tick;
    s.cand_id       = 21u;
    s.wit_id        = 808u;
    return s;
}

static uint8_t pulse_l01(gf256_zi_coupled_ctx_t *ctx, const gf256_zi_coupled_in_t *base) {
    gf256_zi_coupled_in_t s = *base;
    s.eval_valid  = false;
    s.claim_open  = false;
    s.l01_key_raw = true;
    (void)gf256_zi_coupled_step(ctx, &s);
    (void)gf256_zi_coupled_step(ctx, &s);
    uint8_t st = gf256_zi_coupled_step(ctx, &s);
    s.l01_key_raw = false;
    (void)gf256_zi_coupled_step(ctx, &s);
    (void)gf256_zi_coupled_step(ctx, &s);
    return st;
}

int main(void) {
    /* 0. Verifiser INT32_MIN / INT32_MAX sikkerhet uten UBSan-krasj + GF(2^8) inverser */
    int32_t c_min = gfz152_contract_half_i32(INT32_MIN, GFZ152_CANONICAL_STATE);
    int32_t c_max = gfz152_contract_half_i32(INT32_MAX, GFZ152_CANONICAL_STATE);
    assert(c_min < 0 && c_max > GFZ152_CANONICAL_STATE);
    assert(gfz152_mul_aes(0x53u, 0xCAu) == 0x01u);
    assert(gfz152_mul_aes(0xCAu, 0x53u) == 0x01u);

    /* Verifiser at ethvert ikke-null element i GF(2^8) har eksakt EN invers */
    for (uint32_t a = 1u; a < 256u; ++a) {
        uint32_t inv_cnt = 0u;
        for (uint32_t b = 1u; b < 256u; ++b) {
            if (gfz152_mul_aes((uint8_t)a, (uint8_t)b) == 0x01u) {
                inv_cnt++;
            }
        }
        assert(inv_cnt == 1u);
    }

    gf256_zi_coupled_ctx_t ctx;
    gf256_zi_coupled_init(&ctx);

    /* 1. To-takts oppstarts-HOLD (Beat 0 + Beat 1 setter boot_verified) -> neste par med claim_open=true gir OPEN */
    gf256_zi_coupled_in_t b0_1 = make_nominal(1u, false, false);
    assert(gf256_zi_coupled_step(&ctx, &b0_1) == GFZ152_GATE_HOLD);
    gf256_zi_coupled_in_t b1_1 = make_nominal(2u, true, false);
    assert(gf256_zi_coupled_step(&ctx, &b1_1) == GFZ152_GATE_HOLD && ctx.boot_verified);

    /* Enveis-lov: claim_open == false hviler alltid i HOLD (0 mV) selv nar alt er gront! */
    gf256_zi_coupled_in_t b0_2 = make_nominal(3u, false, false);
    assert(gf256_zi_coupled_step(&ctx, &b0_2) == GFZ152_GATE_HOLD);
    gf256_zi_coupled_in_t b1_rest = make_nominal(4u, true, false);
    assert(gf256_zi_coupled_step(&ctx, &b1_rest) == GFZ152_GATE_HOLD && ctx.voltage_mv == 0u);

    /* Med claim_open == true apner slusen til OPEN (5000 mV) */
    gf256_zi_coupled_in_t b0_3 = make_nominal(5u, false, false);
    assert(gf256_zi_coupled_step(&ctx, &b0_3) == GFZ152_GATE_HOLD);
    gf256_zi_coupled_in_t b1_open = make_nominal(6u, true, true);
    assert(gf256_zi_coupled_step(&ctx, &b1_open) == GFZ152_GATE_OPEN && ctx.voltage_mv == 5000u);

    /* 2. Brudd #1 sveiset: dod Z[i] = {0, 0} avvises (aldri OPEN!) */
    gf256_zi_coupled_in_t b0_dead = make_nominal(7u, false, false);
    (void)gf256_zi_coupled_step(&ctx, &b0_dead);
    gf256_zi_coupled_in_t b1_dead = make_nominal(8u, true, false);
    b1_dead.z_tx_re = 0; b1_dead.z_tx_im = 0; b1_dead.z_rx_re = 0; b1_dead.z_rx_im = 0;
    assert(gf256_zi_coupled_step(&ctx, &b1_dead) == GFZ152_GATE_HOLD && ctx.pi_residual != 0u);

    /* 3. Brudd #2 sveiset: 32-bits overflytsangrep j_coupling = 42 949 673 mot dW = 100 med claim_open=true -> KILL! */
    gf256_zi_coupled_in_t b0_ovf = make_nominal(9u, false, false);
    (void)gf256_zi_coupled_step(&ctx, &b0_ovf);
    gf256_zi_coupled_in_t b1_ovf = make_nominal(10u, true, true);
    b1_ovf.j_coupling  = 42949673u;
    b1_ovf.delta_omega = 100u;
    assert(gf256_zi_coupled_step(&ctx, &b1_ovf) == GFZ152_GATE_KILL && ctx.kill_latched);

    /* 4. L01-reset gar til kald HOLD (aldri rett i OPEN!) */
    gf256_zi_coupled_in_t clean = make_nominal(10u, false, false);
    assert(pulse_l01(&ctx, &clean) == GFZ152_GATE_HOLD && !ctx.kill_latched && !ctx.boot_verified);

    /* 5. Durable-First POSIX WAL + /dev/full + manipulasjonssjekk */
    char tmp_template[] = "/tmp/c152_wal_XXXXXX";
    int tfd = mkstemp(tmp_template);
    assert(tfd >= 0 && close(tfd) == 0);

    gf256_zi_coupled_wal_record_t rec;
    gf256_zi_coupled_in_t w0 = make_nominal(20u, false, false);
    assert(gf256_zi_coupled_step_durable(tmp_template, &ctx, &w0, &rec) == GFZ152_GATE_HOLD);
    gf256_zi_coupled_in_t w1 = make_nominal(21u, true, false);
    assert(gf256_zi_coupled_step_durable(tmp_template, &ctx, &w1, &rec) == GFZ152_GATE_HOLD);
    gf256_zi_coupled_in_t w2 = make_nominal(22u, false, false);
    assert(gf256_zi_coupled_step_durable(tmp_template, &ctx, &w2, &rec) == GFZ152_GATE_HOLD);
    gf256_zi_coupled_in_t w3 = make_nominal(23u, true, true);
    assert(gf256_zi_coupled_step_durable(tmp_template, &ctx, &w3, &rec) == GFZ152_GATE_OPEN);
    assert(ctx.voltage_mv == 5000u && rec.gf_product == 0x01u);

    uint32_t n_rec = 0u, head = 0u;
    assert(gf256_zi_coupled_wal_verify_chain(tmp_template, &n_rec, &head) && n_rec == 4u);

    if (access("/dev/full", W_OK) == 0) {
        gf256_zi_coupled_in_t w4 = make_nominal(24u, false, false);
        assert(gf256_zi_coupled_step_durable("/dev/full", &ctx, &w4, &rec) == GFZ152_GATE_KILL);
        assert(ctx.voltage_mv == 0u && ctx.kill_latched);
    }

    int mfd = open(tmp_template, O_RDWR);
    assert(mfd >= 0);
    uint8_t flip = 0xAAu;
    assert(lseek(mfd, 16, SEEK_SET) == 16 && write(mfd, &flip, 1) == 1 && close(mfd) == 0);
    assert(!gf256_zi_coupled_wal_verify_chain(tmp_template, &n_rec, &head));
    (void)unlink(tmp_template);

    puts("[TEST C152 PASS] GF(2^8) + Z[i] antiphase + 64-bit 2DIR coupling + Durable WAL verified.");
    return 0;
}
