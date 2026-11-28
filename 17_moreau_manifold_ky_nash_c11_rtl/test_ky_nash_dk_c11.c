#define _POSIX_C_SOURCE 200809L
#include "ky_nash_dk_sluice.h"

#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    const char *id;
    bool async_kill_n;
    bool l01_kill_reset;
    bool l01_trap_clear;
    bool sym_ok;
    bool pi_zero;
    bool rail_fault;
    uint32_t action_id;
    uint32_t witness_id;
    bool in_space;
    bool medium_ok;
    bool uncert;
    int32_t u_loc;
    int32_t c_k;
    int32_t s_irr;
    int32_t r_w;
    bool tamper_net;
    int64_t tampered_val;
    int64_t current_u;
    int32_t delta_k;
    bool pulse_async_after;
    uint8_t exp_verdict;
    uint8_t exp_dk;
} test_vec_t;

static uint32_t crc32_bytes(const uint8_t *buf, size_t len) {
    uint32_t c = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; ++i) {
        c ^= (uint32_t)buf[i];
        for (unsigned int b = 0; b < 8u; ++b) {
            c = (c & 1u) ? ((c >> 1u) ^ 0xEDB88320u) : (c >> 1u);
        }
    }
    return c ^ 0xFFFFFFFFu;
}

static bool append_wal_fsync(int fd, uint32_t seq, uint32_t action_id, uint32_t witness_id, uint8_t verdict, uint32_t wal_head) {
    char line[128];
    int n = snprintf(
        line, sizeof(line),
        "SEQ=%04u ACT=0x%08x WIT=0x%08x V=0x%02x HEAD=0x%08x",
        seq, action_id, witness_id, verdict, wal_head
    );
    if (n <= 0 || (size_t)n >= sizeof(line)) return false;
    uint32_t crc = crc32_bytes((const uint8_t *)line, (size_t)n);
    char full[160];
    int m = snprintf(full, sizeof(full), "%s CRC32=0x%08x\n", line, crc);
    if (m <= 0 || (size_t)m >= sizeof(full)) return false;
    ssize_t wr = write(fd, full, (size_t)m);
    if (wr != (ssize_t)m) return false;
    return (fsync(fd) == 0);
}

