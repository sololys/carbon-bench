/* ============================================================================
 * CARBON 144 — test_c144.c
 * ISO C11 paritetsdriver + Durable-First POSIX fsync() WAL & /dev/full-sjekk.
 * ============================================================================ */

#define _POSIX_C_SOURCE 200809L

#include <inttypes.h>
#include <stdio.h>
#include <unistd.h>

#include "maxwell_plaquette_sluice.h"
#include "maxwell_plaquette_wal.h"

static int run_wal_selftest(const char *wal_path) {
    maxwell_plaquette_regs_t regs;
    maxwell_plaquette_por_init(&regs);
    maxwell_plaquette_wal_t wal = {0xCBF29CE484222325ULL, 0u};
    maxwell_plaquette_cfg_t cfg = {5, 5, 100, 0, 2u};
    maxwell_plaquette_in_t in_cal = {false, false, 0u, true, 1u, 700, 1491, 350, 609, 37, 113, 10u, 20u};
    maxwell_plaquette_in_t in_open = {false, false, 0u, true, 2u, 700, 1491, 350, 609, 37, 113, 11u, 22u};
    maxwell_plaquette_out_t out;

    if (!maxwell_plaquette_step_durable(&wal, &regs, &in_cal, &cfg, wal_path, &out)) {
        return 1;
    }
    uint64_t saved = wal.chain_head_fnv64;
    if (access("/dev/full", W_OK) == 0) {
        bool ok_full = maxwell_plaquette_step_durable(&wal, &regs, &in_open, &cfg, "/dev/full", &out);
        if (ok_full || out.actuate_5v || out.voltage_mv_out != 0u || out.state_out != MAXW_GATE_KILL) {
            return 1;
        }
        if (wal.chain_head_fnv64 != saved || wal.records_flushed != 1u ||
            regs.last_tick_q != 1u || regs.commit_count_q != 0u ||
            !regs.kill_latched_q || regs.state_q != MAXW_GATE_KILL) {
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

    maxwell_plaquette_regs_t regs;
    maxwell_plaquette_por_init(&regs);

    unsigned cyc = 0u, ext_k, l01_k, ev, trap_lim;
    uint32_t l01_tok, tick, cid, wid;
    uint32_t x1_u, x2_u, y1_u, y2_u, dx_u, dy_u, dxmin_u, dymin_u, fmin_u;
    uint64_t tau_u;

    while (fscanf(
               fp,
               "%u %u %" SCNx32 " %u %" SCNu32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32
               " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32
               " %" SCNx64 " %u",
               &ext_k, &l01_k, &l01_tok, &ev, &tick,
               &x1_u, &x2_u, &y1_u, &y2_u, &dx_u, &dy_u,
               &cid, &wid, &dxmin_u, &dymin_u, &fmin_u, &tau_u, &trap_lim) == 18) {
        maxwell_plaquette_in_t in = {
            (ext_k != 0u), (l01_k != 0u), l01_tok, (ev != 0u), tick,
            (int32_t)x1_u, (int32_t)x2_u, (int32_t)y1_u, (int32_t)y2_u,
            (int32_t)dx_u, (int32_t)dy_u, cid, wid
        };
        maxwell_plaquette_cfg_t cfg = {
            (int32_t)dxmin_u, (int32_t)dymin_u, (int32_t)fmin_u,
            (int64_t)tau_u, (uint8_t)trap_lim
        };
        maxwell_plaquette_out_t out = maxwell_plaquette_step(&regs, &in, &cfg);
        printf(
            "MCYC=%02X ST=%02X RSN=%02X ACT=%u MV=%04X KL=%u TL=%u BV=%u STR=%02X CNT=%04X\n",
            cyc++, out.state_out, out.reason_out, out.actuate_5v ? 1u : 0u,
            out.voltage_mv_out, out.kill_latched ? 1u : 0u, out.trap_latched ? 1u : 0u,
            out.boot_verified ? 1u : 0u, out.curl_streak, out.commit_count
        );
    }
    fclose(fp);
    return 0;
}
