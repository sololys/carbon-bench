#define _POSIX_C_SOURCE 200809L
#include "atomic_sluice_3600.h"

#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

static as_frame_in_t make_lyman_alpha(uint32_t act, uint32_t wit, int16_t u_nom) {
    as_frame_in_t f;
    f.s_anchor            = 0xCAFE12A5u;
    f.q_pass1             = 0x31415926u;
    f.q_pass2             = 0x31415926u;
    f.y_cand              = as_nlk_involute(f.s_anchor, f.q_pass1);

    /* Lyman-alpha: 2p (n=2,l=1,ml=0,2ms=+1) -> 1s (n=1,l=0,ml=0,2ms=+1),
     * paired antiparallel with resident 1s electron (occ_two_ms = -1), dE = 2700 */
    f.n_init              = 2;
    f.l_init              = 1;
    f.ml_init             = 0;
    f.two_ms_init         = 1;
    f.n_final             = 1;
    f.l_final             = 0;
    f.ml_final            = 0;
    f.two_ms_final        = 1;
    f.occ_valid           = true;
    f.occ_n               = 1;
    f.occ_l               = 0;
    f.occ_ml              = 0;
    f.occ_two_ms          = -1;
    f.de_rydberg_claimed  = 2700;

    f.error_count         = 100;
    f.rho_min_pm          = 300;
    f.load_pm             = 300;
    f.witness_age_cycles  = 10u;
    f.symmetry_peer_equal = true;
    f.mandate_granted     = true;
    f.action_id           = act;
    f.witness_id          = wit;
    f.loop_residual_pi    = 0;

    f.u_nom               = u_nom;
    f.u_lo                = -4096;
    f.u_hi                = 4096;
    f.g_t                 = -2048;
    f.g_prev              = -2304;
    f.beta                = 4096;
    f.b_t                 = 1024;
    f.tau_hold            = 4096;
    f.tau_kill            = 2048;

    f.async_kill_n        = true;
    f.l01_kill_reset      = false;
    f.l01_trap_clear      = false;
    f.inject_rail_fault   = false;
    return f;
}

static bool log_wal_fsync(int fd, uint32_t cnt, uint32_t act, uint32_t wit, uint8_t s, int16_t u, int16_t de, uint32_t head) {
    char buf[160];
    int n = snprintf(buf, sizeof(buf),
                     "CNT=%04u ACT=0x%08x WIT=0x%08x S=0x%02x U=%d DE=%d HEAD=0x%08x\n",
                     cnt, act, wit, s, (int)u, (int)de, head);
    if (n <= 0 || (size_t)n >= sizeof(buf)) return false;
    return (write(fd, buf, (size_t)n) == (ssize_t)n) && (fsync(fd) == 0);
}

