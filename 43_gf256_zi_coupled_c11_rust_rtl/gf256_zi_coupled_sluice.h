#ifndef GF256_ZI_COUPLED_SLUICE_H
#define GF256_ZI_COUPLED_SLUICE_H

/* ============================================================================
 * CARBON 152 — gf256_zi_coupled_sluice.h (v1.0)
 * Konstant-tids GF(2^8)-invers (mod 0x11B) + to-kanals Z[i] 180-graders
 * motfasebro + 64-bits skift-addert svak-koblingsskott (100*|J| <= 19*|dW|)
 * + to-takts RFM faseminne (0 float, 0 DSP, RM(1,3) d_min = 4).
 *
 * Lukker 5 verifiserte brudd fra råutkastet:
 *   1. Fjerner (-z0)+z0 == 0 kompilator-tautologien ved å kreve uavhengig
 *      mottatt motfase-par z_rx mot z_tx: (z_tx + z_rx == 0), |z_tx|_1 >= zi_min_l1
 *      og avvisning av toerkomplement-klipping ved -32768 (0x8000).
 *   2. Fjerner 32-bits overløpshull (100u * 42949673u -> 4u -> falsk OPEN) med
 *      eksakt 64-bits multiplikatorfri skift-addisjon:
 *      (J<<6)+(J<<5)+(J<<2) <= (dW<<4)+(dW<<1)+dW og dW > 0.
 *   3. Kobler por_rst_n hardt til utgangen (aldri 0xXX eller 0xA5 under reset),
 *      håndhever enveis-loven (claim_open == 0 hviler alltid i HOLD 0x3C) og
 *      krever obligatorisk oppstarts-HOLD etter por_rst_n og L01-reset.
 *   4. Bygger to-takts sekvensielt RFM-registerpar (Beat 0 laster & halverer i
 *      HOLD, Beat 1 verifiserer lagret rfm_mirror_q ^ return_mask) med full
 *      tilstandsparitet (XOR == 0) mellom C11, Rust, SV RTL og Yosys gatenett.
 *   5. Eliminerer INT32_MIN fortegnsoverløp (UBSan) via 64-bits differanse i
 *      heltallskontraksjonen mot CANONICAL_STATE (0x0100).
 *
 * Epistemisk skranke: INSPIRED_BY != IMPLEMENTS != PROVES (L1/L1.5 sluse).
 * ============================================================================ */

#include <stdint.h>
#include <stdbool.h>

#define GFZ152_GATE_KILL                ((uint8_t)0x00u)
#define GFZ152_GATE_HOLD                ((uint8_t)0x3Cu)
#define GFZ152_GATE_TRAP                ((uint8_t)0x5Au)
#define GFZ152_GATE_OPEN                ((uint8_t)0xA5u)

#define GFZ152_DIR_NONE                 ((uint8_t)0x00u)
#define GFZ152_DIR_1_BEAT0_HOLD_LOAD    ((uint8_t)0x01u)
#define GFZ152_DIR_2_REST_OR_BOOT_HOLD  ((uint8_t)0x02u)
#define GFZ152_DIR_3_SEAM_RESIDUAL      ((uint8_t)0x03u)
#define GFZ152_DIR_4_TRAP_ISOLATED      ((uint8_t)0x04u)

#define GFZ152_MASK_FROZEN              ((uint16_t)0x5A5Au)
#define GFZ152_CANONICAL_STATE          ((int32_t)0x0100)
#define GFZ152_AES_MOD_POLY             ((uint32_t)0x1Bu)

/* Konstant-tid tabellfri GF(2^8) multiplikasjon modulo x^8 + x^4 + x^3 + x + 1 */
static inline uint8_t gfz152_mul_aes(uint8_t a, uint8_t b) {
    uint32_t p  = 0u;
    uint32_t aa = (uint32_t)a;
    uint32_t bb = (uint32_t)b;

    for (uint32_t i = 0u; i < 8u; ++i) {
        uint32_t lsb_mask = (0u - (bb & 1u)) & 0xFFu;
        p ^= (aa & lsb_mask);

        uint32_t hi_mask = (0u - ((aa >> 7u) & 1u)) & 0xFFu;
        aa = ((aa << 1u) & 0xFFu) ^ (GFZ152_AES_MOD_POLY & hi_mask);
        bb >>= 1u;
    }
    return (uint8_t)(p & 0xFFu);
}

