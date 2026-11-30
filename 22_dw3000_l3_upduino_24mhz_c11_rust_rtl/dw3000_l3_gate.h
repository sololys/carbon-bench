/* ============================================================================
 * carbon-bench // Cell 22 — dw3000_l3_gate.h
 * Zero-Float ISO C11 Reference Model for Qorvo DW3000 (63.8976 GHz) L3 Sluice
 * Target Silicon Parity: Lattice iCE40UP5K-SG48 (UPduino v3.1 @ 24.00 MHz)
 * Evidence Boundary: L1 / L1.5 Digital & Gate-Level Parity (INSPIRED_BY != PROVES)
 *
 * Closes 5 logic/security flaws in the raw draft:
 *   1. Fixes RTL vs. C11 non-blocking overwrite on trap_latched_out (where
 *      Vector 6 gave RTL=0x6 vs. C11=0x1, XOR=0x7) and enforces two-step
 *      safety-relay recovery TRAP/KILL -> HOLD (0x3C) -> OPEN (0xA5) requiring
 *      physical Level 01 hardware key input (holding reset inhibits OPEN).
 *   2. Adds discrete monotonic integer lease counter (LEASE_TIMEOUT_CYCLES) +
 *      immediate revoke to HOLD (0x3C) on spi_frame_err so cable cuts, UWB
 *      jamming, or noisy SPI lines never leave 5.00 V stuck OPEN.
 *   3. Rejects exact zero-ToF turnaround spoofing (net_flight_ticks == 0 ->
 *      KILL + TRAP) alongside underflow (raw_rtt_ticks < T_TURNAROUND_TICKS).
 *   4. Requires explicit external witness (w_ext_tag != 0 and epoch_in > 0)
 *      enforcing u != 0 => (x in K && W_ext != empty).
 *   5. Encodes state verdicts in Reed-Muller RM(1,3) Hamming-distance-4 bytes:
 *      KILL=0x00, HOLD=0x3C, TRAP=0x5A, OPEN=0xA5.
 * ============================================================================ */

#ifndef DW3000_L3_GATE_H
#define DW3000_L3_GATE_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#define DW3000_TICK_MASK40          UINT64_C(0x000000FFFFFFFFFF)
#define DW3000_EPOCH_MASK48         UINT64_C(0x0000FFFFFFFFFFFF)

/* Speed-of-light integer ticks @ 63.8976 GHz (128 * 499.2 MHz, 15.65 ps/tick):
 *   1.00 m one-way ( 2.00 m RTT) = floor( 2.00 * 63897600000 / 299792458) =  426 ticks
 *  20.00 m one-way (40.00 m RTT) = floor(40.00 * 63897600000 / 299792458) = 8525 ticks */
#define DW3000_MIN_FLIGHT_TICKS     UINT64_C(1)
#define DW3000_CAL_1M_RTT_TICKS     UINT64_C(426)
#define DW3000_MAX_FLIGHT_TICKS     UINT64_C(8525)
#define DW3000_T_TURNAROUND_TICKS   UINT64_C(19169280) /* 300.000 us fixed HW turnaround */

/* Default 24 MHz lease window: 2,400,000 cycles = 100.000 ms (parameterizable) */
#define DW3000_DEFAULT_LEASE_CYCLES UINT32_C(2400000)

/* RM(1,3) distance-4 consequence verdicts */
#define DW3000_VERDICT_KILL         UINT8_C(0x00)
#define DW3000_VERDICT_HOLD         UINT8_C(0x3C)
#define DW3000_VERDICT_TRAP         UINT8_C(0x5A)
#define DW3000_VERDICT_OPEN         UINT8_C(0xA5)

/* 22-byte (176-bit) Big-Endian SPI Mode 0 Frame Constants */
#define DW3000_SPI_MAGIC            UINT16_C(0x4B59) /* "KY" */
#define DW3000_SPI_FRAME_BYTES      22u
#define DW3000_FLAG_STS_OK          UINT8_C(0x01)
#define DW3000_FLAG_SIG_OK          UINT8_C(0x02)
#define DW3000_FLAG_KEY_CLEAR_REQ   UINT8_C(0x04)

typedef struct {
    uint64_t last_epoch;
    uint64_t net_flight_ticks_out;
    uint32_t lease_cnt;
    uint32_t lease_timeout_cycles;
    uint32_t valid_frame_cnt;
    uint8_t  verdict_out;
    bool     epoch_initialized;
    bool     open_out;
    bool     kill_active_out;
    bool     trap_latched_out;
} dw3000_l3_state_t;

typedef struct {
    bool     measurement_valid;
    bool     spi_frame_err;
    bool     async_kill_n;       /* Active-low hardware E-stop: false = immediate KILL */
    bool     l01_hw_key_clear;   /* Physical Level 01 key-switch (active-high after sync) */
    bool     key_clear_req;      /* SPI FLAGS[2] clear request */
    uint64_t t_tx_ticks;
    uint64_t t_rx_ticks;
    bool     sts_auth_ok;
    bool     phase_b_sig_ok;
    uint64_t epoch_in;
    uint8_t  w_ext_tag;          /* Explicit W_ext witness tag (0x00 = absent -> HOLD) */
} dw3000_l3_input_t;

