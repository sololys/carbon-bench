/* ============================================================================
 * moreau_nash_mirror_sluice.h
 * Zero-Float, Zero-DSP Moreau-Nash Fixed-Point & Palindromic Phase-Mirror Gate
 *
 * Enforces:
 *   1. Distance-4 port quartet {HOLD=0x3C, OPEN=0xA5, TRAP=0x5A, KILL=0x00}.
 *   2. Exact 64-bit Moreau box projection Pi_K(x + F) with zero int32 wraparound,
 *      distinguishing:
 *        - True Moreau-Nash equilibrium: Pi_K(x + F) == x (-F in N_K(x)) -> OPEN
 *          (when w_ext_ok == 1) or HOLD (when w_ext_ok == 0).
 *        - Admissible interior step: x + F in K, Pi_K(x + F) != x -> HOLD.
 *        - Uncompensated wall overshoot: x + F not in K, Pi_K(x + F) != x -> TRAP.
 *   3. Zero-DSP 32-bit palindromic ARX involution H_k = G1 o G2 o G1 (H_k^2 = I)
 *      bound to all 32 bits of Tag32(x, F, k) (preserving 0xA5 in [7:0]).
 *   4. Sticky kill_laas (requires Level-01 reset) & latched trap_laas (no free
 *      return valve without explicit trap_clear_l01) + monotonic cycle counter.
 * ============================================================================ */

#ifndef MOREAU_NASH_MIRROR_SLUICE_H
#define MOREAU_NASH_MIRROR_SLUICE_H

#include <limits.h>
#include <stdbool.h>
#include <stdint.h>

#define MN_PORT_HOLD   0x3Cu
#define MN_PORT_OPEN   0xA5u
#define MN_PORT_TRAP   0x5Au
#define MN_PORT_KILL   0x00u
#define MN_VAKT_ANKER  0xA5u

typedef struct {
    int32_t x;
    int32_t y;
    int32_t z;
} mn_vec3_i32_t;

typedef struct {
    mn_vec3_i32_t min_boks;
    mn_vec3_i32_t max_boks;
    uint32_t      grunn_nokkel;
    uint32_t      klokke_syklus;
    bool          kill_laas;
    bool          trap_laas;
} mn_sluse_ctx_t;

typedef struct {
    uint8_t       port_verdict; /* {0x3C, 0xA5, 0x5A, 0x00} */
    bool          gate_open;    /* 1 iff PORT_OPEN (0xA5) */
    mn_vec3_i32_t x_ut;
    uint32_t      ny_syklus;
    bool          kill_laas_ut;
    bool          trap_laas_ut;
} mn_eval_out_t;

static inline uint16_t mn_rotl16(uint16_t v, unsigned int s) {
    s &= 15u;
    return (s == 0u) ? v : (uint16_t)((v << s) | (v >> (16u - s)));
}

static inline uint32_t mn_rotl32(uint32_t v, unsigned int s) {
    s &= 31u;
    return (s == 0u) ? v : ((v << s) | (v >> (32u - s)));
}

/* Zero-DSP constant-time 4x4 nonlinear S-box (PRESENT bijection, 0 fixed points) */
static inline uint16_t mn_sbox4(uint16_t n) {
    return (uint16_t)((0x21748FE3DA09B65CULL >> ((n & 0xFu) << 2u)) & 0xFu);
}

/* Zero-DSP 16-bit SPN round function (1 SB_LUT4 S-box level + wire-rotation P-layer) */
static inline uint16_t mn_runde_f16(uint16_t halvdel, uint16_t nokkel) {
    uint16_t x = (uint16_t)(halvdel ^ nokkel);
    uint16_t s = (uint16_t)(mn_sbox4(x) |
                            (mn_sbox4((uint16_t)(x >> 4u))  << 4u) |
                            (mn_sbox4((uint16_t)(x >> 8u))  << 8u) |
                            (mn_sbox4((uint16_t)(x >> 12u)) << 12u));
    return (uint16_t)(s ^ mn_rotl16(s, 5u) ^ mn_rotl16(s, 11u));
}

/* Palindromic 3-round coupled involution H_k = G1 o G2 o G1 -> H_k(H_k(u)) == u */
static inline uint32_t mn_koblet_involutt32(uint32_t tilstand, uint32_t nokkel) {
    uint16_t v  = (uint16_t)(tilstand >> 16u);
    uint16_t h  = (uint16_t)(tilstand & 0xFFFFu);
    uint16_t kv = (uint16_t)(nokkel >> 16u);
    uint16_t kh = (uint16_t)(nokkel & 0xFFFFu);

    v = (uint16_t)(v ^ mn_runde_f16(h, kh));
    h = (uint16_t)(h ^ mn_runde_f16(v, kv));
    v = (uint16_t)(v ^ mn_runde_f16(h, kh));

    return ((uint32_t)v << 16u) | (uint32_t)h;
}

