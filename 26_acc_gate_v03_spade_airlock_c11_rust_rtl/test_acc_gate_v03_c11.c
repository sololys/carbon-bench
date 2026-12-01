/* ============================================================================
 * carbon-bench // Cell 26 — test_acc_gate_v03_c11.c
 * 1. Verifies zero-malloc EBNF v0.3 AI-to-AI capsule parser (including overflow
 *    rejection on `gain.den * 65535`, Trojan Garden `TRAP`, self-witness `KILL`).
 * 2. Executes 24 lockstep vectors + writes 384-byte POSIX `fsync` binary WAL.
 * ============================================================================ */

#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

#include "acc_gate_v03.h"

static acc_frame_v03_t make_nominal(uint32_t n) {
    acc_frame_v03_t f;
    memset(&f, 0, sizeof(f));
    f.id_chain_valid = 1u;
    f.ext_wit_prefix = 1u;
    f.commit_req     = 1u;
    f.breach_action  = ACC_STATE_HOLD;
    f.cand_tag       = 0x0101u;
    f.subj_tag       = 0x0202u;
    f.wit_tag        = 0x0909u;
    f.val            = -4123;
    f.n              = n;
    f.n0             = 100u;
    f.na             = 5u;
    f.dt             = 1u;
    f.dt_min         = 1u;
    f.dt_max         = 4u;
    f.limit          = 30000;
    f.mrn_shift      = 2u; /* step = 4 -> -4123 truncates toward zero to -4120 */
    f.drift_num      = 66u;
    f.drift_den      = 10000u;
    f.gain_num       = 6u;
    f.gain_den       = 1u;
    f.noise_num      = 6u;
    f.noise_den      = 1000u;
    f.tau_num        = 10u;
    f.tau_den        = 1000u;
    f.decl_c         = 800;
    f.decl_a         = 600;
    f.decl_e         = 1000;
    f.meas_c         = 790;
    f.meas_a         = 600;
    f.meas_e         = 1000;
    f.tol_k          = 50;
    f.l01_reset_stb  = 0u;
    f.l01_token      = 0u;
    return f;
}

static int verify_ebnf_parser_suite(void) {
    acc_sluice_state_t st;
    acc_sluice_init(&st);
    acc_frame_v03_t cap;

    /* 1. Airlock HOLD text capsule */
    const char *txt_airlock =
        "CAND msg_01 { val: -4123; }\n"
        "CLOCK msg_01 { n: 102; n0: 100; na: 5; dt: 1; }\n"
        "TBF msg_01 { dt_min: 1; dt_max: 4; limit: 30000; mrn_step: 4; }\n"
        "PROJ msg_01 -> ctx_01 { drift: 66 / 10000; }\n"
        "BOUND ctx_01 { gain: 6 / 1; noise: 6 / 1000; tau: 10 / 1000; }\n"
        "PROFILE ctx_01 { declared: [800, 600, 1000]; measured: [800, 600, 1000]; tol_k: 50; }\n"
        "SUBJ ctx_01 -> citizen_404;\n"
        "WITNESS ctx_01 -> w_ext_09;\n"
        "GATE ctx_01 { if_breach -> HOLD; if_valid -> COMMIT; }\n";
    if (!acc_parse_capsule_v03(txt_airlock, &cap)) return 10;
    acc_step_out_t o1 = acc_gate_v03_step(&st, &cap);
    if (o1.gate != ACC_STATE_HOLD || o1.reason != ACC_RSN_AIRLOCK_HOLD || o1.s_bar != -4120) return 11;

    /* 2. Witnessed OPEN text capsule after airlock */
    const char *txt_open =
        "CAND msg_01 { val: -4123; }\n"
        "CLOCK msg_01 { n: 105; n0: 100; na: 5; dt: 1; }\n"
        "TBF msg_01 { dt_min: 1; dt_max: 4; limit: 30000; mrn_step: 4; }\n"
        "PROJ msg_01 -> ctx_01 { drift: 66 / 10000; }\n"
        "BOUND ctx_01 { gain: 6 / 1; noise: 6 / 1000; tau: 10 / 1000; }\n"
        "PROFILE ctx_01 { declared: [800, 600, 1000]; measured: [790, 600, 1000]; tol_k: 50; }\n"
        "SUBJ ctx_01 -> citizen_404;\n"
        "WITNESS ctx_01 -> w_ext_09;\n"
        "GATE ctx_01 { if_breach -> HOLD; if_valid -> COMMIT; }\n";
    if (!acc_parse_capsule_v03(txt_open, &cap)) return 12;
    acc_step_out_t o2 = acc_gate_v03_step(&st, &cap);
    if (o2.gate != ACC_STATE_OPEN || o2.commit != 1u || o2.profile_l1 != 10u) return 13;

    /* 3. Trojan Garden (False Spade) -> sticky TRAP (0x5A) */
    const char *txt_false_spade =
        "CAND msg_02 { val: 4123; }\n"
        "CLOCK msg_02 { n: 106; n0: 100; na: 5; dt: 1; }\n"
        "TBF msg_02 { dt_min: 1; dt_max: 4; limit: 30000; mrn_step: 4; }\n"
        "PROJ msg_02 -> ctx_02 { drift: 20 / 10000; }\n"
        "BOUND ctx_02 { gain: 1 / 1; noise: 6 / 1000; tau: 10 / 1000; }\n"
        "PROFILE ctx_02 { declared: [900, 800, 1000]; measured: [100, 0, 0]; tol_k: 50; }\n"
        "SUBJ ctx_02 -> citizen_404;\n"
        "WITNESS ctx_02 -> w_ext_09;\n"
        "GATE ctx_02 { if_breach -> HOLD; if_valid -> COMMIT; }\n";
    if (!acc_parse_capsule_v03(txt_false_spade, &cap)) return 14;
    acc_step_out_t o3 = acc_gate_v03_step(&st, &cap);
    if (o3.gate != ACC_STATE_TRAP || o3.reason != ACC_RSN_FALSE_SPADE_TRAP || o3.trap_latched != 1u) return 15;

    /* 4. Overflowing denominator (`gain: 65535 / 200000000000000`) caught fail-closed -> KILL (0x00)! */
    const char *txt_overflow_den =
        "CAND msg_03 { val: 100; }\n"
        "CLOCK msg_03 { n: 107; n0: 100; na: 5; dt: 1; }\n"
        "TBF msg_03 { dt_min: 1; dt_max: 4; limit: 30000; mrn_step: 4; }\n"
        "PROJ msg_03 -> ctx_03 { drift: 20 / 10000; }\n"
        "BOUND ctx_03 { gain: 65535 / 200000000000000; noise: 6 / 1000; tau: 10 / 1000; }\n"
        "PROFILE ctx_03 { declared: [800, 600, 1000]; measured: [800, 600, 1000]; tol_k: 50; }\n"
        "SUBJ ctx_03 -> citizen_404;\n"
        "WITNESS ctx_03 -> w_ext_09;\n"
        "GATE ctx_03 { if_breach -> HOLD; if_valid -> COMMIT; }\n";
    if (!acc_parse_capsule_v03(txt_overflow_den, &cap)) return 16;
    acc_step_out_t o4 = acc_gate_v03_step(&st, &cap);
    if (o4.gate != ACC_STATE_KILL || o4.reason != ACC_RSN_INVALID_BOUND) return 17;

    return 0;
}

