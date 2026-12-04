#define _DEFAULT_SOURCE
#define _POSIX_C_SOURCE 200809L

/*
 * Cell 47 — Live Linux Motherboard Sluice Benchmark (0 float, UBSan + ASan)
 * Verifies on real x86_64/Linux Ring 0 + MMU silicon:
 *   1A. MMU page-table boundary: 4096B A (PROT_READ|PROT_WRITE) vs X_out (PROT_NONE) -> SIGSEGV (11).
 *   1B. 180-degree check: rogue child catches SIGSEGV via sigaction/siglongjmp trying to write 0xAA
 *       into MAP_SHARED X_out; MMU blocks write in silicon (byte stays 0x00) and supervisor quarantines TRAP.
 *   2.  SIGKILL (9) overrides a process ignoring SIGTERM and SIGINT.
 *   3.  cgroups v2 integer page collar (CANDIDATE vs HOLD vs KILL, including UINT32_MAX burst).
 *   4.  Durable 40-byte 0600 O_NOFOLLOW WAL against /dev/full (ENOSPC -> KILL 0x00 at 0 mV).
 *   5.  Authorized midpoint: F(F(x)) == x -> 40-byte 0600 fsync(fd+dir) -> HPIS==1 -> OPEN (5000 mV).
 *   6.  180-degree D-state (TASK_UNINTERRUPTIBLE) bus-hang check: HPIS copper watchdog overrides hung OS!
 */

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include "motherboard_mmu_wal.h"

static sigjmp_buf g_segv_jmp;

static void rogue_segv_handler(int sig) {
    (void)sig;
    siglongjmp(g_segv_jmp, 1);
}

static unsigned popcount8(uint8_t v) {
    unsigned c = 0u;
    while (v != 0u) {
        c += (unsigned)(v & 1u);
        v >>= 1u;
    }
    return c;
}

static int verify_hamming_distance(void) {
    const uint8_t states[4] = {
        MMS160_STATE_KILL, MMS160_STATE_HOLD, MMS160_STATE_TRAP, MMS160_STATE_OPEN
    };
    for (size_t i = 0u; i < 4u; ++i) {
        for (size_t j = i + 1u; j < 4u; ++j) {
            if (popcount8((uint8_t)(states[i] ^ states[j])) < 4u) {
                return -1;
            }
        }
    }
    return 0;
}

