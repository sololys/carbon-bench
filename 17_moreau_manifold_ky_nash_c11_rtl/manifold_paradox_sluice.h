/* ============================================================================
 * manifold_paradox_sluice.h
 * Manifold-as-Coordinate x_M = (c, u, g) & Paradox-as-Unit (pi_R, pi_L, pi_G)
 * Zero-Float, Zero-DSP, Zero-External-Clock Consequence Sluice (ISO C11)
 *
 * Hardened workbench invariants over the raw draft:
 *   1. Non-tautological Anti-Rosetta meter pi_R = ||tau_{c->c'}(u_c) - u_nabo||_1
 *      with 3 regimes: 0 (exact glue), 0 < pi_R <= tau_R (bounded collar tension
 *      held in PORT_HOLD when covered by intervention margin), pi_R > tau_R (KILL).
 *   2. Clausius/Landauer Second-Law sign lock: q_net = (W - dF) - slettede_biter.
 *      Unpaid bit erasure or W < dF (q_net < 0) triggers immediate PORT_KILL
 *      instead of masking negative work via +slettede_biter.
 *   3. Restored metric/holonomy fiber g in x_M = (c, u, g): zero motion in HOLD
 *      yields zero metric evolution (g' = g), while spatial transport or an OPEN
 *      boundary cut advances g bijectively (blocking stationary ticket replay).
 *   4. Covariant integer Jacobian pushforward d(tau_10)(F_1) = (F_2, -F_1, F_3)
 *      across the 90-deg e1^e2 chart rotation, with INT32_MIN overflow guard.
 *   5. 2-stage parallel SB_LUT4 PRESENT SPN key/tag trees (0 DSP, 0 float, 0 UB).
 * ============================================================================ */

#ifndef MANIFOLD_PARADOX_SLUICE_H
#define MANIFOLD_PARADOX_SLUICE_H

#include <limits.h>
#include <stdbool.h>
#include <stdint.h>

#define MP_PORT_KILL       0x00u
#define MP_PORT_HOLD       0x3Cu
#define MP_PORT_TRAP       0x5Au
#define MP_PORT_OPEN       0xA5u
#define MP_VAKT_ANKER_8    0xA5u
#define MP_PRESENT_SBOX64  0x21748FE3DA09B65CULL

typedef struct {
    int32_t u1;
    int32_t u2;
    int32_t u3;
} mp_vec3_i32_t;

/* Manifold coordinate x_M = (chart c, 3D geometry u, metric holonomy fiber g) */
typedef struct {
    uint8_t       kart_id; /* 0 = Core chart, 1 = Rotated/shifted boundary chart */
    mp_vec3_i32_t u;
    uint32_t      g;       /* Local metric/holonomy fiber (no external clock) */
} mp_koord_t;

/* Paradox gauge vector (0 == exact consistency across atlas, thermo, boundary) */
typedef struct {
    uint64_t pi_rosetta;   /* Atlas L1 seam gap ||tau(u_c) - u_nabo||_1 */
    int64_t  pi_loschmidt; /* < 0: Second-Law deficit (KILL); >= 0: Q_irr = W - dF */
    uint64_t pi_godel;     /* Self-reference gap when indre_paastand_open == 1 */
} mp_paradoks_meter_t;

typedef struct {
    mp_vec3_i32_t min_K;
    mp_vec3_i32_t max_K;
    uint32_t      grunn_nokkel;
    uint32_t      tau_rosetta_hold;
    uint32_t      q_commit_max;
    uint32_t      aktiv_g;
    bool          trap_laas;
    bool          kill_laas;
} mp_sluse_ctx_t;

typedef struct {
    uint8_t             port_verdict;
    bool                gate_open;
    mp_koord_t          koord_ut;
    mp_paradoks_meter_t meter;
    bool                kill_laas_ut;
    bool                trap_laas_ut;
} mp_eval_out_t;

static inline uint16_t mp_sbox4(uint16_t nib) {
    return (uint16_t)((MP_PRESENT_SBOX64 >> ((nib & 0x0Fu) << 2u)) & 0x0Fu);
}

