/* ============================================================================
 * nabla_cube_sluice.h
 * CELL_20A :: Exact 3D Discrete de Rham Complex & 7-Point Laplacian Sluice
 *   0-cochain (8 vertices) --grad--> 1-cochain (12 edges) --curl-->
 *   2-cochain (6 faces)    --div---> 3-cochain (1 cell)   + 7-pt Laplacian
 *
 * Exact Algebraic Identities over Z (0 float, 0 multipliers, 0 divisions):
 *   1. curl(grad(f)) == (0, 0, 0, 0, 0, 0)  for ALL f in Z^8
 *   2. div(curl(e))  == 0                   for ALL e in Z^12
 *   3. laplacian_7pt(s) = (s_nx + s_px + s_ny + s_py + s_nz + s_pz) - 6*s_0
 *      catches (-1)^(i+j+k) checkerboard sawtooth modes that blind (s_+ - s_-)!
 * ============================================================================ */

#ifndef NABLA_CUBE_SLUICE_H
#define NABLA_CUBE_SLUICE_H

#include <stdbool.h>
#include <stdint.h>

#define NB_GATE_KILL       ((uint8_t)0x00u)
#define NB_GATE_HOLD       ((uint8_t)0x3Cu)
#define NB_GATE_TRAP       ((uint8_t)0x5Au)
#define NB_GATE_OPEN       ((uint8_t)0xA5u)

#define NB_GUARD_BYTE      ((uint8_t)0xA5u)
#define NB_PRESENT_SBOX64  0x21748FE3DA09B65CULL
#define NB_WAL_GENESIS     0x811C9DC5u
#define NB_COOLDOWN_STEPS  ((uint8_t)2u)

/* Vertex index: idx(x,y,z) = (z<<2) | (y<<1) | x for x,y,z in {0,1}.
 * Edge order (12 directed +x, +y, +z edges):
 *   0..3  : ex[y=0,z=0], ex[1,0], ex[0,1], ex[1,1]
 *   4..7  : ey[x=0,z=0], ey[1,0], ey[0,1], ey[1,1]
 *   8..11 : ez[x=0,y=0], ez[1,0], ez[0,1], ez[1,1]
 * Face order (6 positive-axis oriented faces):
 *   0: cx(x=0), 1: cx(x=1), 2: cy(y=0), 3: cy(y=1), 4: cz(z=0), 5: cz(z=1) */
typedef struct {
    uint32_t s_anchor;
    uint32_t y_cand;
    uint32_t q_pass1;
    uint32_t q_pass2;

    int16_t  f_corners[8];
    int16_t  e_edges[12];
    int16_t  b_faces[6];
    int16_t  q_source;

    /* 7-point scalar stencil: [0]=center, [1]=-x, [2]=+x, [3]=-y, [4]=+y, [5]=-z, [6]=+z */
    int16_t  s_star[7];
    int32_t  lap_open_max;         /* |nabla^2 s| <= lap_open_max -> equilibrium OPEN */
    int32_t  lap_kill_max;         /* |nabla^2 s| >  lap_kill_max -> spike/sawtooth KILL */

    bool     require_exact_grad;   /* 1 => e_edges must equal grad(f_corners) (else TRAP) */
    bool     require_curl_zero;    /* 1 => curl(e_edges) must equal 0 on all 6 faces (else TRAP) */
    bool     mandate_granted;
    uint32_t action_id;
    uint32_t witness_id;

    bool     async_kill_n;
    bool     l01_kill_reset;
    bool     l01_trap_clear;
} nb_frame_in_t;

typedef struct {
    uint32_t wal_head;
    uint32_t wal_count;
    uint8_t  cooldown_cnt;
    bool     async_kill_ok;
    bool     kill_latched;
    bool     trap_latched;
    bool     q_open_reg;
    int32_t  lap_reg;
    int32_t  div_reg;
} nb_ctx_t;

typedef struct {
    uint8_t  state;
    uint8_t  hpis_vec;
    int32_t  laplacian;            /* Discrete 7-point nabla^2 s_0 */
    int32_t  div_residual;         /* div(b) - q_source */
    int32_t  curl_l1_norm;         /* Sum_{f=0..5} |curl_f(e)| */
    int32_t  grad_l1_diff;         /* Sum_{k=0..11} |e_k - (grad f)_k| */
    bool     q_open;
    bool     kill_latched;
    bool     trap_latched;
    bool     cooling_active;
    bool     wal_appended;
    uint32_t wal_head;
    uint32_t wal_count;
} nb_step_out_t;

static inline uint16_t nb_sbox4(uint16_t nib) {
    return (uint16_t)((NB_PRESENT_SBOX64 >> ((nib & 0x0Fu) << 2u)) & 0x0Fu);
}

