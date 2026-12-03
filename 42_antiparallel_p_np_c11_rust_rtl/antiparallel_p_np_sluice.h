#ifndef ANTIPARALLEL_P_NP_SLUICE_H
#define ANTIPARALLEL_P_NP_SLUICE_H

/* ============================================================================
 * CARBON 151 — antiparallel_p_np_sluice.h (v1.0)
 * Antiparallell P-mot-NP Wheatstone-sluse (0 float, 0 DSP, RM(1,3) d_min = 4):
 *   - Kanal + (NP-nett, ubetrodd over enveis optisk diode): leverer ferdig
 *     løsningskandidat (np_w_pre, np_step, np_w_post) på spor 0..15 i HOLD.
 *   - Kanal - (Infranett P-nett, motgående O(1) verifikator): holder lokal
 *     tilstandsanker p_state_anchor, syndromkrav p_target_syndrome, kausal
 *     lyskjegle (0 < p_tof_ps <= p_max_tof_ps) og fikspunktfri involutiv
 *     Keccak-chi speilkvittering p_mirror_stamp bundet til seq_tick.
 *   - Suverenitetsskott (dA_P / dC_NP == 0): feil eller rått OPEN-krav fra et
 *     NP-spor svir kun np_scar_mask[slot] -> TRAP (0x5A) for det sporet uten å
 *     drepe P-kjernen eller nabo-spor. Kun fysisk/diode/lyskjegle-brudd eller
 *     innside-forsøk på å tvinge OPEN ved pi != 0 utløser KILL (0x00).
 *
 * Epistemisk skranke: INSPIRED_BY != IMPLEMENTS != PROVES (L1/L1.5 sluse).
 * ============================================================================ */

#include <stdint.h>
#include <stdbool.h>

#define PNP151_GATE_KILL                     ((uint8_t)0x00u)
#define PNP151_GATE_HOLD                     ((uint8_t)0x3Cu)
#define PNP151_GATE_TRAP                     ((uint8_t)0x5Au)
#define PNP151_GATE_OPEN                     ((uint8_t)0xA5u)

#define PNP_DIR_NONE                         ((uint8_t)0x00u)
#define PNP_DIR_1_WAIT_PAIR                  ((uint8_t)0x01u)
#define PNP_DIR_2_SEAM_RESIDUAL_REJECT       ((uint8_t)0x02u)
#define PNP_DIR_3_NP_SLOT_QUARANTINED        ((uint8_t)0x03u)
#define PNP_DIR_4_P_CAUSAL_COLLAR            ((uint8_t)0x04u)

#define PNP151_NOM_UWB_20M_TOF_PS            133425u
#define PNP151_HARD_KILL_40M_TOF_PS          266850u
#define PNP151_NP_SLOTS                      16u

static inline uint16_t pnp151_rotl16(uint16_t x, uint32_t r) {
    uint32_t ux = (uint32_t)x;
    return (uint16_t)(((ux << r) | (ux >> (16u - r))) & 0xFFFFu);
}

static inline uint16_t pnp151_chi16(uint16_t x, uint16_t key) {
    uint16_t r2  = pnp151_rotl16(x, 2u);
    uint16_t r5  = pnp151_rotl16(x, 5u);
    uint16_t r11 = pnp151_rotl16(x, 11u);
    uint16_t nl  = (uint16_t)(((uint32_t)(~r5) & (uint32_t)r11) & 0xFFFFu);
    return (uint16_t)((uint32_t)r2 ^ (uint32_t)nl ^ (uint32_t)key);
}

/* Deterministisk O(1) fremover-steg: W_post_forventet = step_chi32(W_pre, np_step) */
static inline uint32_t pnp151_step_chi32(uint32_t w_pre, uint32_t np_step) {
    uint16_t pre_lo  = (uint16_t)(w_pre & 0xFFFFu);
    uint16_t pre_hi  = (uint16_t)((w_pre >> 16u) & 0xFFFFu);
    uint16_t step_lo = (uint16_t)(np_step & 0xFFFFu);
    uint16_t step_hi = (uint16_t)((np_step >> 16u) & 0xFFFFu);

    uint16_t v0 = (uint16_t)((uint32_t)pre_hi ^ (uint32_t)pnp151_chi16((uint16_t)((uint32_t)pre_lo ^ (uint32_t)step_lo), 0x9E37u));
    uint16_t u0 = (uint16_t)((uint32_t)pre_lo ^ (uint32_t)pnp151_chi16((uint16_t)((uint32_t)v0 ^ (uint32_t)step_hi), 0xA55Au));
    return ((uint32_t)v0 << 16u) | (uint32_t)u0;
}