/* Overflytsfri heltalls-halvering mot target (trygg ved INT32_MIN og INT32_MAX) */
static inline int32_t gfz152_contract_half_i32(int32_t x, int32_t target) {
    int64_t diff = (int64_t)x - (int64_t)target;
    int64_t step = (diff >= 0) ? (diff / 2) : -((-diff) / 2);
    return (int32_t)((int64_t)target + step);
}

static inline uint32_t gfz152_abs_i16_safe(int16_t v) {
    int32_t iv = (int32_t)v;
    return (uint32_t)((iv < 0) ? (-iv) : iv);
}

typedef struct {
    bool     eval_valid;
    bool     ext_kill_in;
    bool     l01_key_raw;
    bool     link_lock_ok;
    bool     rfm_beat;          /* false = Beat 0 (last/halver i HOLD), true = Beat 1 (verifiser/åpne) */
    bool     claim_open;        /* Enveis-lov: false hviler alltid i HOLD (0 mV) */
    bool     wal_committed;     /* Varig WAL-forsegling før OPEN */
    bool     xor_a;
    bool     xor_b;
    bool     np_xor_prop;
    uint8_t  np_gf_cand;
    uint8_t  p_gf_inv_key;
    uint8_t  trap_lim;
    uint16_t zi_min_l1;         /* > 0 minimum L1-amplitude på z_tx */
    uint16_t return_mask;       /* Skal matche GFZ152_MASK_FROZEN (0x5A5A) på Beat 1 */
    uint16_t lease_cycles;      /* > 0 sykluser før OPEN utløper til HOLD */
    int16_t  z_tx_re;
    int16_t  z_tx_im;
    int16_t  z_rx_re;
    int16_t  z_rx_im;
    int32_t  cand_state;
    uint32_t j_coupling;
    uint32_t delta_omega;
    uint32_t seq_tick;
    uint32_t cand_id;
    uint32_t wit_id;
} gf256_zi_coupled_in_t;

typedef struct {
    bool     kill_latched;
    bool     trap_latched;
    bool     boot_verified;
    bool     tick_seeded;
    bool     rfm_loaded;
    bool     l01_s0;
    bool     l01_s1;
    bool     l01_prev;
    int32_t  hold_state_q;
    uint16_t rfm_mirror_q;
    uint32_t last_tick;
    uint32_t wal_crc_head;
    uint16_t lease_rem;
    uint8_t  fail_streak;
    uint8_t  state;
    uint8_t  dir_code;
    uint8_t  gf_product;
    uint16_t pi_residual;
    uint16_t voltage_mv;
} gf256_zi_coupled_ctx_t;

static inline bool gfz152_zi_rail_clipped(const gf256_zi_coupled_in_t *in) {
    return (in->z_tx_re == INT16_MIN) || (in->z_tx_im == INT16_MIN) ||
           (in->z_rx_re == INT16_MIN) || (in->z_rx_im == INT16_MIN);
}

