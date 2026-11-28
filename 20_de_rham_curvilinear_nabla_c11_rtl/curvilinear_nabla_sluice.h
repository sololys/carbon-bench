/* ============================================================================
 * curvilinear_nabla_sluice.h
 * CELL_20B :: Coordinate-Free 3D de Rham Complex + Exact Integer Hodge Weights
 *               Across Cartesian (x,y,z), Cylindrical (s,phi,z) & Spherical (r,theta,phi)
 *
 * Core Geometric Hinge ("Same operators, different coordinates"):
 *   1. Topology is coordinate-free:
 *        Gradient (d_0: Z^8 -> Z^12), Curl (d_1: Z^12 -> Z^6), and
 *        Divergence (d_2: Z^6 -> Z) use IDENTICAL integer +/- across
 *        Cartesian, Cylindrical, and Spherical cells, preserving
 *        curl(grad(f)) == 0 and div(curl(e)) == 0 identically!
 *   2. Scale factors (h_1, h_2, h_3) live ONLY in non-negative integer Hodge
 *      conductance weights W[0..5] in Weighted Laplacian:
 *        Delta_W(s_0) = sum_{m=0..5} W[m] * (s[m+1] - s_0) + q_lap_bias
 *      - Cartesian:   W = [1, 1, 1, 1, 1, 1]
 *      - Cylindrical: W_s- = 0 at z-axis (s=0), eliminating 1/s blow-up!
 *      - Spherical:   W_r- = r*(r-1), W_r+ = r*(r+1) gives EXACT integer
 *                     Coulomb equilibrium Delta_W(K/r) == 0 for ALL r >= 2,
 *                     and W_r- = 0 / W_theta- = 0 at r=0 & theta=0 poles!
 *   3. Singularity Ghost Guard:
 *      At collapsed coordinate edges/faces (s=0 axis, r=0 nucleus, theta=0 pole),
 *      physical arc length / area is 0, so non-zero circulation/flux/weight on
 *      a pinched boundary is rejected fail-closed as KILL (0x00).
 * ============================================================================ */

#ifndef CURVILINEAR_NABLA_SLUICE_H
#define CURVILINEAR_NABLA_SLUICE_H

#include <stdbool.h>
#include <stdint.h>

#define CN_GATE_KILL       ((uint8_t)0x00u)
#define CN_GATE_HOLD       ((uint8_t)0x3Cu)
#define CN_GATE_TRAP       ((uint8_t)0x5Au)
#define CN_GATE_OPEN       ((uint8_t)0xA5u)

#define CN_COORD_CARTESIAN   ((uint8_t)0u)
#define CN_COORD_CYLINDRICAL ((uint8_t)1u)
#define CN_COORD_SPHERICAL   ((uint8_t)2u)

#define CN_GUARD_BYTE      ((uint8_t)0xA5u)
#define CN_PRESENT_SBOX64  0x21748FE3DA09B65CULL
#define CN_WAL_GENESIS     0x811C9DC5u
#define CN_COOLDOWN_STEPS  ((uint8_t)2u)

/* Coordinate mapping onto canonical cell (u1, u2, u3):
 *   Cartesian   : u1 = x, u2 = y,     u3 = z
 *   Cylindrical : u1 = s, u2 = phi,   u3 = z
 *   Spherical   : u1 = r, u2 = theta, u3 = phi
 *
 * Edges:
 *   0..3  : eu1[u2,u3]
 *   4..7  : eu2[u1=0,u3=0], eu2[1,0], eu2[0,1], eu2[1,1]
 *   8..11 : eu3[u1=0,u2=0], eu3[1,0], eu3[0,1], eu3[1,1]
 * Faces & Hodge weights W[0..5]:
 *   0: -u1, 1: +u1, 2: -u2, 3: +u2, 4: -u3, 5: +u3 */
