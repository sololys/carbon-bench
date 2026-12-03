/* ============================================================================
 * CARBON 145 — test_c145.c
 * ISO C11 paritetsdriver + Durable-First POSIX fsync() WAL & /dev/full-sjekk.
 * ============================================================================ */

#define _POSIX_C_SOURCE 200809L

#include <inttypes.h>
#include <stdio.h>
#include <unistd.h>

#include "henry_mutual_inductance_sluice.h"
#include "henry_mutual_inductance_wal.h"

static int run_wal_selftest(const char *wal_path) {
    henry_bridge_regs_t regs;
    henry_bridge_por_init(&regs);
    henry_bridge_wal_t wal = {0xCBF29CE484222325ULL, 0u};
    henry_bridge_cfg_t cfg = {5000, 50, 20, 25, 80, 40, 0, 2u};
    henry_bridge_in_t in_cal = {false, false, 0u, true, 1u, 500, -250, 100, -50, 12000, 6000, -3000, 10u, 20u};
    henry_bridge_in_t in_open = {false, false, 0u, true, 2u, 500, -250, 100, -50, 12000, 6000, -3000, 11u, 22u};
    henry_bridge_out_t out;

    if (!henry_bridge_step_durable(&wal, &regs, &in_cal, &cfg, wal_path, &out)) {
        return 1;
    }
    uint64_t saved = wal.chain_head_fnv64;
    if (access("/dev/full", W_OK) == 0) {
        bool ok_full = henry_bridge_step_durable(&wal, &regs, &in_open, &cfg, "/dev/full", &out);
        if (ok_full || out.actuate_5v || out.voltage_mv_out != 0u || out.state_out != HENRY_GATE_KILL) {
            return 1;
        }
        if (wal.chain_head_fnv64 != saved || wal.records_flushed != 1u ||
            regs.last_tick_q != 1u || regs.commit_count_q != 0u ||
            !regs.kill_latched_q || regs.state_q != HENRY_GATE_KILL) {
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

    henry_bridge_regs_t regs;
    henry_bridge_por_init(&regs);

    unsigned cyc = 0u, ext_k, l01_k, ev, trap_lim;
    uint32_t l01_tok, tick, cid, wid;
    uint32_t i1_u, i2_u, di1_u, di2_u, p11_u, p21_u, p12_u;
    uint32_t isat_u, ibleed_u, dimin_u, lkill_u, lwarn_u, mmin_u;
    uint64_t tau_u;

    while (fscanf(
               fp,
               "%u %u %" SCNx32 " %u %" SCNu32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32
               " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32
               " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx32 " %" SCNx64 " %u",
               &ext_k, &l01_k, &l01_tok, &ev, &tick,
               &i1_u, &i2_u, &di1_u, &di2_u, &p11_u, &p21_u, &p12_u,
               &cid, &wid, &isat_u, &ibleed_u, &dimin_u, &lkill_u, &lwarn_u, &mmin_u,
               &tau_u, &trap_lim) == 22) {
        henry_bridge_in_t in = {
            (ext_k != 0u), (l01_k != 0u), l01_tok, (ev != 0u), tick,
            (int32_t)i1_u, (int32_t)i2_u, (int32_t)di1_u, (int32_t)di2_u,
            (int32_t)p11_u, (int32_t)p21_u, (int32_t)p12_u, cid, wid
        };
        henry_bridge_cfg_t cfg = {
            (int32_t)isat_u, (int32_t)ibleed_u, (int32_t)dimin_u,
            (int32_t)lkill_u, (int32_t)lwarn_u, (int32_t)mmin_u,
            (int64_t)tau_u, (uint8_t)trap_lim
        };
        henry_bridge_out_t out = henry_bridge_step(&regs, &in, &cfg);
        printf(
            "HCYC=%02X ST=%02X RSN=%02X ACT=%u MV=%04X KL=%u TL=%u BV=%u STR=%02X CNT=%04X\n",
            cyc++, out.state_out, out.reason_out, out.actuate_5v ? 1u : 0u,
            out.voltage_mv_out, out.kill_latched ? 1u : 0u, out.trap_latched ? 1u : 0u,
            out.boot_verified ? 1u : 0u, out.asym_streak, out.commit_count
        );
    }
    fclose(fp);
    return 0;
}
