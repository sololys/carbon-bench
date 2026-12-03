#ifndef KPOD_PHASE_MIRROR_H
#define KPOD_PHASE_MIRROR_H

/* ============================================================================
 * CARBON 146 — kpod_phase_mirror.h
 * 2D Involutive Phase Mirror R(p, e) = (p, -e) & KGS-1..4 Sluice (ISO C11)
 *
 * Lukker skalarspeil-gjennomskyting (600 -> 360) og dEq-blindflekken:
 *   - Vinduer : K_delta = [420, 480] um/s (W = 60), K_deq = [1950, 2250] um/s (W = 300)
 *   - Skalering: W_deq / W_delta = 300 / 60 = 5 eksakt -> ((|e_d| << 2) + |e_d|) mot |e_q|
 *   - Involusjon: R((p_d, e_d), (p_q, e_q)) = ((p_d, -e_d), (p_q, -e_q)), R^2 = I
 *   - Kombinatorisk tvangstomming: Ved enhver KILL (O2/H2O >= 1000 ppb, korrupt 205B-anker
 *     != 0x783D988B, INT32_MIN-gift eller ext_kill_in) tvinges kgs_dir_out = KGS_NONE (0x00).
 * ============================================================================ */

#include <stdbool.h>
#include <stdint.h>

#define KPOD_GATE_KILL  ((uint8_t)0x00u)
#define KPOD_GATE_HOLD  ((uint8_t)0x3Cu)
#define KPOD_GATE_TRAP  ((uint8_t)0x5Au)
#define KPOD_GATE_OPEN  ((uint8_t)0xA5u)

#define KGS_DIR_NONE    ((uint8_t)0x00u)
#define KGS_DIR_1_NHC   ((uint8_t)0x01u) /* Asymmetrisk sigma-injeksjon (alkyl-NHC) */
#define KGS_DIR_2_OME   ((uint8_t)0x02u) /* Perifer donor-induksjon (-OMe pa aryl) */
#define KGS_DIR_3_CF3   ((uint8_t)0x03u) /* Apikal pi-filtrering (-CF3) */
#define KGS_DIR_4_PHOS  ((uint8_t)0x04u) /* Tripodal pi-tapping (fosfitt-arm) */

#define KPOD_RSN_BOOT_HOLD      ((uint8_t)0x00u)
#define KPOD_RSN_OPEN_LOCKED    ((uint8_t)0x01u)
#define KPOD_RSN_L01_CLEARED    ((uint8_t)0x02u)
#define KPOD_RSN_IDLE_HOLD      ((uint8_t)0x03u)
#define KPOD_RSN_BOOT_CAL_OK    ((uint8_t)0x05u)
#define KPOD_RSN_AWAIT_HPIS_WAL ((uint8_t)0x06u)
#define KPOD_RSN_MB_MIRROR_HOLD ((uint8_t)0x07u)
#define KPOD_RSN_MB_MIRROR_TRAP ((uint8_t)0x08u)
#define KPOD_RSN_TICK_REPLAY    ((uint8_t)0x09u)
#define KPOD_RSN_TRAP_LATCHED   ((uint8_t)0x0Au)
#define KPOD_RSN_KILL_LATCHED   ((uint8_t)0x0Bu)
#define KPOD_RSN_EXT_OR_CAPSULE ((uint8_t)0x0Cu)
#define KPOD_RSN_POISON_INPUT   ((uint8_t)0x0Du)
#define KPOD_RSN_O2_H2O_BREACH  ((uint8_t)0x0Eu)

#define KPOD_CAPSULE_205B_MAGIC ((uint32_t)0x783D988Bu) /* 783d988b87b07240 hi32 */
#define KPOD_L01_MAGIC          ((uint32_t)0x4B504F44u) /* "KPOD" */
#define KPOD_POISON_I32_BITS    ((uint32_t)0x80000000u)

#define KPOD_DELTA_MIN_UM_S     420
#define KPOD_DELTA_MAX_UM_S     480
#define KPOD_DEQ_MIN_UM_S       1950
#define KPOD_DEQ_MAX_UM_S       2250
#define KPOD_MAX_O2_PPB         1000
#define KPOD_MAX_H2O_PPB        1000