typedef struct {
    uint32_t s_anchor;
    uint32_t y_cand;
    uint32_t q_pass1;
    uint32_t q_pass2;

    uint8_t  coord_sys;            /* 0=Cart, 1=Cyl, 2=Sph */
    bool     at_radial_origin;     /* u1_in == 0 (s=0 axis in Cyl, r=0 nucleus in Sph) */
    bool     at_north_pole;        /* u2_in == 0 (theta=0 North Pole in Sph) */

    int16_t  f_corners[8];
    int16_t  e_edges[12];
    int16_t  b_faces[6];
    int16_t  q_source;

    int16_t  s_star[7];            /* [0]=center, [1]=-u1, [2]=+u1, [3]=-u2, [4]=+u2, [5]=-u3, [6]=+u3 */
    uint8_t  hodge_w[6];           /* Non-negative integer conductance weights W[0..5] */
    int32_t  lap_source;           /* Expected weighted Laplacian source (0 for vacuum harmonic) */
    int32_t  lap_open_max;
    int32_t  lap_kill_max;

    bool     require_exact_grad;
    bool     require_curl_zero;
    bool     mandate_granted;
    uint32_t action_id;
    uint32_t witness_id;

    bool     async_kill_n;
    bool     l01_kill_reset;
    bool     l01_trap_clear;
} cn_frame_in_t;

typedef struct {
    uint32_t wal_head;
    uint32_t wal_count;
    uint8_t  cooldown_cnt;
    bool     async_kill_ok;
    bool     kill_latched;
    bool     trap_latched;
    bool     q_open_reg;
} cn_ctx_t;

typedef struct {
    uint8_t  state;
    uint8_t  hpis_vec;
    int32_t  lap_residual;         /* Delta_W(s_0) - lap_source */
    int32_t  div_residual;         /* div(b) - q_source */
    bool     singularity_fault;    /* Non-zero phantom on pinched s=0 / r=0 / theta=0 */
    bool     vortex_detected;
    bool     q_open;
    bool     kill_latched;
    bool     trap_latched;
    bool     cooling_active;
    bool     wal_appended;
    uint32_t wal_head;
    uint32_t wal_count;
} cn_step_out_t;

static inline uint16_t cn_sbox4(uint16_t nib) {
    return (uint16_t)((CN_PRESENT_SBOX64 >> ((nib & 0x0Fu) << 2u)) & 0x0Fu);
}

static inline uint16_t cn_sbox16(uint16_t v) {
    return (uint16_t)(
        (cn_sbox4((uint16_t)(v >> 12u)) << 12u) |
        (cn_sbox4((uint16_t)(v >>  8u)) <<  8u) |
        (cn_sbox4((uint16_t)(v >>  4u)) <<  4u) |
         cn_sbox4(v)
    );
}

static inline uint16_t cn_rotl16(uint16_t v, unsigned int s) {
    s &= 15u;
    return (s == 0u) ? v : (uint16_t)((v << s) | (v >> (16u - s)));
}

static inline uint32_t cn_rotl32(uint32_t v, unsigned int s) {
    s &= 31u;
    return (s == 0u) ? v : ((v << s) | (v >> (32u - s)));
}

static inline uint16_t cn_feistel_f16(uint16_t half, uint16_t key) {
    uint16_t s = cn_sbox16((uint16_t)(half ^ key));
    return (uint16_t)(cn_rotl16(s, 3u) ^ cn_rotl16(s, 11u));
}

static inline uint32_t cn_nlk_involute(uint32_t state, uint32_t q_key) {
    uint16_t l = (uint16_t)(state >> 16u), r = (uint16_t)(state & 0xFFFFu);
    uint16_t kl = (uint16_t)(q_key >> 16u), kr = (uint16_t)(q_key & 0xFFFFu);
    l = (uint16_t)(l ^ cn_feistel_f16(r, kr));
    r = (uint16_t)(r ^ cn_feistel_f16(l, kl));
    l = (uint16_t)(l ^ cn_feistel_f16(r, kr));
    return ((uint32_t)l << 16u) | (uint32_t)r;
}

static inline uint32_t cn_perm32(uint32_t w) {
    uint32_t p = ((uint32_t)cn_sbox16((uint16_t)(w >> 16u)) << 16u) |
                  (uint32_t)cn_sbox16((uint16_t)(w & 0xFFFFu));
    return p ^ cn_rotl32(p, 7u) ^ cn_rotl32(p, 19u);
}