static inline uint16_t mp_sbox_lag16(uint16_t v) {
    return (uint16_t)(
        (mp_sbox4((uint16_t)(v >> 12u)) << 12u) |
        (mp_sbox4((uint16_t)(v >>  8u)) <<  8u) |
        (mp_sbox4((uint16_t)(v >>  4u)) <<  4u) |
         mp_sbox4(v)
    );
}

static inline uint16_t mp_rotl16(uint16_t v, unsigned int s) {
    s &= 15u;
    return (s == 0u) ? v : (uint16_t)(((uint32_t)v << s) | ((uint32_t)v >> (16u - s)));
}

static inline uint32_t mp_rotl32(uint32_t v, unsigned int s) {
    s &= 31u;
    return (s == 0u) ? v : ((v << s) | (v >> (32u - s)));
}

static inline uint16_t mp_lut_runde16(uint16_t halvdel, uint16_t nokkel) {
    uint16_t s = mp_sbox_lag16((uint16_t)(halvdel ^ nokkel));
    return (uint16_t)(mp_rotl16(s, 3u) ^ mp_rotl16(s, 11u));
}

static inline uint32_t mp_koblet_involutt32(uint32_t tilstand, uint32_t nokkel) {
    uint16_t v  = (uint16_t)(tilstand >> 16u);
    uint16_t h  = (uint16_t)(tilstand & 0xFFFFu);
    uint16_t kv = (uint16_t)(nokkel >> 16u);
    uint16_t kh = (uint16_t)(nokkel & 0xFFFFu);

    v = (uint16_t)(v ^ mp_lut_runde16(h, kh));
    h = (uint16_t)(h ^ mp_lut_runde16(v, kv));
    v = (uint16_t)(v ^ mp_lut_runde16(h, kh));

    return ((uint32_t)v << 16u) | (uint32_t)h;
}

static inline uint32_t mp_sbox_perm32(uint32_t w) {
    uint32_t p = ((uint32_t)mp_sbox_lag16((uint16_t)(w >> 16u)) << 16u) |
                  (uint32_t)mp_sbox_lag16((uint16_t)(w & 0xFFFFu));
    return p ^ mp_rotl32(p, 7u) ^ mp_rotl32(p, 19u);
}

/* SPN manifold key (bound to chart c, local u, and metric holonomy fiber g) */
static inline uint32_t mp_mangfoldighet_nokkel32(uint32_t grunn, mp_koord_t k) {
    uint32_t cid  = (uint32_t)k.kart_id * 0x01010101u;
    uint32_t fold = 0x9E3779B9u ^ (uint32_t)k.u.u1 ^
                    mp_rotl32((uint32_t)k.u.u2, 11u) ^
                    mp_rotl32((uint32_t)k.u.u3, 23u) ^
                    mp_rotl32(k.g, 5u) ^ cid;
    return grunn ^ mp_sbox_perm32(fold);
}

/* SPN manifold-force tag keeping 0xA5 anchor in [7:0] */
static inline uint32_t mp_beregn_tag32(mp_koord_t k, mp_vec3_i32_t f_lokal) {
    uint32_t cid = (uint32_t)k.kart_id * 0x01010101u;
    uint32_t fa  = 0x243F6A88u ^ (uint32_t)k.u.u1 ^
                   mp_rotl32((uint32_t)k.u.u2, 13u) ^
                   mp_rotl32((uint32_t)k.u.u3, 23u) ^ k.g;
    uint32_t fb  = cid ^ (uint32_t)f_lokal.u1 ^
                   mp_rotl32((uint32_t)f_lokal.u2, 9u) ^
                   mp_rotl32((uint32_t)f_lokal.u3, 21u);
    uint32_t acc = mp_sbox_perm32(fa ^ mp_rotl32(fb, 7u));
    return (acc & 0xFFFFFF00u) | MP_VAKT_ANKER_8;
}

static inline uint32_t mp_pakk_billett32(uint32_t grunn, mp_koord_t k, mp_vec3_i32_t f_lokal) {
    return mp_koblet_involutt32(mp_beregn_tag32(k, f_lokal), mp_mangfoldighet_nokkel32(grunn, k));
}

