#ifndef WAVE_LAW_MASS_SLUICE_H
#define WAVE_LAW_MASS_SLUICE_H

/* ============================================================================
 * CARBON 147 — wave_law_mass_sluice.h
 * Kanonisk Bølgelov-, Død-Bølge-, 4-Kutts Skrue- og 65-bits Massesluse
 * 0 float, 0 __int128, kun usignerte skift, 2-FF CDC L01-synkronisering,
 * trip-free KILL > RESET og ingen hvitvasking av cut_streak ved død bølge.
 * ============================================================================ */

#include <stdint.h>
#include <stdbool.h>

typedef enum {
    GATE_KILL = 0x00u,
    GATE_HOLD = 0x3Cu,
    GATE_TRAP = 0x5Au,
    GATE_OPEN = 0xA5u
} gate_state_t;

typedef struct {
    bool     eval_valid;
    bool     ext_kill_in;
    bool     l01_key_raw;
    int32_t  m0;
    int32_t  m1;
    int32_t  m2;
    int32_t  m3;
    int32_t  cut_1;
    int32_t  cut_2;
    int32_t  cut_3;
    int32_t  cut_4;
    uint8_t  belnap_t;   /* 0 eller 1 */
    uint8_t  belnap_f;   /* 0 eller 1 */
    uint32_t seq_tick;
    uint32_t cand_id;
    uint32_t wit_id;
} wave_sample_t;

typedef struct {
    uint16_t cut_trap_lim;
} wave_cfg_t;

typedef struct {
    bool         kill_latched;
    bool         trap_latched;
    bool         boot_verified;
    bool         tick_seeded;
    bool         l01_s0;
    bool         l01_s1;
    bool         l01_prev;
    uint32_t     last_tick;
    uint16_t     cut_streak;
    uint32_t     wal_crc_head;
    gate_state_t state;
    uint8_t      m2_sign;      /* 0 = zero/dead, 1 = positive, 2 = negative */
    uint64_t     m2_mag;       /* |M^2| i 64-bits usignert (0 ved fault) */
    uint16_t     voltage_mv;
} wave_ctx_t;

static inline bool w147_is_poison_i32(int32_t v) {
    return (v == INT32_MIN);
}

static inline uint64_t w147_abs_sq_u64(int32_t v) {
    /* Trygt fordi v != INT32_MIN sjekkes i hard_fault før kall */
    uint64_t mag = (v < 0) ? ((uint64_t)(~(uint32_t)v) + 1ULL) : (uint64_t)(uint32_t)v;
    return mag * mag;
}

static inline void wave_sluice_init(wave_ctx_t *ctx) {
    if (!ctx) {
        return;
    }
    ctx->kill_latched  = false;
    ctx->trap_latched  = false;
    ctx->boot_verified = false;
    ctx->tick_seeded   = false;
    ctx->l01_s0        = false;
    ctx->l01_s1        = false;
    ctx->l01_prev      = false;
    ctx->last_tick     = 0u;
    ctx->cut_streak    = 0u;
    ctx->wal_crc_head  = 0x57313437u;
    ctx->state         = GATE_HOLD;
    ctx->m2_sign       = 0u;
    ctx->m2_mag        = 0u;
    ctx->voltage_mv    = 0u;
}

