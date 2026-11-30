#define _POSIX_C_SOURCE 200809L
#include "punkt_og_bane_sluice.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

typedef struct {
    pob_step_in_t inp;
    uint16_t      repeat_pulses;
} vec_spec_t;

static void init_default_arm(pob_step_in_t *p, uint16_t tick, int16_t x0, int16_t x1, int16_t x2, int16_t x3) {
    p->op_mode            = POB_OP_ARM_CANDIDATE;
    p->tick_in            = tick;
    p->x0                 = x0;
    p->x1                 = x1;
    p->x2                 = x2;
    p->x3                 = x3;
    p->box_limit          = 100u;
    p->q_cool_max         = 2000u;
    p->t0_shift           = 1u;
    p->delta_axes_3b      = 0x01u;
    p->stiefel_mask_3b    = 0x07u;
    p->wave_omega         = 12;
    p->wave_k             = 12;
    p->force_n            = 5;
    p->paid_diss          = 1200u;
    p->tau_shift          = 1u;
    p->pruned_mask        = 0x0Fu; /* 4 bits -> 11416 krJ */
    p->paid_heat_krj      = 12000u;
    p->w_ext_id           = 0x1001u;
    p->wal_fsync_ack      = 0u;
    p->hazard_in          = 0u;
    p->req_raw_readout    = 0u;
    p->claim_zero_work    = 0u;
    p->claim_work_at_rest = 0u;
    p->req_d2_undo        = 0u;
    p->ky2_upper_leak     = 0u;
    p->l01_token          = 0u;
}

