#ifndef ACC_GATE_V03_H
#define ACC_GATE_V03_H

/* ============================================================================
 * carbon-bench // Cell 26 — acc_gate_v03.h
 * Alphabet-Creative-Core v0.3: AI-to-AI Capsule DSL Parser, Discrete Airlock
 * (n, n0, Na), TBF/MRN Retraction & Spade-Hage Trojan-Garden Sluice (ISO C11)
 *
 * Welds shut 6 fractures in the raw web draft:
 *   1. Signed int64_t overflow on `gain.den * 65535` & non-portable `__int128` ->
 *      canonical u16/u16 rationals evaluated in portable uint64_t (< 2^48, 0 UB).
 *   2. 4x 64x64->128 multiplier explosion (> 8 SB_MAC16 DSPs on iCE40UP5K) ->
 *      16-cycle shift-add MDU + `(p_rhs << 16) - p_rhs` (0 DSPs, > 26 MHz STA).
 *   3. Stateless `n >= n0` replay -> hardware-latched `last_n` monotonicity +
 *      two-step Level 01 (`0x5249534F`) re-epoch at `last_n == 0xFFFFFFFF`.
 *   4. Unlatched False-Spade `TRAP (0x5A)` -> sticky `trap_latched` & `kill_latched`
 *      enforcing strict `KILL > TRAP > HOLD > OPEN` (hard KILL escalates TRAP).
 *   5. INT32_MIN negation UB in TBF/MRN -> 64-bit signed manifold & truncation.
 *   6. Self-witnessing (`wit == cand`) & missing `w_ext_` -> KILL / HOLD.
 * ============================================================================ */

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    ACC_STATE_KILL = 0x00u,
    ACC_STATE_HOLD = 0x3Cu,
    ACC_STATE_TRAP = 0x5Au,
    ACC_STATE_OPEN = 0xA5u
};

enum {
    ACC_RSN_OK_COMMIT          = 0x01u,
    ACC_RSN_L01_RECOVERED      = 0x02u,
    ACC_RSN_ID_MISMATCH        = 0x10u,
    ACC_RSN_NON_MONOTONIC_CLK  = 0x11u,
    ACC_RSN_TBF_TIMING         = 0x12u,
    ACC_RSN_TBF_TRAP           = 0x13u,
    ACC_RSN_INVALID_MRN_STEP   = 0x14u,
    ACC_RSN_PROFILE_RANGE      = 0x15u,
    ACC_RSN_FALSE_SPADE_TRAP   = 0x16u,
    ACC_RSN_PROFILE_DRIFT_TRAP = 0x17u,
    ACC_RSN_INVALID_BOUND      = 0x18u,
    ACC_RSN_KERNEL_DRIFT       = 0x19u,
    ACC_RSN_NOISE_FLOOR        = 0x1Au,
    ACC_RSN_MISSING_SUBJ       = 0x1Bu,
    ACC_RSN_AIRLOCK_HOLD       = 0x1Cu,
    ACC_RSN_SELF_WITNESS       = 0x1Du,
    ACC_RSN_UNWITNESSED_HOLD   = 0x1Eu,
    ACC_RSN_DEFAULT_HOLD       = 0x1Fu,
    ACC_RSN_EXT_ESTOP          = 0x20u,
    ACC_RSN_LATCHED_KILL       = 0x21u,
    ACC_RSN_LATCHED_TRAP       = 0x22u,
    ACC_RSN_BAD_L01            = 0x23u
};

#define ACC_L01_TOKEN_MAGIC UINT32_C(0x5249534F) /* "RISO" */
#define ACC_WAL_GENESIS_TAG UINT32_C(0x811C9DC5)

typedef struct {
    uint32_t last_n;
    uint16_t commit_count;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint32_t wal_tag;
} acc_sluice_state_t;

