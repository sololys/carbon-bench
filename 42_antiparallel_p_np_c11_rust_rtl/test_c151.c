#if !defined(_POSIX_C_SOURCE) || _POSIX_C_SOURCE < 200809L
#undef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <assert.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "antiparallel_p_np_sluice.h"
#include "antiparallel_p_np_wal.h"

static bool is_rm13_codeword(uint8_t c) {
    return (c == PNP151_GATE_KILL) ||
           (c == PNP151_GATE_HOLD) ||
           (c == PNP151_GATE_TRAP) ||
           (c == PNP151_GATE_OPEN);
}

static antiparallel_p_np_in_t make_nominal_pair(uint32_t tick, uint8_t slot) {
    antiparallel_p_np_in_t s;
    uint32_t anchor = 0x4A7F219Cu;
    uint32_t step   = 0x00A50F33u; /* popcount16(0x0F33) = 8 innenfor [2, 12] */
    uint32_t post   = pnp151_step_chi32(anchor, step);
    uint32_t syn    = pnp151_syndrome_chi32(post, step);
    uint32_t stamp  = pnp151_mirror_chi32(post ^ tick);

    s.eval_valid           = true;
    s.ext_kill_in          = false;
    s.l01_key_raw          = false;
    s.diode_reverse_leak   = false;
    s.p_link_lock_ok       = true;
    s.np_valid             = true;
    s.p_valid              = true;
    s.np_claim_direct_open = false;
    s.p_force_open_claim   = false;
    s.wal_committed        = true;
    s.np_slot_id           = slot;
    s.np_trap_lim          = 2u;
    s.min_step_pop         = 2u;
    s.max_step_pop         = 12u;
    s.lease_cycles         = 3u;
    s.np_w_pre             = anchor;
    s.np_step              = step;
    s.np_w_post            = post;
    s.p_state_anchor       = anchor;
    s.p_target_syndrome    = syn;
    s.p_mirror_stamp       = stamp;
    s.p_tof_ps             = 65000u;
    s.p_max_tof_ps         = PNP151_NOM_UWB_20M_TOF_PS;
    s.p_hard_kill_tof_ps   = PNP151_HARD_KILL_40M_TOF_PS;
    s.seq_tick             = tick;
    s.cand_id              = 11u;
    s.wit_id               = 707u;
    return s;
}

static uint8_t pulse_l01(antiparallel_p_np_ctx_t *ctx, const antiparallel_p_np_in_t *base) {
    antiparallel_p_np_in_t s = *base;
    s.eval_valid  = false;
    s.l01_key_raw = true;
    (void)antiparallel_p_np_step(ctx, &s);
    (void)antiparallel_p_np_step(ctx, &s);
    uint8_t st = antiparallel_p_np_step(ctx, &s);
    s.l01_key_raw = false;
    (void)antiparallel_p_np_step(ctx, &s);
    (void)antiparallel_p_np_step(ctx, &s);
    return st;
}