static inline uint16_t nb_sbox16(uint16_t v) {
    return (uint16_t)(
        (nb_sbox4((uint16_t)(v >> 12u)) << 12u) |
        (nb_sbox4((uint16_t)(v >>  8u)) <<  8u) |
        (nb_sbox4((uint16_t)(v >>  4u)) <<  4u) |
         nb_sbox4(v)
    );
}

static inline uint16_t nb_rotl16(uint16_t v, unsigned int s) {
    s &= 15u;
    return (s == 0u) ? v : (uint16_t)((v << s) | (v >> (16u - s)));
}

static inline uint32_t nb_rotl32(uint32_t v, unsigned int s) {
    s &= 31u;
    return (s == 0u) ? v : ((v << s) | (v >> (32u - s)));
}

static inline uint16_t nb_feistel_f16(uint16_t half, uint16_t key) {
    uint16_t s = nb_sbox16((uint16_t)(half ^ key));
    return (uint16_t)(nb_rotl16(s, 3u) ^ nb_rotl16(s, 11u));
}

static inline uint32_t nb_nlk_involute(uint32_t state, uint32_t q_key) {
    uint16_t l  = (uint16_t)(state >> 16u);
    uint16_t r  = (uint16_t)(state & 0xFFFFu);
    uint16_t kl = (uint16_t)(q_key >> 16u);
    uint16_t kr = (uint16_t)(q_key & 0xFFFFu);
    l = (uint16_t)(l ^ nb_feistel_f16(r, kr));
    r = (uint16_t)(r ^ nb_feistel_f16(l, kl));
    l = (uint16_t)(l ^ nb_feistel_f16(r, kr));
    return ((uint32_t)l << 16u) | (uint32_t)r;
}

static inline uint32_t nb_perm32(uint32_t w) {
    uint32_t p = ((uint32_t)nb_sbox16((uint16_t)(w >> 16u)) << 16u) |
                  (uint32_t)nb_sbox16((uint16_t)(w & 0xFFFFu));
    return p ^ nb_rotl32(p, 7u) ^ nb_rotl32(p, 19u);
}

static inline uint32_t nb_wal_advance(
    uint32_t prev, uint32_t act, uint32_t wit, uint8_t st, int32_t lap, int32_t q_src
) {
    uint32_t w0 = prev ^ act ^ 0x9E3779B9u ^ ((uint32_t)lap & 0xFFFFu);
    uint32_t w1 = wit ^ (((uint32_t)st << 24u) | ((uint32_t)q_src & 0xFFFFu));
    return nb_perm32(w0) ^ nb_rotl32(nb_perm32(w1), 11u);
}

static inline int32_t nb_abs32(int32_t x) {
    return (x < 0L) ? -x : x;
}

/* 1. Discrete Gradient d_0: Z^8 -> Z^12 */
static inline void nb_grad_cube(const int16_t f[8], int32_t g[12]) {
    /* ex[y,z] = f(1,y,z) - f(0,y,z) */
    g[0]  = (int32_t)f[1] - (int32_t)f[0]; /* y=0, z=0 */
    g[1]  = (int32_t)f[3] - (int32_t)f[2]; /* y=1, z=0 */
    g[2]  = (int32_t)f[5] - (int32_t)f[4]; /* y=0, z=1 */
    g[3]  = (int32_t)f[7] - (int32_t)f[6]; /* y=1, z=1 */
    /* ey[x,z] = f(x,1,z) - f(x,0,z) */
    g[4]  = (int32_t)f[2] - (int32_t)f[0]; /* x=0, z=0 */
    g[5]  = (int32_t)f[3] - (int32_t)f[1]; /* x=1, z=0 */
    g[6]  = (int32_t)f[6] - (int32_t)f[4]; /* x=0, z=1 */
    g[7]  = (int32_t)f[7] - (int32_t)f[5]; /* x=1, z=1 */
    /* ez[x,y] = f(x,y,1) - f(x,y,0) */
    g[8]  = (int32_t)f[4] - (int32_t)f[0]; /* x=0, y=0 */
    g[9]  = (int32_t)f[5] - (int32_t)f[1]; /* x=1, y=0 */
    g[10] = (int32_t)f[6] - (int32_t)f[2]; /* x=0, y=1 */
    g[11] = (int32_t)f[7] - (int32_t)f[3]; /* x=1, y=1 */
}

