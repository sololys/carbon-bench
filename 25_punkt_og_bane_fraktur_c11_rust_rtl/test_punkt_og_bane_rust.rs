extern crate punkt_og_bane_sluice;

use punkt_og_bane_sluice::{
    PobSluiceState, PobStepIn, PobStepOut,
    POB_L01_TOKEN_MAGIC, POB_OP_ARM_CANDIDATE, POB_OP_FRISCH_PULSE, POB_OP_L01_RECOVER,
};

fn default_arm(tick: u16, x0: i16, x1: i16, x2: i16, x3: i16) -> PobStepIn {
    PobStepIn {
        op_mode: POB_OP_ARM_CANDIDATE,
        tick_in: tick,
        x0,
        x1,
        x2,
        x3,
        box_limit: 100,
        q_cool_max: 2000,
        t0_shift: 1,
        delta_axes_3b: 0x01,
        stiefel_mask_3b: 0x07,
        wave_omega: 12,
        wave_k: 12,
        force_n: 5,
        paid_diss: 1200,
        tau_shift: 1,
        pruned_mask: 0x0F,
        paid_heat_krj: 12000,
        w_ext_id: 0x1001,
        wal_fsync_ack: 0,
        hazard_in: 0,
        req_raw_readout: 0,
        claim_zero_work: 0,
        claim_work_at_rest: 0,
        req_d2_undo: 0,
        ky2_upper_leak: 0,
        l01_token: 0,
    }
}

fn main() {
    let mut vecs: [(PobStepIn, u16); 28] = [(default_arm(1, 0, 8, 16, 24), 1); 28];

    vecs[0] = (default_arm(1, 0, 8, 16, 24), 1);

    let mut v2 = default_arm(2, 0, 0, 0, 0);
    v2.op_mode = POB_OP_FRISCH_PULSE;
    v2.wal_fsync_ack = 1;
    vecs[1] = (v2, 398);

    let mut v3 = default_arm(3, 0, 0, 0, 0);
    v3.op_mode = POB_OP_FRISCH_PULSE;
    v3.wal_fsync_ack = 0;
    vecs[2] = (v3, 1);

    let mut v4 = default_arm(4, 0, 0, 0, 0);
    v4.op_mode = POB_OP_FRISCH_PULSE;
    v4.wal_fsync_ack = 1;
    vecs[3] = (v4, 1);

    let mut v5 = default_arm(5, 24, 24, 24, 24);
    v5.op_mode = POB_OP_FRISCH_PULSE;
    v5.hazard_in = 1;
    vecs[4] = (v5, 1);

    vecs[5] = (default_arm(6, 24, 30, 36, 40), 1);

    let mut v7 = default_arm(7, 24, 24, 24, 24);
    v7.op_mode = POB_OP_L01_RECOVER;
    v7.l01_token = 0xDEAD_BEEF;
    vecs[6] = (v7, 1);

    let mut v8 = default_arm(8, 24, 24, 24, 24);
    v8.op_mode = POB_OP_L01_RECOVER;
    v8.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[7] = (v8, 1);

    vecs[8] = (default_arm(9, 24, 24, 24, 24), 1);

    let mut v10 = default_arm(10, 24, 24, 24, 24);
    v10.claim_work_at_rest = 1;
    vecs[9] = (v10, 1);

    let mut v11 = default_arm(11, 24, 24, 24, 24);
    v11.op_mode = POB_OP_L01_RECOVER;
    v11.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[10] = (v11, 1);

    vecs[11] = (default_arm(12, 24, 120, 35, 40), 1);

    let mut v13 = default_arm(13, 24, 24, 24, 24);
    v13.op_mode = POB_OP_L01_RECOVER;
    v13.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[12] = (v13, 1);

    let mut v14 = default_arm(14, 24, 54, 54, 54);
    v14.t0_shift = 2;
    vecs[13] = (v14, 1);

    let mut v15 = default_arm(15, 24, 24, 24, 24);
    v15.op_mode = POB_OP_L01_RECOVER;
    v15.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[14] = (v15, 1);

    let mut v16 = default_arm(16, 24, 30, 36, 40);
    v16.delta_axes_3b = 0x05;
    v16.stiefel_mask_3b = 0x03;
    vecs[15] = (v16, 1);

    let mut v17 = default_arm(17, 24, 24, 24, 24);
    v17.op_mode = POB_OP_L01_RECOVER;
    v17.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[16] = (v17, 1);

    let mut v18 = default_arm(18, 24, 30, 36, 40);
    v18.wave_omega = -12;
    v18.wave_k = 12;
    vecs[17] = (v18, 1);

    let mut v19 = default_arm(19, 24, 24, 24, 24);
    v19.op_mode = POB_OP_L01_RECOVER;
    v19.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[18] = (v19, 1);

    let mut v20 = default_arm(20, 24, 30, 36, 40);
    v20.req_raw_readout = 1;
    vecs[19] = (v20, 1);

    let mut v21 = default_arm(21, 24, 24, 24, 24);
    v21.op_mode = POB_OP_L01_RECOVER;
    v21.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[20] = (v21, 1);

    let mut v22 = default_arm(22, 24, 30, 36, 40);
    v22.paid_heat_krj = 11415;
    vecs[21] = (v22, 1);

    let mut v23 = default_arm(23, 24, 40, 24, 24);
    v23.claim_zero_work = 1;
    vecs[22] = (v23, 1);

    let mut v24 = default_arm(24, 24, 24, 24, 24);
    v24.op_mode = POB_OP_L01_RECOVER;
    v24.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[23] = (v24, 1);

    vecs[24] = (default_arm(25, 24, 40, 24, 24), 1);

    let mut v26 = default_arm(26, 24, 32, 24, 24);
    v26.force_n = 0;
    v26.claim_zero_work = 1;
    vecs[25] = (v26, 1);

    let mut v27 = default_arm(20, 24, 24, 24, 24);
    v27.op_mode = POB_OP_L01_RECOVER;
    v27.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[26] = (v27, 1);

    let mut v28 = default_arm(28, 24, 24, 24, 24);
    v28.op_mode = POB_OP_L01_RECOVER;
    v28.l01_token = POB_L01_TOKEN_MAGIC;
    vecs[27] = (v28, 1);

    let mut st = PobSluiceState::new();
    for (idx, (inp, rep)) in vecs.iter().enumerate() {
        let mut out = PobStepOut {
            gate_state: 0,
            rail_mv: 0,
            anchor_x: 0,
            seal_cnt: 0,
            cand_armed: 0,
            kill_latched: 0,
            epoch: 0,
            wal_tag: 0,
        };
        for _ in 0..*rep {
            out = st.step(inp);
        }
        if idx == 24 {
            let mut pulse = *inp;
            pulse.op_mode = POB_OP_FRISCH_PULSE;
            pulse.wal_fsync_ack = 1;
            for _ in 0..399 {
                out = st.step(&pulse);
            }
        }
        println!(
            "V{:02} state=0x{:02x} mv={:04} anc={} cnt={:03} arm={} kill={} ep={:02} wal=0x{:08x}",
            idx + 1,
            out.gate_state,
            out.rail_mv,
            out.anchor_x,
            out.seal_cnt,
            out.cand_armed,
            out.kill_latched,
            out.epoch,
            out.wal_tag
        );
    }
}
