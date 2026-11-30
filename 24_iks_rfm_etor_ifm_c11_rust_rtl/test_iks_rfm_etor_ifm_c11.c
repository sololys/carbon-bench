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
    /* 1. Simultaneous non-involution vs 2-step Feistel bijection + overflow-free Landauer */
    uint16_t a1 = 0u, b1 = 0u, a2 = 0u, b2 = 0u;
    irei_naive_simultaneous_step(0x1234u, 0x5678u, 0xFFFFu, 0xFFFFu, &a1, &b1);
    irei_naive_simultaneous_step(a1, b1, 0xFFFFu, 0xFFFFu, &a2, &b2);
    if (a2 == 0x1234u) {
        return 1;
    }
    uint32_t fwd = irei_iks_feistel_fwd(0x1234u, 0x5678u, 0xFFFFu, 0xFFFFu);
    uint32_t inv = irei_iks_feistel_inv(fwd, 0xFFFFu, 0xFFFFu);
    if (inv != 0x12345678u) {
        return 1;
    }
    if (irei_landauer_krj(23u) != 65642u || irei_landauer_krj(65535u) != 187036890u) {
        return 1;
    }

    /* 2. Run 27 canonical cycle-accurate vectors (V01..V27) + POSIX fsync binary WAL */
    irei_step_in_t vecs[27];
    for (int i = 0; i < 27; ++i) {
        vecs[i] = make_nominal((uint16_t)(i + 1));
    }

    vecs[1].paid_heat_krj        = 5708u;
    vecs[1].w_ext_id             = 0x1001u;
    vecs[2].cand_ifm_mask        = 0x0007u;
    vecs[3].cand_ifm_mask        = 0x0007u;
    vecs[3].w_ext_id             = 0x0000u;
    vecs[4].cand_ifm_mask        = 0x0007u;
    vecs[5].cand_ifm_mask        = 0x0007u;
    vecs[5].w_ext_id             = 0x1002u;
    vecs[5].paid_heat_krj        = 2853u;
    vecs[6].cand_ifm_mask        = 0x0007u;
    vecs[7].cand_ifm_mask        = 0x0007u;
    vecs[7].w_ext_id             = 0x1003u;
    vecs[7].paid_heat_krj        = 2854u;
    vecs[9].rfm_fault_xor        = 0x00000008u;
    vecs[11].l01_reset_stb       = 1u;
    vecs[11].l01_token           = IREI_L01_TOKEN_MAGIC;
    vecs[13].latency_ticks       = 26000u;
    vecs[14].l01_reset_stb       = 1u;
    vecs[14].l01_token           = IREI_L01_TOKEN_MAGIC;
    vecs[15].ifm_clear_mask      = 0x0001u;
    vecs[16].l01_reset_stb       = 1u;
    vecs[16].l01_token           = 0xDEADBEEFu;
    vecs[17].l01_reset_stb       = 1u;
    vecs[17].l01_token           = IREI_L01_TOKEN_MAGIC;
    vecs[18].req_raw_export      = 1u;
    vecs[19].claim_d2_reversible = 1u;
    vecs[19].l01_reset_stb       = 1u;
    vecs[19].l01_token           = IREI_L01_TOKEN_MAGIC;

    /* V21: Valid L01 recovery from V20 -> HOLD (fuse=0x0007 intact) */
    vecs[20].l01_reset_stb       = 1u;
    vecs[20].l01_token           = IREI_L01_TOKEN_MAGIC;

    /* V22: P=0 load near saturation boundary (tick = 65534) -> HOLD */
    vecs[21].tick_in             = 65534u;

    /* V23: P=1 mask-tamper attempt (m_ab changed 0xFFFF -> 0x5555 at tick = 65535) -> TRAP 0x5A */
    vecs[22].tick_in             = 65535u;
    vecs[22].m_ab                = 0x5555u;

    /* V24: Saturation lockout at last_tick == 65535 without L01 key -> sticky KILL 0x00 */
    vecs[23].tick_in             = 65535u;

    /* V25: Authenticated L01 key at saturation 0xFFFF re-epochs last_tick -> 1, restoring HOLD */
    vecs[24].tick_in             = 1u;
    vecs[24].l01_reset_stb       = 1u;
    vecs[24].l01_token           = IREI_L01_TOKEN_MAGIC;

    /* V26: Trip KILL at tick=50, then test V27 stale L01 replay at tick=12 <= 50 -> MUST stay KILL! */
    vecs[25].tick_in             = 50u;
    vecs[25].req_raw_export      = 1u;
    vecs[26].tick_in             = 12u;
    vecs[26].l01_reset_stb       = 1u;
    vecs[26].l01_token           = IREI_L01_TOKEN_MAGIC;

    int fd = open("irei_wal_27x16.bin", O_CREAT | O_TRUNC | O_WRONLY, 0644);
    if (fd < 0) {
        perror("open wal");
        return 1;
    }

    irei_sluice_state_t st;
    irei_sluice_init(&st);

    for (int i = 0; i < 27; ++i) {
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

    /* Verify RESET_logic != RESET_safety preserves burned IFM fuse 0x0007 */
    irei_sluice_logic_reset(&st);
    if (st.ifm_fuse_q != 0x0007u || st.commit_count != 2u) {
        close(fd);
        return 1;
    }

    if (fsync(fd) != 0) {
        close(fd);
        return 1;
    }
    close(fd);
    return 0;
}