/* Ikke-lineær målsyndrom-folding: syndrome_chi32(W_post, np_step) */
static inline uint32_t pnp151_syndrome_chi32(uint32_t w_post, uint32_t np_step) {
    uint16_t post_lo = (uint16_t)(w_post & 0xFFFFu);
    uint16_t post_hi = (uint16_t)((w_post >> 16u) & 0xFFFFu);
    uint16_t step_lo = (uint16_t)(np_step & 0xFFFFu);
    uint16_t step_hi = (uint16_t)((np_step >> 16u) & 0xFFFFu);

    uint16_t syn_lo = pnp151_chi16((uint16_t)((uint32_t)post_lo ^ (uint32_t)step_hi), 0xC3A5u);
    uint16_t syn_hi = pnp151_chi16((uint16_t)((uint32_t)post_hi ^ (uint32_t)step_lo), 0x5A3Cu);
    return ((uint32_t)syn_hi << 16u) | (uint32_t)syn_lo;
}

/* Fikspunktfri involusjon M(M(x)) == x og M(x) != x over alle 2^32 verdier */
static inline uint32_t pnp151_mirror_chi32(uint32_t x) {
    uint16_t lo0   = (uint16_t)(x & 0xFFFFu);
    uint16_t hi0   = (uint16_t)((x >> 16u) & 0xFFFFu);
    uint16_t m_v   = (uint16_t)((uint32_t)hi0 ^ (uint32_t)pnp151_chi16(lo0, 0x9E37u));
    uint16_t m_u   = (uint16_t)((uint32_t)lo0 ^ (uint32_t)pnp151_chi16(m_v, 0xA55Au));
    uint16_t u_mid = (uint16_t)((uint32_t)m_u ^ 0x5A3Cu);
    uint16_t v_mid = (uint16_t)((uint32_t)m_v ^ 0xA5C3u);
    uint16_t lo1   = (uint16_t)((uint32_t)u_mid ^ (uint32_t)pnp151_chi16(v_mid, 0xA55Au));
    uint16_t hi1   = (uint16_t)((uint32_t)v_mid ^ (uint32_t)pnp151_chi16(lo1, 0x9E37u));
    return ((uint32_t)hi1 << 16u) | (uint32_t)lo1;
}

static inline uint8_t pnp151_popcount16(uint16_t x) {
    uint32_t v = (uint32_t)x;
    uint8_t  c = 0u;
    for (uint32_t i = 0u; i < 16u; ++i) {
        c = (uint8_t)(c + (uint8_t)((v >> i) & 1u));
    }
    return c;
}

typedef struct {
    bool     eval_valid;
    bool     ext_kill_in;
    bool     l01_key_raw;
    bool     diode_reverse_leak;      /* Optisk datadiode bakstrømsbrudd -> KILL */
    bool     p_link_lock_ok;          /* Lokal krystall-/safirlås -> !ok gir KILL */
    bool     np_valid;                /* Kandidat til stede i HOLD-ram fra NP-nett */
    bool     p_valid;                 /* Motgående P-ramme til stede fra Infranett */
    bool     np_claim_direct_open;    /* Fiendtlig rått OPEN-krav utenfra -> svir NP-spor i TRAP */
    bool     p_force_open_claim;      /* Innside-forsøk på å tvinge OPEN ved pi != 0 -> KILL */
    bool     wal_committed;           /* Varig WAL fsync-kvittering betalt før OPEN */
    uint8_t  np_slot_id;              /* 0..15 eksterne NP-inngangsspor */
    uint8_t  np_trap_lim;             /* Antall bom før NP-spor / P-krage låses i TRAP */
    uint8_t  min_step_pop;            /* Nedre ROX/popcount-vekt på np_step[15:0] (0..16) */
    uint8_t  max_step_pop;            /* Øvre ROX/popcount-vekt på np_step[15:0] (0..16) */
    uint16_t lease_cycles;            /* > 0 sykluser før OPEN faller tilbake til HOLD */
    uint32_t np_w_pre;
    uint32_t np_step;
    uint32_t np_w_post;
    uint32_t p_state_anchor;
    uint32_t p_target_syndrome;
    uint32_t p_mirror_stamp;
    uint32_t p_tof_ps;
    uint32_t p_max_tof_ps;
    uint32_t p_hard_kill_tof_ps;
    uint32_t seq_tick;
    uint32_t cand_id;
    uint32_t wit_id;
} antiparallel_p_np_in_t;