static inline gate_state_t wave_sluice_step(
    wave_ctx_t *ctx,
    const wave_sample_t *in,
    const wave_cfg_t *cfg
) {
    if (!ctx) {
        return GATE_KILL;
    }
    if (!in || !cfg) {
        ctx->kill_latched = true;
        ctx->state        = GATE_KILL;
        ctx->m2_sign      = 0u;
        ctx->m2_mag       = 0u;
        ctx->voltage_mv   = 0u;
        return GATE_KILL;
    }

    /* 2-FF CDC L01-flankedetektor (eksakt syklusparitet mot RTL always_ff) */
    bool l01_rising = ctx->l01_s1 && !ctx->l01_prev;
    ctx->l01_prev   = ctx->l01_s1;
    ctx->l01_s1     = ctx->l01_s0;
    ctx->l01_s0     = in->l01_key_raw;

    bool poison = w147_is_poison_i32(in->m0) ||
                  w147_is_poison_i32(in->m1) ||
                  w147_is_poison_i32(in->m2) ||
                  w147_is_poison_i32(in->m3) ||
                  w147_is_poison_i32(in->cut_1) ||
                  w147_is_poison_i32(in->cut_2) ||
                  w147_is_poison_i32(in->cut_3) ||
                  w147_is_poison_i32(in->cut_4);

    bool belnap_bad = (in->belnap_t > 1u) || (in->belnap_f > 1u) ||
                      (in->belnap_t == 1u && in->belnap_f == 1u);
    bool cfg_bad    = (cfg->cut_trap_lim == 0u);

    /* 1. Ubetinget hard_fault uavhengig av eval_valid */
    bool hard_fault = in->ext_kill_in || poison || belnap_bad || cfg_bad;
    if (hard_fault) {
        ctx->kill_latched = true;
        ctx->state        = GATE_KILL;
        ctx->m2_sign      = 0u;
        ctx->m2_mag       = 0u;
        ctx->voltage_mv   = 0u;
        return GATE_KILL;
    }

    /* 2. Trip-free L01-reset: verken hard_fault eller aktiv M^2 < 0 får overstyres! */
    if (l01_rising) {
        bool dead_on_l01 = (in->m0 == 0 && in->m1 == 0 && in->m2 == 0 && in->m3 == 0);
        if (in->eval_valid && !dead_on_l01) {
            uint64_t l_msq  = w147_abs_sq_u64(in->m1) + w147_abs_sq_u64(in->m2) + w147_abs_sq_u64(in->m3);
            uint64_t l_m0sq = w147_abs_sq_u64(in->m0);
            if (l_msq < l_m0sq) {
                ctx->kill_latched  = true;
                ctx->trap_latched  = false;
                ctx->boot_verified = false;
                ctx->cut_streak    = 0u;
                ctx->state         = GATE_KILL;
                ctx->m2_sign       = 0u;
                ctx->m2_mag        = 0u;
                ctx->voltage_mv    = 0u;
                return GATE_KILL;
            }
        }
        ctx->kill_latched  = false;
        ctx->trap_latched  = false;
        ctx->boot_verified = false;
        ctx->cut_streak    = 0u;
        ctx->state         = GATE_HOLD;
        ctx->m2_sign       = 0u;
        ctx->m2_mag        = 0u;
        ctx->voltage_mv    = 0u;
        return GATE_HOLD;
    }

    if (ctx->kill_latched) {
        ctx->state      = GATE_KILL;
        ctx->m2_sign    = 0u;
        ctx->m2_mag     = 0u;
        ctx->voltage_mv = 0u;
        return GATE_KILL;
    }

    if (!in->eval_valid) {
        ctx->m2_sign    = 0u;
        ctx->m2_mag     = 0u;
        ctx->voltage_mv = (ctx->state == GATE_OPEN && !ctx->trap_latched) ? 5000u : 0u;
        return ctx->state;
    }

    /* 3. Død-bølge-sperre (nullstiller IKKE cut_streak!) */
    bool dead_wave = (in->m0 == 0 && in->m1 == 0 && in->m2 == 0 && in->m3 == 0);
    if (dead_wave) {
        ctx->m2_sign    = 0u;
        ctx->m2_mag     = 0u;
        ctx->state      = ctx->trap_latched ? GATE_TRAP : GATE_HOLD;
        ctx->voltage_mv = 0u;
        return ctx->state;
    }

    /* 4. Eksakt 65-bits M^2 = |m|^2 - m0^2 uten wraparound */
    uint64_t m_sq  = w147_abs_sq_u64(in->m1) +
                     w147_abs_sq_u64(in->m2) +
                     w147_abs_sq_u64(in->m3);
    uint64_t m0_sq = w147_abs_sq_u64(in->m0);

    if (m_sq < m0_sq) {
        ctx->kill_latched = true;
        ctx->state        = GATE_KILL;
        ctx->m2_sign      = 2u;
        ctx->m2_mag       = m0_sq - m_sq;
        ctx->voltage_mv   = 0u;
        return GATE_KILL;
    }

    if (ctx->trap_latched) {
        ctx->state      = GATE_TRAP;
        ctx->m2_sign    = (m_sq > m0_sq) ? 1u : 0u;
        ctx->m2_mag     = m_sq - m0_sq;
        ctx->voltage_mv = 0u;
        return GATE_TRAP;
    }

    if (ctx->tick_seeded && in->seq_tick <= ctx->last_tick) {
        ctx->trap_latched = true;
        ctx->state        = GATE_TRAP;
        ctx->m2_sign      = (m_sq > m0_sq) ? 1u : 0u;
        ctx->m2_mag       = m_sq - m0_sq;
        ctx->voltage_mv   = 0u;
        return GATE_TRAP;
    }
    ctx->last_tick   = in->seq_tick;
    ctx->tick_seeded = true;

    if (m_sq == m0_sq) {
        ctx->m2_sign    = 0u;
        ctx->m2_mag     = 0u;
        ctx->state      = GATE_HOLD;
        ctx->voltage_mv = 0u;
        return GATE_HOLD;
    }

    ctx->m2_sign = 1u;
    ctx->m2_mag  = m_sq - m0_sq;

    bool cuts_ok = (in->cut_1 == 0 && in->cut_2 == 0 &&
                    in->cut_3 == 0 && in->cut_4 == 0);
    if (!cuts_ok) {
        if (ctx->cut_streak < UINT16_MAX) {
            ctx->cut_streak++;
        }
        if (ctx->cut_streak >= cfg->cut_trap_lim) {
            ctx->trap_latched = true;
            ctx->state        = GATE_TRAP;
        } else {
            ctx->state        = GATE_HOLD;
        }
        ctx->voltage_mv = 0u;
        return ctx->state;
    }

    ctx->cut_streak = 0u;

    if (!ctx->boot_verified) {
        ctx->boot_verified = true;
        ctx->state         = GATE_HOLD;
        ctx->voltage_mv    = 0u;
        return GATE_HOLD;
    }

    bool belnap_true = (in->belnap_t == 1u && in->belnap_f == 0u);
    bool witness_ok  = (in->cand_id != 0u && in->wit_id != 0u && in->wit_id != in->cand_id);
    if (!belnap_true || !witness_ok) {
        ctx->state      = GATE_HOLD;
        ctx->voltage_mv = 0u;
        return GATE_HOLD;
    }

    ctx->state      = GATE_OPEN;
    ctx->voltage_mv = 5000u;
    return GATE_OPEN;
}

#endif /* WAVE_LAW_MASS_SLUICE_H */
