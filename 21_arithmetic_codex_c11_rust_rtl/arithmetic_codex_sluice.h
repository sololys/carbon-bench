/* ============================================================================
 * arithmetic_codex_sluice.h
 * CELL_21 :: Zero-Float Arithmetic Codex Sluice (ISO C11, 0 float)
 *   1. Martin (1979) Half-Open Rational Range [p_L/q_L, p_R/q_R) +
 *      Canonical 7-Tuple SI Lock (kg, m, s, A, K, mol, cd):
 *        - SI mismatch / inverted range / M cap K == empty -> KILL (0x00)
 *        - M subseteq K                                    -> Admitted (OPEN 0xA5)
 *        - Straddling boundary (M cap K != empty, not sub) -> HOLD (0x3C)
 *   2. Hensel (1897) 2-Adic Ring Z / 2^16 Z (...1111_2 = -1):
 *        - Exact multiplicative inverse d^-1 (mod 2^16) for odd d via
 *          Newton-Hensel lifting (and bit-exact 16-step Hensel shift-subtract)
 *        - Even d (|d|_2 < 1 non-unit) -> KILL; equation mismatch -> TRAP (0x5A)
 *   3. Balanced Ternary {-1, 0, +1}^8 Dual-Rail + Zeckendorf Fibonacci Code:
 *        - Dual-rail trit: 00->0, 01->+1, 10->-1, 11->RAIL SHORT KILL (0x00)
 *        - Zeckendorf (F_2..F_17): adjacent 1-bits (z & (z>>1)) != 0 -> TRAP (0x5A)
 * ============================================================================ */

#ifndef ARITHMETIC_CODEX_SLUICE_H
#define ARITHMETIC_CODEX_SLUICE_H

#include <stdbool.h>
#include <stdint.h>

#define AC_GATE_KILL       ((uint8_t)0x00u)
#define AC_GATE_HOLD       ((uint8_t)0x3Cu)
#define AC_GATE_TRAP       ((uint8_t)0x5Au)
#define AC_GATE_OPEN       ((uint8_t)0xA5u)

#define AC_GUARD_BYTE      ((uint8_t)0xA5u)
#define AC_PRESENT_SBOX64  0x21748FE3DA09B65CULL
#define AC_WAL_GENESIS     0x811C9DC5u
#define AC_COOLDOWN_STEPS  ((uint8_t)2u)

typedef struct {
    uint32_t s_anchor;
    uint32_t y_cand;
    uint32_t q_pass1;
    uint32_t q_pass2;

    /* Pillar 1A: Canonical 7-tuple SI exponents (kg, m, s, A, K, mol, cd)
     * Effective dimension = dim_num - dim_den (QuotientLaw), checked == dim_req */
    int8_t   dim_num[7];
    int8_t   dim_den[7];
    int8_t   dim_req[7];

    /* Pillar 1B: Martin 1979 Half-Open Range M = [p_l/q_l, p_r/q_r) vs Closed K = [a_l/b_l, a_r/b_r] */
    int16_t  p_l;
    int16_t  q_l;                  /* Must be > 0 */
    int16_t  p_r;
    int16_t  q_r;                  /* Must be > 0 */
    int16_t  a_l;
    int16_t  b_l;                  /* Must be > 0 */
    int16_t  a_r;
    int16_t  b_r;                  /* Must be > 0 */

    /* Pillar 2: Hensel 1897 2-adic equation d * x == rhs (mod 2^16) */
    uint16_t hensel_odd_d;         /* Must be odd: (d & 1) == 1 */
    uint16_t hensel_rhs;
    uint16_t hensel_x_claimed;

    /* Pillar 3A: Zeckendorf 16-bit non-adjacent Fibonacci representation (F_2=1 .. F_17=1597) */
    uint16_t zeck_bits;            /* Must satisfy (z & (z >> 1)) == 0 */
    uint16_t zeck_expected_val;

    /* Pillar 3B: Balanced Ternary 8-trit dual-rail command (16 bits: 2 bits/trit, [-3280..+3280]) */
    uint16_t btern_rails;

    bool     mandate_granted;
    uint32_t action_id;
    uint32_t witness_id;
    bool     async_kill_n;
    bool     l01_kill_reset;
    bool     l01_trap_clear;
} ac_frame_in_t;