static inline uint32_t cn_wal_advance(
    uint32_t prev, uint32_t act, uint32_t wit, uint8_t st, uint8_t csys, int32_t lap_r, int32_t q_src
) {
    uint32_t w0 = prev ^ act ^ 0x9E3779B9u ^ (((uint32_t)csys << 16u) | ((uint32_t)lap_r & 0xFFFFu));
    uint32_t w1 = wit ^ (((uint32_t)st << 24u) | ((uint32_t)q_src & 0xFFFFu));
    return cn_perm32(w0) ^ cn_rotl32(cn_perm32(w1), 11u);
}

static inline int32_t cn_abs32(int32_t x) {
    return (x < 0L) ? -x : x;
}

static inline void cn_grad_cell(const int16_t f[8], int32_t g[12]) {
    g[0]  = (int32_t)f[1] - (int32_t)f[0];
    g[1]  = (int32_t)f[3] - (int32_t)f[2];
    g[2]  = (int32_t)f[5] - (int32_t)f[4];
    g[3]  = (int32_t)f[7] - (int32_t)f[6];
    g[4]  = (int32_t)f[2] - (int32_t)f[0];
    g[5]  = (int32_t)f[3] - (int32_t)f[1];
    g[6]  = (int32_t)f[6] - (int32_t)f[4];
    g[7]  = (int32_t)f[7] - (int32_t)f[5];
    g[8]  = (int32_t)f[4] - (int32_t)f[0];
    g[9]  = (int32_t)f[5] - (int32_t)f[1];
    g[10] = (int32_t)f[6] - (int32_t)f[2];
    g[11] = (int32_t)f[7] - (int32_t)f[3];
}

static inline void cn_curl_cell(const int16_t e[12], int32_t c[6]) {
    c[0] = (int32_t)e[4]  + (int32_t)e[10] - (int32_t)e[6]  - (int32_t)e[8];
    c[1] = (int32_t)e[5]  + (int32_t)e[11] - (int32_t)e[7]  - (int32_t)e[9];
    c[2] = (int32_t)e[8]  + (int32_t)e[2]  - (int32_t)e[9]  - (int32_t)e[0];
    c[3] = (int32_t)e[10] + (int32_t)e[3]  - (int32_t)e[11] - (int32_t)e[1];
    c[4] = (int32_t)e[0]  + (int32_t)e[5]  - (int32_t)e[1]  - (int32_t)e[4];
    c[5] = (int32_t)e[2]  + (int32_t)e[7]  - (int32_t)e[3]  - (int32_t)e[6];
}

static inline int32_t cn_div_cell(const int16_t b[6]) {
    return ((int32_t)b[1] - (int32_t)b[0]) +
           ((int32_t)b[3] - (int32_t)b[2]) +
           ((int32_t)b[5] - (int32_t)b[4]);
}

static inline int32_t cn_hodge_laplacian(const int16_t s[7], const uint8_t w[6]) {
    int32_t s0  = (int32_t)s[0];
    int32_t acc = 0L;
    for (uint8_t m = 0u; m < 6u; ++m) {
        acc += (int32_t)w[m] * ((int32_t)s[m + 1u] - s0);
    }
    return acc;
}