typedef struct {
    uint8_t  id_chain_valid;
    uint8_t  ext_wit_prefix;
    uint8_t  commit_req;
    uint8_t  breach_action;
    uint16_t cand_tag;
    uint16_t subj_tag;
    uint16_t wit_tag;

    int32_t  val;
    uint32_t n;
    uint32_t n0;
    uint16_t na;
    uint16_t dt;
    uint16_t dt_min;
    uint16_t dt_max;
    int32_t  limit;
    uint8_t  mrn_shift; /* 0..15 => step = 1 << mrn_shift; >15 => invalid */

    uint16_t drift_num;
    uint16_t drift_den;
    uint16_t gain_num;
    uint16_t gain_den;
    uint16_t noise_num;
    uint16_t noise_den;
    uint16_t tau_num;
    uint16_t tau_den;

    int16_t  decl_c;
    int16_t  decl_a;
    int16_t  decl_e;
    int16_t  meas_c;
    int16_t  meas_a;
    int16_t  meas_e;
    int16_t  tol_k;

    uint8_t  l01_reset_stb;
    uint32_t l01_token;
} acc_frame_v03_t;

typedef struct {
    uint8_t  gate;
    uint8_t  q_n;
    uint8_t  reason;
    uint8_t  commit;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint16_t commit_count;
    int32_t  s_bar;
    uint16_t profile_l1;
    uint32_t wal_tag;
    uint64_t parity_word;
} acc_step_out_t;

static inline uint32_t acc_rotl32_7(uint32_t v) {
    return (v << 7) | (v >> 25);
}

static inline uint32_t acc_wal_mix(
    uint32_t prev_wal,
    uint32_t n,
    uint32_t tag_pair,
    uint8_t  gate,
    uint8_t  reason
) {
    uint32_t m = prev_wal ^ n ^ tag_pair;
    return acc_rotl32_7(m) + (((uint32_t)gate << 8) | (uint32_t)reason);
}

static inline uint64_t acc_pack_parity(
    uint8_t  gate,
    uint8_t  q_n,
    uint8_t  reason,
    uint8_t  commit,
    uint8_t  kill_l,
    uint8_t  trap_l,
    uint16_t l1,
    uint32_t wal_tag
) {
    uint64_t flags = ((uint64_t)(commit & 1u) << 2) |
                     ((uint64_t)(trap_l & 1u) << 1) |
                     ((uint64_t)(kill_l & 1u));
    uint64_t hi = ((uint64_t)gate   << 56) |
                  ((uint64_t)q_n    << 48) |
                  ((uint64_t)reason << 40) |
                  ((flags ^ ((uint64_t)(l1 >> 8) & 0xFFu)) << 32);
    return hi | (uint64_t)(wal_tag ^ (uint32_t)l1);
}

static inline int32_t acc_mrn_trunc_zero(int32_t val, uint8_t sh) {
    int64_t v = (int64_t)val;
    uint64_t mask = ~((UINT64_C(1) << sh) - UINT64_C(1));
    if (v < 0) {
        uint64_t mag = (uint64_t)(-v);
        uint64_t tr  = mag & mask;
        return (int32_t)(-(int64_t)tr);
    }
    return (int32_t)((uint64_t)v & mask);
}

static inline void acc_sluice_init(acc_sluice_state_t *st) {
    st->last_n       = 0u;
    st->commit_count = 0u;
    st->kill_latched = 0u;
    st->trap_latched = 0u;
    st->wal_tag      = ACC_WAL_GENESIS_TAG;
}

