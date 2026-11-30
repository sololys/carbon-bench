#define _POSIX_C_SOURCE 200809L
#include "iks_rfm_etor_ifm_sluice.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static irei_step_in_t make_nominal(uint16_t tick) {
    irei_step_in_t v;
    memset(&v, 0, sizeof(v));
    v.tick_in             = tick;
    v.s_a                 = 0xCAFEu;
    v.s_b                 = 0xBABEu;
    v.m_ab                = 0xFFFFu;
    v.m_ba                = 0xFFFFu;
    v.rfm_fault_xor       = 0u;
    v.tag_sym             = 0xA55Au;
    v.tag_ctl             = 0xA55Au;
    v.tag_hw              = 0xA55Au;
    v.cand_ifm_mask       = 0x0005u;
    v.ifm_clear_mask      = 0x0000u;
    v.g_barrier           = -50;
    v.pi_risk             = 120u;
    v.tau_limit           = 500u;
    v.latency_ticks       = 12000u;
    v.paid_heat_krj       = 6000u;
    v.w_ext_id            = 0x1001u;
    v.claim_d2_reversible = 0u;
    v.req_raw_export      = 0u;
    v.l01_reset_stb       = 0u;
    v.l01_token           = 0u;
    return v;
}

int main(void) {
    /* 1. Prove naive simultaneous 2-core coupling breaks involution, while Feistel holds */
    uint16_t a1 = 0u, b1 = 0u, a2 = 0u, b2 = 0u;
    irei_naive_simultaneous_step(0x1234u, 0x5678u, 0xFFFFu, 0xFFFFu, &a1, &b1);
    irei_naive_simultaneous_step(a1, b1, 0xFFFFu, 0xFFFFu, &a2, &b2);
    if (a2 == 0x1234u) {
        fprintf(stderr, "FAIL: naive simultaneous coupling unexpectedly inverted!\n");
        return 1;
    }
    uint32_t fwd = irei_iks_feistel_fwd(0x1234u, 0x5678u, 0xFFFFu, 0xFFFFu);
    uint32_t inv = irei_iks_feistel_inv(fwd, 0xFFFFu, 0xFFFFu);
    if (inv != 0x12345678u) {
        fprintf(stderr, "FAIL: 2-step Feistel failed involution!\n");
        return 1;
    }

    /* 2. Run 20 canonical cycle-accurate vectors and write POSIX fsync binary WAL */
    irei_step_in_t vecs[20];
    for (int i = 0; i < 20; ++i) {
        vecs[i] = make_nominal((uint16_t)(i + 1));
    }

    /* V01: P=0 load 0x0005 -> HOLD */
    /* V02: P=1 return, 2 new bits => 5708 krJ -> OPEN (fuse=0x0005) */
    vecs[1].paid_heat_krj = 5708u;
    vecs[1].w_ext_id      = 0x1001u;

    /* V03: P=0 load 0x0007 (1 new bit 0x0002) -> HOLD */
    vecs[2].cand_ifm_mask = 0x0007u;
    /* V04: P=1 missing W_ext=0 -> HOLD (one-way law!) */
    vecs[3].cand_ifm_mask = 0x0007u;
    vecs[3].w_ext_id      = 0x0000u;

    /* V05: P=0 reload 0x0007 -> HOLD */
    vecs[4].cand_ifm_mask = 0x0007u;
    /* V06: P=1 insufficient Landauer heat 2853 < 2854 -> HOLD */
    vecs[5].cand_ifm_mask = 0x0007u;
    vecs[5].w_ext_id      = 0x1002u;
    vecs[5].paid_heat_krj = 2853u;

    /* V07: P=0 reload 0x0007 -> HOLD */
    vecs[6].cand_ifm_mask = 0x0007u;
    /* V08: P=1 exact Landauer heat 2854 -> OPEN (fuse=0x0007, cnt=2) */
    vecs[7].cand_ifm_mask = 0x0007u;
    vecs[7].w_ext_id      = 0x1003u;
    vecs[7].paid_heat_krj = 2854u;

    /* V09: P=0 load -> HOLD */
    /* V10: P=1 1-bit flip on RFM return bus -> TRAP (0x5A) */
    vecs[9].rfm_fault_xor = 0x00000008u;

    /* V11: Locked in TRAP without L01 key -> TRAP */
    /* V12: L01 key clears TRAP -> HOLD (fuse=0x0007 preserved) */
    vecs[11].l01_reset_stb = 1u;
    vecs[11].l01_token     = IREI_L01_TOKEN_MAGIC;

    /* V13: P=0 load -> HOLD */
    /* V14: P=1 AXIOM DST R_MODE latency 26000 > 25000 -> TRAP */
    vecs[13].latency_ticks = 26000u;

    /* V15: L01 key clears TRAP -> HOLD */
    vecs[14].l01_reset_stb = 1u;
    vecs[14].l01_token     = IREI_L01_TOKEN_MAGIC;

    /* V16: IFM illegal 1->0 erase attempt on burned bit 0x0001 -> sticky KILL */
    vecs[15].ifm_clear_mask = 0x0001u;

    /* V17: Sticky KILL rejects wrong L01 token 0xDEADBEEF -> KILL */
    vecs[16].l01_reset_stb = 1u;
    vecs[16].l01_token     = 0xDEADBEEFu;

    /* V18: Valid L01 key restores KILL -> HOLD, burned fuse 0x0007 still intact */
    vecs[17].l01_reset_stb = 1u;
    vecs[17].l01_token     = IREI_L01_TOKEN_MAGIC;

    /* V19: Rosetta raw-export perimeter breach -> sticky KILL */
    vecs[18].req_raw_export = 1u;

    /* V20: Active RC-102 anti-revariance fault overrides L01 reset key -> KILL */
    vecs[19].claim_d2_reversible = 1u;
    vecs[19].l01_reset_stb       = 1u;
    vecs[19].l01_token           = IREI_L01_TOKEN_MAGIC;

    int fd = open("irei_wal_20x16.bin", O_CREAT | O_TRUNC | O_WRONLY, 0644);
    if (fd < 0) {
        perror("open wal");
        return 1;
    }

    irei_sluice_state_t st;
    irei_sluice_init(&st);

    for (int i = 0; i < 20; ++i) {
        irei_step_out_t out = irei_sluice_step(&st, &vecs[i]);
        printf(
            "V%02d state=0x%02x mv=%04u p=%u fuse=0x%04x kill=%u trap=%u cnt=%u wal=0x%08x\n",
            i + 1,
            (unsigned)out.gate_state,
            (unsigned)out.rail_mv,
            (unsigned)out.rfm_p,
            (unsigned)out.ifm_fuse,
            (unsigned)out.kill_latched,
            (unsigned)out.trap_latched,
            (unsigned)out.commit_count,
            (unsigned)out.wal_tag
        );
        uint8_t rec[16];
        rec[0]  = (uint8_t)(i + 1);
        rec[1]  = out.gate_state;
        rec[2]  = (uint8_t)(out.rail_mv >> 8);
        rec[3]  = (uint8_t)(out.rail_mv & 0xFFu);
        rec[4]  = out.rfm_p;
        rec[5]  = out.kill_latched;
        rec[6]  = (uint8_t)(out.ifm_fuse >> 8);
        rec[7]  = (uint8_t)(out.ifm_fuse & 0xFFu);
        rec[8]  = out.trap_latched;
        rec[9]  = 0xA5u;
        rec[10] = (uint8_t)(out.commit_count >> 8);
        rec[11] = (uint8_t)(out.commit_count & 0xFFu);
        rec[12] = (uint8_t)(out.wal_tag >> 24);
        rec[13] = (uint8_t)((out.wal_tag >> 16) & 0xFFu);
        rec[14] = (uint8_t)((out.wal_tag >> 8) & 0xFFu);
        rec[15] = (uint8_t)(out.wal_tag & 0xFFu);
        if (write(fd, rec, 16) != 16) {
            close(fd);
            return 1;
        }
    }

    if (fsync(fd) != 0) {
        close(fd);
        return 1;
    }
    close(fd);
    return 0;
}