/* Zero-DSP 32-bit bijective wire-rotation cycle key schedule */
static inline uint32_t mn_syklus_nokkel32(uint32_t grunn, uint32_t syklus) {
    uint32_t r7  = mn_rotl32(syklus, 7u);
    uint32_t r19 = mn_rotl32(syklus, 19u);
    uint32_t mix = syklus ^ 0x517CC1B7u ^ r7 ^ r19 ^ (syklus >> 3u);
    return grunn ^ mix;
}

/* 32-bit state-force-cycle tag keeping VAKT_ANKER (0xA5) in [7:0] */
static inline uint32_t mn_fold_tag32(mn_vec3_i32_t x, mn_vec3_i32_t f, uint32_t syklus) {
    uint32_t ux = (uint32_t)x.x, uy = (uint32_t)x.y, uz = (uint32_t)x.z;
    uint32_t fx = (uint32_t)f.x, fy = (uint32_t)f.y, fz = (uint32_t)f.z;
    uint32_t a  = ux ^ mn_rotl32(uy, 11u) ^ mn_rotl32(uz, 23u);
    uint32_t b  = fx ^ mn_rotl32(fy, 7u)  ^ mn_rotl32(fz, 17u) ^ syklus;
    uint16_t ah = (uint16_t)((uint16_t)(a >> 16u) + 0x811Cu);
    uint16_t al = (uint16_t)((uint16_t)(a & 0xFFFFu) + 0x9DC5u);
    uint32_t ac = ((uint32_t)ah << 16u) | (uint32_t)al;
    uint32_t m  = ac ^ b ^ mn_rotl32(a ^ b, 5u);
    return (m & 0xFFFFFF00u) | MN_VAKT_ANKER;
}

static inline uint32_t mn_mint_ticket32(
    uint32_t grunn_nokkel,
    uint32_t syklus,
    mn_vec3_i32_t x,
    mn_vec3_i32_t f
) {
    uint32_t k   = mn_syklus_nokkel32(grunn_nokkel, syklus);
    uint32_t tag = mn_fold_tag32(x, f, syklus);
    return mn_koblet_involutt32(tag, k);
}

static inline int32_t mn_clamp64_to_i32(int64_t val, int32_t lo, int32_t hi) {
    if (val < (int64_t)lo) return lo;
    if (val > (int64_t)hi) return hi;
    return (int32_t)val;
}

static inline bool mn_in_box(mn_vec3_i32_t v, mn_vec3_i32_t lo, mn_vec3_i32_t hi) {
    return (v.x >= lo.x && v.x <= hi.x) &&
           (v.y >= lo.y && v.y <= hi.y) &&
           (v.z >= lo.z && v.z <= hi.z);
}

