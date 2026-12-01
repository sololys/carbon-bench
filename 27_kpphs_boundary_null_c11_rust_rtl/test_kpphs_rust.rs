// ============================================================================
// carbon-bench // Cell 27 — test_kpphs_rust.rs
// 24-Vector Canonical Parity Harness for #![no_std] Rust Twin
// ============================================================================

extern crate kpphs_boundary_null;

use kpphs_boundary_null::*;

fn main() {
    let big_a: u64 = 0xFFFF_FFFF_FFFF_FF00;
    let big_b: u64 = 0xFFFF_FFFF_FFFF_FF01;
    assert!(kpphs_rat64_le(big_a, big_b, big_a, big_b));
    assert!(kpphs_rat64_le(big_a, big_b, big_b, big_a));
    assert!(!kpphs_rat64_le(big_b, big_a, big_a, big_b));

    let vecs: [KpphsFrame; 24] = [
        KpphsFrame { phi0: 32,  phi1: 24,  shift: 2, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 10,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 50000, d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 1, ext_kill: 0, commit_req: 1, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, inv_defect: 0, comm_norm: 10, n: 20,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 50000, d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 1, ext_kill: 0, commit_req: 1, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, inv_defect: 0, comm_norm: 10, n: 30,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 50000, d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 1, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 40,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 50000, d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 1, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 50,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 1, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 60,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 1, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 70,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 0,     d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 1, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 80,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 0,     d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 3, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 90,  n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 0,     d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 3, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 100, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 0,     d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 3, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 0,  n: 110, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 0,     d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 3, ext_kill: 0, commit_req: 0, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 120, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 0,     d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 100, phi1: 100, shift: 2, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 0,  n: 130, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 50000, d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 12,  phi1: -8,  shift: 2, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 140, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 50000, d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 0,   phi1: 0,   shift: 2, ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, inv_defect: 0, comm_norm: 10, n: 150, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 1, l01_token: KPPHS_L01_MAGIC },
        KpphsFrame { phi0: 10,  phi1: 10,  shift: 2, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 160, n_star: 500, n_h: 0,   d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 10,  phi1: 10,  shift: 2, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 170, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 0,   phi1: 0,   shift: 2, ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, inv_defect: 0, comm_norm: 10, n: 160, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 1, l01_token: KPPHS_L01_MAGIC },
        KpphsFrame { phi0: 0,   phi1: 0,   shift: 2, ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, inv_defect: 0, comm_norm: 10, n: 180, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 1, l01_token: KPPHS_L01_MAGIC },
        KpphsFrame { phi0: 10,  phi1: 10,  shift: 2, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 180, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 0,   phi1: 0,   shift: 2, ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, inv_defect: 0, comm_norm: 10, n: 190, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 1, l01_token: KPPHS_L01_MAGIC },
        KpphsFrame { phi0: 10,  phi1: 10,  shift: 2, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0909, inv_defect: 0, comm_norm: 10, n: 250, n_star: 200, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
        KpphsFrame { phi0: 0,   phi1: 0,   shift: 2, ext_kill: 0, commit_req: 0, ext_wit_ok: 0, cand_tag: 0x0101, wit_tag: 0x0000, inv_defect: 0, comm_norm: 10, n: 260, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 1, l01_token: KPPHS_L01_MAGIC },
        KpphsFrame { phi0: 10,  phi1: 10,  shift: 2, ext_kill: 0, commit_req: 1, ext_wit_ok: 1, cand_tag: 0x0101, wit_tag: 0x0101, inv_defect: 0, comm_norm: 10, n: 270, n_star: 500, n_h: 100, d_h: 100, d_o: 1, n_tol: 500,   d_tol: 1, n_alpha: 1, d_alpha: 100, l01_reset_stb: 0, l01_token: 0 },
    ];

    let mut st = KpphsState::new();
    for (i, f) in vecs.iter().enumerate() {
        let o = kpphs_boundary_null_step(&mut st, f);
        assert_eq!(o.w_pass + o.w_perp, o.w_tot);
        println!(
            "VEC {:02}: {:016X}:{}:{},{},{}",
            i, o.parity_word, o.n_o, o.k00, o.k01, o.k11
        );
    }
}