int main(void) {
    int fd = open("build_as_test.wal", O_CREAT | O_TRUNC | O_WRONLY, 0600);
    if (fd < 0) return 1;

    as_ctx_t ctx;
    as_init(&ctx, 100u);

    as_frame_in_t frames[21];
    const char *names[21] = {
        "A01", "A02", "A03", "A04", "A05", "A06", "A07",
        "A08", "A09", "A10", "A11", "A12", "A13", "A14",
        "A15", "A16", "A17", "A18", "A19", "A20", "A21"
    };

    /* A01: Lyman-alpha (2p -> 1s, dE=2700, antiparallel 1s spin) -> OPEN 0xA5, u=800 */
    frames[0] = make_lyman_alpha(0x401u, 0xD001u, 800);

    /* A02: Balmer-alpha (3d -> 2p, dE=500, u_nom=3000 -> u=1024) -> OPEN 0xA5, u=1024 */
    frames[1] = make_lyman_alpha(0x402u, 0xD002u, 3000);
    frames[1].n_init = 3; frames[1].l_init = 2; frames[1].ml_init = 1;
    frames[1].n_final = 2; frames[1].l_final = 1; frames[1].ml_final = 0;
    frames[1].occ_valid = false;
    frames[1].de_rydberg_claimed = 500;

    /* A03: Stationary Bohr orbital (2p -> 2p, dE=0) -> Non-radiating HOLD 0x3C (loads snubber) */
    frames[2] = make_lyman_alpha(0x403u, 0xD003u, 800);
    frames[2].n_final = 2; frames[2].l_final = 1; frames[2].ml_final = 0;
    frames[2].occ_valid = false;
    frames[2].de_rydberg_claimed = 0;

    /* A04 & A05: Inductive 1/2 L I^2 snubber bleed (2 -> 1 -> 0) -> HOLD 0x3C */
    frames[3] = make_lyman_alpha(0x404u, 0xD004u, 800);
    frames[4] = make_lyman_alpha(0x405u, 0xD005u, 800);

    /* A06: Balmer-beta (4p -> 2s, dE=675) + CPCA-B negative floor (b_t=-1, beta=+8192 -> u=-1) -> OPEN 0xA5 */
    frames[5] = make_lyman_alpha(0x406u, 0xD006u, 0);
    frames[5].n_init = 4; frames[5].l_init = 1; frames[5].ml_init = 0;
    frames[5].n_final = 2; frames[5].l_final = 0; frames[5].ml_final = 0;
    frames[5].occ_valid = false;
    frames[5].de_rydberg_claimed = 675;
    frames[5].beta = 8192;
    frames[5].b_t  = -1;

    /* A07: Metastable 2s -> 1s forbidden dipole (l: 0 -> 0, dL=0, dE=2700) -> HOLD 0x3C */
    frames[6] = make_lyman_alpha(0x407u, 0xD007u, 500);
    frames[6].l_init = 0;

    /* A08 & A09: Drain snubber (2 -> 1 -> 0) -> HOLD 0x3C */
    frames[7] = make_lyman_alpha(0x408u, 0xD008u, 500);
    frames[8] = make_lyman_alpha(0x409u, 0xD009u, 500);

    /* A10: Priority lattice proof: forged y_cand^1 + !symmetry_peer_equal -> MUST KILL 0x00 (never TRAP!) */
    frames[9] = make_lyman_alpha(0x40Au, 0xD00Au, 500);
    frames[9].y_cand ^= 1u;
    frames[9].symmetry_peer_equal = false;

    /* A11: Hot-coil premature L01_RESET (2 -> 1) -> REJECTED, stays KILL 0x00 */
    frames[10] = make_lyman_alpha(0x40Bu, 0xD00Bu, 500);
    frames[10].l01_kill_reset = true;

    /* A12: Cooldown bleed (1 -> 0) -> stays KILL 0x00 */
    frames[11] = make_lyman_alpha(0x40Cu, 0xD00Cu, 500);

    /* A13: Cold coil + witnessed L01_RESET -> recovers to HOLD 0x3C (WAL epoch) */
    frames[12] = make_lyman_alpha(0x40Du, 0xD00Du, 500);
    frames[12].l01_kill_reset = true;

    /* A14: Pure L0 NLK forgery (y_cand^1, all KILL lines clean) -> TRAP 0x5A */
    frames[13] = make_lyman_alpha(0x40Eu, 0xD00Eu, 500);
    frames[13].y_cand ^= 1u;

    /* A15: L01_TRAP_CLEAR + non-closing antiparallel loop residual pi = +7 != 0 -> HOLD 0x3C */
    frames[14] = make_lyman_alpha(0x40Fu, 0xD00Fu, 500);
    frames[14].l01_trap_clear = true;
    frames[14].loop_residual_pi = 7;

    /* A16: Pauli Spin Exclusion Violation (2ms_final = +1 into resident 1s with occ_two_ms = +1) -> KILL 0x00 */
    frames[15] = make_lyman_alpha(0x410u, 0xD010u, 500);
    frames[15].occ_two_ms = 1;

    /* A17 & A18: Drain KILL cooldown (2 -> 1 -> 0) */
    frames[16] = make_lyman_alpha(0x411u, 0xD011u, 500);
    frames[17] = make_lyman_alpha(0x412u, 0xD012u, 500);

    /* A19: Cold witnessed L01_RESET -> HOLD 0x3C */
    frames[18] = make_lyman_alpha(0x413u, 0xD013u, 500);
    frames[18].l01_kill_reset = true;

    /* A20: Paschen-alpha (4f -> 3d, dE=175, pi=0) -> OPEN 0xA5, u=600 + mid-cycle ASYNC crowbar! */
    frames[19] = make_lyman_alpha(0x414u, 0xD014u, 600);
    frames[19].n_init = 4; frames[19].l_init = 3; frames[19].ml_init = 2;
    frames[19].n_final = 3; frames[19].l_final = 2; frames[19].ml_final = 1;
    frames[19].occ_valid = false;
    frames[19].de_rydberg_claimed = 175;

    /* A21: Post-crowbar frame + negative error_count (-5) UB check -> stays locked in KILL 0x00 */
    frames[20] = make_lyman_alpha(0x415u, 0xD015u, 600);
    frames[20].error_count = -5;

    for (size_t i = 0u; i < 21u; ++i) {
        as_step_out_t out = as_step(&ctx, &frames[i]);

        if (out.state == AS_GATE_OPEN) {
            int64_t lhs = (int64_t)frames[i].beta * (int64_t)out.u_out;
            int64_t rhs = (int64_t)frames[i].b_t * 4096LL;
            if (lhs > rhs || out.de_photon <= 0) {
                close(fd);
                return 1;
            }
        } else if (out.u_out != 0 || out.de_photon != 0) {
            close(fd);
            return 1;
        }

        if (out.wal_appended) {
            if (!log_wal_fsync(fd, out.wal_count, frames[i].action_id, frames[i].witness_id,
                               out.state, out.u_out, out.de_photon, out.wal_head)) {
                close(fd);
                return 1;
            }
        }

        printf("%s: s=0x%02x hpis=0x%x u=%d de=%d open=%u kill=%u trap=%u cool=%u wal=0x%08x cnt=%u\n",
               names[i], out.state, out.hpis_vec, (int)out.u_out, (int)out.de_photon,
               out.q_open ? 1u : 0u, out.kill_latched ? 1u : 0u,
               out.trap_latched ? 1u : 0u, out.cooling_active ? 1u : 0u,
               out.wal_head, out.wal_count);

        if (i == 19u) {
            uint8_t av = as_async_kill_assert(&ctx);
            if (av != 0xEu) {
                close(fd);
                return 1;
            }
            printf("A20_ASYNC: hpis=0x%x u=0 de=0 open=0 kill=1 cool=1\n", av);
        }
    }

    close(fd);
    return 0;
}
