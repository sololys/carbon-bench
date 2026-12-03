#define _POSIX_C_SOURCE 200809L

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "svingdor_gf27_hpis_sluice.h"
#include "svingdor_gf27_hpis_wal.h"

static svingdor_gf27_hpis_in_t make_nom(uint32_t tick, uint16_t epoch_tag, bool p_auth, bool hpis_permit) {
    svingdor_gf27_hpis_in_t s;
    memset(&s, 0, sizeof(s));
    s.eval_valid       = true;
    s.link_lock_ok     = true;
    s.p_authorize_open = p_auth;
    s.require_orth_mu  = true;
    s.hpis_permit      = hpis_permit;
    s.wal_committed    = true;
    s.track_id         = 2u;
    s.trap_lim         = 2u;
    s.p_gf3_tr_exp     = 0u;
    s.p_gf3_norm_exp   = 2u;
    s.gf27_b0          = 0x04u; /* gamma */
    s.gf27_b1          = 0x06u; /* gamma^3 */
    s.gf27_b2          = 0x05u; /* gamma^9 */
    s.np_epoch_tag     = epoch_tag;
    s.lease_cycles     = 3u;
    s.x0               = 12;
    s.x1               = 12;
    s.x2               = 7;
    s.x3               = -7;
    s.lam00            = 4;
    s.lam01            = 1;
    s.lam11            = 4;
    s.sig00            = 5;
    s.sig01            = 1;
    s.sig11            = 5;
    s.mu0              = 2;
    s.mu1              = -2;
    s.q_max            = 100u;
    s.tof_ps           = 120000u;
    s.seq_tick         = tick;
    s.cand_id          = 31u;
    s.wit_id           = 909u;
    return s;
}

int main(void) {
    svingdor_gf27_hpis_ctx_t ctx;
    svingdor_gf27_hpis_init(&ctx);
    assert(ctx.state == SVD153_GATE_HOLD && ctx.voltage_mv == 0u);

    /* 1. Kalibreringssteg i HOLD ruller TGFSR B frem ett steg */
    uint16_t tag0 = ctx.epoch_tag;
    svingdor_gf27_hpis_in_t s1 = make_nom(1u, tag0, false, true);
    assert(svingdor_gf27_hpis_step(&ctx, &s1) == SVD153_GATE_HOLD);
    assert(ctx.boot_verified && ctx.epoch_tag != tag0);

    /* 2. Gyldig svingdor + HPIS=1 -> REALIZED (5000 mV), eksakt kvadratisk energi:
     * tr(Lambda*Sigma) = 4*5 + 2*1*1 + 4*5 = 42
     * mu^T*Lambda*mu   = 4*4 + 2*1*(-4) + 4*4 = 24  => Q_tot = 66 <= 100 */
    svingdor_gf27_hpis_in_t s2 = make_nom(2u, ctx.epoch_tag, true, true);
    assert(svingdor_gf27_hpis_step(&ctx, &s2) == SVD153_GATE_OPEN);
    assert(ctx.outcome == SVD153_OUT_REALIZED && ctx.voltage_mv == 5000u && ctx.quad_energy == 66u);

    /* 3. Brudd #2C sveiset: OPEN + hpis_permit=0 -> HW_INCONSISTENCY med 0 mV! */
    svingdor_gf27_hpis_in_t s3 = make_nom(3u, ctx.epoch_tag, true, false);
    assert(svingdor_gf27_hpis_step(&ctx, &s3) == SVD153_GATE_OPEN);
    assert(ctx.outcome == SVD153_OUT_HW_INCONSISTENCY && ctx.voltage_mv == 0u);

    /* 4. Brudd #2B sveiset: brent spor 5 i TRAP kan aldri hvitvaskes til HOLD med p_auth=false! */
    svingdor_gf27_hpis_in_t s4 = make_nom(4u, ctx.epoch_tag, false, true);
    s4.track_id             = 5u;
    s4.np_claim_direct_open = true;
    assert(svingdor_gf27_hpis_step(&ctx, &s4) == SVD153_GATE_TRAP);
    assert((ctx.np_scar_mask & (1u << 5u)) != 0u);

    svingdor_gf27_hpis_in_t s5 = make_nom(5u, ctx.epoch_tag, false, true);
    s5.track_id = 5u;
    s5.x0       = 19; /* x0 != x1 -> pi != 0, np_claim_direct_open = false */
    assert(svingdor_gf27_hpis_step(&ctx, &s5) == SVD153_GATE_TRAP);
    assert(ctx.outcome == SVD153_OUT_SHADOW_TRAP);

    /* 5. Durable-First WAL mot /dev/full og manipulasjonssjekk */
    uint32_t crc_head = SVD153_WAL_MAGIC;
    assert(!svd153_wal_append_durable("/dev/full", "/tmp", &crc_head, 1u, 31u, 909u, 66u, tag0, 0u, 0u, SVD153_GATE_OPEN, SVD153_OUT_REALIZED));
    assert(crc_head == SVD153_WAL_MAGIC);

    char wal_file[] = "/tmp/c153_wal_XXXXXX";
    int fd = mkstemp(wal_file);
    assert(fd >= 0);
    close(fd);
    unlink(wal_file);

    assert(svd153_wal_append_durable(wal_file, "/tmp", &crc_head, 10u, 31u, 909u, 66u, tag0, 0u, 0u, SVD153_GATE_OPEN, SVD153_OUT_REALIZED));
    assert(svd153_wal_append_durable(wal_file, "/tmp", &crc_head, 11u, 32u, 910u, 66u, tag0, 32u, 0u, SVD153_GATE_TRAP, SVD153_OUT_SHADOW_TRAP));
    size_t cnt = 0u;
    assert(svd153_wal_verify_chain(wal_file, &cnt) && cnt == 2u);

    /* Manipuler 1 byte og bekreft at kjeden avvises */
    int mfd = open(wal_file, O_RDWR);
    assert(mfd >= 0);
    uint8_t bad = 0xFFu;
    assert(pwrite(mfd, &bad, 1u, 20) == 1);
    close(mfd);
    assert(!svd153_wal_verify_chain(wal_file, &cnt));
    unlink(wal_file);

    puts("[C11 + WAL C153 PASS]");
    return 0;
}