static inline bool cn_singularity_fault_check(const cn_frame_in_t *in) {
    if (in->coord_sys > CN_COORD_SPHERICAL) {
        return true;
    }
    if (in->coord_sys == CN_COORD_CARTESIAN) {
        return in->at_radial_origin || in->at_north_pole;
    }
    if (in->coord_sys == CN_COORD_CYLINDRICAL) {
        if (in->at_north_pole) return true;
        if (in->at_radial_origin) {
            /* At s = 0 (z-axis): azimuthal arc length s*dphi == 0 on u1=0 (e[4], e[6]),
             * inner radial face area b[0] == 0, and inner weight w[0] == 0! */
            if (in->e_edges[4] != 0 || in->e_edges[6] != 0 ||
                in->b_faces[0] != 0 || in->hodge_w[0] != 0u) {
                return true;
            }
        }
        return false;
    }
    /* CN_COORD_SPHERICAL: (r, theta, phi) */
    if (in->at_radial_origin) {
        /* At r = 0 (nucleus): all transverse edges on u1=0 (e[4], e[6], e[8], e[10]),
         * inner sphere face b[0], and w[0] must vanish! */
        if (in->e_edges[4] != 0 || in->e_edges[6] != 0 ||
            in->e_edges[8] != 0 || in->e_edges[10] != 0 ||
            in->b_faces[0] != 0 || in->hodge_w[0] != 0u) {
            return true;
        }
    }
    if (in->at_north_pole) {
        /* At theta = 0 (North Pole): azimuthal ring sin(0)==0 on u2=0 (e[8], e[9]),
         * north cap face b[2], and w[2] must vanish! */
        if (in->e_edges[8] != 0 || in->e_edges[9] != 0 ||
            in->b_faces[2] != 0 || in->hodge_w[2] != 0u) {
            return true;
        }
    }
    return false;
}

static inline void cn_init(cn_ctx_t *ctx) {
    ctx->wal_head      = CN_WAL_GENESIS;
    ctx->wal_count     = 0u;
    ctx->cooldown_cnt  = 0u;
    ctx->async_kill_ok = true;
    ctx->kill_latched  = false;
    ctx->trap_latched  = false;
    ctx->q_open_reg    = false;
}

static inline uint8_t cn_live_hpis_vec(const cn_ctx_t *ctx) {
    bool q    = ctx->q_open_reg && ctx->async_kill_ok;
    bool qn   = !q;
    bool kl   = ctx->kill_latched || !ctx->async_kill_ok;
    bool cool = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    return (uint8_t)(((cool ? 1u : 0u) << 3u) |
                     ((kl   ? 1u : 0u) << 2u) |
                     ((qn   ? 1u : 0u) << 1u) |
                      (q    ? 1u : 0u));
}

static inline uint8_t cn_async_kill_assert(cn_ctx_t *ctx) {
    ctx->async_kill_ok = false;
    return cn_live_hpis_vec(ctx);
}

