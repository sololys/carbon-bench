#![forbid(unsafe_code)]
extern crate iks_rfm_etor_ifm_sluice;

use iks_rfm_etor_ifm_sluice::{
    iks_feistel_fwd, iks_feistel_inv, landauer_krj, naive_simultaneous_step, IreiSluiceState,
    IreiStepIn, IREI_L01_TOKEN_MAGIC,
};

fn make_nominal(tick: u16) -> IreiStepIn {
    IreiStepIn {
        tick_in: tick,
        s_a: 0xCAFE,
        s_b: 0xBABE,
        m_ab: 0xFFFF,
        m_ba: 0xFFFF,
        rfm_fault_xor: 0,
        tag_sym: 0xA55A,
        tag_ctl: 0xA55A,
        tag_hw: 0xA55A,
        cand_ifm_mask: 0x0005,
        ifm_clear_mask: 0x0000,
        g_barrier: -50,
        pi_risk: 120,
        tau_limit: 500,
        latency_ticks: 12_000,
        paid_heat_krj: 6_000,
        w_ext_id: 0x1001,
        claim_d2_reversible: 0,
        req_raw_export: 0,
        l01_reset_stb: 0,
        l01_token: 0,
    }
}

fn main() {
    let (a1, b1) = naive_simultaneous_step(0x1234, 0x5678, 0xFFFF, 0xFFFF);
    let (a2, _b2) = naive_simultaneous_step(a1, b1, 0xFFFF, 0xFFFF);
    assert_ne!(a2, 0x1234);

    let fwd = iks_feistel_fwd(0x1234, 0x5678, 0xFFFF, 0xFFFF);
    let inv = iks_feistel_inv(fwd, 0xFFFF, 0xFFFF);
    assert_eq!(inv, 0x1234_5678);
    assert_eq!(landauer_krj(23), 65_642);
    assert_eq!(landauer_krj(65_535), 187_036_890);

    let mut vecs = [make_nominal(1); 27];
    for (i, item) in vecs.iter_mut().enumerate() {
        *item = make_nominal((i + 1) as u16);
    }

    vecs[1].paid_heat_krj = 5708;
    vecs[1].w_ext_id = 0x1001;
    vecs[2].cand_ifm_mask = 0x0007;
    vecs[3].cand_ifm_mask = 0x0007;
    vecs[3].w_ext_id = 0x0000;
    vecs[4].cand_ifm_mask = 0x0007;
    vecs[5].cand_ifm_mask = 0x0007;
    vecs[5].w_ext_id = 0x1002;
    vecs[5].paid_heat_krj = 2853;
    vecs[6].cand_ifm_mask = 0x0007;
    vecs[7].cand_ifm_mask = 0x0007;
    vecs[7].w_ext_id = 0x1003;
    vecs[7].paid_heat_krj = 2854;
    vecs[9].rfm_fault_xor = 0x0000_0008;
    vecs[11].l01_reset_stb = 1;
    vecs[11].l01_token = IREI_L01_TOKEN_MAGIC;
    vecs[13].latency_ticks = 26_000;
    vecs[14].l01_reset_stb = 1;
    vecs[14].l01_token = IREI_L01_TOKEN_MAGIC;
    vecs[15].ifm_clear_mask = 0x0001;
    vecs[16].l01_reset_stb = 1;
    vecs[16].l01_token = 0xDEAD_BEEF;
    vecs[17].l01_reset_stb = 1;
    vecs[17].l01_token = IREI_L01_TOKEN_MAGIC;
    vecs[18].req_raw_export = 1;
    vecs[19].claim_d2_reversible = 1;
    vecs[19].l01_reset_stb = 1;
    vecs[19].l01_token = IREI_L01_TOKEN_MAGIC;
    vecs[20].l01_reset_stb = 1;
    vecs[20].l01_token = IREI_L01_TOKEN_MAGIC;
    vecs[21].tick_in = 65_534;
    vecs[22].tick_in = 65_535;
    vecs[22].m_ab = 0x5555;
    vecs[23].tick_in = 65_535;
    vecs[24].tick_in = 1;
    vecs[24].l01_reset_stb = 1;
    vecs[24].l01_token = IREI_L01_TOKEN_MAGIC;
    vecs[25].tick_in = 50;
    vecs[25].req_raw_export = 1;
    vecs[26].tick_in = 12;
    vecs[26].l01_reset_stb = 1;
    vecs[26].l01_token = IREI_L01_TOKEN_MAGIC;

    let mut st = IreiSluiceState::new();
    for (i, v) in vecs.iter().enumerate() {
        let out = st.step(v);
        if out.gate_state == 0xA5 {
            assert!(out.witness.is_some());
        } else {
            assert!(out.witness.is_none());
        }
        println!(
            "V{:02} state=0x{:02x} mv={:04} p={} fuse=0x{:04x} kill={} trap={} cnt={} wal=0x{:08x}",
            i + 1,
            out.gate_state,
            out.rail_mv,
            out.rfm_p,
            out.ifm_fuse,
            out.kill_latched,
            out.trap_latched,
            out.commit_count,
            out.wal_tag
        );
    }

    st.logic_reset();
    assert_eq!(st.ifm_fuse(), 0x0007);
    assert_eq!(st.commit_count(), 2);
}