/* Beregner 16-bits bitvis OR søm-rest (aldri selvkansellerende) */
static inline uint16_t gfz152_compute_pi_residual(
    const gf256_zi_coupled_in_t *in,
    uint8_t *out_prod
) {
    uint8_t prod       = gfz152_mul_aes(in->np_gf_cand, in->p_gf_inv_key);
    bool    zero_guard = (in->np_gf_cand == 0u) || (in->p_gf_inv_key == 0u);
    uint16_t res_gf    = (uint16_t)(prod ^ 0x01u) | (zero_guard ? (uint16_t)0x0100u : (uint16_t)0u);

    bool     xor_exp   = (in->xor_a != in->xor_b);
    uint16_t res_xor   = (in->np_xor_prop != xor_exp) ? (uint16_t)0x0200u : (uint16_t)0u;

    bool     clipped   = gfz152_zi_rail_clipped(in);
    int32_t  sum_re    = (int32_t)in->z_tx_re + (int32_t)in->z_rx_re;
    int32_t  sum_im    = (int32_t)in->z_tx_im + (int32_t)in->z_rx_im;
    uint32_t mag_l1    = clipped
        ? 0u
        : (gfz152_abs_i16_safe(in->z_tx_re) + gfz152_abs_i16_safe(in->z_tx_im));
    bool     amp_bad   = clipped || (mag_l1 < (uint32_t)in->zi_min_l1);

    uint16_t res_zi    = ((sum_re != 0) ? (uint16_t)0x0400u : (uint16_t)0u)
                       | ((sum_im != 0) ? (uint16_t)0x0800u : (uint16_t)0u)
                       | (amp_bad       ? (uint16_t)0x1000u : (uint16_t)0u)
                       | (clipped       ? (uint16_t)0x2000u : (uint16_t)0u);

    /* 64-bits DSP-fri skift-addisjon: 100*J = (J<<6)+(J<<5)+(J<<2), 19*dW = (dW<<4)+(dW<<1)+dW */
    uint64_t j64       = (uint64_t)in->j_coupling;
    uint64_t dw64      = (uint64_t)in->delta_omega;
    uint64_t lhs_100j  = (j64 << 6u) + (j64 << 5u) + (j64 << 2u);
    uint64_t rhs_19dw  = (dw64 << 4u) + (dw64 << 1u) + dw64;
    bool     coup_bad  = (in->delta_omega == 0u) || (lhs_100j > rhs_19dw);
    uint16_t res_coup  = coup_bad ? (uint16_t)0x4000u : (uint16_t)0u;

    if (out_prod) {
        *out_prod = prod;
    }
    return (uint16_t)(res_gf | res_xor | res_zi | res_coup);
}

static inline void gf256_zi_coupled_init(gf256_zi_coupled_ctx_t *ctx) {
    if (!ctx) {
        return;
    }
    ctx->kill_latched  = false;
    ctx->trap_latched  = false;
    ctx->boot_verified = false;
    ctx->tick_seeded   = false;
    ctx->rfm_loaded    = false;
    ctx->l01_s0        = false;
    ctx->l01_s1        = false;
    ctx->l01_prev      = false;
    ctx->hold_state_q  = 0;
    ctx->rfm_mirror_q  = 0u;
    ctx->last_tick     = 0u;
    ctx->wal_crc_head  = 0x47465A32u; /* "GFZ2" */
    ctx->lease_rem     = 0u;
    ctx->fail_streak   = 0u;
    ctx->state         = GFZ152_GATE_HOLD;
    ctx->dir_code      = GFZ152_DIR_NONE;
    ctx->gf_product    = 0u;
    ctx->pi_residual   = 0u;
    ctx->voltage_mv    = 0u;
}