static inline cn_step_out_t cn_step(cn_ctx_t *ctx, const cn_frame_in_t *in) {
    cn_step_out_t out;
    out.wal_appended = false;

    int32_t g[12], c[6];
    cn_grad_cell(in->f_corners, g);
    cn_curl_cell(in->e_edges, c);

    bool grad_nz = false;
    for (uint8_t k = 0u; k < 12u; ++k) {
        if ((int32_t)in->e_edges[k] != g[k]) grad_nz = true;
    }
    bool curl_nz = false;
    for (uint8_t m = 0u; m < 6u; ++m) {
        if (c[m] != 0L) curl_nz = true;
    }

    int32_t div_res  = cn_div_cell(in->b_faces) - (int32_t)in->q_source;
    int32_t lap_res  = cn_hodge_laplacian(in->s_star, in->hodge_w) - in->lap_source;
    int32_t abs_lap  = cn_abs32(lap_res);
    bool    sing_flt = cn_singularity_fault_check(in);
    bool    vortex   = (in->require_curl_zero && curl_nz) || (in->require_exact_grad && grad_nz);

    out.lap_residual      = lap_res;
    out.div_residual      = div_res;
    out.singularity_fault = sing_flt;
    out.vortex_detected   = vortex;

    if (!in->async_kill_n) {
        ctx->async_kill_ok = false;
        ctx->kill_latched  = true;
        ctx->q_open_reg    = false;
        ctx->cooldown_cnt  = CN_COOLDOWN_STEPS;
        out.state          = CN_GATE_KILL;
    } else if (ctx->kill_latched || !ctx->async_kill_ok) {
        ctx->q_open_reg   = false;
        ctx->kill_latched = true;
        if (!ctx->async_kill_ok) {
            ctx->async_kill_ok = true;
            ctx->cooldown_cnt  = CN_COOLDOWN_STEPS;
            out.state          = CN_GATE_KILL;
        } else if (ctx->cooldown_cnt > 0u) {
            ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
            out.state         = CN_GATE_KILL;
        } else if (in->l01_kill_reset && (in->witness_id != 0u)) {
            ctx->kill_latched = false;
            ctx->trap_latched = false;
            ctx->wal_head     = cn_wal_advance(ctx->wal_head, in->action_id, in->witness_id, CN_GATE_HOLD, in->coord_sys, 0L, 0L);
            ctx->wal_count   += 1u;
            out.wal_appended  = true;
            out.state         = CN_GATE_HOLD;
        } else {
            out.state         = CN_GATE_KILL;
        }
    } else {
        bool eff_trap    = (in->l01_trap_clear && (in->witness_id != 0u)) ? false : ctx->trap_latched;
        bool anchor_ok   = ((in->s_anchor & 0xFFu) == CN_GUARD_BYTE);
        bool mask_frozen = (in->q_pass1 == in->q_pass2);
        bool nlk_ok      = (cn_nlk_involute(in->y_cand, in->q_pass1) == in->s_anchor);
        bool cfg_bad     = (in->lap_open_max < 0L) || (in->lap_kill_max < in->lap_open_max);

        bool any_kill = !anchor_ok || !mask_frozen || cfg_bad || sing_flt ||
                        (div_res != 0L) || (abs_lap > in->lap_kill_max);
        bool any_trap = !any_kill && (!nlk_ok || vortex || eff_trap);
        bool any_hold = !any_kill && !any_trap &&
                        ((abs_lap > in->lap_open_max) || !in->mandate_granted || (in->witness_id == 0u));

        uint8_t cand_v = any_kill ? CN_GATE_KILL :
                         any_trap ? CN_GATE_TRAP :
                         any_hold ? CN_GATE_HOLD : CN_GATE_OPEN;

        if (cand_v == CN_GATE_KILL) {
            ctx->kill_latched = true;
            ctx->trap_latched = eff_trap;
            ctx->q_open_reg   = false;
            ctx->cooldown_cnt = CN_COOLDOWN_STEPS;
            out.state         = CN_GATE_KILL;
        } else if (cand_v == CN_GATE_TRAP) {
            if (ctx->q_open_reg) ctx->cooldown_cnt = CN_COOLDOWN_STEPS;
            else if (ctx->cooldown_cnt > 0u) ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
            ctx->trap_latched = true;
            ctx->q_open_reg   = false;
            out.state         = CN_GATE_TRAP;
        } else if (ctx->cooldown_cnt > 0u) {
            ctx->trap_latched = eff_trap;
            ctx->q_open_reg   = false;
            ctx->cooldown_cnt = (uint8_t)(ctx->cooldown_cnt - 1u);
            out.state         = CN_GATE_HOLD;
        } else if (cand_v == CN_GATE_OPEN) {
            ctx->trap_latched = false;
            ctx->q_open_reg   = true;
            ctx->wal_head     = cn_wal_advance(
                ctx->wal_head, in->action_id, in->witness_id, CN_GATE_OPEN, in->coord_sys, lap_res, (int32_t)in->q_source
            );
            ctx->wal_count   += 1u;
            out.wal_appended  = true;
            out.state         = CN_GATE_OPEN;
        } else {
            if (ctx->q_open_reg) ctx->cooldown_cnt = CN_COOLDOWN_STEPS;
            ctx->trap_latched = eff_trap;
            ctx->q_open_reg   = false;
            out.state         = CN_GATE_HOLD;
        }
    }

    out.q_open         = ctx->q_open_reg && ctx->async_kill_ok;
    out.kill_latched   = ctx->kill_latched || !ctx->async_kill_ok;
    out.trap_latched   = ctx->trap_latched;
    out.cooling_active = (ctx->cooldown_cnt > 0u) || !ctx->async_kill_ok;
    out.hpis_vec       = cn_live_hpis_vec(ctx);
    out.wal_head       = ctx->wal_head;
    out.wal_count      = ctx->wal_count;
    return out;
}

#endif /* CURVILINEAR_NABLA_SLUICE_H */