typedef struct {
    uint32_t wal_head;
    uint32_t wal_count;
    uint8_t  cooldown_cnt;
    bool     async_kill_ok;
    bool     kill_latched;
    bool     trap_latched;
    bool     q_open_reg;
    int16_t  u_btern_reg;
    uint16_t hensel_inv_reg;
} ac_ctx_t;

typedef struct {
    uint8_t  state;
    uint8_t  hpis_vec;
    int16_t  u_btern_out;          /* Decoded balanced-ternary actuation (0 unless OPEN) */
    uint16_t hensel_inv;           /* Exact 2-adic inverse d^-1 (mod 2^16) */
    uint16_t zeck_decoded;         /* Decoded Fibonacci sum */
    bool     si_ok;
    bool     zeck_ok;
    bool     q_open;
    bool     kill_latched;
    bool     trap_latched;
    bool     cooling_active;
    bool     wal_appended;
    uint32_t wal_head;
    uint32_t wal_count;
} ac_step_out_t;

static inline uint16_t ac_sbox4(uint16_t nib) {
    return (uint16_t)((AC_PRESENT_SBOX64 >> ((nib & 0x0Fu) << 2u)) & 0x0Fu);
}

static inline uint16_t ac_sbox16(uint16_t v) {
    return (uint16_t)(
        (ac_sbox4((uint16_t)(v >> 12u)) << 12u) |
        (ac_sbox4((uint16_t)(v >>  8u)) <<  8u) |
        (ac_sbox4((uint16_t)(v >>  4u)) <<  4u) |
         ac_sbox4(v)
    );
}

static inline uint16_t ac_rotl16(uint16_t v, unsigned int s) {
    s &= 15u;
    return (s == 0u) ? v : (uint16_t)((v << s) | (v >> (16u - s)));
}

static inline uint32_t ac_rotl32(uint32_t v, unsigned int s) {
    s &= 31u;
    return (s == 0u) ? v : ((v << s) | (v >> (32u - s)));
}

static inline uint16_t ac_feistel_f16(uint16_t h, uint16_t k) {
    uint16_t s = ac_sbox16((uint16_t)(h ^ k));
    return (uint16_t)(ac_rotl16(s, 3u) ^ ac_rotl16(s, 11u));
}

static inline uint32_t ac_nlk_involute(uint32_t st, uint32_t qk) {
    uint16_t l = (uint16_t)(st >> 16u), r = (uint16_t)(st & 0xFFFFu);
    uint16_t kl = (uint16_t)(qk >> 16u), kr = (uint16_t)(qk & 0xFFFFu);
    l = (uint16_t)(l ^ ac_feistel_f16(r, kr));
    r = (uint16_t)(r ^ ac_feistel_f16(l, kl));
    l = (uint16_t)(l ^ ac_feistel_f16(r, kr));
    return ((uint32_t)l << 16u) | (uint32_t)r;
}

static inline uint32_t ac_perm32(uint32_t w) {
    uint32_t p = ((uint32_t)ac_sbox16((uint16_t)(w >> 16u)) << 16u) |
                  (uint32_t)ac_sbox16((uint16_t)(w & 0xFFFFu));
    return p ^ ac_rotl32(p, 7u) ^ ac_rotl32(p, 19u);
}

static inline uint32_t ac_wal_advance(
    uint32_t prev, uint32_t act, uint32_t wit, uint8_t st, int16_t u_bt, uint16_t h_inv
) {
    uint32_t w0 = prev ^ act ^ 0x9E3779B9u ^ (uint32_t)h_inv;
    uint32_t w1 = wit ^ (((uint32_t)st << 24u) | (uint32_t)(uint16_t)u_bt);
    return ac_perm32(w0) ^ ac_rotl32(ac_perm32(w1), 11u);
}

/* Newton-Hensel quadratic 2-adic inverse in Z / 2^16 Z (3 -> 6 -> 12 -> 24 >= 16 bits):
 * Every odd d satisfies d*d == 1 (mod 8), so x_0 = d gives 3 exact bits immediately! */
