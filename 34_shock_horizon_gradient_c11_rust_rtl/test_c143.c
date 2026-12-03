/* ============================================================================
 * CARBON 143 — test_c143.c
 * ISO C11 paritetsdriver for shock_horizon_sluice.h (-pedantic -mgeneral-regs-only).
 * ============================================================================ */

#define _POSIX_C_SOURCE 200809L

#include <inttypes.h>
#include <stdio.h>
#include <unistd.h>

#include "shock_horizon_sluice.h"
#include "shock_horizon_wal.h"

static int run_wal_selftest(const char *wal_path) {
    shock_horizon_regs_t regs;
    shock_horizon_por_init(&regs);
    shock_horizon_wal_t wal = {0xCBF29CE484222325ULL, 0u};
    shock_horizon_cfg_t cfg = {100, 20, 50, 4u, 2u};
    shock_horizon_in_t in_cal = {false, false, 0u, true, 1u, {100, 200, 300, 400}, 10u, 20u};
    shock_horizon_in_t in_open = {false, false, 0u, true, 2u, {100, 200, 300, 400}, 11u, 22u};
    shock_horizon_out_t out;

    if (!shock_horizon_step_durable(&wal, &regs, &in_cal, &cfg, wal_path, &out)) {
        return 1;
    }
    if (wal.records_flushed != 1u || regs.last_tick_q != 1u || out.actuate_5v) {
        return 1;
    }
    uint64_t saved = wal.chain_head_fnv64;

    if (access("/dev/full", W_OK) == 0) {
        bool ok_full = shock_horizon_step_durable(&wal, &regs, &in_open, &cfg, "/dev/full", &out);
        if (ok_full || out.actuate_5v || out.voltage_mv_out != 0u || out.state_out != SHOCK_GATE_KILL) {
            return 1;
        }
        if (wal.chain_head_fnv64 != saved || wal.records_flushed != 1u ||
            regs.last_tick_q != 1u || regs.commit_count_q != 0u || !regs.kill_latched_q) {
            return 1;
        }
    }
    (void)unlink(wal_path);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 3) {
        return 2;
    }
    if (run_wal_selftest(argv[2]) != 0) {
        return 1;
    }
    FILE *fp = fopen(argv[1], "r");
    if (!fp) {
        return 1;
    }

    shock_horizon_regs_t regs;
    shock_horizon_por_init(&regs);

    unsigned cyc = 0u, ext_k, l01_k, ev, k_hor, trap_lim;
    uint32_t l01_tok, tick, cid, wid;
    uint64_t c0_u, c1_u, c2_u, c3_u, dx_u, jmin_u, cmin_u;

    while (fscanf(
               fp,
               "%u %u %" SCNx32 " %u %" SCNu32 " %" SCNx64 " %" SCNx64 " %" SCNx64 " %" SCNx64
               " %" SCNx32 " %" SCNx32 " %" SCNx64 " %" SCNx64 " %" SCNx64 " %u %u",
               &ext_k, &l01_k, &l01_tok, &ev, &tick, &c0_u, &c1_u, &c2_u, &c3_u,
               &cid, &wid, &dx_u, &jmin_u, &cmin_u, &k_hor, &trap_lim) == 16) {
        shock_horizon_in_t in = {
            (ext_k != 0u), (l01_k != 0u), l01_tok, (ev != 0u), tick,
            {(int64_t)c0_u, (int64_t)c1_u, (int64_t)c2_u, (int64_t)c3_u}, cid, wid
        };
        shock_horizon_cfg_t cfg = {
            (int64_t)dx_u, (int64_t)jmin_u, (int64_t)cmin_u,
            (uint8_t)k_hor, (uint8_t)trap_lim
        };
        shock_horizon_out_t out = shock_horizon_step(&regs, &in, &cfg);
        printf(
            "SCYC=%02X ST=%02X RSN=%02X ACT=%u MV=%04X KL=%u TL=%u BV=%u STR=%02X CNT=%04X\n",
            cyc++, out.state_out, out.reason_out, out.actuate_5v ? 1u : 0u,
            out.voltage_mv_out, out.kill_latched ? 1u : 0u, out.trap_latched ? 1u : 0u,
            out.boot_verified ? 1u : 0u, out.comp_streak, out.commit_count
        );
    }
    fclose(fp);
    return 0;
}
