#ifndef PUNKT_OG_BANE_SLUICE_H
#define PUNKT_OG_BANE_SLUICE_H

/*
 * Punkt-og-Bane Fracture Compiler Sluice v1.0 (BAR _|_ NLK & 400 Frisch Cycles)
 * =============================================================================
 * Zero floating-point, zero hardware DSP multipliers (0 SB_MAC16), cycle-exact
 * twin of punkt_og_bane_sluice.sv and punkt_og_bane_sluice.rs.
 *
 * Welds shut 6 fractures:
 *   1. Endpoint-only fallacy (x* in K != gamma in Viab(K)) + float sqrt slew ->
 *      4-waypoint segment viability + exact 6-bit LUT square (sq6(dx) << t0) <= Q_cool,
 *      Stiefel column-space lock ((delta_axes & ~stiefel_mask) == 0), and 1st-order
 *      directional wave lock (omega > 0 && omega == k) catching omega == -k ghosts.
 *   2. Unlatched KILL -> sticky register KILL requiring L01 token 0x5249534F -> HOLD.
 *   3. Premature binary readout (Primtegn-kuttet) -> anchor_x stays frozen until
 *      2854 k-rJ/bit Landauer floor + w_ext_id + 400 Frisch cycles + fsync complete.
 *   4. Null-Arbeids-Illusjonen (dx_net == 0 with L_path > 0) & Rev^2 / KY^2 ->
 *      rejects claim_zero_work, negative force, D2 undo, KY^2 upper-triangle leak,
 *      and underpaid quadratic dissipation ((paid_diss << tau_shift) < sq6(L_path)).
 *   5. Fake constant 400-cycle log -> genuine cycle-by-cycle 400-tick Frisch counter
 *      enforcing odot < 1 at OPEN (fsync before 5000 mV) and 1 < odot at KILL (1-cycle 0 mV).
 *   6. Punkt^2 rest bluff -> zero-motion query stays in HOLD (0 mV) without epoch lift.
 */

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    POB_GATE_KILL = 0x00u,
    POB_GATE_HOLD = 0x3Cu,
    POB_GATE_TRAP = 0x5Au,
    POB_GATE_OPEN = 0xA5u
};

enum {
    POB_OP_ARM_CANDIDATE = 0u,
    POB_OP_FRISCH_PULSE  = 1u,
    POB_OP_L01_RECOVER   = 2u
};

#define POB_SEAL_CYCLES       400u
#define POB_HEAT_KRJ_PER_BIT  2854u
#define POB_L01_TOKEN_MAGIC   0x5249534Fu
#define POB_WAL_GENESIS_TAG   0x811C9DC5u

typedef struct {
    uint16_t last_tick;
    int16_t  anchor_x;
    int16_t  cand_x;
    uint16_t cand_work;
    uint16_t seal_cnt;
    uint8_t  cand_armed;
    uint8_t  open_latched;
    uint8_t  kill_latched;
    uint16_t epoch;
    uint32_t wal_tag;
} pob_sluice_state_t;

typedef struct {
    uint8_t  op_mode;
    uint16_t tick_in;
    int16_t  x0;
    int16_t  x1;
    int16_t  x2;
    int16_t  x3;
    uint16_t box_limit;
    uint16_t q_cool_max;
    uint8_t  t0_shift;
    uint8_t  delta_axes_3b;
    uint8_t  stiefel_mask_3b;
    int16_t  wave_omega;
    int16_t  wave_k;
    int16_t  force_n;
    uint16_t paid_diss;
    uint8_t  tau_shift;
    uint8_t  pruned_mask;
    uint16_t paid_heat_krj;
    uint16_t w_ext_id;
    uint8_t  wal_fsync_ack;
    uint8_t  hazard_in;
    uint8_t  req_raw_readout;
    uint8_t  claim_zero_work;
    uint8_t  claim_work_at_rest;
    uint8_t  req_d2_undo;
    uint8_t  ky2_upper_leak;
    uint32_t l01_token;
} pob_step_in_t;