typedef struct {
    bool     kill_latched;
    bool     p_trap_latched;
    bool     boot_verified;
    bool     tick_seeded;
    bool     l01_s0;
    bool     l01_s1;
    bool     l01_prev;
    uint32_t last_tick;
    uint32_t wal_crc_head;
    uint16_t lease_rem;
    uint16_t np_scar_mask;
    uint8_t  np_fail_streak;
    uint8_t  p_collar_streak;
    uint8_t  state;
    uint8_t  pnp_dir;
    uint32_t pi_residual;
    uint16_t voltage_mv;
} antiparallel_p_np_ctx_t;

static inline uint32_t pnp151_compute_pi_residual(const antiparallel_p_np_in_t *in) {
    uint32_t exp_post    = pnp151_step_chi32(in->np_w_pre, in->np_step);
    uint32_t comp_syn    = pnp151_syndrome_chi32(in->np_w_post, in->np_step);
    uint32_t unmirrored  = pnp151_mirror_chi32(in->p_mirror_stamp);
    uint32_t pi_pre      = in->np_w_pre ^ in->p_state_anchor;
    uint32_t pi_trans    = in->np_w_post ^ exp_post;
    uint32_t pi_syn      = comp_syn ^ in->p_target_syndrome;
    uint32_t pi_mirror   = unmirrored ^ (in->np_w_post ^ in->seq_tick);
    uint8_t  pop         = pnp151_popcount16((uint16_t)(in->np_step & 0xFFFFu));
    bool     pop_ok      = (pop >= in->min_step_pop) && (pop <= in->max_step_pop);
    uint32_t pi_pop      = pop_ok ? 0u : (0x80000000u | (uint32_t)pop);
    return pi_pre | pi_trans | pi_syn | pi_mirror | pi_pop;
}

static inline void antiparallel_p_np_init(antiparallel_p_np_ctx_t *ctx) {
    if (!ctx) {
        return;
    }
    ctx->kill_latched    = false;
    ctx->p_trap_latched  = false;
    ctx->boot_verified   = false;
    ctx->tick_seeded     = false;
    ctx->l01_s0          = false;
    ctx->l01_s1          = false;
    ctx->l01_prev        = false;
    ctx->last_tick       = 0u;
    ctx->wal_crc_head    = 0x504E5031u; /* "PNP1" */
    ctx->lease_rem       = 0u;
    ctx->np_scar_mask    = 0u;
    ctx->np_fail_streak  = 0u;
    ctx->p_collar_streak = 0u;
    ctx->state           = PNP151_GATE_HOLD;
    ctx->pnp_dir         = PNP_DIR_NONE;
    ctx->pi_residual     = 0u;
    ctx->voltage_mv      = 0u;
}