/* 2. Discrete Curl d_1: Z^12 -> Z^6 (right-hand oriented on +x, +y, +z planes) */
static inline void nb_curl_cube(const int16_t e[12], int32_t c[6]) {
    /* cx(x=0) = ey[0,0] + ez[0,1] - ey[0,1] - ez[0,0] */
    c[0] = (int32_t)e[4] + (int32_t)e[10] - (int32_t)e[6] - (int32_t)e[8];
    /* cx(x=1) = ey[1,0] + ez[1,1] - ey[1,1] - ez[1,0] */
    c[1] = (int32_t)e[5] + (int32_t)e[11] - (int32_t)e[7] - (int32_t)e[9];
    /* cy(y=0) = ez[0,0] + ex[0,1] - ez[1,0] - ex[0,0] */
    c[2] = (int32_t)e[8] + (int32_t)e[2]  - (int32_t)e[9] - (int32_t)e[0];
    /* cy(y=1) = ez[0,1] + ex[1,1] - ez[1,1] - ex[1,0] */
    c[3] = (int32_t)e[10] + (int32_t)e[3] - (int32_t)e[11] - (int32_t)e[1];
    /* cz(z=0) = ex[0,0] + ey[1,0] - ex[1,0] - ey[0,0] */
    c[4] = (int32_t)e[0] + (int32_t)e[5]  - (int32_t)e[1] - (int32_t)e[4];
    /* cz(z=1) = ex[0,1] + ey[1,1] - ex[1,1] - ey[0,1] */
    c[5] = (int32_t)e[2] + (int32_t)e[7]  - (int32_t)e[3] - (int32_t)e[6];
}

/* 3. Discrete Divergence d_2: Z^6 -> Z */
static inline int32_t nb_div_cube(const int16_t b[6]) {
    return ((int32_t)b[1] - (int32_t)b[0]) +
           ((int32_t)b[3] - (int32_t)b[2]) +
           ((int32_t)b[5] - (int32_t)b[4]);
}

/* 4. Discrete 7-Point Laplacian: sum_{neighbors} s_k - 6*s_0 (shift-add 6*s_0 = 4*s_0 + 2*s_0) */
static inline int32_t nb_laplacian_7pt(const int16_t s[7]) {
    int32_t sum_nb = (int32_t)s[1] + (int32_t)s[2] +
                     (int32_t)s[3] + (int32_t)s[4] +
                     (int32_t)s[5] + (int32_t)s[6];
    int32_t s0 = (int32_t)s[0];
    int32_t six_s0 = (s0 * 4L) + (s0 * 2L);
    return sum_nb - six_s0;
}

static inline void nb_init(nb_ctx_t *ctx) {
    ctx->wal_head      = NB_WAL_GENESIS;
    ctx->wal_count     = 0u;
    ctx->cooldown_cnt  = 0u;
    ctx->async_kill_ok = true;
    ctx->kill_latched  = false;
    ctx->trap_latched  = false;
    ctx->q_open_reg    = false;
    ctx->lap_reg       = 0L;
    ctx->div_reg       = 0L;
}

static inline uint8_t nb_live_hpis_vec(const nb_ctx_t *ctx) {
    bool q    = ctx->q_open_reg && ctx->async_kill_ok;
    bool qn   = !q;
    bool kl   = ctx->kill_latched || !ctx->async_kill_ok;
    bool cool = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    return (uint8_t)(((cool ? 1u : 0u) << 3u) |
                     ((kl   ? 1u : 0u) << 2u) |
                     ((qn   ? 1u : 0u) << 1u) |
                      (q    ? 1u : 0u));
}

static inline uint8_t nb_async_kill_assert(nb_ctx_t *ctx) {
    ctx->async_kill_ok = false;
    return nb_live_hpis_vec(ctx);
}

