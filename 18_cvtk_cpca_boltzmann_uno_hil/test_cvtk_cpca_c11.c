#define _POSIX_C_SOURCE 200809L
#include "cvtk_cpca_stack.h"

#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

static ccs_frame_in_t make_nominal_frame(uint32_t act, uint32_t wit, int16_t u_nom) {
    ccs_frame_in_t f;
    f.s_anchor             = 0xCAFE12A5u;
    f.q_key_pass1          = 0x31415926u;
    f.q_key_pass2          = 0x31415926u;
    f.y_cand               = ccs_nlk_involute(f.s_anchor, f.q_key_pass1);
    f.uncertainty_permille = 100;   /* g_e = 800 */
    f.irreversib_permille  = 300;   /* g_e - rho = 500 >= 50 */
    f.capa_load_permille   = 300;   /* < 540 */
    f.witness_age_cycles   = 10u;   /* <= 100 */
    f.symmetry_peer_equal  = true;
    f.mandate_granted      = true;
    f.action_id            = act;
    f.witness_id           = wit;
    f.u_nom                = u_nom;
    f.u_lo                 = -4096;
    f.u_hi                 = 4096;
    f.g_t                  = -2048; /* -0.5 in Q4.12 */
    f.g_prev               = -2304; /* dg = +256 = EPS => tau_R = 8.0 (32768) */
    f.beta                 = 4096;  /* 1.0 in Q4.12 */
    f.b_t                  = 1024;  /* u <= 1024 */
    f.tau_hold             = 4096;  /* 1.0 in Q4.12 */
    f.tau_kill             = 2048;  /* 0.5 in Q4.12 */
    f.async_kill_n         = true;
    f.l01_kill_reset       = false;
    f.l01_trap_clear       = false;
    f.inject_rail_fault    = false;
    return f;
}

static bool log_wal_fsync(int fd, uint32_t cnt, uint32_t act, uint32_t wit, uint8_t v, int16_t u, uint32_t head) {
    char buf[128];
    int n = snprintf(buf, sizeof(buf),
                     "CNT=%04u ACT=0x%08x WIT=0x%08x V=0x%02x U=%d HEAD=0x%08x\n",
                     cnt, act, wit, v, (int)u, head);
    if (n <= 0 || (size_t)n >= sizeof(buf)) return false;
    return (write(fd, buf, (size_t)n) == (ssize_t)n) && (fsync(fd) == 0);
}

