/* ============================================================================
 * CARBON 140 — nlk_proth_swar.h
 * Proth-NTT Barrett Butterfly (p = 998244353) + 256-bit Dual-Mode SWAR
 * (Goldbach Sum & Prime-Gap Correlation) + Hardened NLK Consequence Sluice
 * + Mode-0600 Durable-First (fsync < RAM < ACK) 256B SHA-256 WAL
 *
 * Strict ISO C11:
 *   - Zero IEEE-754 FP arithmetic
 *   - Zero compiler-specific 128-bit extensions (pure 32/64-bit limb Barrett)
 *   - Zero division or modulo operators in butterfly / sluice evaluation
 *   - KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5)
 *
 * Boundary: INSPIRED_BY != IMPLEMENTS != PROVES.
 * ============================================================================ */

#ifndef NLK_PROTH_SWAR_H
#define NLK_PROTH_SWAR_H

#include <stdint.h>

#define NLK_PROTH_P              998244353u
#define NLK_PROTH_G              3u
#define NLK_PROTH_W8             372528824u /* 3^((p-1)/8) mod p */
/* floor(2^64 / 998244353) = 18479187002 = (4 << 32) + 1299317818 */
#define NLK_BARRETT_MU_HI        4u
#define NLK_BARRETT_MU_LO        1299317818u
#define NLK_LANDAUER_RJ_PER_BIT  2652306u
#define NLK_L01_TOKEN_MAGIC      0x5249534Fu
#define NLK_OPEN_MV              5000u

/* Canonical sluice gate codes: KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5) */
#define NLK_GATE_KILL            0x00u
#define NLK_GATE_HOLD            0x3Cu
#define NLK_GATE_TRAP            0x5Au
#define NLK_GATE_OPEN            0xA5u

/* Canonical reason codes (4-bit exact hardware parity) */
#define NLK_RSN_BOOT_HOLD        0x00u
#define NLK_RSN_OPEN_VERIFIED    0x01u
#define NLK_RSN_L01_CLEARED      0x02u
#define NLK_RSN_HOLD_MEAS_STALE  0x03u
#define NLK_RSN_HOLD_BOUNDARY    0x04u
#define NLK_RSN_HOLD_AUTH_REPLAY 0x05u
#define NLK_RSN_HOLD_UNVER_HW    0x06u
#define NLK_RSN_HOLD_WAL_NOT_RDY 0x07u
#define NLK_RSN_HOLD_CAL_FRAME   0x08u
#define NLK_RSN_TRAP_CRASH_UNK   0x09u
#define NLK_RSN_TRAP_LATCHED     0x0Au
#define NLK_RSN_KILL_LATCHED     0x0Bu
#define NLK_RSN_KILL_FIELD_PAD   0x0Cu
#define NLK_RSN_KILL_PARITY      0x0Du
#define NLK_RSN_KILL_THERMO_BND  0x0Eu
#define NLK_RSN_KILL_EXT_OR_ZERO 0x0Fu

typedef struct {
    uint8_t  gate;
    uint8_t  reason;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint8_t  monitor_coupled;
    uint8_t  actuator_v_en;
    uint8_t  boot_verified;
    uint8_t  l01_prev_stb;
    uint16_t u_act_mv;
    uint16_t commit_count;
    uint16_t reset_epoch;
    uint32_t y_out;
    uint32_t bf_u_out;
    uint32_t bf_v_out;
    uint32_t seq_prev;
    uint32_t wal_tag;
} nlk_proth_state_t;