int main(void) {
    /* 0. Verifiser at mirror_chi32 er en fikspunktfri involusjon over 65 536 verdier */
    for (uint32_t i = 0u; i < 65536u; ++i) {
        uint32_t x = (i * 0x9E3779B9u) ^ i;
        uint32_t m = pnp151_mirror_chi32(x);
        assert(m != x);
        assert(pnp151_mirror_chi32(m) == x);
    }

    antiparallel_p_np_ctx_t ctx;
    antiparallel_p_np_init(&ctx);

    /* 1. Obligatorisk oppstarts-HOLD -> neste gyldige ramme gir OPEN (5000 mV) */
    antiparallel_p_np_in_t f1 = make_nominal_pair(1u, 0u);
    assert(antiparallel_p_np_step(&ctx, &f1) == PNP151_GATE_HOLD && ctx.voltage_mv == 0u);
    antiparallel_p_np_in_t f2 = make_nominal_pair(2u, 0u);
    assert(antiparallel_p_np_step(&ctx, &f2) == PNP151_GATE_OPEN && ctx.voltage_mv == 5000u);

    /* 2. Suverenitetsskott (dA_P / dC_NP == 0): fiendtlig NP-spor #3 svir kun spor #3 i TRAP,
     *    mens aerlig NP-spor #4 umiddelbart opner OPEN uten avbrudd! */
    antiparallel_p_np_in_t bad_slot3 = make_nominal_pair(3u, 3u);
    bad_slot3.np_claim_direct_open = true;
    assert(antiparallel_p_np_step(&ctx, &bad_slot3) == PNP151_GATE_TRAP);
    assert((ctx.np_scar_mask & (uint16_t)(1u << 3u)) != 0u && !ctx.kill_latched);

    antiparallel_p_np_in_t good_slot4 = make_nominal_pair(4u, 4u);
    assert(antiparallel_p_np_step(&ctx, &good_slot4) == PNP151_GATE_OPEN && ctx.voltage_mv == 5000u);

    /* 3. Innside-forsok pa a tvinge OPEN ved pi != 0 kutter umiddelbart til KILL (0x00)! */
    antiparallel_p_np_in_t bypass = make_nominal_pair(5u, 4u);
    bypass.np_w_post ^= 1u;
    bypass.p_force_open_claim = true;
    assert(antiparallel_p_np_step(&ctx, &bypass) == PNP151_GATE_KILL && ctx.kill_latched);

    /* 4. Trip-free L01-reset: aktiv diode_reverse_leak blokkerer reset; ren tilstand gir HOLD,
     *    og np_scar_mask[3] overlever L01-reset! */
    antiparallel_p_np_in_t leak = make_nominal_pair(6u, 4u);
    leak.diode_reverse_leak = true;
    assert(pulse_l01(&ctx, &leak) == PNP151_GATE_KILL && ctx.kill_latched);

    antiparallel_p_np_in_t clean = make_nominal_pair(6u, 4u);
    assert(pulse_l01(&ctx, &clean) == PNP151_GATE_HOLD && !ctx.kill_latched);
    assert((ctx.np_scar_mask & (uint16_t)(1u << 3u)) != 0u);
    assert(is_rm13_codeword(ctx.state));

    /* 5. Durable-First POSIX WAL + /dev/full + manipulasjonstest */
    char tmp_template[] = "/tmp/c151_wal_XXXXXX";
    int tfd = mkstemp(tmp_template);
    assert(tfd >= 0 && close(tfd) == 0);

    antiparallel_p_np_wal_record_t rec;
    antiparallel_p_np_in_t w1 = make_nominal_pair(10u, 1u);
    assert(antiparallel_p_np_step_durable(tmp_template, &ctx, &w1, &rec) == PNP151_GATE_HOLD);
    antiparallel_p_np_in_t w2 = make_nominal_pair(11u, 1u);
    assert(antiparallel_p_np_step_durable(tmp_template, &ctx, &w2, &rec) == PNP151_GATE_OPEN);
    assert(ctx.voltage_mv == 5000u && rec.pi_residual == 0u);

    uint32_t n_rec = 0u, head = 0u;
    assert(antiparallel_p_np_wal_verify_chain(tmp_template, &n_rec, &head) && n_rec == 2u && head != 0u);

    if (access("/dev/full", W_OK) == 0) {
        antiparallel_p_np_in_t w3 = make_nominal_pair(12u, 1u);
        assert(antiparallel_p_np_step_durable("/dev/full", &ctx, &w3, &rec) == PNP151_GATE_KILL);
        assert(ctx.voltage_mv == 0u && ctx.kill_latched);
    }

    int mfd = open(tmp_template, O_RDWR);
    assert(mfd >= 0);
    uint8_t flip = 0xFFu;
    assert(lseek(mfd, 20, SEEK_SET) == 20 && write(mfd, &flip, 1) == 1 && close(mfd) == 0);
    assert(!antiparallel_p_np_wal_verify_chain(tmp_template, &n_rec, &head));
    (void)unlink(tmp_template);

    puts("[TEST C151 PASS] Antiparallel P-mot-NP sluice + Durable WAL verified.");
    return 0;
}