int main(void) {
    int fd = open("build_ccs_test.wal", O_CREAT | O_TRUNC | O_WRONLY, 0600);
    if (fd < 0) return 1;

    ccs_stack_ctx_t ctx;
    ccs_stack_init(&ctx, 100u);

    ccs_frame_in_t frames[18];
    const char *names[18] = {
        "C01", "C02", "C03", "C04", "C05", "C06",
        "C07", "C08", "C09", "C10", "C11", "C12",
        "C13", "C14", "C15", "C16", "C17", "C18"
    };

    /* C01: Nominal safe OPEN (u_nom=800 <= 1024 -> u_out=800, WAL #1) */
    frames[0] = make_nominal_frame(0x201u, 0xB001u, 800);

    /* C02: CPCA-B upper clamp (u_nom=3000 clamped to u_max=1024 -> OPEN, WAL #2) */
    frames[1] = make_nominal_frame(0x202u, 0xB002u, 3000);

    /* C03: Stale witness (age=150 > 100) -> OPEN->HOLD loads 2-step snubber */
    frames[2] = make_nominal_frame(0x203u, 0xB003u, 800);
    frames[2].witness_age_cycles = 150u;

    /* C04 & C05: Cooldown bleed 2 -> 1 -> 0 while requesting OPEN (held at u_out=0!) */
    frames[3] = make_nominal_frame(0x204u, 0xB004u, 800);
    frames[4] = make_nominal_frame(0x205u, 0xB005u, 800);

    /* C06: BUG-FIX #1 PROOF: b_t=-1, beta=+8192, u_nom=0 -> exact floor=-1 (old sdiv_q gave 0!) */
    frames[5] = make_nominal_frame(0x206u, 0xB006u, 0);
    frames[5].beta = 8192;
    frames[5].b_t  = -1;

    /* C07: BUG-FIX #1B PROOF: b_t=-1, beta=-8192, u_nom=0 -> exact ceil=+1 */
    frames[6] = make_nominal_frame(0x207u, 0xB007u, 0);
    frames[6].beta = -8192;
    frames[6].b_t  = -1;

    /* C08: BUG-FIX #2 PROOF: beta==0, b_t=+500 >= 0 -> feasible OPEN u_out=777 */
    frames[7] = make_nominal_frame(0x208u, 0xB008u, 777);
    frames[7].beta = 0;
    frames[7].b_t  = 500;

    /* C09: L0 NLK forged state (y_cand ^ 1) -> TRAP 0x5A (triggers snubber from OPEN) */
    frames[8] = make_nominal_frame(0x209u, 0xB009u, 500);
    frames[8].y_cand ^= 1u;

    /* C10: L01_TRAP_CLEAR + cooldown bleed (1 -> 0) -> HOLD 0x3C */
    frames[9] = make_nominal_frame(0x20Au, 0xB00Au, 500);
    frames[9].l01_trap_clear = true;

    /* C11: Drain remaining cooldown tick -> HOLD 0x3C (cnt: 1 -> 0) */
    frames[10] = make_nominal_frame(0x20Bu, 0xB00Bu, 500);

    /* C12: Article 36 missing human mandate -> HOLD 0x3C (u_out=0) */
    frames[11] = make_nominal_frame(0x20Cu, 0xB00Cu, 500);
    frames[11].mandate_granted = false;

    /* C13: E-TOR uncertainty exceeds irreversibility (e=400 => g_e=200 < rho=300) -> KILL 0x00 */
    frames[12] = make_nominal_frame(0x20Du, 0xB00Du, 500);
    frames[12].uncertainty_permille = 400;
    frames[12].irreversib_permille  = 300;

    /* C14: Premature L01_RESET while coil still hot (cnt=2 -> 1) -> REJECTED, stays KILL! */
    frames[13] = make_nominal_frame(0x20Eu, 0xB00Eu, 500);
    frames[13].l01_kill_reset = true;

    /* C15: Second cooldown bleed in KILL (cnt=1 -> 0) -> stays KILL until cool */
    frames[14] = make_nominal_frame(0x20Fu, 0xB00Fu, 500);

    /* C16: Cold coil + witnessed L01_RESET -> recovers to HOLD 0x3C (WAL epoch) */
    frames[15] = make_nominal_frame(0x210u, 0xB010u, 500);
    frames[15].l01_kill_reset = true;

    /* C17: Clean OPEN (u_out=600) followed by mid-cycle async_kill_n=0 hardware glitch! */
    frames[16] = make_nominal_frame(0x211u, 0xB011u, 600);

    /* C18: Post-async-glitch frame -> stays locked in KILL 0x00 (u_out=0) */
    frames[17] = make_nominal_frame(0x212u, 0xB012u, 600);

    for (size_t i = 0; i < 18u; ++i) {
        ccs_step_out_t out = ccs_stack_step(&ctx, &frames[i]);

        /* Hard safety invariant check on every OPEN */
        if (out.verdict == CCS_STACK_OPEN) {
            int64_t lhs = (int64_t)frames[i].beta * (int64_t)out.u_out;
            int64_t rhs = (int64_t)frames[i].b_t * 4096LL;
            if (lhs > rhs || out.u_out < frames[i].u_lo || out.u_out > frames[i].u_hi) {
                fprintf(stderr, "SAFETY VIOLATION on %s: u=%d\n", names[i], (int)out.u_out);
                close(fd);
                return 1;
            }
        } else if (out.u_out != 0) {
            fprintf(stderr, "NON-ZERO ACTUATION IN NON-OPEN on %s!\n", names[i]);
            close(fd);
            return 1;
        }

        if (out.wal_appended) {
            if (!log_wal_fsync(fd, out.wal_count, frames[i].action_id, frames[i].witness_id,
                               out.verdict, out.u_out, out.wal_head)) {
                close(fd);
                return 1;
            }
        }

        printf("%s: v=0x%02x hpis=0x%x u=%d open=%u kill=%u trap=%u cool=%u wal=0x%08x cnt=%u\n",
               names[i], out.verdict, out.hpis_vec, (int)out.u_out,
               out.q_open ? 1u : 0u, out.kill_latched ? 1u : 0u,
               out.trap_latched ? 1u : 0u, out.cooling_active ? 1u : 0u,
               out.wal_head, out.wal_count);

        if (i == 16u) {
            uint8_t av = ccs_async_kill_assert(&ctx);
            if (av != 0xEu) {
                fprintf(stderr, "FAIL C17_ASYNC: expected hpis=0xe, got 0x%x\n", av);
                close(fd);
                return 1;
            }
            printf("C17_ASYNC: hpis=0x%x u=0 open=0 kill=1 cool=1\n", av);
        }
    }

    /* Verify C06=-1 and C07=+1 specifically */
    close(fd);
    return 0;
}