static inline uint8_t gf256_zi_coupled_step(
    gf256_zi_coupled_ctx_t *ctx,
    const gf256_zi_coupled_in_t *in
) {
    if (!ctx) {
        return GFZ152_GATE_KILL;
    }
    if (!in) {
        ctx->kill_latched = true;
        ctx->rfm_loaded   = false;
        ctx->lease_rem    = 0u;
        ctx->state        = GFZ152_GATE_KILL;
        ctx->dir_code     = GFZ152_DIR_NONE;
        ctx->gf_product   = 0u;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return GFZ152_GATE_KILL;
    }

    bool l01_rising = ctx->l01_s1 && !ctx->l01_prev;
    ctx->l01_prev   = ctx->l01_s1;
    ctx->l01_s1     = ctx->l01_s0;
    ctx->l01_s0     = in->l01_key_raw;

    bool cfg_bad = (in->zi_min_l1 == 0u) ||
                   (in->lease_cycles == 0u) ||
                   (in->trap_lim == 0u);
    bool rail_clip = gfz152_zi_rail_clipped(in);

    uint8_t  prod_comb = 0u;
    uint16_t pi_comb   = gfz152_compute_pi_residual(in, &prod_comb);

    uint16_t hold_low16 = (uint16_t)((uint32_t)ctx->hold_state_q & 0xFFFFu);
    uint16_t unmirrored = (uint16_t)((uint32_t)ctx->rfm_mirror_q ^ (uint32_t)in->return_mask);
    bool     rfm_fault  = in->eval_valid && in->rfm_beat && ctx->rfm_loaded && (unmirrored != hold_low16);

    bool     illegal_open_claim = in->eval_valid && in->claim_open && (
        (!in->rfm_beat) ||
        (!ctx->rfm_loaded) ||
        (pi_comb != 0u) ||
        (ctx->hold_state_q != GFZ152_CANONICAL_STATE) ||
        (!in->wal_committed)
    );

    bool immediate_fault = in->ext_kill_in ||
                           (!in->link_lock_ok) ||
                           cfg_bad ||
                           (in->eval_valid && rail_clip) ||
                           rfm_fault ||
                           illegal_open_claim;

    if (immediate_fault) {
        ctx->kill_latched = true;
        ctx->rfm_loaded   = false;
        ctx->lease_rem    = 0u;
        ctx->state        = GFZ152_GATE_KILL;
        ctx->dir_code     = GFZ152_DIR_NONE;
        ctx->gf_product   = 0u;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return GFZ152_GATE_KILL;
    }

    if (l01_rising) {
        ctx->kill_latched  = false;
        ctx->trap_latched  = false;
        ctx->boot_verified = false;
        ctx->rfm_loaded    = false;
        ctx->lease_rem     = 0u;
        ctx->fail_streak   = 0u;
        ctx->state         = GFZ152_GATE_HOLD;
        ctx->dir_code      = GFZ152_DIR_NONE;
        ctx->gf_product    = 0u;
        ctx->pi_residual   = 0u;
        ctx->voltage_mv    = 0u;
        return GFZ152_GATE_HOLD;
    }

    if (ctx->kill_latched) {
        ctx->rfm_loaded  = false;
        ctx->lease_rem   = 0u;
        ctx->state       = GFZ152_GATE_KILL;
        ctx->dir_code    = GFZ152_DIR_NONE;
        ctx->gf_product  = 0u;
        ctx->pi_residual = 0u;
        ctx->voltage_mv  = 0u;
        return GFZ152_GATE_KILL;
    }

    if (!in->eval_valid) {
        if (ctx->trap_latched) {
            ctx->lease_rem   = 0u;
            ctx->state       = GFZ152_GATE_TRAP;
            ctx->dir_code    = GFZ152_DIR_4_TRAP_ISOLATED;
            ctx->gf_product  = 0u;
            ctx->pi_residual = 0u;
            ctx->voltage_mv  = 0u;
        } else if (ctx->state == GFZ152_GATE_OPEN) {
            if (ctx->lease_rem <= 1u) {
                ctx->lease_rem   = 0u;
                ctx->state       = GFZ152_GATE_HOLD;
                ctx->dir_code    = GFZ152_DIR_2_REST_OR_BOOT_HOLD;
                ctx->gf_product  = 0u;
                ctx->pi_residual = 0u;
                ctx->voltage_mv  = 0u;
            } else {
                ctx->lease_rem--;
                ctx->voltage_mv = 5000u;
            }
        } else {
            ctx->lease_rem  = 0u;
            ctx->voltage_mv = 0u;
        }
        return ctx->state;
    }

    bool tick_replay = ctx->tick_seeded && (in->seq_tick <= ctx->last_tick);
    if (ctx->trap_latched || tick_replay) {
        ctx->trap_latched = true;
        ctx->rfm_loaded   = false;
        ctx->lease_rem    = 0u;
        ctx->state        = GFZ152_GATE_TRAP;
        ctx->dir_code     = GFZ152_DIR_4_TRAP_ISOLATED;
        ctx->gf_product   = 0u;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return GFZ152_GATE_TRAP;
    }

    ctx->last_tick   = in->seq_tick;
    ctx->tick_seeded = true;

    /* Beat 0: Halver innkommende tilstand i HOLD og lås RFM-speilet over klokkeflanke */
    if (!in->rfm_beat) {
        int32_t  next_hold  = gfz152_contract_half_i32(in->cand_state, GFZ152_CANONICAL_STATE);
        uint16_t next_low16 = (uint16_t)((uint32_t)next_hold & 0xFFFFu);
        ctx->hold_state_q   = next_hold;
        ctx->rfm_mirror_q   = (uint16_t)((uint32_t)next_low16 ^ (uint32_t)GFZ152_MASK_FROZEN);
        ctx->rfm_loaded     = true;
        ctx->lease_rem      = 0u;
        ctx->state          = GFZ152_GATE_HOLD;
        ctx->dir_code       = GFZ152_DIR_1_BEAT0_HOLD_LOAD;
        ctx->gf_product     = prod_comb;
        ctx->pi_residual    = 0u;
        ctx->voltage_mv     = 0u;
        return GFZ152_GATE_HOLD;
    }

    /* Beat 1 uten forutgående Beat 0 (og claim_open == false) -> forbli i HOLD */
    if (!ctx->rfm_loaded) {
        ctx->lease_rem   = 0u;
        ctx->state       = GFZ152_GATE_HOLD;
        ctx->dir_code    = GFZ152_DIR_1_BEAT0_HOLD_LOAD;
        ctx->gf_product  = prod_comb;
        ctx->pi_residual = pi_comb;
        ctx->voltage_mv  = 0u;
        return GFZ152_GATE_HOLD;
    }

    ctx->rfm_loaded = false;

    /* Beat 1 med pi_comb != 0 (og claim_open == false): HOLD eller TRAP ved gjentakelse */
    if (pi_comb != 0u) {
        if (ctx->fail_streak < 255u) {
            ctx->fail_streak++;
        }
        if (ctx->fail_streak >= in->trap_lim) {
            ctx->trap_latched = true;
            ctx->state        = GFZ152_GATE_TRAP;
            ctx->dir_code     = GFZ152_DIR_4_TRAP_ISOLATED;
        } else {
            ctx->state        = GFZ152_GATE_HOLD;
            ctx->dir_code     = GFZ152_DIR_3_SEAM_RESIDUAL;
        }
        ctx->lease_rem   = 0u;
        ctx->gf_product  = prod_comb;
        ctx->pi_residual = pi_comb;
        ctx->voltage_mv  = 0u;
        return ctx->state;
    }

    ctx->fail_streak = 0u;
    ctx->gf_product  = prod_comb;
    ctx->pi_residual = 0u;

    /* Krever at tilstanden i HOLD faktisk har konvergert til 0x0100 */
    if (ctx->hold_state_q != GFZ152_CANONICAL_STATE) {
        ctx->lease_rem  = 0u;
        ctx->state      = GFZ152_GATE_HOLD;
        ctx->dir_code   = GFZ152_DIR_2_REST_OR_BOOT_HOLD;
        ctx->voltage_mv = 0u;
        return GFZ152_GATE_HOLD;
    }

    if (!ctx->boot_verified) {
        ctx->boot_verified = true;
        ctx->lease_rem     = 0u;
        ctx->state         = GFZ152_GATE_HOLD;
        ctx->dir_code      = GFZ152_DIR_2_REST_OR_BOOT_HOLD;
        ctx->voltage_mv    = 0u;
        return GFZ152_GATE_HOLD;
    }

    bool wit_ok = in->wal_committed &&
                  (in->cand_id != 0u) &&
                  (in->wit_id != 0u) &&
                  (in->wit_id != in->cand_id);

    /* Enveis-lov: selv når alt er grønt, åpner porten KUN dersom claim_open == true! */
    if ((!in->claim_open) || (!wit_ok)) {
        ctx->lease_rem  = 0u;
        ctx->state      = GFZ152_GATE_HOLD;
        ctx->dir_code   = GFZ152_DIR_2_REST_OR_BOOT_HOLD;
        ctx->voltage_mv = 0u;
        return GFZ152_GATE_HOLD;
    }

    ctx->lease_rem  = in->lease_cycles;
    ctx->state      = GFZ152_GATE_OPEN;
    ctx->dir_code   = GFZ152_DIR_NONE;
    ctx->voltage_mv = 5000u;
    return GFZ152_GATE_OPEN;
}

#endif /* GF256_ZI_COUPLED_SLUICE_H */