typedef struct {
    int32_t p_delta;   /* Anker i K_delta [420, 480] um/s */
    int64_t r_delta;   /* Speilvendt avvik -e_delta = -(delta - p_delta) (34-bit eksakt) */
    int32_t p_deq;     /* Anker i K_deq [1950, 2250] um/s */
    int64_t r_deq;     /* Speilvendt avvik -e_deq = -(deq - p_deq) (34-bit eksakt) */
    uint8_t kgs_code;  /* KGS_DIR_NONE..KGS_DIR_4_PHOS */
    bool    poison;
} kpod_mirror_2d_t;

typedef struct {
    bool     ext_kill_in;
    bool     l01_key_raw;
    uint32_t l01_token;
    bool     eval_valid;
    uint32_t seq_tick;
    uint32_t capsule_anchor; /* Ma matche 0x783D988B */
    int32_t  o2_ppb;         /* [0, 1000] ppb (1.0 ppm tak; <0 eller >=1000 -> KILL) */
    int32_t  h2o_ppb;        /* [0, 1000] ppb */
    int32_t  delta_um_s;     /* Mossbauer isomerskift i um/s */
    int32_t  deq_um_s;       /* Mossbauer kvadrupolsplittelse i um/s */
    bool     hpis_ok;        /* Fysisk interlock bekreftet */
    bool     wal_synced;     /* Durable-First fsync() bekreftet */
    uint32_t cand_id;
    uint32_t wit_id;
} kpod_phase_mirror_in_t;

typedef struct {
    uint8_t  state_q;
    uint8_t  reason_q;
    bool     kill_latched_q;
    bool     trap_latched_q;
    bool     boot_verified_q;
    uint8_t  mb_streak_q;
    uint16_t commit_count_q;
    uint32_t last_tick_q;
    bool     l01_s1_q;
    bool     l01_s2_q;
    bool     l01_prev_q;
} kpod_phase_mirror_regs_t;

typedef struct {
    uint8_t  state_out;
    uint8_t  reason_out;
    uint8_t  kgs_dir_out;    /* Tvangstommes kombinatorisk til 0x00 ved KILL */
    bool     actuate_5v;
    uint16_t voltage_mv_out;
    int32_t  p_delta_out;
    int64_t  r_delta_out;
    int32_t  p_deq_out;
    int64_t  r_deq_out;
    bool     kill_latched;
    bool     trap_latched;
    uint16_t commit_count;
} kpod_phase_mirror_out_t;

static inline bool kpod_is_poison_i32(int32_t v) {
    return ((uint32_t)v == KPOD_POISON_I32_BITS);
}

static inline int32_t kpod_clamp_i32(int32_t x, int32_t lo, int32_t hi) {
    if (x < lo) { return lo; }
    if (x > hi) { return hi; }
    return x;
}

/* Ren funksjonell 2D fasespeil-kjerne med 5*|e_delta| mot |e_deq|-prioritering */
static inline kpod_mirror_2d_t phase_mirror_kgs_2d(int32_t delta_um_s, int32_t deq_um_s) {
    kpod_mirror_2d_t m = {0, 0, 0, 0, KGS_DIR_NONE, false};
    if (kpod_is_poison_i32(delta_um_s) || kpod_is_poison_i32(deq_um_s)) {
        m.poison = true;
        return m;
    }

    m.p_delta = kpod_clamp_i32(delta_um_s, KPOD_DELTA_MIN_UM_S, KPOD_DELTA_MAX_UM_S);
    m.p_deq   = kpod_clamp_i32(deq_um_s, KPOD_DEQ_MIN_UM_S, KPOD_DEQ_MAX_UM_S);

    int64_t e_d = (int64_t)delta_um_s - (int64_t)m.p_delta;
    int64_t e_q = (int64_t)deq_um_s - (int64_t)m.p_deq;
    m.r_delta = -e_d;
    m.r_deq   = -e_q;

    uint64_t abs_ed = (e_d < 0) ? (uint64_t)(-e_d) : (uint64_t)e_d;
    uint64_t abs_eq = (e_q < 0) ? (uint64_t)(-e_q) : (uint64_t)e_q;

    if (abs_ed == 0u && abs_eq == 0u) {
        m.kgs_code = KGS_DIR_NONE;
        return m;
    }

    /* Eksakt 5:1 vindusnormalisering (W_deq=300 / W_delta=60 = 5) uten divisjon/DSP */
    uint64_t five_abs_ed = (abs_ed << 2) + abs_ed;
    if (five_abs_ed >= abs_eq) {
        if (m.r_delta < -70) {
            m.kgs_code = KGS_DIR_1_NHC;
        } else if (m.r_delta < 0) {
            m.kgs_code = KGS_DIR_2_OME;
        } else if (m.r_delta <= 20) {
            m.kgs_code = KGS_DIR_3_CF3;
        } else {
            m.kgs_code = KGS_DIR_4_PHOS;
        }
    } else {
        /* Aksial dEq-akse dominerer (terskler skalert med 5x: -350 og +100 um/s) */
        if (m.r_deq < -350) {
            m.kgs_code = KGS_DIR_1_NHC;
        } else if (m.r_deq < 0) {
            m.kgs_code = KGS_DIR_3_CF3;
        } else if (m.r_deq <= 100) {
            m.kgs_code = KGS_DIR_2_OME;
        } else {
            m.kgs_code = KGS_DIR_4_PHOS;
        }
    }
    return m;
}