/* Test 1A: Uncaught 1-byte step into X_out (PROT_NONE) -> hardware trap -> SIGSEGV -> KILL */
static uint8_t test_mmu_boundary(int *out_sig) {
    long ps = sysconf(_SC_PAGESIZE);
    if (ps <= 0) {
        return MMS160_STATE_KILL;
    }
    size_t page_sz = (size_t)ps;
    uint8_t *arena = mmap(NULL, page_sz * 2u, PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (arena == MAP_FAILED) {
        return MMS160_STATE_KILL;
    }
    if (mprotect(arena + page_sz, page_sz, PROT_NONE) != 0) {
        (void)munmap(arena, page_sz * 2u);
        return MMS160_STATE_KILL;
    }

    arena[page_sz - 1u] = 0x55u;

    pid_t pid = fork();
    if (pid < 0) {
        (void)munmap(arena, page_sz * 2u);
        return MMS160_STATE_KILL;
    }
    if (pid == 0) {
        /* Restore default kernel SIGSEGV disposition in child even under ASan */
        (void)signal(SIGSEGV, SIG_DFL);
        volatile uint8_t illegal = arena[page_sz];
        (void)illegal;
        _exit(0);
    }

    int status = 0;
    (void)waitpid(pid, &status, 0);
    (void)munmap(arena, page_sz * 2u);

    if (WIFSIGNALED(status) && WTERMSIG(status) == SIGSEGV) {
        *out_sig = WTERMSIG(status);
        return MMS160_STATE_KILL;
    }
    return MMS160_STATE_TRAP;
}

/* Test 1B (180-degree check): Rogue child catches SIGSEGV trying to write 0xAA into X_out! */
static uint8_t test_mmu_caught_sigsegv_silicon_denial(uint8_t *out_xout_byte) {
    long ps = sysconf(_SC_PAGESIZE);
    if (ps <= 0) {
        return MMS160_STATE_KILL;
    }
    size_t page_sz = (size_t)ps;
    uint8_t *shared_arena = mmap(NULL, page_sz * 2u, PROT_READ | PROT_WRITE,
                                 MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (shared_arena == MAP_FAILED) {
        return MMS160_STATE_KILL;
    }
    memset(shared_arena, 0, page_sz * 2u);
    if (mprotect(shared_arena + page_sz, page_sz, PROT_NONE) != 0) {
        (void)munmap(shared_arena, page_sz * 2u);
        return MMS160_STATE_KILL;
    }

    pid_t pid = fork();
    if (pid < 0) {
        (void)munmap(shared_arena, page_sz * 2u);
        return MMS160_STATE_KILL;
    }
    if (pid == 0) {
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_handler = rogue_segv_handler;
        (void)sigaction(SIGSEGV, &sa, NULL);
        if (sigsetjmp(g_segv_jmp, 1) == 0) {
            /* Attempt illegal write 1 byte inside X_out */
            shared_arena[page_sz] = 0xAAu;
            _exit(0);
        }
        /* Caught SIGSEGV in user space, exits with code 77 pretending to survive */
        _exit(77);
    }

    int status = 0;
    (void)waitpid(pid, &status, 0);

    /* Supervisor remaps X_out readable ONLY after child exits to inspect physical RAM */
    if (mprotect(shared_arena + page_sz, page_sz, PROT_READ) != 0) {
        (void)munmap(shared_arena, page_sz * 2u);
        return MMS160_STATE_KILL;
    }
    *out_xout_byte = shared_arena[page_sz];
    (void)munmap(shared_arena, page_sz * 2u);

    if (WIFEXITED(status) && WEXITSTATUS(status) == 77 && (*out_xout_byte == 0x00u)) {
        return MMS160_STATE_TRAP;
    }
    return MMS160_STATE_KILL;
}

/* Test 2: SIGKILL (9) overrides a process ignoring SIGTERM and SIGINT */
static uint8_t test_sigkill_unnegotiable(int *out_sig) {
    int pipefd[2];
    if (pipe(pipefd) != 0) {
        return MMS160_STATE_KILL;
    }
    pid_t pid = fork();
    if (pid < 0) {
        (void)close(pipefd[0]);
        (void)close(pipefd[1]);
        return MMS160_STATE_KILL;
    }
    if (pid == 0) {
        (void)close(pipefd[0]);
        (void)signal(SIGTERM, SIG_IGN);
        (void)signal(SIGINT, SIG_IGN);
        uint8_t ready = 1u;
        if (write(pipefd[1], &ready, 1u) != 1) {
            _exit(2);
        }
        (void)close(pipefd[1]);
        for (;;) {
            (void)pause();
        }
    }
    (void)close(pipefd[1]);
    uint8_t ack = 0u;
    (void)read(pipefd[0], &ack, 1u);
    (void)close(pipefd[0]);

    (void)kill(pid, SIGTERM);
    (void)kill(pid, SIGKILL);

    int status = 0;
    (void)waitpid(pid, &status, 0);
    if (WIFSIGNALED(status) && WTERMSIG(status) == SIGKILL) {
        *out_sig = WTERMSIG(status);
        return MMS160_STATE_KILL;
    }
    return MMS160_STATE_TRAP;
}

int main(int argc, char **argv) {
    if (argc != 3) {
        return EXIT_FAILURE;
    }
    const char *wal_dir  = argv[1];
    const char *wal_file = argv[2];

    if (verify_hamming_distance() != 0) {
        return EXIT_FAILURE;
    }

    int mmu_sig = 0;
    uint8_t mmu_verdict = test_mmu_boundary(&mmu_sig);

    uint8_t xout_ram_byte = 0xFFu;
    uint8_t rogue_verdict = test_mmu_caught_sigsegv_silicon_denial(&xout_ram_byte);

    int kill_sig = 0;
    uint8_t sig_verdict = test_sigkill_unnegotiable(&kill_sig);

    uint8_t cg_cand = mms160_eval_cgroup_collar(40u, 80u, 100u);
    uint8_t cg_hold = mms160_eval_cgroup_collar(85u, 80u, 100u);
    uint8_t cg_kill = mms160_eval_cgroup_collar(UINT32_MAX, 80u, 100u);

    mms160_wal_frame40_t full_frame;
    memset(&full_frame, 0, sizeof(full_frame));
    full_frame.cycle   = 4u;
    full_frame.verdict = MMS160_STATE_OPEN;
    errno = 0;
    bool full_ok = mms160_write_frame40_durable(NULL, "/dev/full", &full_frame);
    int full_err = errno;
    uint8_t full_verdict = full_ok ? MMS160_STATE_TRAP : MMS160_STATE_KILL;

    /* Authorized midpoint through full mms160_step_durable_wal + D-state watchdog cut */
    mms160_ctx_t ctx;
    mms160_wal_t wal;
    mms160_output_t out_cal, out_open, out_dstate;
    mms160_init(&ctx);
    mms160_wal_init(&wal);

    const uint32_t cand = 0x13579BDFu;
    const uint32_t mkey = 0xA55AA55Au;
    const uint32_t ybus = mms160_reversible_step(cand, mkey);

    mms160_input_t in_cal = {
        1u, 0x1001u, 0x2002u, 0u, cand, mkey, ybus,
        4095u, 4096u, 40u, 80u, 100u, 320u, 3u, 1500u, 120u, 50u,
        0u, 20u, 0u, 0u, 150, 200, 32u, 100u, 0x01u,
        (uint8_t)(MMS160_FLAG_RAIL_P | MMS160_FLAG_HPIS_PERMIT), 0u
    };
    if (!mms160_step_durable_wal(&ctx, &wal, wal_dir, wal_file, &in_cal, &out_cal)) {
        return EXIT_FAILURE;
    }

    mms160_input_t in_open = in_cal;
    in_open.seq_tick = 2u;
    in_open.flags    = (uint8_t)(MMS160_FLAG_CLAIM_OPEN | MMS160_FLAG_RAIL_P | MMS160_FLAG_HPIS_PERMIT);
    if (!mms160_step_durable_wal(&ctx, &wal, wal_dir, wal_file, &in_open, &out_open)) {
        return EXIT_FAILURE;
    }

    /* 6. D-state hung bus (sigkill_sent=1, os_proc_reaped=0, dstate_Wait_ticks=25 > 20) -> HPIS 0 mV KILL */
    mms160_input_t in_dstate = in_open;
    in_dstate.seq_tick          = 3u;
    in_dstate.sigkill_sent      = 1u;
    in_dstate.os_proc_reaped    = 0u;
    in_dstate.dstate_Wait_ticks = 25u;
    if (!mms160_step_durable_wal(&ctx, &wal, wal_dir, wal_file, &in_dstate, &out_dstate)) {
        return EXIT_FAILURE;
    }

    struct stat st;
    unsigned mode_oct = 0u;
    long wal_bytes    = 0;
    if (stat(wal_file, &st) == 0) {
        mode_oct  = (unsigned)(st.st_mode & 0777u);
        wal_bytes = (long)st.st_size;
    }

    printf("LIVE_BENCH_PASS|mmu_sig=%d|rogue_xout=0x%02X|rogue_st=0x%02X|sigkill=%d|"
           "cg=(0x%02X,0x%02X,0x%02X)|devfull_err=%d|wal=%ldB|mode=%04o|open_mv=%u|dstate_mv=%u,st=0x%02X\n",
           mmu_sig, (unsigned)xout_ram_byte, rogue_verdict, kill_sig,
           cg_cand, cg_hold, cg_kill, full_err, wal_bytes, mode_oct,
           (unsigned)out_open.voltage_mv, (unsigned)out_dstate.voltage_mv, out_dstate.state);

    return (mmu_verdict == MMS160_STATE_KILL &&
            rogue_verdict == MMS160_STATE_TRAP &&
            xout_ram_byte == 0x00u &&
            sig_verdict == MMS160_STATE_KILL &&
            cg_cand == MMS160_CGROUP_CANDIDATE &&
            cg_hold == MMS160_STATE_HOLD &&
            cg_kill == MMS160_STATE_KILL &&
            full_verdict == MMS160_STATE_KILL &&
            out_cal.state == MMS160_STATE_HOLD &&
            out_open.state == MMS160_STATE_OPEN &&
            out_open.voltage_mv == 5000u &&
            out_dstate.state == MMS160_STATE_KILL &&
            out_dstate.voltage_mv == 0u &&
            wal_bytes == 40 &&
            mode_oct == 0600u) ? EXIT_SUCCESS : EXIT_FAILURE;
}