static inline void dw3000_l3_reset(dw3000_l3_state_t *st, uint32_t lease_cycles) {
    st->last_epoch           = UINT64_C(0);
    st->net_flight_ticks_out = UINT64_C(0);
    st->lease_cnt            = UINT32_C(0);
    st->lease_timeout_cycles = (lease_cycles == 0u) ? UINT32_C(1) : lease_cycles;
    st->valid_frame_cnt      = UINT32_C(0);
    st->verdict_out          = DW3000_VERDICT_HOLD;
    st->epoch_initialized    = false;
    st->open_out             = false;
    st->kill_active_out      = false;
    st->trap_latched_out     = false;
}

static inline void dw3000_l3_step(
    dw3000_l3_state_t *st,
    const dw3000_l3_input_t *in
) {
    uint64_t tx40 = in->t_tx_ticks & DW3000_TICK_MASK40;
    uint64_t rx40 = in->t_rx_ticks & DW3000_TICK_MASK40;
    uint64_t ep48 = in->epoch_in   & DW3000_EPOCH_MASK48;

    /* 1. Exact 40-bit modulo subtraction (handles 63.8976 GHz wrap-around) */
    uint64_t raw_rtt_ticks = (rx40 - tx40) & DW3000_TICK_MASK40;

    /* 2. Subtract fixed hardware turnaround; underflow or zero-ToF = spoofing */
    bool underflow_fault = (raw_rtt_ticks < DW3000_T_TURNAROUND_TICKS);
    uint64_t net_flight_ticks = underflow_fault
        ? UINT64_C(0)
        : ((raw_rtt_ticks - DW3000_T_TURNAROUND_TICKS) & DW3000_TICK_MASK40);
    bool zero_tof_fault = (!underflow_fault) && (net_flight_ticks < DW3000_MIN_FLIGHT_TICKS);

    /* 3. Relativistic range, epoch monotonicity & W_ext checks */
    bool range_ok = (!underflow_fault) && (!zero_tof_fault) &&
                    (net_flight_ticks <= DW3000_MAX_FLIGHT_TICKS);
    bool epoch_ok = (ep48 > UINT64_C(0)) &&
                    ((!st->epoch_initialized) || (ep48 > st->last_epoch));
    bool w_ext_ok = (in->w_ext_tag != UINT8_C(0));

    bool hard_kill_cond = underflow_fault || zero_tof_fault ||
                          (!range_ok) || (!in->sts_auth_ok) || (!in->phase_b_sig_ok);
    bool dual_clear_cmd = in->measurement_valid && in->l01_hw_key_clear && in->key_clear_req && epoch_ok && w_ext_ok;

    /* Priority 1: Hardware copper E-stop (async_kill_n == false) */
    if (!in->async_kill_n) {
        st->open_out         = false;
        st->kill_active_out  = true;
        st->trap_latched_out = true;
        st->lease_cnt        = UINT32_C(0);
        st->verdict_out      = DW3000_VERDICT_KILL;
        if (in->measurement_valid) {
            st->net_flight_ticks_out = net_flight_ticks;
        }
        return;
    }

    /* Priority 2: Physical Level 01 key-clear held -> disarm to HOLD (0x3C).
     * Safety-relay law: holding the reset key forces 0.00 V HOLD and NEVER
     * jumps directly from TRAP/KILL to OPEN on the same clock edge. */
    if (in->l01_hw_key_clear) {
        if (in->measurement_valid) {
            st->valid_frame_cnt += UINT32_C(1);
            st->net_flight_ticks_out = net_flight_ticks;
        }
        if (in->measurement_valid && hard_kill_cond) {
            st->open_out         = false;
            st->kill_active_out  = true;
            st->trap_latched_out = true;
            st->lease_cnt        = UINT32_C(0);
            st->verdict_out      = DW3000_VERDICT_KILL;
        } else if (dual_clear_cmd) {
            st->open_out         = false;
            st->kill_active_out  = false;
            st->trap_latched_out = false;
            st->lease_cnt        = UINT32_C(0);
            st->verdict_out      = DW3000_VERDICT_HOLD;
        } else {
            /* Physical key depressed without clear_req: inhibit OPEN, preserve trap */
            st->open_out    = false;
            st->lease_cnt   = UINT32_C(0);
            st->verdict_out = st->trap_latched_out ? DW3000_VERDICT_TRAP : DW3000_VERDICT_HOLD;
        }
        return;
    }

    /* Priority 3: New validated SPI measurement frame */
    if (in->measurement_valid) {
        st->valid_frame_cnt += UINT32_C(1);
        st->net_flight_ticks_out = net_flight_ticks;

        if (st->trap_latched_out) {
            st->open_out         = false;
            st->kill_active_out  = true;
            st->trap_latched_out = true;
            st->lease_cnt        = UINT32_C(0);
            st->verdict_out      = DW3000_VERDICT_TRAP;
        } else if (hard_kill_cond) {
            st->open_out         = false;
            st->kill_active_out  = true;
            st->trap_latched_out = true;
            st->lease_cnt        = UINT32_C(0);
            st->verdict_out      = DW3000_VERDICT_KILL;
        } else if ((!epoch_ok) || (!w_ext_ok)) {
            st->open_out        = false;
            st->kill_active_out = false;
            st->lease_cnt       = UINT32_C(0);
            st->verdict_out     = DW3000_VERDICT_HOLD;
        } else {
            st->open_out          = true;
            st->kill_active_out   = false;
            st->last_epoch        = ep48;
            st->epoch_initialized = true;
            st->lease_cnt         = st->lease_timeout_cycles;
            st->verdict_out       = DW3000_VERDICT_OPEN;
        }
        return;
    }

    /* Priority 4: Corrupted SPI frame immediately revokes OPEN -> HOLD (0x3C) */
    if (in->spi_frame_err) {
        st->open_out    = false;
        st->lease_cnt   = UINT32_C(0);
        if (!st->trap_latched_out) {
            st->kill_active_out = false;
            st->verdict_out     = DW3000_VERDICT_HOLD;
        }
        return;
    }

    /* Priority 5: Inter-packet monotonic cycle lease countdown */
    if (st->open_out) {
        if (st->lease_cnt <= UINT32_C(1)) {
            st->lease_cnt   = UINT32_C(0);
            st->open_out    = false;
            st->verdict_out = DW3000_VERDICT_HOLD;
        } else {
            st->lease_cnt -= UINT32_C(1);
        }
    }
}