static inline uint16_t ac_hensel_inv16(uint16_t d) {
    if ((d & 1u) == 0u) return 0u;
    uint16_t x = d;
    x = (uint16_t)((uint32_t)x * (uint32_t)(uint16_t)(2u - (uint16_t)((uint32_t)d * x)));
    x = (uint16_t)((uint32_t)x * (uint32_t)(uint16_t)(2u - (uint16_t)((uint32_t)d * x)));
    x = (uint16_t)((uint32_t)x * (uint32_t)(uint16_t)(2u - (uint16_t)((uint32_t)d * x)));
    return x;
}

/* Decode 16-bit Zeckendorf word over F_2..F_17 = {1,2,3,5,8,13,21,34,55,89,144,233,377,610,987,1597} */
static inline uint16_t ac_zeckendorf_decode(uint16_t z, bool *out_non_adjacent) {
    static const uint16_t FIB[16] = {
        1u, 2u, 3u, 5u, 8u, 13u, 21u, 34u,
        55u, 89u, 144u, 233u, 377u, 610u, 987u, 1597u
    };
    *out_non_adjacent = ((z & (uint16_t)(z >> 1u)) == 0u);
    uint16_t sum = 0u;
    for (uint8_t k = 0u; k < 16u; ++k) {
        if (((z >> k) & 1u) != 0u) {
            sum = (uint16_t)(sum + FIB[k]);
        }
    }
    return sum;
}

/* Decode 8 dual-rail balanced trits (00=0, 01=+1, 10=-1, 11=SHORT FAULT!) */
static inline int16_t ac_btern8_decode(uint16_t rails, bool *out_rail_fault) {
    static const int16_t POW3[8] = { 1, 3, 9, 27, 81, 243, 729, 2187 };
    *out_rail_fault = false;
    int16_t acc = 0;
    for (uint8_t k = 0u; k < 8u; ++k) {
        uint8_t tr = (uint8_t)((rails >> (2u * k)) & 0x03u);
        if (tr == 3u) {
            *out_rail_fault = true;
            return 0;
        } else if (tr == 1u) {
            acc = (int16_t)(acc + POW3[k]);
        } else if (tr == 2u) {
            acc = (int16_t)(acc - POW3[k]);
        }
    }
    return acc;
}

/* Negate balanced ternary word in O(1) by swapping {p,n} wires on every trit (zero carry!) */
static inline uint16_t ac_btern8_negate(uint16_t rails) {
    uint16_t pos_bits = (uint16_t)(rails & 0x5555u);
    uint16_t neg_bits = (uint16_t)(rails & 0xAAAAu);
    return (uint16_t)((pos_bits << 1u) | (neg_bits >> 1u));
}

static inline void ac_init(ac_ctx_t *ctx) {
    ctx->wal_head       = AC_WAL_GENESIS;
    ctx->wal_count      = 0u;
    ctx->cooldown_cnt   = 0u;
    ctx->async_kill_ok  = true;
    ctx->kill_latched   = false;
    ctx->trap_latched   = false;
    ctx->q_open_reg     = false;
    ctx->u_btern_reg    = 0;
    ctx->hensel_inv_reg = 0u;
}

static inline uint8_t ac_live_hpis_vec(const ac_ctx_t *ctx) {
    bool q    = ctx->q_open_reg && ctx->async_kill_ok;
    bool qn   = !q;
    bool kl   = ctx->kill_latched || !ctx->async_kill_ok;
    bool cool = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    return (uint8_t)(((cool ? 1u : 0u) << 3u) |
                     ((kl   ? 1u : 0u) << 2u) |
                     ((qn   ? 1u : 0u) << 1u) |
                      (q    ? 1u : 0u));
}

static inline uint8_t ac_async_kill_assert(ac_ctx_t *ctx) {
    ctx->async_kill_ok = false;
    return ac_live_hpis_vec(ctx);
}