static inline void kpod_phase_mirror_por_init(kpod_phase_mirror_regs_t *r) {
    if (!r) { return; }
    r->state_q         = KPOD_GATE_HOLD;
    r->reason_q        = KPOD_RSN_BOOT_HOLD;
    r->kill_latched_q  = false;
    r->trap_latched_q  = false;
    r->boot_verified_q = false;
    r->mb_streak_q     = 0u;
    r->commit_count_q  = 0u;
    r->last_tick_q     = 0u;
    r->l01_s1_q        = false;
    r->l01_s2_q        = false;
    r->l01_prev_q      = false;
}

static inline bool kpod_state_valid(uint8_t st) {
    return (st == KPOD_GATE_KILL) || (st == KPOD_GATE_HOLD) ||
           (st == KPOD_GATE_TRAP) || (st == KPOD_GATE_OPEN);
}

static inline kpod_phase_mirror_out_t kpod_phase_mirror_step(
    kpod_phase_mirror_regs_t *r,
    const kpod_phase_mirror_in_t *in,
    uint8_t mb_trap_limit
) {
    kpod_phase_mirror_out_t out = {
        KPOD_GATE_KILL, KPOD_RSN_POISON_INPUT, KGS_DIR_NONE, false, 0u,
        0, 0, 0, 0, true, false, 0u
    };
    if (!r || !in) {
        return out;
    }

    bool l01_rise = r->l01_s2_q && (!r->l01_prev_q);
    bool next_s1 = in->l01_key_raw;
    bool next_s2 = r->l01_s1_q;
    bool next_prev = r->l01_s2_q;

    bool corrupt = !kpod_state_valid(r->state_q) || (mb_trap_limit == 0u);
    kpod_mirror_2d_t mir = phase_mirror_kgs_2d(in->delta_um_s, in->deq_um_s);
    bool poison = mir.poison || kpod_is_poison_i32(in->o2_ppb) || kpod_is_poison_i32(in->h2o_ppb);

    /* Samkjort med femos_engine.py: [0, 1000] ppb (1.000 ppm) tillatt, > 1000 ppb -> KILL */
    bool capsule_bad = (in->capsule_anchor != KPOD_CAPSULE_205B_MAGIC);
    bool o2_breach   = (!poison) && ((in->o2_ppb < 0) || (in->o2_ppb > KPOD_MAX_O2_PPB) ||
                                     (in->h2o_ppb < 0) || (in->h2o_ppb > KPOD_MAX_H2O_PPB));

    bool immediate_fault = in->ext_kill_in || corrupt || poison || capsule_bad || o2_breach;
    bool tick_ok = (in->seq_tick > r->last_tick_q);
    bool l01_auth = l01_rise && (in->l01_token == KPOD_L01_MAGIC) && tick_ok && (!immediate_fault);

    uint8_t kgs_candidate = KGS_DIR_NONE;
    bool expose_mirror = false;

    if (immediate_fault) {
        r->kill_latched_q = true;
        r->state_q = KPOD_GATE_KILL;
        r->reason_q = (in->ext_kill_in || corrupt || (capsule_bad && !poison))
                      ? KPOD_RSN_EXT_OR_CAPSULE
                      : (poison ? KPOD_RSN_POISON_INPUT : KPOD_RSN_O2_H2O_BREACH);
    } else if (r->kill_latched_q || r->trap_latched_q) {
        bool was_kill = r->kill_latched_q;
        if (l01_auth && !in->eval_valid) {
            r->kill_latched_q  = false;
            r->trap_latched_q  = false;
            r->boot_verified_q = false;
            r->mb_streak_q     = 0u;
            r->last_tick_q     = in->seq_tick;
            r->state_q         = KPOD_GATE_HOLD;
            r->reason_q        = KPOD_RSN_L01_CLEARED;
        } else {
            r->state_q  = was_kill ? KPOD_GATE_KILL : KPOD_GATE_TRAP;
            r->reason_q = was_kill ? KPOD_RSN_KILL_LATCHED : KPOD_RSN_TRAP_LATCHED;
            if (!was_kill && in->eval_valid) {
                kgs_candidate = mir.kgs_code;
                expose_mirror = true;
            }
        }
    } else if (!in->eval_valid) {
        r->state_q  = KPOD_GATE_HOLD;
        r->reason_q = KPOD_RSN_IDLE_HOLD;
    } else if (!tick_ok) {
        r->trap_latched_q = true;
        r->state_q        = KPOD_GATE_TRAP;
        r->reason_q       = KPOD_RSN_TICK_REPLAY;
    } else if (mir.kgs_code != KGS_DIR_NONE) {
        kgs_candidate = mir.kgs_code;
        expose_mirror = true;
        uint8_t next_s = (r->mb_streak_q == 255u) ? 255u : (uint8_t)(r->mb_streak_q + 1u);
        r->mb_streak_q = next_s;
        r->last_tick_q = in->seq_tick;
        if (next_s >= mb_trap_limit) {
            r->trap_latched_q = true;
            r->state_q        = KPOD_GATE_TRAP;
            r->reason_q       = KPOD_RSN_MB_MIRROR_TRAP;
        } else {
            r->state_q  = KPOD_GATE_HOLD;
            r->reason_q = KPOD_RSN_MB_MIRROR_HOLD;
        }
    } else {
        expose_mirror  = true;
        r->mb_streak_q = 0u;
        r->last_tick_q = in->seq_tick;
        if (!r->boot_verified_q) {
            r->boot_verified_q = true;
            r->state_q         = KPOD_GATE_HOLD;
            r->reason_q        = KPOD_RSN_BOOT_CAL_OK;
        } else if (!in->hpis_ok || !in->wal_synced ||
                   in->wit_id == 0u || in->cand_id == 0u || in->wit_id == in->cand_id) {
            r->state_q  = KPOD_GATE_HOLD;
            r->reason_q = KPOD_RSN_AWAIT_HPIS_WAL;
        } else {
            r->state_q  = KPOD_GATE_OPEN;
            r->reason_q = KPOD_RSN_OPEN_LOCKED;
            if (r->commit_count_q < 0xFFFFu) {
                r->commit_count_q = (uint16_t)(r->commit_count_q + 1u);
            }
        }
    }

    r->l01_s1_q   = next_s1;
    r->l01_s2_q   = next_s2;
    r->l01_prev_q = next_prev;

    /* 0-syklus kombinatorisk kutt av mutasjonsbuss, speilregistre og 5V ved immediate_fault */
    bool is_kill_comb = immediate_fault || r->kill_latched_q || (r->state_q == KPOD_GATE_KILL);
    bool live_ok = (r->state_q == KPOD_GATE_OPEN) && (!is_kill_comb) && kpod_state_valid(r->state_q);
    bool bus_ok  = expose_mirror && (!is_kill_comb);

    out.state_out      = r->state_q;
    out.reason_out     = r->reason_q;
    out.kgs_dir_out    = is_kill_comb ? KGS_DIR_NONE : kgs_candidate;
    out.actuate_5v     = live_ok;
    out.voltage_mv_out = live_ok ? 5000u : 0u;
    out.p_delta_out    = bus_ok ? mir.p_delta : 0;
    out.r_delta_out    = bus_ok ? mir.r_delta : 0;
    out.p_deq_out      = bus_ok ? mir.p_deq : 0;
    out.r_deq_out      = bus_ok ? mir.r_deq : 0;
    out.kill_latched   = r->kill_latched_q;
    out.trap_latched   = r->trap_latched_q;
    out.commit_count   = r->commit_count_q;
    return out;
}

#endif /* KPOD_PHASE_MIRROR_H */