/* Atlas transition tau_{0->1}: 90-deg rotation in e1^e2 + (+40, -20, 0) */
static inline bool mp_kart_0_til_1(mp_vec3_i32_t a, mp_vec3_i32_t *b) {
    int64_t nu1 = -(int64_t)a.u2 + 40;
    int64_t nu2 =  (int64_t)a.u1 - 20;
    int64_t nu3 =  (int64_t)a.u3;
    if (nu1 < (int64_t)INT32_MIN || nu1 > (int64_t)INT32_MAX ||
        nu2 < (int64_t)INT32_MIN || nu2 > (int64_t)INT32_MAX) {
        return false;
    }
    b->u1 = (int32_t)nu1;
    b->u2 = (int32_t)nu2;
    b->u3 = (int32_t)nu3;
    return true;
}

/* Inverse transition tau_{1->0}: exact integer inverse on overlap */
static inline bool mp_kart_1_til_0(mp_vec3_i32_t b, mp_vec3_i32_t *a) {
    int64_t nu1 =  (int64_t)b.u2 + 20;
    int64_t nu2 = -(int64_t)b.u1 + 40;
    int64_t nu3 =  (int64_t)b.u3;
    if (nu1 < (int64_t)INT32_MIN || nu1 > (int64_t)INT32_MAX ||
        nu2 < (int64_t)INT32_MIN || nu2 > (int64_t)INT32_MAX) {
        return false;
    }
    a->u1 = (int32_t)nu1;
    a->u2 = (int32_t)nu2;
    a->u3 = (int32_t)nu3;
    return true;
}

/* UB-free unsigned magnitude of signed 64-bit difference */
static inline uint64_t mp_uabs_i64(int64_t v) {
    return (v < 0) ? (0ULL - (uint64_t)v) : (uint64_t)v;
}

static inline int64_t mp_klem_i64(int64_t val, int64_t lo, int64_t hi) {
    if (val < lo) return lo;
    if (val > hi) return hi;
    return val;
}

static inline bool mp_i_boks(mp_vec3_i32_t v, mp_vec3_i32_t lo, mp_vec3_i32_t hi) {
    return (v.u1 >= lo.u1 && v.u1 <= hi.u1) &&
           (v.u2 >= lo.u2 && v.u2 <= hi.u2) &&
           (v.u3 >= lo.u3 && v.u3 <= hi.u3);
}