/* Bit-exact CRC-16-CCITT (poly=0x1021, init=0xFFFF, xorout=0x0000, MSB-first) */
static inline uint16_t dw3000_crc16_ccitt(const uint8_t *buf, size_t len) {
    uint16_t crc = UINT16_C(0xFFFF);
    for (size_t i = 0u; i < len; ++i) {
        crc ^= (uint16_t)((uint16_t)buf[i] << 8);
        for (unsigned b = 0u; b < 8u; ++b) {
            if ((crc & UINT16_C(0x8000)) != 0u) {
                crc = (uint16_t)((uint16_t)(crc << 1) ^ UINT16_C(0x1021));
            } else {
                crc = (uint16_t)(crc << 1);
            }
        }
    }
    return crc;
}

/* Pack 22-byte Big-Endian SPI Mode 0 frame matching dw3000_spi_rx_framer.sv */
static inline void dw3000_pack_spi_frame22(
    uint8_t  out_frame[DW3000_SPI_FRAME_BYTES],
    uint8_t  flags,
    uint64_t t_tx_ticks,
    uint64_t t_rx_ticks,
    uint64_t epoch_in,
    uint8_t  w_ext_tag
) {
    uint64_t tx40 = t_tx_ticks & DW3000_TICK_MASK40;
    uint64_t rx40 = t_rx_ticks & DW3000_TICK_MASK40;
    uint64_t ep48 = epoch_in   & DW3000_EPOCH_MASK48;

    out_frame[0]  = (uint8_t)(DW3000_SPI_MAGIC >> 8);
    out_frame[1]  = (uint8_t)(DW3000_SPI_MAGIC & 0xFFu);
    out_frame[2]  = (uint8_t)(flags & 0x07u);

    out_frame[3]  = (uint8_t)((tx40 >> 32) & 0xFFu);
    out_frame[4]  = (uint8_t)((tx40 >> 24) & 0xFFu);
    out_frame[5]  = (uint8_t)((tx40 >> 16) & 0xFFu);
    out_frame[6]  = (uint8_t)((tx40 >>  8) & 0xFFu);
    out_frame[7]  = (uint8_t)( tx40        & 0xFFu);

    out_frame[8]  = (uint8_t)((rx40 >> 32) & 0xFFu);
    out_frame[9]  = (uint8_t)((rx40 >> 24) & 0xFFu);
    out_frame[10] = (uint8_t)((rx40 >> 16) & 0xFFu);
    out_frame[11] = (uint8_t)((rx40 >>  8) & 0xFFu);
    out_frame[12] = (uint8_t)( rx40        & 0xFFu);

    out_frame[13] = (uint8_t)((ep48 >> 40) & 0xFFu);
    out_frame[14] = (uint8_t)((ep48 >> 32) & 0xFFu);
    out_frame[15] = (uint8_t)((ep48 >> 24) & 0xFFu);
    out_frame[16] = (uint8_t)((ep48 >> 16) & 0xFFu);
    out_frame[17] = (uint8_t)((ep48 >>  8) & 0xFFu);
    out_frame[18] = (uint8_t)( ep48        & 0xFFu);

    out_frame[19] = w_ext_tag;

    uint16_t crc = dw3000_crc16_ccitt(out_frame, 20u);
    out_frame[20] = (uint8_t)(crc >> 8);
    out_frame[21] = (uint8_t)(crc & 0xFFu);
}

#endif /* DW3000_L3_GATE_H */