/* 1-cycle combinatorial evaluator + synchronous context update */
static inline mn_eval_out_t mn_eval_nash_speil_step(
    mn_sluse_ctx_t *ctx,
    bool l01_kill_reset,
    bool l01_trap_clear,
    mn_vec3_i32_t x_naa,
    mn_vec3_i32_t kraft_F,
    uint32_t speil_kandidat,
    uint32_t pakke_syklus,
    bool speil_puls_ok,
    bool w_ext_ok
) {
    mn_eval_out_t out;
    const mn_vec3_i32_t zero_v = {0, 0, 0};
    bool box_valid = (ctx->min_boks.x <= ctx->max_boks.x) &&
                     (ctx->min_boks.y <= ctx->max_boks.y) &&
                     (ctx->min_boks.z <= ctx->max_boks.z);

    /* Explicit Level-01 recovery stroke before normal evaluation */
    if (l01_kill_reset && box_valid && mn_in_box(x_naa, ctx->min_boks, ctx->max_boks) &&
        ctx->klokke_syklus != 0xFFFFFFFFu) {
        ctx->kill_laas     = false;
        ctx->trap_laas     = false;
        ctx->klokke_syklus = ctx->klokke_syklus + 1u;
        out.port_verdict   = MN_PORT_HOLD;
        out.gate_open      = false;
        out.x_ut           = x_naa;
        out.ny_syklus      = ctx->klokke_syklus;
        out.kill_laas_ut   = false;
        out.trap_laas_ut   = false;
        return out;
    }

    if (l01_trap_clear && (!ctx->kill_laas) && box_valid &&
        mn_in_box(x_naa, ctx->min_boks, ctx->max_boks) &&
        ctx->klokke_syklus != 0xFFFFFFFFu) {
        ctx->trap_laas     = false;
        ctx->klokke_syklus = ctx->klokke_syklus + 1u;
        out.port_verdict   = MN_PORT_HOLD;
        out.gate_open      = false;
        out.x_ut           = x_naa;
        out.ny_syklus      = ctx->klokke_syklus;
        out.kill_laas_ut   = false;
        out.trap_laas_ut   = false;
        return out;
    }

    /* 0. Sticky KILL latch */
    if (ctx->kill_laas) {
        out.port_verdict = MN_PORT_KILL;
        out.gate_open    = false;
        out.x_ut         = zero_v;
        out.ny_syklus    = ctx->klokke_syklus;
        out.kill_laas_ut = true;
        out.trap_laas_ut = ctx->trap_laas;
        return out;
    }

    /* 1. Protocol, clock, cycle-ceiling, box-validity & state-in-K checks -> KILL */
    if ((!speil_puls_ok) ||
        (pakke_syklus != ctx->klokke_syklus) ||
        (ctx->klokke_syklus == 0xFFFFFFFFu) ||
        (!box_valid) ||
        (!mn_in_box(x_naa, ctx->min_boks, ctx->max_boks))) {
        ctx->kill_laas   = true;
        ctx->trap_laas   = false;
        out.port_verdict = MN_PORT_KILL;
        out.gate_open    = false;
        out.x_ut         = zero_v;
        out.ny_syklus    = ctx->klokke_syklus;
        out.kill_laas_ut = true;
        out.trap_laas_ut = false;
        return out;
    }

    /* 2. Latched TRAP quarantine (no free return valve; advances monotonic clock) */
    if (ctx->trap_laas) {
        ctx->klokke_syklus = ctx->klokke_syklus + 1u;
        out.port_verdict   = MN_PORT_TRAP;
        out.gate_open      = false;
        out.x_ut           = x_naa;
        out.ny_syklus      = ctx->klokke_syklus;
        out.kill_laas_ut   = false;
        out.trap_laas_ut   = true;
        return out;
    }

    /* 3. Full 32-bit state-force-cycle phase-mirror verification */
    uint32_t aktiv_k  = mn_syklus_nokkel32(ctx->grunn_nokkel, ctx->klokke_syklus);
    uint32_t retur    = mn_koblet_involutt32(speil_kandidat, aktiv_k);
    uint32_t expected = mn_fold_tag32(x_naa, kraft_F, ctx->klokke_syklus);

    if (retur != expected) {
        ctx->trap_laas     = true;
        ctx->klokke_syklus = ctx->klokke_syklus + 1u;
        out.port_verdict   = MN_PORT_TRAP;
        out.gate_open      = false;
        out.x_ut           = x_naa;
        out.ny_syklus      = ctx->klokke_syklus;
        out.kill_laas_ut   = false;
        out.trap_laas_ut   = true;
        return out;
    }

    /* 4. Overflow-free 64-bit Moreau projection Pi_K(x + F) & Nash normal cone */
    int64_t cx = (int64_t)x_naa.x + (int64_t)kraft_F.x;
    int64_t cy = (int64_t)x_naa.y + (int64_t)kraft_F.y;
    int64_t cz = (int64_t)x_naa.z + (int64_t)kraft_F.z;

    mn_vec3_i32_t x_proj = {
        mn_clamp64_to_i32(cx, ctx->min_boks.x, ctx->max_boks.x),
        mn_clamp64_to_i32(cy, ctx->min_boks.y, ctx->max_boks.y),
        mn_clamp64_to_i32(cz, ctx->min_boks.z, ctx->max_boks.z)
    };

    bool nash_eq = (x_proj.x == x_naa.x) && (x_proj.y == x_naa.y) && (x_proj.z == x_naa.z);
    bool clip_ok = (cx == (int64_t)x_proj.x) && (cy == (int64_t)x_proj.y) && (cz == (int64_t)x_proj.z);

    ctx->klokke_syklus = ctx->klokke_syklus + 1u;
    out.ny_syklus      = ctx->klokke_syklus;
    out.kill_laas_ut   = false;

    if (nash_eq) {
        /* True Moreau-Nash fixed point: Pi_K(x + F) == x (-F in N_K(x)) */
        out.x_ut         = x_proj;
        out.trap_laas_ut = false;
        if (w_ext_ok) {
            out.port_verdict = MN_PORT_OPEN;
            out.gate_open    = true;
        } else {
            out.port_verdict = MN_PORT_HOLD;
            out.gate_open    = false;
        }
        return out;
    }

    if (clip_ok) {
        /* Admissible interior trajectory step x + F in K toward equilibrium -> HOLD */
        out.port_verdict = MN_PORT_HOLD;
        out.gate_open    = false;
        out.x_ut         = x_proj;
        out.trap_laas_ut = false;
        return out;
    }

    /* Uncompensated overshoot across boundary dK -> latched TRAP */
    ctx->trap_laas   = true;
    out.port_verdict = MN_PORT_TRAP;
    out.gate_open    = false;
    out.x_ut         = x_naa;
    out.trap_laas_ut = true;
    return out;
}

#endif /* MOREAU_NASH_MIRROR_SLUICE_H */
