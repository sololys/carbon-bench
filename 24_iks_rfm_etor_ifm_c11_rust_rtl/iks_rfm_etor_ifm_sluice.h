#ifndef IKS_RFM_ETOR_IFM_SLUICE_H
#define IKS_RFM_ETOR_IFM_SLUICE_H

/*
 * Elementary Consequence Sluice v1.1: IKS -> RFM (A, B, P) -> Rosetta -> E-TOR -> IFM
 * ===================================================================================
 * Zero floating-point, zero hardware multipliers (0 DSP), cycle-accurate twin of
 * iks_rfm_etor_ifm_sluice.sv and iks_rfm_etor_ifm_sluice.rs.
 *
 * Welds shut:
 *   1. Simultaneous 2-core IKS non-involution -> 2-step sequential Feistel ladder
 *      + RC-102 anti-revariance guard (claiming D2 is reversible -> KILL 0x00).
 *   2. Combinational ((x ^ M) ^ M == x) 0-LUT erasure & P=0/P=1 mask-tamper ->
 *      clocked RFM (rfm_a, rfm_b, rfm_p, m_ab_q, m_ba_q) locking masks at P=0.
 *   3. Rosetta 3-plane tag drift & raw-telemetry export -> sticky KILL (0x00).
 *   4. Temporal DST window (ACTIVE <= 25000, R_MODE <= 30000 -> TRAP, > 30000 -> KILL),
 *      one-way W_ext, overflow-free uint32_t 2854 k-rJ/bit Landauer floor (0 DSP),
 *      L01 epoch recovery at last_tick == 0xFFFF, and SAFE_STOP at commit_count == 0xFFFF.
 *   5. Monotonic IFM bitwise OR-fuse + RESET_logic != RESET_safety: logic reset clears
 *      transient RFM phase/actuation while preserving burned IFM scars and safety latches.
 */

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    IREI_GATE_KILL = 0x00u,
    IREI_GATE_HOLD = 0x3Cu,
    IREI_GATE_TRAP = 0x5Au,
    IREI_GATE_OPEN = 0xA5u
};

#define IREI_LAT_ACTIVE_MAX   25000u
#define IREI_LAT_LOCKED_MAX   30000u
#define IREI_HEAT_KRJ_PER_BIT 2854u
#define IREI_L01_TOKEN_MAGIC  0x5249534Fu
#define IREI_WAL_GENESIS_TAG  0x811C9DC5u

typedef struct {
    uint16_t last_tick;
    uint32_t rfm_a;
    uint32_t rfm_b;
    uint16_t m_ab_q;
    uint16_t m_ba_q;
    uint8_t  rfm_p;
    uint16_t rosetta_tag_q;
    uint16_t cand_ifm_q;
    uint16_t ifm_fuse_q;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint16_t commit_count;
    uint32_t wal_tag;
} irei_sluice_state_t;

typedef struct {
    uint16_t tick_in;
    uint16_t s_a;
    uint16_t s_b;
    uint16_t m_ab;
    uint16_t m_ba;
    uint32_t rfm_fault_xor;
    uint16_t tag_sym;
    uint16_t tag_ctl;
    uint16_t tag_hw;
    uint16_t cand_ifm_mask;
    uint16_t ifm_clear_mask;
    int16_t  g_barrier;
    uint16_t pi_risk;
    uint16_t tau_limit;
    uint16_t latency_ticks;
    uint16_t paid_heat_krj;
    uint16_t w_ext_id;
    uint8_t  claim_d2_reversible;
    uint8_t  req_raw_export;
    uint8_t  l01_reset_stb;
    uint32_t l01_token;
} irei_step_in_t;

typedef struct {
    uint8_t  gate_state;
    uint16_t rail_mv;
    uint8_t  rfm_p;
    uint16_t ifm_fuse;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint16_t commit_count;
    uint32_t wal_tag;
} irei_step_out_t;

static inline uint16_t irei_rotl16_5(uint16_t v) {
    return (uint16_t)((uint16_t)(v << 5) | (uint16_t)(v >> 11));
}

static inline uint16_t irei_rotl16_11(uint16_t v) {
    return (uint16_t)((uint16_t)(v << 11) | (uint16_t)(v >> 5));
}

static inline uint32_t irei_rotl32_7(uint32_t v) {
    return (v << 7) | (v >> 25);
}

static inline void irei_naive_simultaneous_step(
    uint16_t s_a, uint16_t s_b, uint16_t m_ab, uint16_t m_ba,
    uint16_t *out_a, uint16_t *out_b
) {
    *out_a = (uint16_t)(s_a ^ (uint16_t)(s_b & m_ba));
    *out_b = (uint16_t)(s_b ^ (uint16_t)(s_a & m_ab));
}