typedef struct {
    uint8_t  ext_kill;
    uint8_t  l01_reset_stb;
    uint32_t l01_token;
    uint8_t  selftest_ok;
    uint8_t  gap_mode;      /* 0: Goldbach sum a*b, 1: Prime-gap correlation */
    uint32_t bf_u_in;
    uint32_t bf_v_in;
    uint32_t bf_w_in;
    uint32_t cand_bf_u;
    uint32_t cand_bf_v;
    uint64_t a_bits[4];
    uint64_t b_bits[4];
    uint8_t  probe_idx;
    uint32_t ntt_conv_val;
    uint32_t y_cand_conv;
    uint32_t seq_num;
    uint8_t  meas_en;
    uint8_t  meas_stale;
    uint32_t e_err;
    uint32_t sigma_ref;
    uint32_t bits_erased;
    uint64_t q_diss_rj;
    uint8_t  hash_valid;
    uint8_t  wal_ready;
    uint8_t  crash_inject;
    uint8_t  l2_profile;
    uint8_t  hw_verified;
    uint8_t  ext_wit_ok;
    uint16_t cand_tag;
    uint16_t wit_tag;
} nlk_proth_in_t;

static inline uint32_t nlk_proth_add(uint32_t a, uint32_t b) {
    uint64_t a_c = (a < NLK_PROTH_P) ? (uint64_t)a : 0ULL;
    uint64_t b_c = (b < NLK_PROTH_P) ? (uint64_t)b : 0ULL;
    uint64_t s   = a_c + b_c;
    return (uint32_t)((s >= (uint64_t)NLK_PROTH_P) ? (s - (uint64_t)NLK_PROTH_P) : s);
}

static inline uint32_t nlk_proth_sub(uint32_t a, uint32_t b) {
    uint64_t a_c = (a < NLK_PROTH_P) ? (uint64_t)a : 0ULL;
    uint64_t b_c = (b < NLK_PROTH_P) ? (uint64_t)b : 0ULL;
    return (uint32_t)((a_c >= b_c) ? (a_c - b_c) : (a_c + (uint64_t)NLK_PROTH_P - b_c));
}

/* Pure 32/64-bit limb Barrett reduction + 0-DSP shift-subtraction for 998244353:
 *   mu = 4 * 2^32 + 1299317818 = floor(2^64 / 998244353)
 *   998244353 = 2^30 - 2^26 - 2^23 + 1
 * Guarded for arbitrary uint32_t inputs (>= NLK_PROTH_P clamped prior to field_err KILL).
 */
static inline uint32_t nlk_proth_mul_barrett(uint32_t a, uint32_t b) {
    if ((a >= NLK_PROTH_P) || (b >= NLK_PROTH_P)) {
        return 0u;
    }
    uint64_t z    = (uint64_t)a * (uint64_t)b;
    uint32_t z_lo = (uint32_t)(z & 0xFFFFFFFFULL);
    uint32_t z_hi = (uint32_t)(z >> 32u);

    uint64_t p0  = (uint64_t)z_lo * (uint64_t)NLK_BARRETT_MU_LO;
    uint64_t p1  = (uint64_t)z_hi * (uint64_t)NLK_BARRETT_MU_LO;
    uint64_t mid = p1 + ((uint64_t)z_lo << 2u) + (p0 >> 32u);
    uint64_t q   = ((uint64_t)z_hi << 2u) + (mid >> 32u);

    /* Shift-subtract: q * (2^30 - 2^26 - 2^23 + 1) */
    uint64_t qp  = ((q << 30u) + q) - ((q << 26u) + (q << 23u));
    uint64_t r   = z - qp;
    if (r >= (uint64_t)NLK_PROTH_P) {
        r -= (uint64_t)NLK_PROTH_P;
    }
    return (uint32_t)r;
}

static inline void nlk_proth_butterfly(uint32_t u, uint32_t v, uint32_t w,
                                       uint32_t *u_out, uint32_t *v_out) {
    uint32_t vw = nlk_proth_mul_barrett(v, w);
    *u_out = nlk_proth_add(u, vw);
    *v_out = nlk_proth_sub(u, vw);
}

static inline uint32_t nlk_popcount64(uint64_t x) {
    x = x - ((x >> 1u) & 0x5555555555555555ULL);
    x = (x & 0x3333333333333333ULL) + ((x >> 2u) & 0x3333333333333333ULL);
    x = (x + (x >> 4u)) & 0x0F0F0F0F0F0F0F0FULL;
    return (uint32_t)((x * 0x0101010101010101ULL) >> 56u);
}

