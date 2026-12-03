/* ============================================================================
 * CARBON 146 — test_c146.c
 * ISO C11 paritetsdriver + involusjonsbevis R(R(p,e))==(p,e) + /dev/full WAL.
 * ============================================================================ */

#define _POSIX_C_SOURCE 200809L

#include <inttypes.h>
#include <stdio.h>
#include <unistd.h>

#include "kpod_phase_mirror.h"
#include "kpod_phase_mirror_wal.h"

static int run_involution_and_wal_selftest(const char *wal_path) {
    /* 1. Eksakt R(R(p, e)) == (p, e) involusjonsbevis inkl. gjennomskytingspunktet 600 */
    const int32_t samples[5][2] = {
        {600, 2100}, {490, 2400}, {450, 1800}, {-2147483647, 2147483647}, {450, 2100}
    };
    for (int i = 0; i < 5; ++i) {
        kpod_mirror_2d_t m1 = phase_mirror_kgs_2d(samples[i][0], samples[i][1]);
        if (m1.poison) {
            return 1;
        }
        /* Dobbel speiling av (p, e) -> (p, -e) -> (p, -(-e)) == (p, e) -> gjenoppretter x eksakt! */
        int64_t r2_d = -m1.r_delta;
        int64_t r2_q = -m1.r_deq;
        if (((int64_t)m1.p_delta + r2_d) != (int64_t)samples[i][0] ||
            ((int64_t)m1.p_deq + r2_q) != (int64_t)samples[i][1]) {
            return 1;
        }
    }

    /* 2. Transaksjonell Durable-First WAL + /dev/full (ENOSPC) fail-closed sjekk */
    kpod_phase_mirror_regs_t regs;
    kpod_phase_mirror_por_init(&regs);
    kpod_phase_mirror_wal_t wal = {0xCBF29CE484222325ULL, 0u};
    kpod_phase_mirror_in_t in_cal = {
        false, false, 0u, true, 1u, KPOD_CAPSULE_205B_MAGIC,
        100, 100, 450, 2100, true, true, 10u, 20u
    };
    kpod_phase_mirror_in_t in_open = {
        false, false, 0u, true, 2u, KPOD_CAPSULE_205B_MAGIC,
        100, 100, 450, 2100, true, true, 11u, 22u
    };
    kpod_phase_mirror_out_t out;
    if (!kpod_phase_mirror_step_durable(&wal, &regs, &in_cal, 2u, wal_path, &out)) {
        return 1;
    }
    uint64_t saved = wal.chain_head_fnv64;
    if (access("/dev/full", W_OK) == 0) {
        bool ok_full = kpod_phase_mirror_step_durable(&wal, &regs, &in_open, 2u, "/dev/full", &out);
        if (ok_full || out.actuate_5v || out.voltage_mv_out != 0u ||
            out.kgs_dir_out != KGS_DIR_NONE || out.state_out != KPOD_GATE_KILL) {
            return 1;
        }
        if (wal.chain_head_fnv64 != saved || wal.records_flushed != 1u ||
            regs.last_tick_q != 1u || regs.commit_count_q != 0u ||
            !regs.kill_latched_q || regs.state_q != KPOD_GATE_KILL) {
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
    if (run_involution_and_wal_selftest(argv[2]) != 0) {
        return 1;
    }

    FILE *fp = fopen(argv[1], "r");
    if (!fp) {
        return 1;
    }

    kpod_phase_mirror_regs_t regs;
    kpod_phase_mirror_por_init(&regs);

    unsigned cyc = 0u, ext_k, l01_k, ev, hpis, wsync, trap_lim;
    uint32_t l01_tok, tick, cap_anc, o2_u, h2o_u, d_u, q_u, cid, wid;

    while (fscanf(
               fp,
               "%u %u %" SCNx32 " %u %" SCNu32 " %" SCNx32 " %" SCNx32 " %" SCNx32
               " %" SCNx32 " %" SCNx32 " %u %u %" SCNx32 " %" SCNx32 " %u",
               &ext_k, &l01_k, &l01_tok, &ev, &tick, &cap_anc,
               &o2_u, &h2o_u, &d_u, &q_u, &hpis, &wsync, &cid, &wid, &trap_lim) == 15) {
        kpod_phase_mirror_in_t in = {
            (ext_k != 0u), (l01_k != 0u), l01_tok, (ev != 0u), tick, cap_anc,
            (int32_t)o2_u, (int32_t)h2o_u, (int32_t)d_u, (int32_t)q_u,
            (hpis != 0u), (wsync != 0u), cid, wid
        };
        kpod_phase_mirror_out_t out = kpod_phase_mirror_step(&regs, &in, (uint8_t)trap_lim);
        printf(
            "KCYC=%02X ST=%02X RSN=%02X KGS=%02X ACT=%u MV=%04X PD=%08X RD=%016" PRIX64
            " PQ=%08X RQ=%016" PRIX64 " KL=%u TL=%u CNT=%04X\n",
            cyc++, out.state_out, out.reason_out, out.kgs_dir_out,
            out.actuate_5v ? 1u : 0u, out.voltage_mv_out,
            (uint32_t)out.p_delta_out, (uint64_t)out.r_delta_out,
            (uint32_t)out.p_deq_out, (uint64_t)out.r_deq_out,
            out.kill_latched ? 1u : 0u, out.trap_latched ? 1u : 0u, out.commit_count
        );
    }
    fclose(fp);
    return 0;
}
