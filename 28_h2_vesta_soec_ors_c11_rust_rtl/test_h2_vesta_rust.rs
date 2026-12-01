// ============================================================================
// carbon-bench // Cell 28 — test_h2_vesta_rust.rs
// 24-Vector Canonical Parity Harness for #![no_std] H2-VESTA Rust Twin
// ============================================================================

extern crate h2_vesta_ors;

use h2_vesta_ors::*;

fn main() {
    let vecs: [H2vFrame; 24] = [
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n:  10, n_star: 500, n_h: 100, q_thermal: 650, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, n:  20, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n:  30, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 8, 1, 2,-6, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n:  40, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n:  50, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n:  60, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 0, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n:  70, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 0, 0, 2, 1,30, 0, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n:  80, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n:  90, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 0, 0, 0, 0, 0, 0, 0, 0, 0], ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, n: 100, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 1, l01_token: H2V_L01_MAGIC },
        H2vFrame { z: [30,25,20,15,20,-25,15,20,10], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n: 110, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n: 120, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 0, 0, 0, 0, 0, 0, 0, 0, 0], ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, n: 110, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 1, l01_token: H2V_L01_MAGIC },
        H2vFrame { z: [ 0, 0, 0, 0, 0, 0, 0, 0, 0], ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, n: 130, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 1, l01_token: H2V_L01_MAGIC },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n: 140, n_star: 500, n_h:   0, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 0, 0, 0, 0, 0, 0, 0, 0, 0], ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, n: 150, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 1, l01_token: H2V_L01_MAGIC },
        H2vFrame { z: [ 2, 1, 2, 1, 2,-65, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n: 160, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 0, 0, 0, 0, 0, 0, 0, 0, 0], ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, n: 170, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 1, l01_token: H2V_L01_MAGIC },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n: 250, n_star: 200, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 0, 0, 0, 0, 0, 0, 0, 0, 0], ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, n: 260, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 1, l01_token: H2V_L01_MAGIC },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n: 260, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 0, 0, 0, 0, 0, 0, 0, 0, 0], ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, n: 270, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 1, l01_token: H2V_L01_MAGIC },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0101, n: 280, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
        H2vFrame { z: [ 2, 1, 2, 1, 2, 1, 1, 1, 1], ext_kill: 1, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, n: 290, n_star: 500, n_h: 100, q_thermal: 780, tau_soec: 750, kref00: 18, kref01: 18, kref11: 18, d_ref: 1, n_tau1: 2000, n_tau2: 80000, d_tau: 1, l01_reset_stb: 0, l01_token: 0 },
    ];

    let mut st = H2vState::new();
    for (i, f) in vecs.iter().enumerate() {
        let o = h2v_ors_step(&mut st, f);
        println!(
            "VEC {:02}: {:016X}:{}:{},{},{}",
            i, o.parity_word, o.n_drift, o.kg00, o.kg01, o.kg11
        );
    }
}