static inline uint64_t nlk_bitrev64(uint64_t x) {
    x = ((x & 0x5555555555555555ULL) << 1u)  | ((x >> 1u)  & 0x5555555555555555ULL);
    x = ((x & 0x3333333333333333ULL) << 2u)  | ((x >> 2u)  & 0x3333333333333333ULL);
    x = ((x & 0x0F0F0F0F0F0F0F0FULL) << 4u)  | ((x >> 4u)  & 0x0F0F0F0F0F0F0F0FULL);
    x = ((x & 0x00FF00FF00FF00FFULL) << 8u)  | ((x >> 8u)  & 0x00FF00FF00FF00FFULL);
    x = ((x & 0x0000FFFF0000FFFFULL) << 16u) | ((x >> 16u) & 0x0000FFFF0000FFFFULL);
    return (x << 32u) | (x >> 32u);
}

static inline uint64_t nlk_funnel_shr128(uint64_t upper64, uint64_t lower64, uint32_t sh) {
    uint32_t s = sh & 63u;
    if (s == 0u) {
        return lower64;
    }
    return (lower64 >> s) | (upper64 << (64u - s));
}

/* Unified 256-bit SWAR evaluator:
 *   gap_mode == 0: Goldbach sum #{(i,j): i+j == target_idx, a[i]=1, b[j]=1}
 *   gap_mode == 1: Prime-gap correlation #{i: i+d < 256, a[i]=1, b[i+d]=1}
 */
static inline uint32_t nlk_swar_eval256(const uint64_t a[4], const uint64_t b[4],
                                        uint8_t target_idx, uint8_t gap_mode) {
    uint64_t b_rev[4];
    for (uint32_t i = 0u; i < 4u; ++i) {
        b_rev[i] = nlk_bitrev64(b[i]);
    }
    uint32_t idx_w = (uint32_t)(target_idx >> 6u);
    uint32_t max_w = (gap_mode != 0u) ? (3u - idx_w) : idx_w;
    uint32_t acc   = 0u;

    for (uint32_t w = 0u; w <= max_w; ++w) {
        uint64_t upper64 = 0ULL;
        uint64_t lower64 = 0ULL;
        uint32_t sh      = 0u;
        if (gap_mode != 0u) {
            uint32_t src = w + idx_w;
            lower64 = b[src];
            upper64 = (src < 3u) ? b[src + 1u] : 0ULL;
            sh      = (uint32_t)(target_idx & 63u);
        } else {
            uint32_t top   = (uint32_t)target_idx - (w << 6u);
            uint32_t w_src = top >> 6u;
            uint32_t rem   = top & 63u;
            lower64 = b_rev[w_src];
            upper64 = (w_src > 0u) ? b_rev[w_src - 1u] : 0ULL;
            sh      = 63u - rem;
        }
        acc += nlk_popcount64(a[w] & nlk_funnel_shr128(upper64, lower64, sh));
    }
    return acc;
}

static inline uint32_t nlk_wal_fold(uint32_t prev_tag, uint32_t seq_num,
                                    uint32_t dut_u, uint32_t dut_v,
                                    uint32_t dut_swar, uint16_t wit_tag) {
    uint32_t mix = prev_tag ^ seq_num ^ ((dut_u << 1u) | (dut_u >> 31u)) ^
                   dut_v ^ (dut_swar << 16u) ^ (uint32_t)wit_tag;
    mix ^= (mix >> 16u);
    mix *= 0x85EBCA6Bu;
    mix ^= (mix >> 13u);
    return mix;
}

static inline uint64_t nlk_proth_parity_word(const nlk_proth_state_t *s) {
    uint64_t flags = ((uint64_t)(s->kill_latched & 1u)    << 7u) |
                     ((uint64_t)(s->trap_latched & 1u)    << 6u) |
                     ((uint64_t)(s->monitor_coupled & 1u) << 5u) |
                     ((uint64_t)(s->actuator_v_en & 1u)   << 4u) |
                     ((uint64_t)(s->boot_verified & 1u)   << 3u);
    uint64_t w0 = ((uint64_t)s->gate << 56u) |
                  (((uint64_t)s->reason & 0x0FULL) << 48u) |
                  (flags << 48u) |
                  ((uint64_t)s->u_act_mv << 32u) |
                  ((uint64_t)s->commit_count << 16u) |
                  (uint64_t)s->reset_epoch;
    uint64_t w1 = (((uint64_t)s->bf_u_out << 32u) | (uint64_t)s->bf_v_out) ^
                  (((uint64_t)s->seq_prev << 32u) | (uint64_t)s->wal_tag) ^
                  (uint64_t)s->y_out;
    return w0 ^ w1;
}

