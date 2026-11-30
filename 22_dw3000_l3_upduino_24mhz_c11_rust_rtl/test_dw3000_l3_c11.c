/* ============================================================================
 * carbon-bench // Cell 22 — test_dw3000_l3_c11.c
 * 18-Vector Lockstep Verification Suite (D01..D18) + CRC-16-CCITT Self-Test
 * Compiles cleanly with: gcc -std=c11 -O2 -mgeneral-regs-only -fsanitize=undefined
 *                        -Wall -Wextra -Werror -pedantic
 * ============================================================================ */

#include <stdio.h>
#include <stdlib.h>
#include <inttypes.h>
#include "dw3000_l3_gate.h"

static uint8_t pack_mask(const dw3000_l3_state_t *st) {
    return (uint8_t)(
        ((st->open_out         ? 1u : 0u) << 0) |
        ((st->kill_active_out  ? 1u : 0u) << 1) |
        ((st->trap_latched_out ? 1u : 0u) << 2)
    );
}

typedef struct {
    const char        *id;
    dw3000_l3_input_t  inp;
    uint8_t            exp_verdict;
    uint8_t            exp_mask;
    uint64_t           exp_ticks;
    uint64_t           exp_epoch;
    uint32_t           exp_cnt;
} test_vec_t;

int main(void) {
    /* 1. Verify CRC-16-CCITT (standard check "123456789" == 0x29B1 & residue == 0) */
    const uint8_t std_ascii[9] = { '1','2','3','4','5','6','7','8','9' };
    if (dw3000_crc16_ccitt(std_ascii, 9u) != UINT16_C(0x29B1)) {
        fprintf(stderr, "CRC16 self-test failed!\n");
        return EXIT_FAILURE;
    }

    uint8_t frame22[DW3000_SPI_FRAME_BYTES];
    dw3000_pack_spi_frame22(
        frame22,
        (uint8_t)(DW3000_FLAG_STS_OK | DW3000_FLAG_SIG_OK),
        UINT64_C(1000),
        UINT64_C(1000) + DW3000_T_TURNAROUND_TICKS + DW3000_CAL_1M_RTT_TICKS,
        UINT64_C(1),
        UINT8_C(0xA5)
    );
    if (dw3000_crc16_ccitt(frame22, DW3000_SPI_FRAME_BYTES) != UINT16_C(0x0000)) {
        fprintf(stderr, "CRC16 22-byte frame residue != 0!\n");
        return EXIT_FAILURE;
    }
    /* Verify 2-bit column burst error (blind spot of 8-bit byte-XOR!) is caught */
    frame22[4] ^= UINT8_C(0x80);
    frame22[9] ^= UINT8_C(0x80);
    if (dw3000_crc16_ccitt(frame22, DW3000_SPI_FRAME_BYTES) == UINT16_C(0x0000)) {
        fprintf(stderr, "CRC16 failed to catch 2-bit column burst error!\n");
        return EXIT_FAILURE;
    }

    /* 2. Run 18-vector lockstep state-machine suite (LEASE_TIMEOUT_CYCLES = 2) */
    dw3000_l3_state_t st;
    dw3000_l3_reset(&st, UINT32_C(2));

    const uint64_t turn    = DW3000_T_TURNAROUND_TICKS;
    const uint64_t wrap_tx = UINT64_C(0x000000FFFFFFF000);
    const uint64_t wrap_rx = (wrap_tx + turn + UINT64_C(426)) & DW3000_TICK_MASK40;

    const test_vec_t vecs[18] = {
        { "D01", { true,  false, true,  false, false, 1000ULL, 1000ULL + turn + 426ULL,  true, true, 1ULL, 0xA5u }, 0xA5u, 0x1u,  426ULL, 1ULL,  1u },
        { "D02", { true,  false, true,  false, false, 5000ULL, 5000ULL + turn + 8525ULL, true, true, 2ULL, 0xA5u }, 0xA5u, 0x1u, 8525ULL, 2ULL,  2u },
        { "D03", { true,  false, true,  false, false, wrap_tx, wrap_rx,                  true, true, 3ULL, 0xA5u }, 0xA5u, 0x1u,  426ULL, 3ULL,  3u },
        { "D04", { true,  false, true,  false, false, 9000ULL, 9000ULL + turn + 426ULL,  true, true, 3ULL, 0xA5u }, 0x3Cu, 0x0u,  426ULL, 3ULL,  4u },
        { "D05", { true,  false, true,  false, false, 9000ULL, 9000ULL + turn + 426ULL,  true, true, 4ULL, 0x00u }, 0x3Cu, 0x0u,  426ULL, 3ULL,  5u },
        { "D06", { true,  false, true,  false, false, 9000ULL, 9000ULL + turn + 426ULL,  true, true, 4ULL, 0xA5u }, 0xA5u, 0x1u,  426ULL, 4ULL,  6u },
        { "D07", { false, true,  true,  false, false,    0ULL,                    0ULL, false,false, 0ULL, 0x00u }, 0x3Cu, 0x0u,  426ULL, 4ULL,  6u },
        { "D08", { true,  false, true,  false, false, 9000ULL, 9000ULL + turn + 426ULL,  true, true, 5ULL, 0xA5u }, 0xA5u, 0x1u,  426ULL, 5ULL,  7u },
        { "D09", { false, false, true,  false, false,    0ULL,                    0ULL, false,false, 0ULL, 0x00u }, 0xA5u, 0x1u,  426ULL, 5ULL,  7u },
        { "D10", { false, false, true,  false, false,    0ULL,                    0ULL, false,false, 0ULL, 0x00u }, 0x3Cu, 0x0u,  426ULL, 5ULL,  7u },
        { "D11", { true,  false, true,  false, false, 9000ULL, 9000ULL + turn + 8526ULL, true, true, 6ULL, 0xA5u }, 0x00u, 0x6u, 8526ULL, 5ULL,  8u },
        { "D12", { true,  false, true,  false, true,  9000ULL, 9000ULL + turn + 426ULL,  true, true, 7ULL, 0xA5u }, 0x5Au, 0x6u,  426ULL, 5ULL,  9u },
        { "D13", { true,  false, true,  true,  true,  9000ULL, 9000ULL + turn + 426ULL,  true, true, 7ULL, 0xA5u }, 0x3Cu, 0x0u,  426ULL, 5ULL, 10u },
        { "D14", { true,  false, true,  false, false, 9000ULL, 9000ULL + turn + 426ULL,  true, true, 7ULL, 0xA5u }, 0xA5u, 0x1u,  426ULL, 7ULL, 11u },
        { "D15", { true,  false, true,  false, false, 9000ULL, 9000ULL + turn + 0ULL,    true, true, 8ULL, 0xA5u }, 0x00u, 0x6u,    0ULL, 7ULL, 12u },
        { "D16", { true,  false, true,  true,  true,  9000ULL, 9000ULL + turn + 426ULL,  true, true, 8ULL, 0xA5u }, 0x3Cu, 0x0u,  426ULL, 7ULL, 13u },
        { "D17", { true,  false, true,  false, false, 9000ULL, 9000ULL + turn - 1ULL,    true, true, 8ULL, 0xA5u }, 0x00u, 0x6u,    0ULL, 7ULL, 14u },
        { "D18", { false, false, false, true,  true,     0ULL,                    0ULL, false,false, 0ULL, 0x00u }, 0x00u, 0x6u,    0ULL, 7ULL, 14u }
    };

    uint32_t xor_acc = 0u;
    for (size_t i = 0u; i < 18u; ++i) {
        dw3000_l3_step(&st, &vecs[i].inp);
        uint8_t got_mask = pack_mask(&st);
        uint32_t diff = (uint32_t)(st.verdict_out ^ vecs[i].exp_verdict)
                      | ((uint32_t)(got_mask ^ vecs[i].exp_mask) << 8);
        if (st.net_flight_ticks_out != vecs[i].exp_ticks) diff |= (1u << 16);
        if (st.last_epoch           != vecs[i].exp_epoch) diff |= (1u << 17);
        if (st.valid_frame_cnt      != vecs[i].exp_cnt)   diff |= (1u << 18);
        xor_acc |= diff;

        printf("%s verdict=0x%02x mask=0x%x ticks=%" PRIu64 " ep=%" PRIu64 " cnt=%" PRIu32 " xor=0x%x\n",
               vecs[i].id,
               st.verdict_out,
               got_mask,
               st.net_flight_ticks_out,
               st.last_epoch,
               st.valid_frame_cnt,
               diff);
    }

    if (xor_acc != 0u) {
        fprintf(stderr, "FAIL: C11 xor_acc = 0x%X\n", xor_acc);
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