static inline uint8_t antiparallel_p_np_step(
    antiparallel_p_np_ctx_t *ctx,
    const antiparallel_p_np_in_t *in
) {
    if (!ctx) {
        return PNP151_GATE_KILL;
    }
    if (!in) {
        ctx->kill_latched = true;
        ctx->lease_rem    = 0u;
        ctx->state        = PNP151_GATE_KILL;
        ctx->pnp_dir      = PNP_DIR_NONE;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return PNP151_GATE_KILL;
    }

    bool l01_rising = ctx->l01_s1 && !ctx->l01_prev;
    ctx->l01_prev   = ctx->l01_s1;
    ctx->l01_s1     = ctx->l01_s0;
    ctx->l01_s0     = in->l01_key_raw;

    bool cfg_bad = (in->p_max_tof_ps == 0u) ||
                   (in->p_hard_kill_tof_ps <= in->p_max_tof_ps) ||
                   (in->lease_cycles == 0u) ||
                   (in->np_trap_lim == 0u) ||
                   (in->min_step_pop > in->max_step_pop) ||
                   (in->max_step_pop > 16u);

    bool p_tof_kill = (in->p_tof_ps == 0u) || (in->p_tof_ps > in->p_hard_kill_tof_ps);
    uint32_t pi_comb = pnp151_compute_pi_residual(in);

    bool slot_bad = (in->np_slot_id >= PNP151_NP_SLOTS);
    uint16_t slot_bit = slot_bad
        ? (uint16_t)0u
        : (uint16_t)((uint32_t)1u << ((uint32_t)in->np_slot_id & 0x0Fu));
    bool slot_scarred = (!slot_bad) && (((uint32_t)ctx->np_scar_mask & (uint32_t)slot_bit) != 0u);

    bool internal_bypass = in->p_force_open_claim && (
        (!in->np_valid) ||
        (!in->p_valid) ||
        (!in->wal_committed) ||
        slot_bad ||
        slot_scarred ||
        in->np_claim_direct_open ||
        (pi_comb != 0u)
    );

    bool immediate_fault = in->ext_kill_in ||
                           in->diode_reverse_leak ||
                           (!in->p_link_lock_ok) ||
                           cfg_bad ||
                           (in->eval_valid && in->p_valid && p_tof_kill) ||
                           (in->eval_valid && internal_bypass);

    if (immediate_fault) {
        ctx->kill_latched = true;
        ctx->lease_rem    = 0u;
        ctx->state        = PNP151_GATE_KILL;
        ctx->pnp_dir      = PNP_DIR_NONE;
        ctx->pi_residual  = 0u;
        ctx->voltage_mv   = 0u;
        return PNP151_GATE_KILL;
    }

    if (l01_rising) {
        ctx->kill_latched    = false;
        ctx->p_trap_latched  = false;
        ctx->boot_verified   = false;
        ctx->lease_rem       = 0u;
        ctx->np_fail_streak  = 0u;
        ctx->p_collar_streak = 0u;
        ctx->state           = PNP151_GATE_HOLD;
        ctx->pnp_dir         = PNP_DIR_NONE;
        ctx->pi_residual     = 0u;
        ctx->voltage_mv      = 0u;
        return PNP151_GATE_HOLD;
    }

    if (ctx->kill_latched) {
        ctx->lease_rem   = 0u;
        ctx->state       = PNP151_GATE_KILL;
        ctx->pnp_dir     = PNP_DIR_NONE;
        ctx->pi_residual = 0u;
        ctx->voltage_mv  = 0u;
        return PNP151_GATE_KILL;
    }

    if (!in->eval_valid) {
        if (ctx->p_trap_latched) {
            ctx->lease_rem   = 0u;
            ctx->state       = PNP151_GATE_TRAP;
            ctx->pnp_dir     = PNP_DIR_4_P_CAUSAL_COLLAR;
            ctx->pi_residual = 0u;
            ctx->voltage_mv  = 0u;
        } else if (ctx->state == PNP151_GATE_OPEN) {
            if (ctx->lease_rem <= 1u) {
                ctx->lease_rem   = 0u;
                ctx->state       = PNP151_GATE_HOLD;
                ctx->pnp_dir     = PNP_DIR_1_WAIT_PAIR;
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

    /* 1. P-kanal monoton epokesjekk og global P-TRAP */
    bool p_replay = in->p_valid && ctx->tick_seeded && (in->seq_tick <= ctx->last_tick);
    if (ctx->p_trap_latched || p_replay) {
        ctx->p_trap_latched = true;
        ctx->lease_rem      = 0u;
        ctx->state          = PNP151_GATE_TRAP;
        ctx->pnp_dir        = PNP_DIR_4_P_CAUSAL_COLLAR;
        ctx->pi_residual    = 0u;
        ctx->voltage_mv     = 0u;
        return PNP151_GATE_TRAP;
    }

    if (in->p_valid) {
        ctx->last_tick   = in->seq_tick;
        ctx->tick_seeded = true;
    }

    /* 2. P-kanal kausal ToF-krage (p_max_tof_ps < p_tof_ps <= p_hard_kill_tof_ps) */
    if (in->p_valid && (in->p_tof_ps > in->p_max_tof_ps)) {
        if (ctx->p_collar_streak < 255u) {
            ctx->p_collar_streak++;
        }
        if (ctx->p_collar_streak >= in->np_trap_lim) {
            ctx->p_trap_latched = true;
            ctx->state          = PNP151_GATE_TRAP;
        } else {
            ctx->state          = PNP151_GATE_HOLD;
        }
        ctx->lease_rem   = 0u;
        ctx->pnp_dir     = PNP_DIR_4_P_CAUSAL_COLLAR;
        ctx->pi_residual = 0u;
        ctx->voltage_mv  = 0u;
        return ctx->state;
    }

    if (in->p_valid) {
        ctx->p_collar_streak = 0u;
    }

    /* 3. Suverenitetsskott mot NP-nettet: svidd spor eller rått OPEN-krav utenfra -> kun NP-spor i TRAP */
    if (in->np_valid && (slot_bad || slot_scarred || in->np_claim_direct_open)) {
        if ((!slot_bad) && in->np_claim_direct_open) {
            ctx->np_scar_mask = (uint16_t)((uint32_t)ctx->np_scar_mask | (uint32_t)slot_bit);
        }
        ctx->lease_rem   = 0u;
        ctx->state       = PNP151_GATE_TRAP;
        ctx->pnp_dir     = PNP_DIR_3_NP_SLOT_QUARANTINED;
        ctx->pi_residual = pi_comb;
        ctx->voltage_mv  = 0u;
        return PNP151_GATE_TRAP;
    }

    /* 4. Venter på begge antiparallelle grener (ingen hvitvasking av np_fail_streak!) */
    if ((!in->np_valid) || (!in->p_valid)) {
        ctx->lease_rem   = 0u;
        ctx->state       = PNP151_GATE_HOLD;
        ctx->pnp_dir     = PNP_DIR_1_WAIT_PAIR;
        ctx->pi_residual = 0u;
        ctx->voltage_mv  = 0u;
        return PNP151_GATE_HOLD;
    }

    /* 5. Begge grener til stede: sjekk søm-rest pi == 0 */
    if (pi_comb != 0u) {
        if (ctx->np_fail_streak < 255u) {
            ctx->np_fail_streak++;
        }
        if (ctx->np_fail_streak >= in->np_trap_lim) {
            ctx->np_scar_mask   = (uint16_t)((uint32_t)ctx->np_scar_mask | (uint32_t)slot_bit);
            ctx->np_fail_streak = 0u;
            ctx->state          = PNP151_GATE_TRAP;
            ctx->pnp_dir        = PNP_DIR_3_NP_SLOT_QUARANTINED;
        } else {
            ctx->state          = PNP151_GATE_HOLD;
            ctx->pnp_dir        = PNP_DIR_2_SEAM_RESIDUAL_REJECT;
        }
        ctx->lease_rem   = 0u;
        ctx->pi_residual = pi_comb;
        ctx->voltage_mv  = 0u;
        return ctx->state;
    }

    /* Eksakt kansellering pi == 0 */
    ctx->np_fail_streak = 0u;
    ctx->pi_residual    = 0u;

    if (!ctx->boot_verified) {
        ctx->boot_verified = true;
        ctx->lease_rem     = 0u;
        ctx->state         = PNP151_GATE_HOLD;
        ctx->pnp_dir       = PNP_DIR_1_WAIT_PAIR;
        ctx->voltage_mv    = 0u;
        return PNP151_GATE_HOLD;
    }

    bool wit_ok = in->wal_committed &&
                  (in->cand_id != 0u) &&
                  (in->wit_id != 0u) &&
                  (in->wit_id != in->cand_id);

    if (!wit_ok) {
        ctx->lease_rem  = 0u;
        ctx->state      = PNP151_GATE_HOLD;
        ctx->pnp_dir    = PNP_DIR_1_WAIT_PAIR;
        ctx->voltage_mv = 0u;
        return PNP151_GATE_HOLD;
    }

    ctx->lease_rem  = in->lease_cycles;
    ctx->state      = PNP151_GATE_OPEN;
    ctx->pnp_dir    = PNP_DIR_NONE;
    ctx->voltage_mv = 5000u;
    return PNP151_GATE_OPEN;
}

#endif /* ANTIPARALLEL_P_NP_SLUICE_H */