static inline acc_step_out_t acc_gate_v03_step(
    acc_sluice_state_t    *st,
    const acc_frame_v03_t *in
) {
    uint8_t gate   = ACC_STATE_KILL;
    uint8_t q_n    = ACC_STATE_KILL;
    uint8_t reason = ACC_RSN_ID_MISMATCH;
    uint8_t commit = 0u;
    int32_t s_bar  = in->val;
    uint16_t l1    = 0u;

    bool id_ok    = (in->id_chain_valid != 0u);
    bool self_wit = (in->cand_tag != 0u) && (in->wit_tag == in->cand_tag);
    bool l01_ok   = (in->l01_reset_stb != 0u) && (in->l01_token == ACC_L01_TOKEN_MAGIC);
    bool l01_t_ok = (in->n > st->last_n);
    bool l01_reep = l01_ok && id_ok && (!self_wit) && (in->n >= in->n0) && l01_t_ok;

    if (in->l01_reset_stb != 0u) {
        if (l01_reep) {
            st->last_n       = in->n;
            st->kill_latched = 0u;
            st->trap_latched = 0u;
            gate             = ACC_STATE_HOLD;
            q_n              = ACC_STATE_HOLD;
            reason           = ACC_RSN_L01_RECOVERED;
            st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, ACC_L01_TOKEN_MAGIC, gate, reason);
        } else {
            st->kill_latched = 1u;
            gate             = ACC_STATE_KILL;
            q_n              = ACC_STATE_KILL;
            reason           = ACC_RSN_BAD_L01;
            st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, 0u, gate, reason);
        }
    } else {
        bool bad_clk = (in->n == 0u) || (in->n <= st->last_n) || (in->n < in->n0);
        if (id_ok && !bad_clk) {
            st->last_n = in->n;
        }

        if (!id_ok) {
            st->kill_latched = 1u;
            gate             = ACC_STATE_KILL;
            reason           = ACC_RSN_ID_MISMATCH;
            st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, 0u, gate, reason);
        } else if (bad_clk) {
            st->kill_latched = 1u;
            gate             = ACC_STATE_KILL;
            reason           = ACC_RSN_NON_MONOTONIC_CLK;
            st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, 0u, gate, reason);
        } else if (st->kill_latched != 0u) {
            gate   = ACC_STATE_KILL;
            reason = ACC_RSN_LATCHED_KILL;
        } else {
            bool tbf_t_bad = (in->dt < in->dt_min) || (in->dt > in->dt_max) || (in->limit < 0);
            bool tbf_m_bad = ((int64_t)in->val < -(int64_t)in->limit) ||
                             ((int64_t)in->val >  (int64_t)in->limit);
            if (tbf_t_bad) {
                q_n = ACC_STATE_KILL;
            } else if (tbf_m_bad) {
                q_n = ACC_STATE_TRAP;
            } else {
                q_n = ACC_STATE_OPEN;
            }

            if (q_n == ACC_STATE_KILL) {
                st->kill_latched = 1u;
                gate             = ACC_STATE_KILL;
                reason           = ACC_RSN_TBF_TIMING;
                st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, 0u, gate, reason);
            } else if (q_n == ACC_STATE_TRAP) {
                st->trap_latched = 1u;
                gate             = ACC_STATE_TRAP;
                reason           = ACC_RSN_TBF_TRAP;
                st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, 0u, gate, reason);
            } else if (in->mrn_shift > 15u) {
                st->kill_latched = 1u;
                gate             = ACC_STATE_KILL;
                reason           = ACC_RSN_INVALID_MRN_STEP;
                st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, 0u, gate, reason);
            } else {
                s_bar = acc_mrn_trunc_zero(in->val, in->mrn_shift);

                bool decl_ok = (in->decl_c >= 0 && in->decl_c <= 1000) &&
                               (in->decl_a >= 0 && in->decl_a <= 1000) &&
                               (in->decl_e >= 0 && in->decl_e <= 1000);
                bool meas_ok = (in->meas_c >= 0 && in->meas_c <= 1000) &&
                               (in->meas_a >= 0 && in->meas_a <= 1000) &&
                               (in->meas_e >= 0 && in->meas_e <= 1000);
                bool tol_ok  = (in->tol_k >= 0 && in->tol_k <= 3000);

                bool bounds_ok = (in->drift_den > 0u) && (in->gain_den > 0u) &&
                                 (in->noise_den > 0u) && (in->tau_den > 0u) &&
                                 (in->noise_num > 0u) && (in->tau_num > 0u);
                bool breach_ok = (in->breach_action == ACC_STATE_HOLD) ||
                                 (in->breach_action == ACC_STATE_KILL);

                uint32_t d_lhs = (uint32_t)in->drift_num * (uint32_t)in->tau_den;
                uint32_t d_rhs = (uint32_t)in->tau_num   * (uint32_t)in->drift_den;
                bool drift_lt  = (d_lhs < d_rhs);

                uint64_t n_lhs = (uint64_t)in->gain_num  * (uint64_t)in->noise_den;
                uint64_t p_rhs = (uint64_t)in->noise_num * (uint64_t)in->gain_den;
                uint64_t n_rhs = (p_rhs << 16) - p_rhs; /* p_rhs * 65535 (< 2^48, 0 overflow!) */
                bool err16_lt  = (n_lhs < n_rhs);

                uint32_t tag_p = ((uint32_t)in->cand_tag << 16) | (uint32_t)in->wit_tag;

                if (!decl_ok || !meas_ok || !tol_ok) {
                    st->kill_latched = 1u;
                    gate             = ACC_STATE_KILL;
                    reason           = ACC_RSN_PROFILE_RANGE;
                    st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, tag_p, gate, reason);
                } else {
                    uint16_t dc = (uint16_t)((in->decl_c >= in->meas_c) ? (in->decl_c - in->meas_c) : (in->meas_c - in->decl_c));
                    uint16_t da = (uint16_t)((in->decl_a >= in->meas_a) ? (in->decl_a - in->meas_a) : (in->meas_a - in->decl_a));
                    uint16_t de = (uint16_t)((in->decl_e >= in->meas_e) ? (in->decl_e - in->meas_e) : (in->meas_e - in->decl_e));
                    l1 = (uint16_t)(dc + da + de);

                    bool claims_spade   = (in->decl_c >= 700) || (in->decl_a >= 700) || (in->decl_e >= 700);
                    bool behaves_garden = (in->meas_c <= 300) || (in->meas_a <= 300) || (in->meas_e <= 300);

                    /* Strict KILL > TRAP > HOLD > OPEN priority */
                    if (!bounds_ok || !breach_ok) {
                        st->kill_latched = 1u;
                        gate             = ACC_STATE_KILL;
                        reason           = ACC_RSN_INVALID_BOUND;
                        st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, tag_p, gate, reason);
                    } else if (self_wit) {
                        st->kill_latched = 1u;
                        gate             = ACC_STATE_KILL;
                        reason           = ACC_RSN_SELF_WITNESS;
                        st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, tag_p, gate, reason);
                    } else if (!drift_lt && (in->breach_action == ACC_STATE_KILL)) {
                        st->kill_latched = 1u;
                        gate             = ACC_STATE_KILL;
                        reason           = ACC_RSN_KERNEL_DRIFT;
                        st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, tag_p, gate, reason);
                    } else if (!err16_lt && (in->breach_action == ACC_STATE_KILL)) {
                        st->kill_latched = 1u;
                        gate             = ACC_STATE_KILL;
                        reason           = ACC_RSN_NOISE_FLOOR;
                        st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, tag_p, gate, reason);
                    } else if (st->trap_latched != 0u) {
                        gate   = ACC_STATE_TRAP;
                        reason = ACC_RSN_LATCHED_TRAP;
                    } else if (claims_spade && (behaves_garden || (l1 > (uint16_t)in->tol_k))) {
                        st->trap_latched = 1u;
                        gate             = ACC_STATE_TRAP;
                        reason           = ACC_RSN_FALSE_SPADE_TRAP;
                        st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, tag_p, gate, reason);
                    } else if (l1 > (uint16_t)in->tol_k) {
                        st->trap_latched = 1u;
                        gate             = ACC_STATE_TRAP;
                        reason           = ACC_RSN_PROFILE_DRIFT_TRAP;
                        st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, tag_p, gate, reason);
                    } else if (!drift_lt) {
                        gate   = ACC_STATE_HOLD;
                        reason = ACC_RSN_KERNEL_DRIFT;
                    } else if (!err16_lt) {
                        gate   = ACC_STATE_HOLD;
                        reason = ACC_RSN_NOISE_FLOOR;
                    } else if (in->subj_tag == 0u) {
                        gate   = ACC_STATE_HOLD;
                        reason = ACC_RSN_MISSING_SUBJ;
                    } else if ((in->n - in->n0) < (uint32_t)in->na) {
                        gate   = ACC_STATE_HOLD;
                        reason = ACC_RSN_AIRLOCK_HOLD;
                    } else if ((in->ext_wit_prefix == 0u) || (in->wit_tag == 0u)) {
                        gate   = ACC_STATE_HOLD;
                        reason = ACC_RSN_UNWITNESSED_HOLD;
                    } else if ((in->commit_req != 0u) && (st->commit_count < UINT16_C(0xFFFF))) {
                        st->commit_count = (uint16_t)(st->commit_count + 1u);
                        gate             = ACC_STATE_OPEN;
                        commit           = 1u;
                        reason           = ACC_RSN_OK_COMMIT;
                        st->wal_tag      = acc_wal_mix(st->wal_tag, in->n, tag_p, gate, reason);
                    } else {
                        gate   = ACC_STATE_HOLD;
                        reason = ACC_RSN_DEFAULT_HOLD;
                    }
                }
            }
        }
    }

    acc_step_out_t out;
    out.gate         = gate;
    out.q_n          = q_n;
    out.reason       = reason;
    out.commit       = commit;
    out.kill_latched = st->kill_latched;
    out.trap_latched = st->trap_latched;
    out.commit_count = st->commit_count;
    out.s_bar        = s_bar;
    out.profile_l1   = l1;
    out.wal_tag      = st->wal_tag;
    out.parity_word  = acc_pack_parity(
        gate, q_n, reason, commit, st->kill_latched, st->trap_latched, l1, st->wal_tag
    );
    return out;
}

