/* ============================================================================
 * CARBON 142 — test_c142.c
 * ISO C11 paritetsdriver for bade radial_shell_sluice og radial_lifo_sluice
 * + Durable-First POSIX fsync() WAL & /dev/full fail-closed sjekk.
 * ============================================================================ */

#define _POSIX_C_SOURCE 200809L

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "radial_shell_sluice.h"
#include "radial_lifo_sluice.h"
#include "radial_shell_wal.h"

static int run_wal_durability_selftest(const char *tmp_wal_path) {
    radial_shell_regs_t regs;
    radial_shell_por_init(&regs);
    radial_shell_wal_t wal = {0xCBF29CE484222325ULL, 0u};
    radial_shell_cfg_t cfg = {10, 100000, 50, 500, 0u, 2u};
    radial_shell_in_t in_cal = {false, false, 0u, true, 1u, 100, {5000, 0, 0}, {-5000, 0, 0}, 10u, 20u};
    radial_shell_in_t in_open = {false, false, 0u, true, 2u, 100, {5000, 0, 0}, {-5000, 0, 0}, 11u, 22u};
    radial_shell_out_t out;

    /* Syklus 1: oppstartskalibrering til HOLD via Durable-First WAL */
    if (!radial_shell_step_durable(&wal, &regs, &in_cal, &cfg, tmp_wal_path, &out)) {
        return 1;
    }
    if (wal.records_flushed != 1u || regs.last_tick_q != 1u || !regs.boot_verified_q || out.actuate_5v) {
        return 1;
    }
    uint64_t saved_head = wal.chain_head_fnv64;

    /* Syklus 2 mot /dev/full (ENOSPC): ville gitt OPEN, men fsync/write feiler ->
     * ma kutte til KILL FOR last_tick_q, commit_count_q eller chain_head oppdateres, og uten falsk ACK! */
    if (access("/dev/full", W_OK) == 0) {
        bool ok_full = radial_shell_step_durable(&wal, &regs, &in_open, &cfg, "/dev/full", &out);
        if (ok_full || out.actuate_5v || out.voltage_mv_out != 0u || out.state_out != SHELL_GATE_KILL) {
            return 1;
        }
        if (wal.chain_head_fnv64 != saved_head || wal.records_flushed != 1u) {
            return 1;
        }
        if (regs.last_tick_q != 1u || regs.commit_count_q != 0u || !regs.kill_latched_q ||
            regs.state_q != SHELL_GATE_KILL) {
            return 1;
        }
    }
    (void)unlink(tmp_wal_path);
    return 0;
}

static int run_shell_trace(const char *path) {
    FILE *fp = fopen(path, "r");
    if (!fp) {
        return 1;
    }
    radial_shell_regs_t regs;
    radial_shell_por_init(&regs);

    unsigned cyc = 0u, ext_k, l01_k, ev, shift_k, trap_lim;
    uint32_t l01_tok, tick, cid, wid;
    uint64_t xi_u, fp0_u, fp1_u, fp2_u, fn0_u, fn1_u, fn2_u;
    uint64_t xmin_u, xmax_u, ptol_u, fmin_u;

    while (fscanf(
               fp,
               "%u %u %" SCNx32 " %u %" SCNu32 " %" SCNx64 " %" SCNx64 " %" SCNx64 " %" SCNx64
               " %" SCNx64 " %" SCNx64 " %" SCNx64 " %" SCNx32 " %" SCNx32 " %" SCNx64 " %" SCNx64
               " %" SCNx64 " %" SCNx64 " %u %u",
               &ext_k, &l01_k, &l01_tok, &ev, &tick, &xi_u,
               &fp0_u, &fp1_u, &fp2_u, &fn0_u, &fn1_u, &fn2_u,
               &cid, &wid, &xmin_u, &xmax_u, &ptol_u, &fmin_u, &shift_k, &trap_lim) == 20) {
        radial_shell_in_t in = {
            (ext_k != 0u), (l01_k != 0u), l01_tok, (ev != 0u), tick, (int64_t)xi_u,
            {(int64_t)fp0_u, (int64_t)fp1_u, (int64_t)fp2_u},
            {(int64_t)fn0_u, (int64_t)fn1_u, (int64_t)fn2_u}, cid, wid
        };
        radial_shell_cfg_t cfg = {
            (int64_t)xmin_u, (int64_t)xmax_u, (int64_t)ptol_u,
            (int64_t)fmin_u, (uint8_t)shift_k, (uint8_t)trap_lim
        };
        radial_shell_out_t out = radial_shell_step(&regs, &in, &cfg);
        printf(
            "CYC=%02X ST=%02X RSN=%02X ACT=%u MV=%04X KL=%u TL=%u BV=%u STR=%02X CNT=%04X\n",
            cyc++, out.state_out, out.reason_out, out.actuate_5v ? 1u : 0u,
            out.voltage_mv_out, out.kill_latched ? 1u : 0u, out.trap_latched ? 1u : 0u,
            out.boot_verified ? 1u : 0u, out.asym_streak, out.commit_count
        );
    }
    fclose(fp);
    return 0;
}

static int run_lifo_trace(const char *path) {
    FILE *fp = fopen(path, "r");
    if (!fp) {
        return 1;
    }
    radial_lifo_regs_t regs;
    radial_lifo_por_init(&regs);

    unsigned cyc = 0u, ext_k, l01_k, op_m, ptag;
    uint32_t l01_tok, tick, cid, wid;
    uint64_t th_u, c0_u, ptol_u, fmin_u;

    while (fscanf(
               fp,
               "%u %u %" SCNx32 " %u %u %" SCNu32 " %" SCNx64 " %" SCNx32 " %" SCNx32
               " %" SCNx64 " %" SCNx64 " %" SCNx64,
               &ext_k, &l01_k, &l01_tok, &op_m, &ptag, &tick, &th_u,
               &cid, &wid, &c0_u, &ptol_u, &fmin_u) == 12) {
        radial_lifo_in_t in = {
            (ext_k != 0u), (l01_k != 0u), l01_tok, (uint8_t)op_m, (uint8_t)ptag,
            tick, (int64_t)th_u, cid, wid
        };
        radial_lifo_cfg_t cfg = {(int64_t)c0_u, (int64_t)ptol_u, (int64_t)fmin_u};
        radial_lifo_out_t out = radial_lifo_step(&regs, &in, &cfg);
        printf(
            "LCYC=%02X ST=%02X RSN=%02X ACT=%u MV=%04X SP=%02X KL=%u TL=%u CNT=%04X\n",
            cyc++, out.state_out, out.reason_out, out.actuate_5v ? 1u : 0u,
            out.voltage_mv_out, out.sp_out, out.kill_latched ? 1u : 0u,
            out.trap_latched ? 1u : 0u, out.commit_count
        );
    }
    fclose(fp);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 4) {
        return 2;
    }
    if (run_wal_durability_selftest(argv[3]) != 0) {
        return 1;
    }
    if (run_shell_trace(argv[1]) != 0) {
        return 1;
    }
    return run_lifo_trace(argv[2]);
}