static inline void nlk_proth_init(nlk_proth_state_t *s) {
    s->gate            = NLK_GATE_HOLD;
    s->reason          = NLK_RSN_BOOT_HOLD;
    s->kill_latched    = 0u;
    s->trap_latched    = 0u;
    s->monitor_coupled = 1u;
    s->actuator_v_en   = 0u;
    s->boot_verified   = 0u;
    s->l01_prev_stb    = 0u;
    s->u_act_mv        = 0u;
    s->commit_count    = 0u;
    s->reset_epoch     = 0u;
    s->y_out           = 0u;
    s->bf_u_out        = 0u;
    s->bf_v_out        = 0u;
    s->seq_prev        = 0u;
    s->wal_tag         = 0x4E4C4B31u; /* "NLK1" */
}

/* Warm reset aborts transient output to HOLD (0 mV) while preserving latches & seq_prev */
static inline void nlk_proth_warm_reset(nlk_proth_state_t *s) {
    s->actuator_v_en = 0u;
    s->u_act_mv      = 0u;
    s->y_out         = 0u;
    s->l01_prev_stb  = 0u;
    if (s->kill_latched != 0u) {
        s->gate            = NLK_GATE_KILL;
        s->reason          = NLK_RSN_KILL_LATCHED;
        s->monitor_coupled = 0u;
    } else if (s->trap_latched != 0u) {
        s->gate            = NLK_GATE_TRAP;
        s->reason          = NLK_RSN_TRAP_LATCHED;
        s->monitor_coupled = 1u;
    } else {
        s->gate            = NLK_GATE_HOLD;
        s->reason          = NLK_RSN_BOOT_HOLD;
        s->monitor_coupled = 1u;
    }
}