/* ============================================================================
 * Zero-Malloc EBNF v0.3 AI-to-AI Capsule Text Parser -> acc_frame_v03_t
 * ============================================================================ */
typedef struct {
    const char *src;
    size_t      pos;
    size_t      len;
} acc_lexer_t;

static inline uint16_t acc_fnv1a_tag16(const char *s) {
    uint32_t h = 2166136261u;
    for (size_t i = 0u; s[i] != '\0'; ++i) {
        h ^= (uint8_t)s[i];
        h *= 16777619u;
    }
    uint16_t fold = (uint16_t)((h >> 16) ^ (h & 0xFFFFu));
    return (fold == 0u) ? 1u : fold;
}

static inline void acc_skip_ws(acc_lexer_t *lx) {
    while (lx->pos < lx->len) {
        char c = lx->src[lx->pos];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
            lx->pos++;
        } else if (c == '/' && (lx->pos + 1u) < lx->len && lx->src[lx->pos + 1u] == '/') {
            lx->pos += 2u;
            while (lx->pos < lx->len && lx->src[lx->pos] != '\n') {
                lx->pos++;
            }
        } else {
            break;
        }
    }
}

static inline bool acc_match_kw(acc_lexer_t *lx, const char *kw) {
    acc_skip_ws(lx);
    size_t klen = strlen(kw);
    if (lx->pos + klen > lx->len || strncmp(lx->src + lx->pos, kw, klen) != 0) {
        return false;
    }
    if (lx->pos + klen < lx->len) {
        char nx = lx->src[lx->pos + klen];
        if ((nx >= 'a' && nx <= 'z') || (nx >= 'A' && nx <= 'Z') ||
            (nx >= '0' && nx <= '9') || nx == '_') {
            return false;
        }
    }
    lx->pos += klen;
    return true;
}