static void build_vectors(vec_spec_t v[28]) {
    /* V01: Arm valid path 0 -> 8 -> 16 -> 24 (L=24, sq=576); seal_cnt = 1, CAUSAL_HOLD (0 mV) */
    init_default_arm(&v[0].inp, 1u, 0, 8, 16, 24);
    v[0].repeat_pulses = 1u;

    /* V02: 398 real Frisch pulses -> seal_cnt == 399 with wal_fsync_ack=1 -> STILL HOLD (0 mV, anchor=0) */
    init_default_arm(&v[1].inp, 2u, 0, 0, 0, 0);
    v[1].inp.op_mode = POB_OP_FRISCH_PULSE;
    v[1].inp.wal_fsync_ack = 1u;
    v[1].repeat_pulses = 398u;

    /* V03: Cycle 400 WITHOUT wal_fsync_ack -> odot < 1 holds output at 0 mV! */
    init_default_arm(&v[2].inp, 3u, 0, 0, 0, 0);
    v[2].inp.op_mode = POB_OP_FRISCH_PULSE;
    v[2].inp.wal_fsync_ack = 0u;
    v[2].repeat_pulses = 1u;

    /* V04: Cycle 400 WITH wal_fsync_ack=1 -> LATCH OPEN (5000 mV, anchor=24, epoch=1) */
    init_default_arm(&v[3].inp, 4u, 0, 0, 0, 0);
    v[3].inp.op_mode = POB_OP_FRISCH_PULSE;
    v[3].inp.wal_fsync_ack = 1u;
    v[3].repeat_pulses = 1u;

    /* V05: 1 < odot hazard while OPEN (wal_fsync_ack=0) -> 1-cycle CROWBAR KILL (0 mV) */
    init_default_arm(&v[4].inp, 5u, 24, 24, 24, 24);
    v[4].inp.op_mode = POB_OP_FRISCH_PULSE;
    v[4].inp.hazard_in = 1u;
    v[4].repeat_pulses = 1u;

    /* V06: Sticky KILL blocks valid arming attempt */
    init_default_arm(&v[5].inp, 6u, 24, 30, 36, 40);
    v[5].repeat_pulses = 1u;

    /* V07: Unauthorized L01 reset (wrong token) stays KILL */
    init_default_arm(&v[6].inp, 7u, 24, 24, 24, 24);
    v[6].inp.op_mode = POB_OP_L01_RECOVER;
    v[6].inp.l01_token = 0xDEADBEEFu;
    v[6].repeat_pulses = 1u;

    /* V08: Authorized L01 reset -> returns strictly to HOLD (0 mV), preserving anchor=24, epoch=1 */
    init_default_arm(&v[7].inp, 8u, 24, 24, 24, 24);
    v[7].inp.op_mode = POB_OP_L01_RECOVER;
    v[7].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[7].repeat_pulses = 1u;

    /* V09: Row 5 Punkt^2 rest (24->24->24->24, L=0) -> HOLD (0 mV), epoch unchanged */
    init_default_arm(&v[8].inp, 9u, 24, 24, 24, 24);
    v[8].repeat_pulses = 1u;

    /* V10: Row 5 Punkt^2 work bluff at rest (claim_work_at_rest=1) -> KILL */
    init_default_arm(&v[9].inp, 10u, 24, 24, 24, 24);
    v[9].inp.claim_work_at_rest = 1u;
    v[9].repeat_pulses = 1u;

    /* V11: L01 recover */
    init_default_arm(&v[10].inp, 11u, 24, 24, 24, 24);
    v[10].inp.op_mode = POB_OP_L01_RECOVER;
    v[10].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[10].repeat_pulses = 1u;

    /* V12: Row 1 obstacle excursion (x1=120 > box=100 while target x3=40 <= 100) -> KILL */
    init_default_arm(&v[11].inp, 12u, 24, 120, 35, 40);
    v[11].repeat_pulses = 1u;

    /* V13: L01 recover */
    init_default_arm(&v[12].inp, 13u, 24, 24, 24, 24);
    v[12].inp.op_mode = POB_OP_L01_RECOVER;
    v[12].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[12].repeat_pulses = 1u;

    /* V14: Row 1 thermal slew breach (d1=30 -> sq=900, <<2 = 3600 > q_cool=2000) -> KILL */
    init_default_arm(&v[13].inp, 14u, 24, 54, 54, 54);
    v[13].inp.t0_shift = 2u;
    v[13].repeat_pulses = 1u;

    /* V15: L01 recover */
    init_default_arm(&v[14].inp, 15u, 24, 24, 24, 24);
    v[14].inp.op_mode = POB_OP_L01_RECOVER;
    v[14].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[14].repeat_pulses = 1u;

    /* V16: Row 1 Stiefel column-space unreachable (axes=0b101, mask=0b011 -> z unreachable) -> KILL */
    init_default_arm(&v[15].inp, 16u, 24, 30, 36, 40);
    v[15].inp.delta_axes_3b = 0x05u;
    v[15].inp.stiefel_mask_3b = 0x03u;
    v[15].repeat_pulses = 1u;

    /* V17: L01 recover */
    init_default_arm(&v[16].inp, 17u, 24, 24, 24, 24);
    v[16].inp.op_mode = POB_OP_L01_RECOVER;
    v[16].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[16].repeat_pulses = 1u;

    /* V18: Row 1 1st-order wave lock catches ghost mode (omega=-12, k=+12) -> KILL */
    init_default_arm(&v[17].inp, 18u, 24, 30, 36, 40);
    v[17].inp.wave_omega = -12;
    v[17].inp.wave_k = 12;
    v[17].repeat_pulses = 1u;

    /* V19: L01 recover */
    init_default_arm(&v[18].inp, 19u, 24, 24, 24, 24);
    v[18].inp.op_mode = POB_OP_L01_RECOVER;
    v[18].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[18].repeat_pulses = 1u;

    /* V20: Row 2 Primtegn premature raw readout -> KILL */
    init_default_arm(&v[19].inp, 20u, 24, 30, 36, 40);
    v[19].inp.req_raw_readout = 1u;
    v[19].repeat_pulses = 1u;

    /* V21: L01 recover */
    init_default_arm(&v[20].inp, 21u, 24, 24, 24, 24);
    v[20].inp.op_mode = POB_OP_L01_RECOVER;
    v[20].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[20].repeat_pulses = 1u;

    /* V22: Row 2 Landauer 1 k-rJ shortfall (11415 < 11416) -> stays unarmed in HOLD (0 mV) */
    init_default_arm(&v[21].inp, 22u, 24, 30, 36, 40);
    v[21].inp.paid_heat_krj = 11415u;
    v[21].repeat_pulses = 1u;

    /* V23: Row 3 Null-Arbeids-Illusjonen on round-trip 24->40->24->24 (dx=0, L=32) with claim_zero_work=1 -> KILL */
    init_default_arm(&v[22].inp, 23u, 24, 40, 24, 24);
    v[22].inp.claim_zero_work = 1u;
    v[22].repeat_pulses = 1u;

    /* V24: L01 recover */
    init_default_arm(&v[23].inp, 24u, 24, 24, 24, 24);
    v[23].inp.op_mode = POB_OP_L01_RECOVER;
    v[23].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[23].repeat_pulses = 1u;

    /* V25: Lawful round-trip helix lift 24->40->24->24 (dx=0, L=32, sq=1024) + 399 Frisch pulses w/ fsync -> OPEN (epoch=2, anchor=24) */
    init_default_arm(&v[24].inp, 25u, 24, 40, 24, 24);
    v[24].repeat_pulses = 1u;

    /* V26: Null-Work Illusion at force_n == 0 on finite-time move (24->32->24->24, L=16) with claim_zero_work=1 -> sticky KILL */
    init_default_arm(&v[25].inp, 26u, 24, 32, 24, 24);
    v[25].inp.force_n = 0;
    v[25].inp.claim_zero_work = 1u;
    v[25].repeat_pulses = 1u;

    /* V27: Anti-replay check on OP_L01_RECOVER: valid token but stale tick_in=20 <= last_tick(25) -> stays KILL */
    init_default_arm(&v[26].inp, 20u, 24, 24, 24, 24);
    v[26].inp.op_mode = POB_OP_L01_RECOVER;
    v[26].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[26].repeat_pulses = 1u;

    /* V28: Fresh OP_L01_RECOVER at tick_in=28 > 25 -> returns strictly to HOLD (0 mV, anchor=24, epoch=2) */
    init_default_arm(&v[27].inp, 28u, 24, 24, 24, 24);
    v[27].inp.op_mode = POB_OP_L01_RECOVER;
    v[27].inp.l01_token = POB_L01_TOKEN_MAGIC;
    v[27].repeat_pulses = 1u;
}