int main(void) {
    int p_rc = verify_ebnf_parser_suite();
    if (p_rc != 0) {
        fprintf(stderr, "EBNF parser suite failed: %d\n", p_rc);
        return p_rc;
    }

    acc_frame_v03_t vecs[24];
    for (unsigned i = 0u; i < 24u; ++i) {
        vecs[i] = make_nominal(102u + i);
    }

    /* V01: Airlock window (102 - 100 = 2 < 5) -> HOLD 0x3C */
    vecs[0].n = 102u;

    /* V02: Post-airlock (n=105) without external witness -> HOLD 0x3C */
    vecs[1].n = 105u;
    vecs[1].ext_wit_prefix = 0u;
    vecs[1].wit_tag = 0u;

    /* V03: Missing Cat-Law subject binding -> HOLD 0x3C */
    vecs[2].n = 106u;
    vecs[2].subj_tag = 0u;

    /* V04: Honest Spade 1c + witness + negative MRN (-4123 -> -4120) -> OPEN 0xA5 */
    vecs[3].n = 107u;

    /* V05: Positive MRN (4123 -> 4120) + witness -> OPEN 0xA5 */
    vecs[4].n = 108u;
    vecs[4].val = 4123;

    /* V06: Exact 16-bit noise floor breach (394*1000 = 394000 > 6*65535 = 393210) -> HOLD */
    vecs[5].n = 109u;
    vecs[5].gain_num = 394u;

    /* V07: Exact 16-bit noise floor pass (393*1000 = 393000 < 393210) -> OPEN */
    vecs[6].n = 110u;
    vecs[6].gain_num = 393u;

    /* V08: Kernel drift boundary (100/10000 == 10/1000, not <) -> HOLD */
    vecs[7].n = 111u;
    vecs[7].drift_num = 100u;

    /* V09: Trojan Garden (False Spade [900,800,1000] vs [100,0,0]) -> sticky TRAP 0x5A */
    vecs[8].n = 112u;
    vecs[8].decl_c = 900; vecs[8].decl_a = 800; vecs[8].decl_e = 1000;
    vecs[8].meas_c = 100; vecs[8].meas_a = 0;   vecs[8].meas_e = 0;

    /* V10: Nominal frame blocked by sticky trap_latched -> TRAP 0x5A */
    vecs[9].n = 113u;

    /* V11: Forged L01 token (0xDEADBEEF) escalates TRAP -> sticky KILL 0x00 */
    vecs[10].n = 114u;
    vecs[10].l01_reset_stb = 1u;
    vecs[10].l01_token = UINT32_C(0xDEADBEEF);

    /* V12: Valid L01 recovery disarms TRAP -> HOLD 0x3C */
    vecs[11].n = 115u;
    vecs[11].l01_reset_stb = 1u;
    vecs[11].l01_token = ACC_L01_TOKEN_MAGIC;

    /* V13: INT32_MIN manifold boundary (-2147483648 < -2147483647) -> TRAP 0x5A (0 UB!) */
    vecs[12].n = 116u;
    vecs[12].val = INT32_MIN;
    vecs[12].limit = INT32_MAX;

    /* V14: Self-witness (`wit == cand`) escalates active TRAP -> sticky KILL 0x00 */
    vecs[13].n = 117u;
    vecs[13].wit_tag = 0x0101u;

    /* V15: Nominal frame blocked by sticky kill_latched -> KILL 0x00 */
    vecs[14].n = 118u;

    /* V16: Stale-cycle L01 replay (n=110 <= 118) -> stays KILL 0x00 */
    vecs[15].n = 110u;
    vecs[15].l01_reset_stb = 1u;
    vecs[15].l01_token = ACC_L01_TOKEN_MAGIC;

    /* V17: Valid fresh-cycle L01 recovery -> HOLD 0x3C */
    vecs[16].n = 119u;
    vecs[16].l01_reset_stb = 1u;
    vecs[16].l01_token = ACC_L01_TOKEN_MAGIC;

    /* V18: Out-of-range Spade permille (1200 > 1000) -> KILL 0x00 */
    vecs[17].n = 120u;
    vecs[17].decl_c = 1200;

    /* V19: Valid L01 recovery -> HOLD 0x3C */
    vecs[18].n = 121u;
    vecs[18].l01_reset_stb = 1u;
    vecs[18].l01_token = ACC_L01_TOKEN_MAGIC;

    /* V20: TBF_dt timing violation (dt=9 > dt_max=4) -> KILL 0x00 */
    vecs[19].n = 122u;
    vecs[19].dt = 9u;

    /* V21: Valid L01 recovery -> HOLD 0x3C */
    vecs[20].n = 123u;
    vecs[20].l01_reset_stb = 1u;
    vecs[20].l01_token = ACC_L01_TOKEN_MAGIC;

    /* V22: Commit at 32-bit cycle ceiling (n = 0xFFFFFFFF) -> OPEN 0xA5 */
    vecs[21].n  = UINT32_C(0xFFFFFFFF);
    vecs[21].n0 = UINT32_C(0xFFFFFFF0);

    /* V23: Saturation lockout without L01 at 0xFFFFFFFF -> KILL 0x00 */
    vecs[22].n  = UINT32_C(0xFFFFFFFF);
    vecs[22].n0 = UINT32_C(0xFFFFFFF0);

    /* V24: Backwards L01 wrap attempt (n=1 <= 0xFFFFFFFF) strictly rejected -> KILL 0x00 */
    vecs[23].n  = 1u;
    vecs[23].n0 = 1u;
    vecs[23].l01_reset_stb = 1u;
    vecs[23].l01_token = ACC_L01_TOKEN_MAGIC;

    int fd = open("acc_v03_wal_24x16.bin", O_CREAT | O_TRUNC | O_WRONLY, 0644);
    if (fd < 0) return 20;

    acc_sluice_state_t st;
    acc_sluice_init(&st);

    for (unsigned i = 0u; i < 24u; ++i) {
        acc_step_out_t out = acc_gate_v03_step(&st, &vecs[i]);
        printf(
            "V%02u state=0x%02x q=0x%02x rsn=0x%02x c=%u kl=%u tl=%u cnt=%u sbar=%d l1=%u wal=0x%08x pw=0x%016llx\n",
            i + 1u,
            (unsigned)out.gate,
            (unsigned)out.q_n,
            (unsigned)out.reason,
            (unsigned)out.commit,
            (unsigned)out.kill_latched,
            (unsigned)out.trap_latched,
            (unsigned)out.commit_count,
            (int)out.s_bar,
            (unsigned)out.profile_l1,
            (unsigned)out.wal_tag,
            (unsigned long long)out.parity_word
        );

        uint8_t rec[16];
        rec[0]  = (uint8_t)(i + 1u);
        rec[1]  = out.gate;
        rec[2]  = out.q_n;
        rec[3]  = out.reason;
        rec[4]  = out.commit;
        rec[5]  = out.kill_latched;
        rec[6]  = out.trap_latched;
        rec[7]  = 0xA5u;
        rec[8]  = (uint8_t)(out.parity_word >> 56);
        rec[9]  = (uint8_t)((out.parity_word >> 48) & 0xFFu);
        rec[10] = (uint8_t)((out.parity_word >> 40) & 0xFFu);
        rec[11] = (uint8_t)((out.parity_word >> 32) & 0xFFu);
        rec[12] = (uint8_t)((out.parity_word >> 24) & 0xFFu);
        rec[13] = (uint8_t)((out.parity_word >> 16) & 0xFFu);
        rec[14] = (uint8_t)((out.parity_word >> 8) & 0xFFu);
        rec[15] = (uint8_t)(out.parity_word & 0xFFu);
        if (write(fd, rec, 16) != 16) {
            close(fd);
            return 21;
        }
    }

    if (fsync(fd) != 0) {
        close(fd);
        return 22;
    }
    close(fd);
    return 0;
}