static inline uint32_t irei_iks_feistel_fwd(
    uint16_t s_a, uint16_t s_b, uint16_t m_ab, uint16_t m_ba
) {
    uint16_t t_a = (uint16_t)(s_a ^ irei_rotl16_5((uint16_t)(s_b & m_ba)));
    uint16_t t_b = (uint16_t)(s_b ^ irei_rotl16_11((uint16_t)(t_a & m_ab)));
    return ((uint32_t)t_a << 16) | (uint32_t)t_b;
}

static inline uint32_t irei_iks_feistel_inv(
    uint32_t packed_t, uint16_t m_ab, uint16_t m_ba
) {
    uint16_t r_a = (uint16_t)(packed_t >> 16);
    uint16_t r_b = (uint16_t)(packed_t & 0xFFFFu);
    uint16_t u_b = (uint16_t)(r_b ^ irei_rotl16_11((uint16_t)(r_a & m_ab)));
    uint16_t u_a = (uint16_t)(r_a ^ irei_rotl16_5((uint16_t)(u_b & m_ba)));
    return ((uint32_t)u_a << 16) | (uint32_t)u_b;
}

static inline uint16_t irei_popcount16(uint16_t x) {
    uint16_t c = 0u;
    for (unsigned i = 0u; i < 16u; ++i) {
        c = (uint16_t)(c + (uint16_t)((x >> i) & 1u));
    }
    return c;
}

/* Overflow-free 32-bit shift-add Landauer floor: n * 2854 (safe for all u16 n_bits, 0 DSP) */
static inline uint32_t irei_landauer_krj(uint16_t n_bits) {
    uint32_t b = (uint32_t)n_bits;
    return (b << 11) + (b << 9) + (b << 8) + (b << 5) + (b << 2) + (b << 1);
}

static inline void irei_sluice_init(irei_sluice_state_t *st) {
    st->last_tick     = 0u;
    st->rfm_a         = 0u;
    st->rfm_b         = 0u;
    st->m_ab_q        = 0u;
    st->m_ba_q        = 0u;
    st->rfm_p         = 0u;
    st->rosetta_tag_q = 0u;
    st->cand_ifm_q    = 0u;
    st->ifm_fuse_q    = 0u;
    st->kill_latched  = 0u;
    st->trap_latched  = 0u;
    st->commit_count  = 0u;
    st->wal_tag       = IREI_WAL_GENESIS_TAG;
}

/* RESET_logic != RESET_safety: clears transient D1 phase, preserves D2 scars & latches */
static inline void irei_sluice_logic_reset(irei_sluice_state_t *st) {
    st->rfm_a         = 0u;
    st->rfm_b         = 0u;
    st->m_ab_q        = 0u;
    st->m_ba_q        = 0u;
    st->rfm_p         = 0u;
    st->rosetta_tag_q = 0u;
    st->cand_ifm_q    = 0u;
}