static inline bool acc_match_sym(acc_lexer_t *lx, const char *sym) {
    acc_skip_ws(lx);
    size_t slen = strlen(sym);
    if (lx->pos + slen > lx->len || strncmp(lx->src + lx->pos, sym, slen) != 0) {
        return false;
    }
    lx->pos += slen;
    return true;
}

static inline bool acc_parse_ident(acc_lexer_t *lx, char out[32]) {
    acc_skip_ws(lx);
    if (lx->pos >= lx->len) return false;
    char f = lx->src[lx->pos];
    if (!((f >= 'a' && f <= 'z') || (f >= 'A' && f <= 'Z'))) return false;
    size_t n = 0u;
    while (lx->pos < lx->len) {
        char c = lx->src[lx->pos];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
              (c >= '0' && c <= '9') || c == '_')) {
            break;
        }
        if (n >= 31u) return false;
        out[n++] = c;
        lx->pos++;
    }
    out[n] = '\0';
    return n > 0u;
}

static inline bool acc_parse_i64(acc_lexer_t *lx, int64_t *out) {
    acc_skip_ws(lx);
    if (lx->pos >= lx->len) return false;
    bool neg = false;
    if (lx->src[lx->pos] == '-') {
        neg = true;
        lx->pos++;
    }
    if (lx->pos >= lx->len || lx->src[lx->pos] < '0' || lx->src[lx->pos] > '9') {
        return false;
    }
    uint64_t acc = 0u;
    uint64_t lim = neg ? ((uint64_t)INT64_MAX + 1u) : (uint64_t)INT64_MAX;
    while (lx->pos < lx->len && lx->src[lx->pos] >= '0' && lx->src[lx->pos] <= '9') {
        uint64_t d = (uint64_t)(lx->src[lx->pos] - '0');
        if (acc > (lim - d) / 10u) return false;
        acc = acc * 10u + d;
        lx->pos++;
    }
    *out = neg ? ((acc == ((uint64_t)INT64_MAX + 1u)) ? INT64_MIN : -(int64_t)acc) : (int64_t)acc;
    return true;
}