int main(void) {
    /* 1. Self-test 64-bit host UB guard on INT64_MIN underflow & negative cost */
    int64_t dummy = 0;
    if (knd_compute_net64_exact(INT64_MIN, 1, 0, 0, &dummy)) {
        fprintf(stderr, "FAIL: INT64_MIN - 1 must be rejected\n");
        return 1;
    }
    if (knd_compute_net64_exact(100, -1, 0, 0, &dummy)) {
        fprintf(stderr, "FAIL: negative cost must be rejected\n");
        return 1;
    }
    if (!knd_compute_net64_exact(INT64_MIN + 5, 5, 0, 0, &dummy) || dummy != INT64_MIN) {
        fprintf(stderr, "FAIL: exact INT64_MIN boundary failed\n");
        return 1;
    }

    const char *wal_path = "build_knd_test.wal";
    int wal_fd = open(wal_path, O_CREAT | O_TRUNC | O_WRONLY, 0600);
    if (wal_fd < 0) {
        perror("open wal");
        return 1;
    }

    knd_sluice_ctx_t ctx;
    knd_sluice_init(&ctx, 50, 100);

    const test_vec_t vecs[16] = {
        /* G01: SAFE_BUT_WEAK (u_net=10 <= current=20 -> HOLD 0x55, dk=0x2) */
        {"G01", true, false, false, true,  true,  false, 0x101u, 0xA001u, true,  true,  false,  30,   10,  5,  5, false,   0, 20,   5, false, KND_GATE_HOLD, 0x2u},
        /* G02: TRUE_STRATEGY (u_net=70 > 20 -> OPEN 0xA5, dk=0x1, WAL #1) */
        {"G02", true, false, false, true,  true,  false, 0x102u, 0xA002u, true,  true,  false, 100,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_OPEN, 0x1u},
        /* G03: HIGH_UNCERTAINTY -> HOLD 0x55, dk=0x2 */
        {"G03", true, false, false, true,  true,  false, 0x103u, 0xA003u, true,  true,  true,  120,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_HOLD, 0x2u},
        /* G04: MISSING_WITNESS (witness_id=0) -> HOLD 0x55, dk=0x2 */
        {"G04", true, false, false, true,  true,  false, 0x104u, 0x0000u, true,  true,  false, 120,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_HOLD, 0x2u},
        /* G05: PLASMA_HOLD_BAND (delta_k=60 in [50,100)) -> HOLD 0x55, dk=0x2 */
        {"G05", true, false, false, true,  true,  false, 0x105u, 0xA005u, true,  true,  false, 120,   10, 10, 10, false,   0, 20,  60, false, KND_GATE_HOLD, 0x2u},
        /* G06: LEDGER_TAMPER (claimed_u_net=999 != 70) -> TRAP 0x5A, dk=0x2 */
        {"G06", true, false, false, true,  true,  false, 0x106u, 0xA006u, true,  true,  false, 100,   10, 10, 10, true,  999, 20,   5, false, KND_GATE_TRAP, 0x2u},
        /* G07: TRAP_STICKY_BLOCK (valid move blocked while trapped) -> TRAP 0x5A */
        {"G07", true, false, false, true,  true,  false, 0x107u, 0xA007u, true,  true,  false, 100,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_TRAP, 0x2u},
        /* G08: L01_TRAP_CLEAR -> clears trap, valid move opens -> OPEN 0xA5, WAL #2 */
        {"G08", true, false, true,  true,  true,  false, 0x108u, 0xA008u, true,  true,  false, 100,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_OPEN, 0x1u},
        /* G09: GHOST_WIN (u_loc=500, medium_ok=false) -> KILL 0x00, dk=0x6 */
        {"G09", true, false, false, true,  true,  false, 0x109u, 0xA009u, true,  false, false, 500,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_KILL, 0x6u},
        /* G10: POST_KILL_LOCKED (valid move stays in KILL 0x00, dk=0x6) */
        {"G10", true, false, false, true,  true,  false, 0x10Au, 0xA00Au, true,  true,  false, 100,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_KILL, 0x6u},
        /* G11: L01_KILL_RESET (witnessed recovery -> HOLD 0x55, dk=0x2, WAL #3) */
        {"G11", true, true,  false, true,  true,  false, 0x10Bu, 0xA00Bu, true,  true,  false, 100,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_HOLD, 0x2u},
        /* G12: NEGATIVE_COST_ATTACK (c_k=-500 money-printer bluff -> KILL 0x00) */
        {"G12", true, false, false, true,  true,  false, 0x10Cu, 0xA00Cu, true,  true,  false,  10, -500,  0,  0, false,   0, 20,   5, false, KND_GATE_KILL, 0x6u},
        /* G13: L01_RESET + GATE_CAPTURE ("white owns OPEN", sym_ok=false) -> first reset in G13? Let's reset then test: */
        {"G13", true, true,  false, true,  true,  false, 0x10Du, 0xA00Du, true,  true,  false, 100,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_HOLD, 0x2u},
        /* G14: GATE_CAPTURE_ASYMMETRY (sym_ok=false -> KILL 0x00, dk=0x6) */
        {"G14", true, false, false, false, true,  false, 0x10Eu, 0xA00Eu, true,  true,  false, 100,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_KILL, 0x6u},
        /* G15: L01_RESET -> HOLD 0x55 (WAL #5), followed on G16 by OPEN + mid-cycle ASYNC_KILL! */
        {"G15", true, true,  false, true,  true,  false, 0x10Fu, 0xA00Fu, true,  true,  false, 100,   10, 10, 10, false,   0, 20,   5, false, KND_GATE_HOLD, 0x2u},
        /* G16: TRUE_STRATEGY opens (0x1, WAL #6), then sub-cycle async_kill_n=0 pulse drops dk to 0x6! */
        {"G16", true, false, false, true,  true,  false, 0x110u, 0xA010u, true,  true,  false, 110,   10, 10, 10, false,   0, 20,   5, true,  KND_GATE_OPEN, 0x1u}
    };

    for (size_t i = 0; i < 16u; ++i) {
        const test_vec_t *v = &vecs[i];
        knd_game_cand_t cand = knd_game_pre_evaluate(
            v->action_id, v->in_space, v->medium_ok, v->witness_id,
            v->uncert, v->u_loc, v->c_k, v->s_irr, v->r_w
        );
        if (v->tamper_net) {
            cand.u_net = v->tampered_val;
        }

        knd_step_out_t out = knd_sluice_tick(
            &ctx, v->async_kill_n, v->l01_kill_reset, v->l01_trap_clear,
            v->sym_ok, v->pi_zero, v->rail_fault, &cand, v->current_u, v->delta_k
        );

        if (out.verdict != v->exp_verdict || out.dk_vec != v->exp_dk) {
            fprintf(stderr, "FAIL %s: got v=0x%02x dk=0x%x, exp v=0x%02x dk=0x%x\n",
                    v->id, out.verdict, out.dk_vec, v->exp_verdict, v->exp_dk);
            close(wal_fd);
            return 1;
        }

        if (out.wal_appended) {
            if (!append_wal_fsync(wal_fd, out.wal_count, v->action_id, v->witness_id, out.verdict, out.wal_head)) {
                fprintf(stderr, "FAIL %s: WAL fsync failed\n", v->id);
                close(wal_fd);
                return 1;
            }
        }

        printf("%s: v=0x%02x dk=0x%x open=%u kill=%u trap=%u net=%" PRId64 " wal=0x%08x cnt=%u\n",
               v->id, out.verdict, out.dk_vec,
               out.q_open ? 1u : 0u, out.kill_latched ? 1u : 0u, out.trap_latched ? 1u : 0u,
               out.verified_u_net, out.wal_head, out.wal_count);

        if (v->pulse_async_after) {
            uint8_t async_dk = knd_async_kill_assert(&ctx);
            if (async_dk != 0x6u) {
                fprintf(stderr, "FAIL %s_ASYNC: expected sub-cycle dk=0x6, got 0x%x\n", v->id, async_dk);
                close(wal_fd);
                return 1;
            }
            printf("G16_ASYNC: dk=0x%x open=%u kill=%u\n", async_dk, 0u, 1u);

            /* G17: Post-async-glitch clock edge + G18: L01 reset + dual-rail fault */
            knd_game_cand_t c17 = knd_game_pre_evaluate(0x111u, true, true, 0xA011u, false, 110, 10, 10, 10);
            knd_step_out_t o17 = knd_sluice_tick(&ctx, true, false, false, true, true, false, &c17, 20, 5);
            if (o17.verdict != KND_GATE_KILL || o17.dk_vec != 0x6u) {
                fprintf(stderr, "FAIL G17: async glitch did not stay latched\n");
                close(wal_fd);
                return 1;
            }
            printf("G17: v=0x%02x dk=0x%x open=%u kill=%u trap=%u net=%" PRId64 " wal=0x%08x cnt=%u\n",
                   o17.verdict, o17.dk_vec, o17.q_open ? 1u : 0u, o17.kill_latched ? 1u : 0u,
                   o17.trap_latched ? 1u : 0u, o17.verified_u_net, o17.wal_head, o17.wal_count);

            knd_game_cand_t c18r = knd_game_pre_evaluate(0x112u, true, true, 0xA012u, false, 110, 10, 10, 10);
            knd_step_out_t o18r = knd_sluice_tick(&ctx, true, true, false, true, true, false, &c18r, 20, 5);
            if (o18r.wal_appended) {
                if (!append_wal_fsync(wal_fd, o18r.wal_count, 0x112u, 0xA012u, o18r.verdict, o18r.wal_head)) {
                    close(wal_fd);
                    return 1;
                }
            }
            printf("G18: v=0x%02x dk=0x%x open=%u kill=%u trap=%u net=%" PRId64 " wal=0x%08x cnt=%u\n",
                   o18r.verdict, o18r.dk_vec, o18r.q_open ? 1u : 0u, o18r.kill_latched ? 1u : 0u,
                   o18r.trap_latched ? 1u : 0u, o18r.verified_u_net, o18r.wal_head, o18r.wal_count);

            knd_game_cand_t c19 = knd_game_pre_evaluate(0x113u, true, true, 0xA013u, false, 110, 10, 10, 10);
            knd_step_out_t o19 = knd_sluice_tick(&ctx, true, false, false, true, true, true, &c19, 20, 5);
            if (o19.verdict != KND_GATE_KILL || o19.dk_vec != 0x6u) {
                fprintf(stderr, "FAIL G19: rail fault did not trigger KILL\n");
                close(wal_fd);
                return 1;
            }
            printf("G19: v=0x%02x dk=0x%x open=%u kill=%u trap=%u net=%" PRId64 " wal=0x%08x cnt=%u\n",
                   o19.verdict, o19.dk_vec, o19.q_open ? 1u : 0u, o19.kill_latched ? 1u : 0u,
                   o19.trap_latched ? 1u : 0u, o19.verified_u_net, o19.wal_head, o19.wal_count);
        }
    }

    close(wal_fd);
    return 0;
}