static inline ac_step_out_t ac_step(ac_ctx_t *ctx, const ac_frame_in_t *in) {
    ac_step_out_t out;
    out.wal_appended = false;

    /* 1. SI 7-tuple QuotientLaw check */
    bool si_ok = true;
    for (uint8_t i = 0u; i < 7u; ++i) {
        int16_t eff = (int16_t)in->dim_num[i] - (int16_t)in->dim_den[i];
        if (eff != (int16_t)in->dim_req[i]) si_ok = false;
    }

    /* 2. Martin 1979 Half-Open Range [p_l/q_l, p_r/q_r) vs Closed [a_l/b_l, a_r/b_r] */
    bool den_ok = (in->q_l > 0) && (in->q_r > 0) && (in->b_l > 0) && (in->b_r > 0);
    int32_t pl_qr = (int32_t)in->p_l * (int32_t)in->q_r;
    int32_t pr_ql = (int32_t)in->p_r * (int32_t)in->q_l;
    int32_t al_br = (int32_t)in->a_l * (int32_t)in->b_r;
    int32_t ar_bl = (int32_t)in->a_r * (int32_t)in->b_l;

    int32_t pr_bl = (int32_t)in->p_r * (int32_t)in->b_l;
    int32_t al_qr = (int32_t)in->a_l * (int32_t)in->q_r;
    int32_t pl_br = (int32_t)in->p_l * (int32_t)in->b_r;
    int32_t ar_ql = (int32_t)in->a_r * (int32_t)in->q_l;
    int32_t pl_bl = (int32_t)in->p_l * (int32_t)in->b_l;
    int32_t pr_br = (int32_t)in->p_r * (int32_t)in->b_r;
    int32_t ar_qr = (int32_t)in->a_r * (int32_t)in->q_r;

    bool range_wf       = den_ok && (pl_qr < pr_ql) && (al_br <= ar_bl);
    /* Disjoint: right-open M ends <= left of K (p_r/q_r <= a_l/b_l) OR M starts > right of K */
    bool range_disjoint = !range_wf || (pr_bl <= al_qr) || (pl_br > ar_ql);
    /* Contained: p_l/q_l >= a_l/b_l AND p_r/q_r <= a_r/b_r */
    bool range_subset   = range_wf && (pl_bl >= al_qr) && (pr_br <= ar_qr);
    bool range_straddle = range_wf && !range_disjoint && !range_subset;

    /* 3. Hensel 2-adic unit & congruence check */
    bool     hensel_unit_ok = ((in->hensel_odd_d & 1u) == 1u);
    uint16_t h_inv          = ac_hensel_inv16(in->hensel_odd_d);
    uint16_t x_exact        = (uint16_t)((uint32_t)in->hensel_rhs * (uint32_t)h_inv);
    bool     hensel_eq_ok   = hensel_unit_ok && (in->hensel_x_claimed == x_exact);

    /* 4. Zeckendorf & Balanced Ternary */
    bool     zeck_non_adj = false;
    uint16_t zeck_val     = ac_zeckendorf_decode(in->zeck_bits, &zeck_non_adj);
    bool     zeck_ok      = zeck_non_adj && (zeck_val == in->zeck_expected_val);

    bool    btern_short = false;
    int16_t u_btern     = ac_btern8_decode(in->btern_rails, &btern_short);

    out.hensel_inv   = h_inv;
    out.zeck_decoded = zeck_val;
    out.si_ok        = si_ok;
    out.zeck_ok      = zeck_ok;

    if (!in->async_kill_n) {
        ctx->async_kill_ok = false;
        ctx->kill_latched  = true;
        ctx->q_open_reg    = false;
        ctx->u_btern_reg   = 0;
        ctx->cooldown_cnt  = AC_COOLDOWN_STEPS;
        out.state          = AC_GATE_KILL;
    } else if (ctx->kill_latched || !ctx->async_kill_ok) {
        ctx->q_open_reg   = false;
        ctx->u_btern_reg  = 0;
        ctx->kill_latched = true;
        if (!ctx->async_kill_ok) {
            ctx->async_kill_ok = true;
            ctx->cooldown_cnt  = AC_COOLDOWN_STEPS;
            out.state          = AC_GATE_KILL;
        } else if (ctx->cooldown_cnt > 0u) {
            ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
            out.state         = AC_GATE_KILL;
        } else if (in->l01_kill_reset && (in->witness_id != 0u)) {
            ctx->kill_latched = false;
            ctx->trap_latched = false;
            ctx->wal_head     = ac_wal_advance(ctx->wal_head, in->action_id, in->witness_id, AC_GATE_HOLD, 0, 0u);
            ctx->wal_count   += 1u;
            out.wal_appended  = true;
            out.state         = AC_GATE_HOLD;
        } else {
            out.state         = AC_GATE_KILL;
        }
    } else {
        bool eff_trap    = (in->l01_trap_clear && (in->witness_id != 0u)) ? false : ctx->trap_latched;
        bool anchor_ok   = ((in->s_anchor & 0xFFu) == AC_GUARD_BYTE);
        bool mask_frozen = (in->q_pass1 == in->q_pass2);
        bool nlk_ok      = (ac_nlk_involute(in->y_cand, in->q_pass1) == in->s_anchor);

        /* Strict Lattice: KILL > TRAP > HOLD > OPEN */
        bool any_kill = !anchor_ok || !mask_frozen || !si_ok || range_disjoint ||
                        !hensel_unit_ok || btern_short;
        bool any_trap = !any_kill && (!nlk_ok || !zeck_ok || !hensel_eq_ok || eff_trap);
        bool any_hold = !any_kill && !any_trap &&
                        (range_straddle || !in->mandate_granted || (in->witness_id == 0u));

        uint8_t cand_v = any_kill ? AC_GATE_KILL :
                         any_trap ? AC_GATE_TRAP :
                         any_hold ? AC_GATE_HOLD : AC_GATE_OPEN;

        if (cand_v == AC_GATE_KILL) {
            ctx->kill_latched = true;
            ctx->trap_latched = eff_trap;
            ctx->q_open_reg   = false;
            ctx->u_btern_reg  = 0;
            ctx->cooldown_cnt = AC_COOLDOWN_STEPS;
            out.state         = AC_GATE_KILL;
        } else if (cand_v == AC_GATE_TRAP) {
            if (ctx->q_open_reg) ctx->cooldown_cnt = AC_COOLDOWN_STEPS;
            else if (ctx->cooldown_cnt > 0u) ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
            ctx->trap_latched = true;
            ctx->q_open_reg   = false;
            ctx->u_btern_reg  = 0;
            out.state         = AC_GATE_TRAP;
        } else if (ctx->cooldown_cnt > 0u) {
            ctx->trap_latched = eff_trap;
            ctx->q_open_reg   = false;
            ctx->u_btern_reg  = 0;
            ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
            out.state         = AC_GATE_HOLD;
        } else if (cand_v == AC_GATE_OPEN) {
            ctx->trap_latched   = false;
            ctx->q_open_reg     = true;
            ctx->u_btern_reg    = u_btern;
            ctx->hensel_inv_reg = h_inv;
            ctx->wal_head       = ac_wal_advance(
                ctx->wal_head, in->action_id, in->witness_id, AC_GATE_OPEN, u_btern, h_inv
            );
            ctx->wal_count     += 1u;
            out.wal_appended    = true;
            out.state           = AC_GATE_OPEN;
        } else {
            if (ctx->q_open_reg) ctx->cooldown_cnt = AC_COOLDOWN_STEPS;
            ctx->trap_latched = eff_trap;
            ctx->q_open_reg   = false;
            ctx->u_btern_reg  = 0;
            out.state         = AC_GATE_HOLD;
        }
    }

    out.q_open         = ctx->q_open_reg && ctx->async_kill_ok;
    out.u_btern_out    = out.q_open ? ctx->u_btern_reg : 0;
    out.kill_latched   = ctx->kill_latched || !ctx->async_kill_ok;
    out.trap_latched   = ctx->trap_latched;
    out.cooling_active = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    out.hpis_vec       = ac_live_hpis_vec(ctx);
    out.wal_head       = ctx->wal_head;
    out.wal_count      = ctx->wal_count;
    return out;
}

#endif /* ARITHMETIC_CODEX_SLUICE_H */