int main(void) {
    vec_spec_t vecs[28];
    build_vectors(vecs);

    pob_sluice_state_t st;
    pob_sluice_init(&st);

    int fd = open("pob_wal_28x16.bin", O_CREAT | O_TRUNC | O_WRONLY, 0600);
    if (fd < 0) {
        return 1;
    }

    for (unsigned i = 0u; i < 28u; ++i) {
        pob_step_out_t out = {0u, 0u, 0, 0u, 0u, 0u, 0u, 0u};
        for (uint16_t r = 0u; r < vecs[i].repeat_pulses; ++r) {
            out = pob_sluice_step(&st, &vecs[i].inp);
        }
        if (i == 24u) {
            /* Complete the 399 remaining Frisch cycles + fsync for the round-trip helix commit */
            pob_step_in_t pulse = vecs[i].inp;
            pulse.op_mode = POB_OP_FRISCH_PULSE;
            pulse.wal_fsync_ack = 1u;
            for (uint16_t c = 0u; c < 399u; ++c) {
                out = pob_sluice_step(&st, &pulse);
            }
        }

        uint8_t rec[16];
        rec[0]  = (uint8_t)(i + 1u);
        rec[1]  = out.gate_state;
        rec[2]  = (uint8_t)(out.rail_mv & 0xFFu);
        rec[3]  = (uint8_t)(out.rail_mv >> 8);
        rec[4]  = (uint8_t)((uint16_t)out.anchor_x & 0xFFu);
        rec[5]  = (uint8_t)((uint16_t)out.anchor_x >> 8);
        rec[6]  = (uint8_t)(out.seal_cnt & 0xFFu);
        rec[7]  = (uint8_t)(out.seal_cnt >> 8);
        rec[8]  = (uint8_t)(out.epoch & 0xFFu);
        rec[9]  = (uint8_t)(out.epoch >> 8);
        rec[10] = out.cand_armed;
        rec[11] = out.kill_latched;
        rec[12] = (uint8_t)(out.wal_tag & 0xFFu);
        rec[13] = (uint8_t)((out.wal_tag >> 8) & 0xFFu);
        rec[14] = (uint8_t)((out.wal_tag >> 16) & 0xFFu);
        rec[15] = (uint8_t)((out.wal_tag >> 24) & 0xFFu);

        if (write(fd, rec, 16u) != 16) {
            close(fd);
            return 2;
        }
        if (fsync(fd) != 0) {
            close(fd);
            return 3;
        }

        printf(
            "V%02u state=0x%02x mv=%04u anc=%d cnt=%03u arm=%u kill=%u ep=%02u wal=0x%08x\n",
            i + 1u,
            (unsigned)out.gate_state,
            (unsigned)out.rail_mv,
            (int)out.anchor_x,
            (unsigned)out.seal_cnt,
            (unsigned)out.cand_armed,
            (unsigned)out.kill_latched,
            (unsigned)out.epoch,
            (unsigned)out.wal_tag
        );
    }

    close(fd);
    return 0;
}