static inline void nlk_proth_step(nlk_proth_state_t *s, const nlk_proth_in_t *in) {
    uint8_t stb_now  = (in->l01_reset_stb != 0u) ? 1u : 0u;
    uint8_t l01_rise = (uint8_t)((stb_now != 0u) && (s->l01_prev_stb == 0u));
    s->l01_prev_stb  = stb_now;

    /* Cycle-1 immediate 0 mV quench before evaluation */
    s->actuator_v_en = 0u;
    s->u_act_mv      = 0u;
    s->y_out         = 0u;

    /* 1. Outer copper emergency kill overrides everything (trip-free) */
    if (in->ext_kill != 0u) {
        s->kill_latched    = 1u;
        s->monitor_coupled = 0u;
        s->gate            = NLK_GATE_KILL;
        s->reason          = NLK_RSN_KILL_EXT_OR_ZERO;
        return;
    }

    /* 2. Trip-free rising-edge L01 reset (requires rising edge + magic + selftest + seq_num > seq_prev) */
    if (stb_now != 0u) {
        uint8_t seq_ok = (uint8_t)((in->seq_num > s->seq_prev) && (in->seq_num != 0xFFFFFFFFu));
        if ((l01_rise != 0u) && (in->l01_token == NLK_L01_TOKEN_MAGIC) &&
            (in->selftest_ok != 0u) && (seq_ok != 0u)) {
            s->seq_prev        = in->seq_num;
            if (s->reset_epoch < 0xFFFFu) {
                s->reset_epoch = (uint16_t)(s->reset_epoch + 1u);
            }
            s->kill_latched    = 0u;
            s->trap_latched    = 0u;
            s->boot_verified   = 0u; /* Re-arm mandatory startup HOLD after L01 reset */
            s->monitor_coupled = 1u;
            s->gate            = NLK_GATE_HOLD;
            s->reason          = NLK_RSN_L01_CLEARED;
        } else if (s->kill_latched != 0u) {
            s->monitor_coupled = 0u;
            s->gate            = NLK_GATE_KILL;
            s->reason          = NLK_RSN_KILL_LATCHED;
        } else if (s->trap_latched != 0u) {
            s->monitor_coupled = 1u;
            s->gate            = NLK_GATE_TRAP;
            s->reason          = NLK_RSN_TRAP_LATCHED;
        } else {
            s->monitor_coupled = 1u;
            s->gate            = NLK_GATE_HOLD;
            s->reason          = NLK_RSN_HOLD_AUTH_REPLAY;
        }
        return;
    }

    /* 3. Compute Proth-NTT butterfly & 256-bit SWAR correlation */
    uint32_t dut_u = 0u;
    uint32_t dut_v = 0u;
    nlk_proth_butterfly(in->bf_u_in, in->bf_v_in, in->bf_w_in, &dut_u, &dut_v);
    uint32_t dut_swar = nlk_swar_eval256(in->a_bits, in->b_bits, in->probe_idx, in->gap_mode);

    uint8_t pad_err   = (uint8_t)(((in->gap_mode == 0u) &&
                        ((in->a_bits[2] != 0ULL) || (in->a_bits[3] != 0ULL) ||
                         (in->b_bits[2] != 0ULL) || (in->b_bits[3] != 0ULL))) ? 1u : 0u);
    uint8_t field_err = (uint8_t)(((in->hash_valid == 0u) || (pad_err != 0u) ||
                        (in->probe_idx >= 255u) ||
                        (in->bf_u_in >= NLK_PROTH_P) || (in->bf_v_in >= NLK_PROTH_P) ||
                        (in->bf_w_in >= NLK_PROTH_P) || (in->ntt_conv_val >= NLK_PROTH_P) ||
                        (in->y_cand_conv >= NLK_PROTH_P)) ? 1u : 0u);
    uint8_t zero_thr  = (uint8_t)(((in->meas_en != 0u) && (in->sigma_ref == 0u)) ? 1u : 0u);
    uint8_t par_err   = (uint8_t)((((dut_u ^ in->cand_bf_u) != 0u) ||
                        ((dut_v ^ in->cand_bf_v) != 0u) ||
                        ((dut_swar ^ in->ntt_conv_val) != 0u) ||
                        ((dut_swar ^ in->y_cand_conv) != 0u)) ? 1u : 0u);

    uint64_t land_req  = (uint64_t)in->bits_erased * (uint64_t)NLK_LANDAUER_RJ_PER_BIT;
    uint8_t  land_kill = (uint8_t)((in->q_diss_rj < land_req) ? 1u : 0u);
    uint64_t ten_e     = 10ULL * (uint64_t)in->e_err;
    uint64_t nine_s    = 9ULL  * (uint64_t)in->sigma_ref;
    uint64_t fifteen_s = 15ULL * (uint64_t)in->sigma_ref;
    uint8_t  meas_kill = (uint8_t)(((in->meas_en != 0u) && (in->sigma_ref != 0u) &&
                         (in->meas_stale == 0u) && (ten_e > fifteen_s)) ? 1u : 0u);
    uint8_t  meas_hold = (uint8_t)(((in->meas_en != 0u) && (ten_e >= nine_s)) ? 1u : 0u);

    uint8_t wit_ok    = (uint8_t)(((in->ext_wit_ok != 0u) && (in->wit_tag != 0u) &&
                        (in->cand_tag != 0u) && (in->wit_tag != in->cand_tag)) ? 1u : 0u);
    uint8_t auth_hold = (uint8_t)(((wit_ok == 0u) || (in->seq_num <= s->seq_prev) ||
                        (in->seq_num == 0xFFFFFFFFu)) ? 1u : 0u);

    /* Priority lattice: KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5) */
    if (s->kill_latched != 0u) {
        s->monitor_coupled = 0u;
        s->gate            = NLK_GATE_KILL;
        s->reason          = NLK_RSN_KILL_LATCHED;
    } else if (zero_thr != 0u) {
        s->kill_latched    = 1u;
        s->monitor_coupled = 0u;
        s->gate            = NLK_GATE_KILL;
        s->reason          = NLK_RSN_KILL_EXT_OR_ZERO;
    } else if (field_err != 0u) {
        s->kill_latched    = 1u;
        s->monitor_coupled = 0u;
        s->gate            = NLK_GATE_KILL;
        s->reason          = NLK_RSN_KILL_FIELD_PAD;
    } else if (par_err != 0u) {
        s->kill_latched    = 1u;
        s->monitor_coupled = 0u;
        s->gate            = NLK_GATE_KILL;
        s->reason          = NLK_RSN_KILL_PARITY;
    } else if ((land_kill != 0u) || (meas_kill != 0u)) {
        s->kill_latched    = 1u;
        s->monitor_coupled = 0u;
        s->gate            = NLK_GATE_KILL;
        s->reason          = NLK_RSN_KILL_THERMO_BND;
    } else if (s->trap_latched != 0u) {
        s->monitor_coupled = 1u;
        s->gate            = NLK_GATE_TRAP;
        s->reason          = NLK_RSN_TRAP_LATCHED;
    } else if (((in->meas_en != 0u) && (in->meas_stale != 0u)) ||
               ((in->l2_profile != 0u) && (in->meas_en == 0u))) {
        s->monitor_coupled = 1u;
        s->gate            = NLK_GATE_HOLD;
        s->reason          = NLK_RSN_HOLD_MEAS_STALE;
    } else if (meas_hold != 0u) {
        s->monitor_coupled = 1u;
        s->gate            = NLK_GATE_HOLD;
        s->reason          = NLK_RSN_HOLD_BOUNDARY;
    } else if (auth_hold != 0u) {
        s->monitor_coupled = 1u;
        s->gate            = NLK_GATE_HOLD;
        s->reason          = NLK_RSN_HOLD_AUTH_REPLAY;
    } else if ((in->l2_profile != 0u) && (in->hw_verified == 0u)) {
        s->monitor_coupled = 1u;
        s->gate            = NLK_GATE_HOLD;
        s->reason          = NLK_RSN_HOLD_UNVER_HW;
    } else if (in->wal_ready == 0u) {
        s->monitor_coupled = 1u;
        s->gate            = NLK_GATE_HOLD;
        s->reason          = NLK_RSN_HOLD_WAL_NOT_RDY;
    } else {
        s->seq_prev        = in->seq_num;
        s->monitor_coupled = 1u;
        s->bf_u_out        = dut_u;
        s->bf_v_out        = dut_v;
        if (in->crash_inject != 0u) {
            /* Post-commit / pre-observe crash -> one-way TRAP bulkhead quarantine */
            s->trap_latched = 1u;
            s->gate         = NLK_GATE_TRAP;
            s->reason       = NLK_RSN_TRAP_CRASH_UNK;
        } else if (s->boot_verified == 0u) {
            /* Mandatory startup HOLD: first clean measurement frame unlocks boot_verified */
            if ((in->meas_en != 0u) && (in->meas_stale == 0u)) {
                s->boot_verified = 1u;
            }
            s->gate   = NLK_GATE_HOLD;
            s->reason = NLK_RSN_HOLD_CAL_FRAME;
        } else {
            s->wal_tag = nlk_wal_fold(s->wal_tag, in->seq_num, dut_u, dut_v, dut_swar, in->wit_tag);
            if (s->commit_count < 0xFFFFu) {
                s->commit_count = (uint16_t)(s->commit_count + 1u);
            }
            s->actuator_v_en = (in->l2_profile != 0u) ? 1u : 0u;
            s->u_act_mv      = (in->l2_profile != 0u) ? NLK_OPEN_MV : 0u;
            s->gate          = NLK_GATE_OPEN;
            s->reason        = NLK_RSN_OPEN_VERIFIED;
            s->y_out         = dut_swar;
        }
    }
}

#endif /* NLK_PROTH_SWAR_H */