static inline irei_step_out_t irei_sluice_step(
    irei_sluice_state_t *st,
    const irei_step_in_t *in
) {
    uint8_t l01_ok    = ((in->l01_reset_stb != 0u) && (in->l01_token == IREI_L01_TOKEN_MAGIC)) ? 1u : 0u;
    uint8_t bad_rc102 = (in->claim_d2_reversible != 0u) ? 1u : 0u;
    uint8_t bad_raw   = (in->req_raw_export != 0u) ? 1u : 0u;
    uint8_t bad_ros   = ((in->tag_sym != in->tag_ctl) ||
                         (in->tag_ctl != in->tag_hw) ||
                         ((st->rfm_p == 1u) && (in->tag_sym != st->rosetta_tag_q))) ? 1u : 0u;
    uint8_t bad_ifm   = ((in->ifm_clear_mask & st->ifm_fuse_q) != 0u) ? 1u : 0u;
    uint8_t bad_p1_k  = ((st->rfm_p == 1u) &&
                         ((in->g_barrier >= 0) || (in->latency_ticks > IREI_LAT_LOCKED_MAX))) ? 1u : 0u;

    uint8_t non_tick_kill = (uint8_t)(bad_rc102 | bad_raw | bad_ros | bad_ifm | bad_p1_k);
    uint8_t l01_tick_ok   = (in->tick_in > st->last_tick) ||
                            ((st->last_tick == 0xFFFFu) && (in->tick_in == 1u));
    uint8_t l01_reepoch   = (l01_ok != 0u) && (non_tick_kill == 0u) && (l01_tick_ok != 0u) &&
                            ((st->kill_latched != 0u) || (st->trap_latched != 0u) || (st->last_tick == 0xFFFFu));

    uint8_t bad_tick  = ((!l01_reepoch) && (in->tick_in <= st->last_tick)) ? 1u : 0u;
    uint8_t hard_kill = (uint8_t)(non_tick_kill | bad_tick);

    uint8_t out_state = IREI_GATE_HOLD;
    uint8_t actuate   = 0u;

    if (l01_reepoch != 0u) {
        uint32_t l01_mix = st->wal_tag ^ IREI_L01_TOKEN_MAGIC ^
                           (((uint32_t)st->commit_count << 16) | (uint32_t)in->tick_in);
        st->wal_tag      = irei_rotl32_7(l01_mix) + (uint32_t)st->ifm_fuse_q;
        st->last_tick    = in->tick_in;
        st->kill_latched = 0u;
        st->trap_latched = 0u;
        st->rfm_p        = 0u;
        out_state        = IREI_GATE_HOLD;
    } else {
        if (bad_tick == 0u) {
            st->last_tick = in->tick_in;
        }

        if (hard_kill != 0u) {
            st->kill_latched = 1u;
            st->rfm_p        = 0u;
            out_state        = IREI_GATE_KILL;
        } else if (st->kill_latched != 0u) {
            out_state = IREI_GATE_KILL;
        } else if (st->trap_latched != 0u) {
            out_state = IREI_GATE_TRAP;
        } else if (st->rfm_p == 0u) {
            st->rfm_a         = ((uint32_t)in->s_a << 16) | (uint32_t)in->s_b;
            st->rfm_b         = irei_iks_feistel_fwd(in->s_a, in->s_b, in->m_ab, in->m_ba);
            st->m_ab_q        = in->m_ab;
            st->m_ba_q        = in->m_ba;
            st->rosetta_tag_q = in->tag_sym;
            st->cand_ifm_q    = in->cand_ifm_mask;
            st->rfm_p         = 1u;
            out_state         = IREI_GATE_HOLD;
        } else {
            uint8_t mask_tamper = ((in->m_ab != st->m_ab_q) || (in->m_ba != st->m_ba_q)) ? 1u : 0u;
            uint32_t rx_b       = st->rfm_b ^ in->rfm_fault_xor;
            uint32_t rec        = irei_iks_feistel_inv(rx_b, st->m_ab_q, st->m_ba_q);
            st->rfm_p = 0u;

            if ((mask_tamper != 0u) || (rec != st->rfm_a)) {
                st->trap_latched = 1u;
                out_state        = IREI_GATE_TRAP;
            } else if ((in->latency_ticks > IREI_LAT_ACTIVE_MAX) || (in->pi_risk >= in->tau_limit)) {
                st->trap_latched = 1u;
                out_state        = IREI_GATE_TRAP;
            } else {
                uint16_t delta_ifm = (uint16_t)(st->cand_ifm_q & (uint16_t)(~st->ifm_fuse_q));
                uint16_t delta_pop = irei_popcount16(delta_ifm);
                uint32_t req_heat  = irei_landauer_krj(delta_pop);

                if ((in->w_ext_id == 0u) || ((uint32_t)in->paid_heat_krj < req_heat) || (st->commit_count == 0xFFFFu)) {
                    out_state = IREI_GATE_HOLD;
                } else {
                    uint16_t fuse_next = (uint16_t)(st->ifm_fuse_q | delta_ifm);
                    uint32_t tag_pack  = ((uint32_t)st->rosetta_tag_q << 16) | (uint32_t)fuse_next;
                    uint32_t mix_in    = st->wal_tag ^ st->rfm_a ^ tag_pack;
                    st->ifm_fuse_q   = fuse_next;
                    st->commit_count = (uint16_t)(st->commit_count + 1u);
                    st->wal_tag      = irei_rotl32_7(mix_in) + (uint32_t)in->w_ext_id;
                    out_state        = IREI_GATE_OPEN;
                    actuate          = 1u;
                }
            }
        }
    }

    irei_step_out_t out;
    out.gate_state   = out_state;
    out.rail_mv      = actuate ? 5000u : 0u;
    out.rfm_p        = st->rfm_p;
    out.ifm_fuse     = st->ifm_fuse_q;
    out.kill_latched = st->kill_latched;
    out.trap_latched = st->trap_latched;
    out.commit_count = st->commit_count;
    out.wal_tag      = st->wal_tag;
    return out;
}

#ifdef __cplusplus
}
#endif

#endif /* IKS_RFM_ETOR_IFM_SLUICE_H */