static inline mp_eval_out_t mp_evaluer_paradoks_sluse(
    mp_sluse_ctx_t *ctx,
    bool l01_kill_reset,
    bool l01_trap_clear,
    mp_koord_t koord_inn,
    mp_vec3_i32_t kraft_F,
    bool overlap_aktiv,
    mp_vec3_i32_t u_nabo,
    uint32_t intervensjon_dekning,
    uint32_t speil_billett,
    bool speil_puls_ok,
    int32_t arbeid_W,
    int32_t fri_energi_dF,
    uint32_t slettede_biter,
    bool commit_kutt_tillatt,
    bool indre_paastand_open,
    bool w_ext_ok
) {
    mp_eval_out_t out;
    const mp_koord_t null_koord = {0u, {0, 0, 0}, 0u};
    out.meter = (mp_paradoks_meter_t){0ULL, 0LL, 0ULL};

    bool boks_ok = (ctx->min_K.u1 <= ctx->max_K.u1) &&
                   (ctx->min_K.u2 <= ctx->max_K.u2) &&
                   (ctx->min_K.u3 <= ctx->max_K.u3);

    mp_vec3_i32_t u0 = {0, 0, 0};
    mp_vec3_i32_t retur_1 = {0, 0, 0};
    bool kart_ok = false;
    if (koord_inn.kart_id == 0u) {
        u0 = koord_inn.u;
        kart_ok = true;
    } else if (koord_inn.kart_id == 1u) {
        kart_ok = mp_kart_1_til_0(koord_inn.u, &u0) && mp_kart_0_til_1(u0, &retur_1);
    }

    bool u_i_K = boks_ok && kart_ok && mp_i_boks(u0, ctx->min_K, ctx->max_K);

    /* Explicit Level-01 recovery strokes */
    if (l01_kill_reset && u_i_K) {
        ctx->kill_laas   = false;
        ctx->trap_laas   = false;
        ctx->aktiv_g     = koord_inn.g;
        out.port_verdict = MP_PORT_HOLD;
        out.gate_open    = false;
        out.koord_ut     = koord_inn;
        out.kill_laas_ut = false;
        out.trap_laas_ut = false;
        return out;
    }

    if (l01_trap_clear && (!ctx->kill_laas) && u_i_K) {
        ctx->trap_laas   = false;
        ctx->aktiv_g     = koord_inn.g;
        out.port_verdict = MP_PORT_HOLD;
        out.gate_open    = false;
        out.koord_ut     = koord_inn;
        out.kill_laas_ut = false;
        out.trap_laas_ut = false;
        return out;
    }

    /* Sticky KILL latch */
    if (ctx->kill_laas) {
        out.port_verdict = MP_PORT_KILL;
        out.gate_open    = false;
        out.koord_ut     = null_koord;
        out.kill_laas_ut = true;
        out.trap_laas_ut = ctx->trap_laas;
        return out;
    }

    /* Pushforward tangent force F into Chart 0 */
    bool f_ok = !(koord_inn.kart_id == 1u && kraft_F.u1 == INT32_MIN);
    mp_vec3_i32_t f0 = kraft_F;
    if (koord_inn.kart_id == 1u && f_ok) {
        f0.u1 =  kraft_F.u2;
        f0.u2 = -kraft_F.u1;
        f0.u3 =  kraft_F.u3;
    }

    mp_vec3_i32_t exp_nabo = u0;
    bool nabo_kart_ok = true;
    if (overlap_aktiv && kart_ok && koord_inn.kart_id == 0u) {
        nabo_kart_ok = mp_kart_0_til_1(u0, &exp_nabo);
    }

    if ((!speil_puls_ok) || (!boks_ok) || (!kart_ok) || (!f_ok) || (!nabo_kart_ok)) {
        ctx->kill_laas   = true;
        ctx->trap_laas   = false;
        ctx->aktiv_g     = 0u;
        out.port_verdict = MP_PORT_KILL;
        out.gate_open    = false;
        out.koord_ut     = null_koord;
        out.kill_laas_ut = true;
        out.trap_laas_ut = false;
        return out;
    }

    /* 1. Anti-Rosetta atlas meter */
    if (overlap_aktiv) {
        out.meter.pi_rosetta =
            mp_uabs_i64((int64_t)exp_nabo.u1 - (int64_t)u_nabo.u1) +
            mp_uabs_i64((int64_t)exp_nabo.u2 - (int64_t)u_nabo.u2) +
            mp_uabs_i64((int64_t)exp_nabo.u3 - (int64_t)u_nabo.u3);
    }

    /* 2. Loschmidt / Clausius / Landauer meter */
    int64_t q_diss = (int64_t)arbeid_W - (int64_t)fri_energi_dF;
    int64_t q_net  = q_diss - (int64_t)slettede_biter;
    out.meter.pi_loschmidt = (q_net < 0) ? q_net : q_diss;

    /* 3. Moreau projection & Godel boundary-claim meter */
    int64_t sx = (int64_t)u0.u1 + (int64_t)f0.u1;
    int64_t sy = (int64_t)u0.u2 + (int64_t)f0.u2;
    int64_t sz = (int64_t)u0.u3 + (int64_t)f0.u3;

    int64_t px = mp_klem_i64(sx, (int64_t)ctx->min_K.u1, (int64_t)ctx->max_K.u1);
    int64_t py = mp_klem_i64(sy, (int64_t)ctx->min_K.u2, (int64_t)ctx->max_K.u2);
    int64_t pz = mp_klem_i64(sz, (int64_t)ctx->min_K.u3, (int64_t)ctx->max_K.u3);

    uint64_t likevekts_gap = mp_uabs_i64(px - (int64_t)u0.u1) +
                             mp_uabs_i64(py - (int64_t)u0.u2) +
                             mp_uabs_i64(pz - (int64_t)u0.u3);
    out.meter.pi_godel = indre_paastand_open ? likevekts_gap : 0ULL;

    mp_vec3_i32_t u0_ny = {(int32_t)px, (int32_t)py, (int32_t)pz};
    mp_vec3_i32_t u1_ny = {0, 0, 0};
    bool bytt_til_1     = (u0_ny.u1 > 60);
    bool neste_kart_ok  = (!bytt_til_1) || mp_kart_0_til_1(u0_ny, &u1_ny);

    bool rosetta_kill = (out.meter.pi_rosetta > (uint64_t)ctx->tau_rosetta_hold) ||
                        (out.meter.pi_rosetta > (uint64_t)intervensjon_dekning);
    bool rosetta_hold = (out.meter.pi_rosetta != 0ULL);

    /* 4. Hard physical or logical contradictions -> sticky PORT_KILL (0x00) */
    if ((!u_i_K) || rosetta_kill || (q_net < 0) ||
        (out.meter.pi_godel != 0ULL) || (!neste_kart_ok)) {
        ctx->kill_laas   = true;
        ctx->trap_laas   = false;
        ctx->aktiv_g     = 0u;
        out.port_verdict = MP_PORT_KILL;
        out.gate_open    = false;
        out.koord_ut     = null_koord;
        out.kill_laas_ut = true;
        out.trap_laas_ut = false;
        return out;
    }

    /* 5. Latched TRAP quarantine */
    if (ctx->trap_laas) {
        out.port_verdict = MP_PORT_TRAP;
        out.gate_open    = false;
        out.koord_ut     = koord_inn;
        out.kill_laas_ut = false;
        out.trap_laas_ut = true;
        return out;
    }

    /* 6. Manifold holonomy continuity, phase-mirror & irreversible heat checks */
    bool eq_ok = (px == (int64_t)u0.u1) && (py == (int64_t)u0.u2) && (pz == (int64_t)u0.u3);
    bool commit_vindu = eq_ok && (!rosetta_hold) && w_ext_ok && commit_kutt_tillatt;
    int64_t q_tillatt = commit_vindu ? (int64_t)ctx->q_commit_max : 0LL;

    uint32_t k_geo        = mp_mangfoldighet_nokkel32(ctx->grunn_nokkel, koord_inn);
    uint32_t speil_retur  = mp_koblet_involutt32(speil_billett, k_geo);
    uint32_t forventet_32 = mp_beregn_tag32(koord_inn, kraft_F);

    bool i_K = (sx == px) && (sy == py) && (sz == pz);

    if ((koord_inn.g != ctx->aktiv_g) ||
        (speil_retur != forventet_32) ||
        (out.meter.pi_loschmidt > q_tillatt) ||
        ((!eq_ok) && (!i_K))) {
        ctx->trap_laas   = true;
        out.port_verdict = MP_PORT_TRAP;
        out.gate_open    = false;
        out.koord_ut     = koord_inn;
        out.kill_laas_ut = false;
        out.trap_laas_ut = true;
        return out;
    }

    /* 7. Admissible manifold step or authorized OPEN commit */
    uint8_t neste_c       = bytt_til_1 ? 1u : 0u;
    mp_vec3_i32_t neste_u = bytt_til_1 ? u1_ny : u0_ny;
    bool will_open        = eq_ok && (!rosetta_hold) && w_ext_ok;
    bool stationary_hold  = (!will_open) && eq_ok && (neste_c == koord_inn.kart_id) &&
                            (f0.u1 == 0 && f0.u2 == 0 && f0.u3 == 0) && (!rosetta_hold);

    uint32_t salt    = will_open ? 0xA55A6996u : 0x3C3C3C3Cu;
    uint32_t neste_g = stationary_hold ? koord_inn.g :
                       mp_sbox_perm32(koord_inn.g ^ (uint32_t)u0_ny.u1 ^
                                      mp_rotl32((uint32_t)u0_ny.u2, 9u) ^
                                      mp_rotl32((uint32_t)u0_ny.u3, 21u) ^ salt);

    ctx->aktiv_g     = neste_g;
    out.port_verdict = will_open ? MP_PORT_OPEN : MP_PORT_HOLD;
    out.gate_open    = will_open;
    out.koord_ut     = (mp_koord_t){neste_c, neste_u, neste_g};
    out.kill_laas_ut = false;
    out.trap_laas_ut = false;
    return out;
}

#endif /* MANIFOLD_PARADOX_SLUICE_H */