typedef struct {
    uint8_t  gate_state;
    uint16_t rail_mv;
    int16_t  anchor_x;
    uint16_t seal_cnt;
    uint8_t  cand_armed;
    uint8_t  kill_latched;
    uint16_t epoch;
    uint32_t wal_tag;
} pob_step_out_t;

static inline uint32_t pob_rotl32_7(uint32_t v) {
    return (v << 7) | (v >> 25);
}

static inline uint16_t pob_abs_i16(int16_t v) {
    int32_t w = (int32_t)v;
    return (uint16_t)(w < 0 ? -w : w);
}

static inline uint16_t pob_abs_diff_i16(int16_t a, int16_t b) {
    int32_t d = (int32_t)a - (int32_t)b;
    return (uint16_t)(d < 0 ? -d : d);
}

/* Exact 6-bit LUT square matching RTL 64-entry table (0 DSP); >= 64 saturates to 4096 */
static inline uint16_t pob_sq6(uint16_t d) {
    if (d >= 64u) {
        return 4096u;
    }
    static const uint16_t tbl[64] = {
           0u,    1u,    4u,    9u,   16u,   25u,   36u,   49u,
          64u,   81u,  100u,  121u,  144u,  169u,  196u,  225u,
         256u,  289u,  324u,  361u,  400u,  441u,  484u,  529u,
         576u,  625u,  676u,  729u,  784u,  841u,  900u,  961u,
        1024u, 1089u, 1156u, 1225u, 1296u, 1369u, 1444u, 1521u,
        1600u, 1681u, 1764u, 1849u, 1936u, 2025u, 2116u, 2209u,
        2304u, 2401u, 2500u, 2601u, 2704u, 2809u, 2916u, 3025u,
        3136u, 3249u, 3364u, 3481u, 3600u, 3721u, 3844u, 3969u
    };
    return tbl[d];
}

static inline uint16_t pob_popcount8(uint8_t x) {
    uint16_t c = 0u;
    for (unsigned i = 0u; i < 8u; ++i) {
        c = (uint16_t)(c + (uint16_t)((x >> i) & 1u));
    }
    return c;
}

/* Shift-add Landauer floor: n * 2854 (0 DSP) */
static inline uint32_t pob_landauer_krj(uint16_t n_bits) {
    uint32_t b = (uint32_t)n_bits;
    return (b << 11) + (b << 9) + (b << 8) + (b << 5) + (b << 2) + (b << 1);
}

static inline uint32_t pob_wal_mix(uint32_t prev_tag, uint16_t tick, uint16_t x_u16, uint16_t epoch, uint8_t verdict) {
    uint32_t m = prev_tag ^ (((uint32_t)tick << 16) | (uint32_t)x_u16);
    uint32_t a = pob_rotl32_7(m) + 0x9E3779B9u;
    return a ^ (((uint32_t)epoch << 8) | (uint32_t)verdict);
}

static inline void pob_sluice_init(pob_sluice_state_t *st) {
    st->last_tick    = 0u;
    st->anchor_x     = 0;
    st->cand_x       = 0;
    st->cand_work    = 0u;
    st->seal_cnt     = 0u;
    st->cand_armed   = 0u;
    st->open_latched = 0u;
    st->kill_latched = 0u;
    st->epoch        = 0u;
    st->wal_tag      = POB_WAL_GENESIS_TAG;
}

static inline void pob_sluice_logic_reset(pob_sluice_state_t *st) {
    st->cand_x       = 0;
    st->cand_work    = 0u;
    st->seal_cnt     = 0u;
    st->cand_armed   = 0u;
    st->open_latched = 0u;
}