static inline nb_step_out_t nb_step(nb_ctx_t *ctx, const nb_frame_in_t *in) {
    nb_step_out_t out;
    out.wal_appended = false;

    int32_t g[12];
    int32_t c[6];
    nb_grad_cube(in->f_corners, g);
    nb_curl_cube(in->e_edges, c);

    int32_t grad_l1 = 0L;
    for (uint8_t k = 0u; k < 12u; ++k) {
        grad_l1 += nb_abs32((int32_t)in->e_edges[k] - g[k]);
    }
    int32_t curl_l1 = 0L;
    for (uint8_t f = 0u; f < 6u; ++f) {
        curl_l1 += nb_abs32(c[f]);
    }
    int32_t div_val  = nb_div_cube(in->b_faces);
    int32_t div_res  = div_val - (int32_t)in->q_source;
    int32_t lap_val  = nb_laplacian_7pt(in->s_star);
    int32_t abs_lap  = nb_abs32(lap_val);

    out.laplacian    = lap_val;
    out.div_residual = div_res;
    out.curl_l1_norm = curl_l1;
    out.grad_l1_diff = grad_l1;

    if (!in->async_kill_n) {
        ctx->async_kill_ok = false;
        ctx->kill_latched  = true;
        ctx->q_open_reg    = false;
        ctx->cooldown_cnt  = NB_COOLDOWN_STEPS;
        out.state          = NB_GATE_KILL;
    } else {
        bool prior_kill = ctx->kill_latched || !ctx->async_kill_ok;
        if (prior_kill) {
            ctx->q_open_reg   = false;
            ctx->kill_latched = true;
            if (!ctx->async_kill_ok) {
                ctx->async_kill_ok = true;
                ctx->cooldown_cnt  = NB_COOLDOWN_STEPS;
                out.state          = NB_GATE_KILL;
            } else if (ctx->cooldown_cnt > 0u) {
                ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                out.state         = NB_GATE_KILL;
            } else if (in->l01_kill_reset && (in->witness_id != 0u)) {
                ctx->kill_latched = false;
                ctx->trap_latched = false;
                ctx->wal_head     = nb_wal_advance(ctx->wal_head, in->action_id, in->witness_id, NB_GATE_HOLD, 0L, 0L);
                ctx->wal_count   += 1u;
                out.wal_appended  = true;
                out.state         = NB_GATE_HOLD;
            } else {
                out.state         = NB_GATE_KILL;
            }
        } else {
            bool eff_trap    = (in->l01_trap_clear && (in->witness_id != 0u)) ? false : ctx->trap_latched;
            bool anchor_ok   = ((in->s_anchor & 0xFFu) == NB_GUARD_BYTE);
            bool mask_frozen = (in->q_pass1 == in->q_pass2);
            bool nlk_ok      = (nb_nlk_involute(in->y_cand, in->q_pass1) == in->s_anchor);
            bool cfg_bad     = (in->lap_open_max < 0L) || (in->lap_kill_max < in->lap_open_max);

            /* Gauss divergence breach or Laplacian spike/checkerboard => hard KILL (0x00) */
            bool any_kill = !anchor_ok || !mask_frozen || cfg_bad ||
                            (div_res != 0L) || (abs_lap > in->lap_kill_max);

            /* Non-zero curl vortex or potential mismatch or forged NLK => TRAP (0x5A) */
            bool vortex_trap = (in->require_curl_zero && (curl_l1 != 0L)) ||
                               (in->require_exact_grad && (grad_l1 != 0L));
            bool any_trap = !any_kill && (!nlk_ok || vortex_trap || eff_trap);

            /* Unsettled Laplacian curvature or missing W_ext => HOLD (0x3C) */
            bool any_hold = !any_kill && !any_trap &&
                            ((abs_lap > in->lap_open_max) || !in->mandate_granted || (in->witness_id == 0u));

            uint8_t cand_v = any_kill ? NB_GATE_KILL :
                             any_trap ? NB_GATE_TRAP :
                             any_hold ? NB_GATE_HOLD : NB_GATE_OPEN;

            if (cand_v == NB_GATE_KILL) {
                ctx->kill_latched = true;
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                ctx->cooldown_cnt = NB_COOLDOWN_STEPS;
                out.state         = NB_GATE_KILL;
            } else if (cand_v == NB_GATE_TRAP) {
                if (ctx->q_open_reg) ctx->cooldown_cnt = NB_COOLDOWN_STEPS;
                else if (ctx->cooldown_cnt > 0u) ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                ctx->trap_latched = true;
                ctx->q_open_reg   = false;
                out.state         = NB_GATE_TRAP;
            } else if (ctx->cooldown_cnt > 0u) {
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
                out.state         = NB_GATE_HOLD;
            } else if (cand_v == NB_GATE_OPEN) {
                ctx->trap_latched = false;
                ctx->q_open_reg   = true;
                ctx->wal_head     = nb_wal_advance(
                    ctx->wal_head, in->action_id, in->witness_id, NB_GATE_OPEN, lap_val, (int32_t)in->q_source
                );
                ctx->wal_count   += 1u;
                out.wal_appended  = true;
                out.state         = NB_GATE_OPEN;
            } else {
                if (ctx->q_open_reg) ctx->cooldown_cnt = NB_COOLDOWN_STEPS;
                ctx->trap_latched = eff_trap;
                ctx->q_open_reg   = false;
                out.state         = NB_GATE_HOLD;
            }
        }
    }

    out.q_open         = ctx->q_open_reg && ctx->async_kill_ok;
    out.kill_latched   = ctx->kill_latched || !ctx->async_kill_ok;
    out.trap_latched   = ctx->trap_latched;
    out.cooling_active = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    out.hpis_vec       = nb_live_hpis_vec(ctx);
    out.wal_head       = ctx->wal_head;
    out.wal_count      = ctx->wal_count;
    return out;
}

#endif /* NABLA_CUBE_SLUICE_H */