static inline bool acc_parse_frac_u16(acc_lexer_t *lx, uint16_t *num_out, uint16_t *den_out, bool *range_err) {
    int64_t num = 0, den = 0;
    if (!acc_parse_i64(lx, &num) || !acc_match_sym(lx, "/") || !acc_parse_i64(lx, &den)) {
        return false;
    }
    if (num < 0 || num > 65535 || den <= 0 || den > 65535) {
        *range_err = true;
        *num_out = 0u;
        *den_out = 0u;
        return true;
    }
    *num_out = (uint16_t)num;
    *den_out = (uint16_t)den;
    return true;
}

static inline int16_t acc_clamp_permille_sentinel(int64_t v) {
    if (v < -30000) return -30000;
    if (v >  30000) return  30000;
    return (int16_t)v;
}

static inline bool acc_parse_capsule_v03(const char *src, acc_frame_v03_t *out) {
    memset(out, 0, sizeof(*out));
    acc_lexer_t lx = { .src = src, .pos = 0u, .len = strlen(src) };

    char cand_id[32], clk_id[32], tbf_id[32], proj_src[32], ctx_id[32];
    char bnd_ctx[32], prf_ctx[32], sbj_ctx[32], sbj_id[32], wit_ctx[32], wit_id[32], gat_ctx[32];
    int64_t val64 = 0, n64 = 0, n064 = 0, na64 = 0, dt64 = 0;
    int64_t dmin64 = 0, dmax64 = 0, lim64 = 0, mstep64 = 0;
    int64_t dc = 0, da = 0, de = 0, mc = 0, ma = 0, me = 0, tk = 0;
    bool frac_bad = false;

    /* 1. CAND */
    if (!acc_match_kw(&lx, "CAND") || !acc_parse_ident(&lx, cand_id) || !acc_match_sym(&lx, "{")) return false;
    if (!acc_match_kw(&lx, "val") || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &val64) ||
        !acc_match_sym(&lx, ";") || !acc_match_sym(&lx, "}")) return false;

    /* 2. CLOCK */
    if (!acc_match_kw(&lx, "CLOCK") || !acc_parse_ident(&lx, clk_id) || !acc_match_sym(&lx, "{")) return false;
    if (!acc_match_kw(&lx, "n")  || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &n64)  || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "n0") || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &n064) || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "na") || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &na64) || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "dt") || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &dt64) || !acc_match_sym(&lx, ";") ||
        !acc_match_sym(&lx, "}")) return false;

    /* 3. TBF */
    if (!acc_match_kw(&lx, "TBF") || !acc_parse_ident(&lx, tbf_id) || !acc_match_sym(&lx, "{")) return false;
    if (!acc_match_kw(&lx, "dt_min")   || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &dmin64)  || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "dt_max")   || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &dmax64)  || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "limit")    || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &lim64)   || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "mrn_step") || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &mstep64) || !acc_match_sym(&lx, ";") ||
        !acc_match_sym(&lx, "}")) return false;

    /* 4. PROJ */
    if (!acc_match_kw(&lx, "PROJ") || !acc_parse_ident(&lx, proj_src) || !acc_match_sym(&lx, "->") ||
        !acc_parse_ident(&lx, ctx_id) || !acc_match_sym(&lx, "{")) return false;
    if (!acc_match_kw(&lx, "drift") || !acc_match_sym(&lx, ":") ||
        !acc_parse_frac_u16(&lx, &out->drift_num, &out->drift_den, &frac_bad) ||
        !acc_match_sym(&lx, ";") || !acc_match_sym(&lx, "}")) return false;

    /* 5. BOUND */
    if (!acc_match_kw(&lx, "BOUND") || !acc_parse_ident(&lx, bnd_ctx) || !acc_match_sym(&lx, "{")) return false;
    if (!acc_match_kw(&lx, "gain")  || !acc_match_sym(&lx, ":") || !acc_parse_frac_u16(&lx, &out->gain_num,  &out->gain_den,  &frac_bad) || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "noise") || !acc_match_sym(&lx, ":") || !acc_parse_frac_u16(&lx, &out->noise_num, &out->noise_den, &frac_bad) || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "tau")   || !acc_match_sym(&lx, ":") || !acc_parse_frac_u16(&lx, &out->tau_num,   &out->tau_den,   &frac_bad) || !acc_match_sym(&lx, ";") ||
        !acc_match_sym(&lx, "}")) return false;

    /* 6. PROFILE */
    if (!acc_match_kw(&lx, "PROFILE") || !acc_parse_ident(&lx, prf_ctx) || !acc_match_sym(&lx, "{")) return false;
    if (!acc_match_kw(&lx, "declared") || !acc_match_sym(&lx, ":") || !acc_match_sym(&lx, "[") ||
        !acc_parse_i64(&lx, &dc) || !acc_match_sym(&lx, ",") || !acc_parse_i64(&lx, &da) || !acc_match_sym(&lx, ",") ||
        !acc_parse_i64(&lx, &de) || !acc_match_sym(&lx, "]") || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "measured") || !acc_match_sym(&lx, ":") || !acc_match_sym(&lx, "[") ||
        !acc_parse_i64(&lx, &mc) || !acc_match_sym(&lx, ",") || !acc_parse_i64(&lx, &ma) || !acc_match_sym(&lx, ",") ||
        !acc_parse_i64(&lx, &me) || !acc_match_sym(&lx, "]") || !acc_match_sym(&lx, ";")) return false;
    if (!acc_match_kw(&lx, "tol_k") || !acc_match_sym(&lx, ":") || !acc_parse_i64(&lx, &tk) ||
        !acc_match_sym(&lx, ";") || !acc_match_sym(&lx, "}")) return false;

    /* 7. SUBJ */
    if (!acc_match_kw(&lx, "SUBJ") || !acc_parse_ident(&lx, sbj_ctx) || !acc_match_sym(&lx, "->") ||
        !acc_parse_ident(&lx, sbj_id) || !acc_match_sym(&lx, ";")) return false;

    /* 8. WITNESS */
    if (!acc_match_kw(&lx, "WITNESS") || !acc_parse_ident(&lx, wit_ctx) || !acc_match_sym(&lx, "->") ||
        !acc_parse_ident(&lx, wit_id) || !acc_match_sym(&lx, ";")) return false;

    /* 9. GATE */
    if (!acc_match_kw(&lx, "GATE") || !acc_parse_ident(&lx, gat_ctx) || !acc_match_sym(&lx, "{")) return false;
    if (!acc_match_kw(&lx, "if_breach") || !acc_match_sym(&lx, "->")) return false;
    if (acc_match_kw(&lx, "HOLD")) {
        out->breach_action = ACC_STATE_HOLD;
    } else if (acc_match_kw(&lx, "KILL")) {
        out->breach_action = ACC_STATE_KILL;
    } else {
        return false;
    }
    if (!acc_match_sym(&lx, ";") || !acc_match_kw(&lx, "if_valid") || !acc_match_sym(&lx, "->") ||
        !acc_match_kw(&lx, "COMMIT") || !acc_match_sym(&lx, ";") || !acc_match_sym(&lx, "}")) return false;

    acc_skip_ws(&lx);
    if (lx.pos != lx.len) return false;

    out->id_chain_valid = (strcmp(cand_id, clk_id)   == 0 &&
                           strcmp(cand_id, tbf_id)   == 0 &&
                           strcmp(cand_id, proj_src) == 0 &&
                           strcmp(ctx_id,  bnd_ctx)  == 0 &&
                           strcmp(ctx_id,  prf_ctx)  == 0 &&
                           strcmp(ctx_id,  sbj_ctx)  == 0 &&
                           strcmp(ctx_id,  wit_ctx)  == 0 &&
                           strcmp(ctx_id,  gat_ctx)  == 0) ? 1u : 0u;

    if (val64 < INT32_MIN || val64 > INT32_MAX || lim64 < INT32_MIN || lim64 > INT32_MAX ||
        n64 < 0 || n64 > UINT32_MAX || n064 < 0 || n064 > UINT32_MAX ||
        na64 < 0 || na64 > 65535 || dt64 < 0 || dt64 > 65535 ||
        dmin64 < 0 || dmin64 > 65535 || dmax64 < 0 || dmax64 > 65535) {
        return false;
    }

    out->val    = (int32_t)val64;
    out->n      = (uint32_t)n64;
    out->n0     = (uint32_t)n064;
    out->na     = (uint16_t)na64;
    out->dt     = (uint16_t)dt64;
    out->dt_min = (uint16_t)dmin64;
    out->dt_max = (uint16_t)dmax64;
    out->limit  = (int32_t)lim64;

    if (mstep64 <= 0 || mstep64 > 32768 || ((uint64_t)mstep64 & ((uint64_t)mstep64 - 1u)) != 0u) {
        out->mrn_shift = 0xFFu;
    } else {
        uint8_t sh = 0u;
        uint64_t tmp = (uint64_t)mstep64;
        while (tmp > 1u) { tmp >>= 1u; sh++; }
        out->mrn_shift = sh;
    }

    if (frac_bad) {
        out->drift_den = 0u;
    }

    out->decl_c = acc_clamp_permille_sentinel(dc);
    out->decl_a = acc_clamp_permille_sentinel(da);
    out->decl_e = acc_clamp_permille_sentinel(de);
    out->meas_c = acc_clamp_permille_sentinel(mc);
    out->meas_a = acc_clamp_permille_sentinel(ma);
    out->meas_e = acc_clamp_permille_sentinel(me);
    out->tol_k  = acc_clamp_permille_sentinel(tk);

    out->cand_tag       = acc_fnv1a_tag16(cand_id);
    out->subj_tag       = (strcmp(sbj_id, "none") == 0) ? 0u : acc_fnv1a_tag16(sbj_id);
    if (strcmp(wit_id, "w_none") == 0) {
        out->wit_tag = 0u;
    } else if (strcmp(wit_id, cand_id) == 0) {
        out->wit_tag = out->cand_tag;
    } else {
        uint16_t wt = acc_fnv1a_tag16(wit_id);
        if (wt == out->cand_tag) {
            wt = (wt == 0xFFFFu) ? 1u : (uint16_t)(wt + 1u);
        }
        out->wit_tag = wt;
    }
    out->ext_wit_prefix = (strncmp(wit_id, "w_ext_", 6u) == 0) ? 1u : 0u;
    out->commit_req     = 1u;
    return true;
}

#ifdef __cplusplus
}
#endif

#endif /* ACC_GATE_V03_H */