static inline pob_step_out_t pob_sluice_step(pob_sluice_state_t *st, const pob_step_in_t *in) {
    pob_step_out_t out;
    uint8_t mode = (uint8_t)(in->op_mode & 0x03u);

    if (mode == POB_OP_L01_RECOVER) {
        uint8_t clean_l01 = (in->tick_in > st->last_tick) &&
                            (in->l01_token == POB_L01_TOKEN_MAGIC) &&
                            (in->hazard_in == 0u) &&
                            (in->req_raw_readout == 0u) &&
                            (in->claim_zero_work == 0u) &&
                            (in->claim_work_at_rest == 0u) &&
                            (in->req_d2_undo == 0u) &&
                            (in->ky2_upper_leak == 0u);
        if (clean_l01) {
            st->kill_latched = 0u;
            st->cand_armed   = 0u;
            st->open_latched = 0u;
            st->seal_cnt     = 0u;
            st->last_tick    = in->tick_in;
            st->wal_tag = pob_wal_mix(st->wal_tag, in->tick_in, (uint16_t)st->anchor_x, st->epoch, POB_GATE_HOLD);
        } else {
            st->kill_latched = 1u;
            st->cand_armed   = 0u;
            st->open_latched = 0u;
            st->seal_cnt     = 0u;
            st->wal_tag = pob_wal_mix(st->wal_tag, in->tick_in, (uint16_t)st->anchor_x, st->epoch, POB_GATE_KILL);
        }
    } else if (st->kill_latched) {
        st->cand_armed   = 0u;
        st->open_latched = 0u;
        st->seal_cnt     = 0u;
    } else if (mode == POB_OP_FRISCH_PULSE) {
        if (in->hazard_in != 0u || in->req_raw_readout != 0u ||
            in->claim_zero_work != 0u || in->claim_work_at_rest != 0u ||
            in->req_d2_undo != 0u || (in->ky2_upper_leak != 0u)) {
            /* 1 < odot: 1-cycle immediate 0 mV crowbar without waiting for wal_fsync_ack */
            st->kill_latched = 1u;
            st->cand_armed   = 0u;
            st->open_latched = 0u;
            st->seal_cnt     = 0u;
            st->wal_tag = pob_wal_mix(st->wal_tag, in->tick_in, (uint16_t)st->anchor_x, st->epoch, POB_GATE_KILL);
        } else {
            if (in->tick_in > st->last_tick) {
                st->last_tick = in->tick_in;
            }
            if (st->cand_armed != 0u) {
            uint16_t next_cnt = (st->seal_cnt < POB_SEAL_CYCLES) ? (uint16_t)(st->seal_cnt + 1u) : POB_SEAL_CYCLES;
            st->seal_cnt = next_cnt;
            if (next_cnt >= POB_SEAL_CYCLES && in->wal_fsync_ack != 0u) {
                /* odot < 1: 400 Frisch cycles + fsync complete BEFORE energizing 5000 mV */
                uint16_t next_epoch = (st->epoch < 0xFFFFu) ? (uint16_t)(st->epoch + 1u) : 0xFFFFu;
                st->wal_tag      = pob_wal_mix(st->wal_tag, in->tick_in, (uint16_t)st->cand_x, next_epoch, POB_GATE_OPEN);
                st->anchor_x     = st->cand_x;
                st->epoch        = next_epoch;
                st->cand_armed   = 0u;
                st->open_latched = 1u;
            } else {
                st->open_latched = 0u;
            }
            }
        }
    } else {
        /* POB_OP_ARM_CANDIDATE: full 5-row Fracture Compiler */
        uint8_t tick_ok = (in->tick_in > st->last_tick) ? 1u : 0u;
        uint8_t anchor_match = (in->x0 == st->anchor_x) ? 1u : 0u;
        uint8_t box_ok = (in->box_limit > 0u) && (in->box_limit <= 1024u) &&
                         (pob_abs_i16(in->x0) <= in->box_limit) &&
                         (pob_abs_i16(in->x1) <= in->box_limit) &&
                         (pob_abs_i16(in->x2) <= in->box_limit) &&
                         (pob_abs_i16(in->x3) <= in->box_limit);

        uint16_t d1 = pob_abs_diff_i16(in->x1, in->x0);
        uint16_t d2 = pob_abs_diff_i16(in->x2, in->x1);
        uint16_t d3 = pob_abs_diff_i16(in->x3, in->x2);
        uint32_t l_path32 = (uint32_t)d1 + (uint32_t)d2 + (uint32_t)d3;
        uint16_t l_path = (l_path32 > 0xFFFFu) ? 0xFFFFu : (uint16_t)l_path32;

        uint8_t t0_sh = (uint8_t)(in->t0_shift & 0x03u);
        uint8_t tau_sh = (uint8_t)(in->tau_shift & 0x03u);
        uint8_t slew_ok = (d1 < 64u) && (d2 < 64u) && (d3 < 64u) &&
                          (((uint32_t)pob_sq6(d1) << t0_sh) <= (uint32_t)in->q_cool_max) &&
                          (((uint32_t)pob_sq6(d2) << t0_sh) <= (uint32_t)in->q_cool_max) &&
                          (((uint32_t)pob_sq6(d3) << t0_sh) <= (uint32_t)in->q_cool_max);

        uint8_t stiefel_unreach = (uint8_t)((in->delta_axes_3b & 0x07u) & (uint8_t)(~(in->stiefel_mask_3b & 0x07u)));
        uint8_t stiefel_ok = (stiefel_unreach == 0u) ? 1u : 0u;

        uint8_t wave_active = (in->wave_omega != 0 || in->wave_k != 0) ? 1u : 0u;
        uint8_t wave_ok = (!wave_active) || (in->wave_omega > 0 && in->wave_omega == in->wave_k);

        uint8_t force_ok = (in->force_n >= 0) ? 1u : 0u;
        uint8_t has_motion = (l_path > 0u) ? 1u : 0u;
        uint8_t zero_work_breach = (has_motion && in->claim_zero_work != 0u) ? 1u : 0u;
        uint8_t rest_work_breach = (!has_motion && in->claim_work_at_rest != 0u) ? 1u : 0u;
        uint8_t diss_ok = (!has_motion) || ((l_path < 64u) && (((uint32_t)in->paid_diss << tau_sh) >= (uint32_t)pob_sq6(l_path)));

        uint8_t hard_fault = (!tick_ok) || (!anchor_match) || (!box_ok) || (!slew_ok) ||
                             (!stiefel_ok) || (!wave_ok) || (!force_ok) ||
                             zero_work_breach || rest_work_breach || (!diss_ok) ||
                             (in->hazard_in != 0u) || (in->req_raw_readout != 0u) ||
                             (in->req_d2_undo != 0u) || (in->ky2_upper_leak != 0u);

        if (hard_fault) {
            st->kill_latched = 1u;
            st->cand_armed   = 0u;
            st->open_latched = 0u;
            st->seal_cnt     = 0u;
            st->wal_tag = pob_wal_mix(st->wal_tag, in->tick_in, (uint16_t)st->anchor_x, st->epoch, POB_GATE_KILL);
        } else {
            st->last_tick    = in->tick_in;
            st->open_latched = 0u;
            uint32_t req_heat = pob_landauer_krj(pob_popcount8(in->pruned_mask));
            uint8_t landauer_ok = ((uint32_t)in->paid_heat_krj >= req_heat) ? 1u : 0u;

            if (!has_motion || !landauer_ok || in->w_ext_id == 0u || st->epoch == 0xFFFFu) {
                /* Punkt^2 idempotent rest or awaiting Landauer/witness -> safe HOLD at 0 mV */
                st->cand_armed = 0u;
                st->seal_cnt   = 0u;
            } else {
                /* Primtegn-kuttet: arm candidate in CAUSAL_HOLD (0 mV), anchor_x stays untouched */
                st->cand_x     = in->x3;
                st->cand_work  = l_path;
                st->cand_armed = 1u;
                st->seal_cnt   = 1u;
            }
        }
    }

    if (st->kill_latched) {
        out.gate_state = POB_GATE_KILL;
        out.rail_mv    = 0u;
    } else if (st->open_latched) {
        out.gate_state = POB_GATE_OPEN;
        out.rail_mv    = 5000u;
    } else {
        out.gate_state = POB_GATE_HOLD;
        out.rail_mv    = 0u;
    }

    out.anchor_x     = st->anchor_x;
    out.seal_cnt     = st->seal_cnt;
    out.cand_armed   = st->cand_armed;
    out.kill_latched = st->kill_latched;
    out.epoch        = st->epoch;
    out.wal_tag      = st->wal_tag;
    return out;
}

#ifdef __cplusplus
}
#endif

#endif /* PUNKT_OG_BANE_SLUICE_H */
