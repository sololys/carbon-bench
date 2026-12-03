#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "josephson_squid_meissner_sluice.h"
#include "josephson_squid_meissner_wal.h"

int main(void) {
    jsm155_ctx_t ctx;
    jsm155_init(&ctx);
    assert(ctx.state == JSM155_STATE_HOLD);

    /* Nominal 10.000 GHz Shapiro step n=1: V_1 = 20_678_338 pV, L=400 pH, Ic=1200 nA (beta_prod=480_000) */
    jsm155_input_t in = {
        .seq_tick    = 1u,
        .temp_uk     = 10000,
        .freq_khz    = 10000000u,
        .shapiro_pv  = 20678338u,
        .loop_ph     = 400u,
        .ic_na       = 1200u,
        .bias_na     = 500,
        .dphi_awb_ns = 40,
        .shapiro_n   = 1u,
        .flags       = (uint8_t)(JSM155_FLAG_ZFC_INNER_OK | JSM155_FLAG_RDUMP_RELIEF_OK)
    };

    /* 1. Startup without W_ext / HPIS stays in HOLD (0 mV) */
    jsm155_output_t o1 = jsm155_step(&ctx, &in);
    assert(o1.state == JSM155_STATE_HOLD);
    assert(o1.voltage_mv == 0u);
    assert(o1.pi_comb == 0u);

    /* 2. Witnessed + HPIS permit -> OPEN (5000 mV) */
    in.seq_tick = 2u;
    in.flags = (uint8_t)(JSM155_FLAG_ZFC_INNER_OK | JSM155_FLAG_RDUMP_RELIEF_OK |
                         JSM155_FLAG_W_EXT_VALID | JSM155_FLAG_HPIS_PERMIT | JSM155_FLAG_CLAIM_OPEN);
    jsm155_output_t o2 = jsm155_step(&ctx, &in);
    assert(o2.state == JSM155_STATE_OPEN);
    assert(o2.voltage_mv == 5000u);

    /* 3. Flux creep at 13_500 uK without claim_open -> drops rail to HOLD (0 mV) */
    in.seq_tick = 3u;
    in.temp_uk  = 13500;
    in.flags    = (uint8_t)(JSM155_FLAG_ZFC_INNER_OK | JSM155_FLAG_RDUMP_RELIEF_OK |
                            JSM155_FLAG_W_EXT_VALID | JSM155_FLAG_HPIS_PERMIT);
    jsm155_output_t o3 = jsm155_step(&ctx, &in);
    assert(o3.state == JSM155_STATE_HOLD);
    assert(o3.voltage_mv == 0u);
    assert((o3.pi_comb & JSM155_RES_FLUX_CREEP) != 0u);

    /* 4. Broken ZFC inner Meissner shell -> sticky TRAP (0x5A) even after sensor recovers */
    in.seq_tick = 4u;
    in.temp_uk  = 10000;
    in.flags    = (uint8_t)(JSM155_FLAG_RDUMP_RELIEF_OK);
    jsm155_output_t o4 = jsm155_step(&ctx, &in);
    assert(o4.state == JSM155_STATE_TRAP);
    assert(o4.scar_mask == JSM155_SCAR_VORTEX);

    /* 5. Durable-First WAL commit + /dev/full fail-closed KILL */
    char tmp_dir[] = "/tmp/jsm155_wal_XXXXXX";
    assert(mkdtemp(tmp_dir) != NULL);
    char wal_file[128];
    snprintf(wal_file, sizeof(wal_file), "%s/c155.wal", tmp_dir);

    jsm155_wal_t wal;
    jsm155_wal_init(&wal);
    assert(jsm155_wal_append_durable(&wal, &ctx, &o4, wal_file, tmp_dir, &in));
    assert(wal.records_committed == 1u);

    if (access("/dev/full", W_OK) == 0) {
        bool ok_full = jsm155_wal_append_durable(&wal, &ctx, &o4, "/dev/full", "/dev", &in);
        assert(!ok_full);
        assert(ctx.state == JSM155_STATE_KILL);
        assert(o4.state == JSM155_STATE_KILL);
        assert(o4.voltage_mv == 0u);
    }

    (void)unlink(wal_file);
    (void)rmdir(tmp_dir);
    printf("[PASS] Cell 46 C11 + POSIX fsync WAL + /dev/full verified.\n");
    return 0;
}
