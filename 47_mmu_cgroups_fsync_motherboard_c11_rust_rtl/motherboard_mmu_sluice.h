#ifndef MOTHERBOARD_MMU_SLUICE_H
#define MOTHERBOARD_MMU_SLUICE_H

/*
 * Cell 47 — Motherboard Space Geometry: MMU Page Boundary, cgroups v2 Collar,
 *              Durable fsync() Hysteresis & HPIS Copper Override Sluice
 * ==============================================================================
 * Pure integer arithmetic (0 float, 0 heap, 0 4D spacetime props, 0 t+1 lookahead).
 * Enforces d_H >= 4 Reed-Muller states: KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5).
 */

#include <stdbool.h>
#include <stdint.h>

#define MMS160_STATE_KILL 0x00u
#define MMS160_STATE_HOLD 0x3Cu
#define MMS160_STATE_TRAP 0x5Au
#define MMS160_STATE_OPEN 0xA5u

#define MMS160_CGROUP_CANDIDATE 0x01u

#define MMS160_FAULT_NONE             0x00u
#define MMS160_FAULT_EXT_KILL         0x01u
#define MMS160_FAULT_HPIS_SABOTAGE    0x02u
#define MMS160_FAULT_WEIR_OVERFLOW    0x03u
#define MMS160_FAULT_NON_MONOTONIC    0x04u
#define MMS160_FAULT_POISON_INT16     0x05u
#define MMS160_FAULT_BAD_PARAMS       0x06u
#define MMS160_FAULT_RAIL_SHORT       0x07u
#define MMS160_FAULT_MMU_PAGE_XOUT    0x08u
#define MMS160_FAULT_CGROUP_MEM_MAX   0x09u
#define MMS160_FAULT_DSTATE_WATCHDOG  0x0Au
#define MMS160_FAULT_THERMO_HYSTERESIS 0x0Bu

#define MMS160_PI_CGROUP_HIGH_COLLAR 0x0001u
#define MMS160_PI_HYST_LOOP_WEAK     0x0002u
#define MMS160_PI_SIGKILL_WAIT_REAP  0x0004u
#define MMS160_PI_UNVERIFIED_BOOT    0x0040u
#define MMS160_PI_NO_WITNESS_HPIS    0x0080u

#define MMS160_FLAG_CLAIM_OPEN      0x01u
#define MMS160_FLAG_RAIL_P          0x02u
#define MMS160_FLAG_RAIL_N          0x04u
#define MMS160_FLAG_L01_REQ         0x08u
#define MMS160_FLAG_L01_CLRTRAP     0x10u
#define MMS160_FLAG_HPIS_PERMIT     0x20u
#define MMS160_FLAG_HPIS_BYPASS     0x40u
#define MMS160_FLAG_SIGSEGV_CAUGHT  0x80u

#define MMS160_L01_MAGIC      0x52495331u
#define MMS160_COOLDOWN_STEPS 2u
#define MMS160_POISON_I16     (-32767 - 1)

/* Exact 40-byte audit frame (0 float, 8-byte aligned) */
typedef struct {
    uint64_t cycle;
    uint32_t mem_cur_pages;
    uint32_t mem_high_pages;
    uint32_t mem_max_pages;
    uint32_t payload;
    uint32_t actuation_mv;
    uint8_t  verdict;
    uint8_t  hpis_permit;
    uint8_t  kill_latch;
    uint8_t  reserved[5];
    uint32_t witness_fnv1a;
} mms160_wal_frame40_t;

_Static_assert(sizeof(mms160_wal_frame40_t) == 40u, "mms160_wal_frame40_t must be exact 40 bytes");

typedef struct {
    uint32_t seq_tick;
    uint32_t act_id;
    uint32_t wit_id;
    uint32_t l01_token;

    /* 1. Trial room involution F(F(x)) == x via independent return bus */
    uint32_t candidate_x;
    uint32_t mirror_key;
    uint32_t fwd_bus_y;

    /* 2. MMU page-table boundary: addr_offset < page_bytes (A) vs >= page_bytes (X_out) */
    uint32_t addr_offset;
    uint32_t page_bytes;

    /* 3. cgroups v2 integer page collar: cur_pages vs high_pages (H) & max_pages (M_max) */
    uint32_t mem_cur_pages;
    uint32_t mem_high_pages;
    uint32_t mem_max_pages;

    /* 4. fsync() hysteresis & Landauer heat: q_diss_uj >= n_bits * landauer_min_uj */
    uint16_t n_erased_bits;
    uint16_t landauer_min_uj;
    uint32_t q_diss_uj;
    uint16_t hyst_area_pdq;
    uint16_t hyst_min_pdq;

    /* 5. SIGKILL & D-state (TASK_UNINTERRUPTIBLE) bus-hang watchdog */
    uint16_t dstate_Wait_ticks;
    uint16_t watchdog_max_ticks;
    uint8_t  sigkill_sent;
    uint8_t  os_proc_reaped;

    /* Control output, weir & flags */
    int16_t  u_cmd;
    int16_t  u_max;
    uint16_t weir_pressure;
    uint16_t weir_geom_max;
    uint8_t  cand_scar;
    uint8_t  flags;
    uint8_t  ext_kill;
} mms160_input_t;

typedef struct {
    uint8_t  state;
    uint8_t  scar_mask;
    uint8_t  fault_code;
    uint8_t  cooldown_cnt;
    uint8_t  boot_verified;
    uint8_t  prev_l01_req;
    uint8_t  seq_started;
    uint32_t last_seq_tick;
    int16_t  u_out_reg;
    uint16_t pi_comb_reg;
    uint32_t margin_num_reg;
    uint32_t landauer_req_reg;
    uint16_t wal_count;
    uint32_t wal_head;
} mms160_ctx_t;

typedef struct {
    uint8_t  state;
    uint8_t  actuate_5v;
    uint8_t  weir_dump;
    uint8_t  scar_mask;
    uint8_t  fault_code;
    uint8_t  cooldown_cnt;
    uint8_t  cgroup_zone;
    uint8_t  roundtrip_ok;
    uint8_t  wal_appended;
    uint16_t voltage_mv;
    int16_t  u_out;
    uint16_t pi_comb;
    uint32_t margin_pages;
    uint32_t landauer_req_uj;
    uint16_t wal_count;
    uint32_t wal_head;
} mms160_output_t;

static inline uint32_t mms160_reversible_step(uint32_t x, uint32_t key) {
    uint32_t swapped = (x << 16u) | (x >> 16u);
    return swapped ^ key;
}

static inline int16_t mms160_clamp_i16(int16_t v, int16_t lim) {
    if (v < (int16_t)(-lim)) {
        return (int16_t)(-lim);
    }
    if (v > lim) {
        return lim;
    }
    return v;
}

static inline uint32_t mms160_mul_u16_shift_add(uint16_t a, uint16_t b) {
    uint32_t mc  = (uint32_t)a;
    uint16_t mp  = b;
    uint32_t acc = 0u;
    for (uint32_t i = 0u; i < 16u; ++i) {
        if ((mp & 1u) != 0u) {
            acc += mc;
        }
        mc <<= 1u;
        mp >>= 1u;
    }
    return acc;
}

/* One-way cgroup collar classifier: returns CANDIDATE (0x01), HOLD (0x3C), or KILL (0x00) */
static inline uint8_t mms160_eval_cgroup_collar(uint32_t cur_p, uint32_t high_p, uint32_t max_p) {
    if ((high_p == 0u) || (max_p == 0u) || (high_p > max_p)) {
        return MMS160_STATE_KILL;
    }
    if (cur_p >= max_p) {
        return MMS160_STATE_KILL;
    }
    if (cur_p >= high_p) {
        return MMS160_STATE_HOLD;
    }
    return MMS160_CGROUP_CANDIDATE;
}

static inline uint32_t mms160_wal_mix32(
    uint32_t prev_head,
    uint32_t seq_tick,
    uint32_t wit_id,
    uint8_t  verdict,
    uint16_t u_bits,
    uint32_t payload
) {
    uint32_t v0 = prev_head ^ 0x9E3779B9u;
    uint32_t v1 = v0 ^ seq_tick;
    uint32_t r1 = (v1 << 7u) | (v1 >> 25u);
    uint32_t v2 = r1 + wit_id;
    uint32_t v3 = v2 ^ payload;
    uint32_t r2 = (v3 << 13u) | (v3 >> 19u);
    uint32_t v4 = r2 + (((uint32_t)verdict << 16u) | (uint32_t)u_bits);
    return v4 ^ (v4 >> 16u);
}

static inline void mms160_init(mms160_ctx_t *ctx) {
    ctx->state            = MMS160_STATE_HOLD;
    ctx->scar_mask        = 0u;
    ctx->fault_code       = MMS160_FAULT_NONE;
    ctx->cooldown_cnt     = 0u;
    ctx->boot_verified    = 0u;
    ctx->prev_l01_req     = 0u;
    ctx->seq_started      = 0u;
    ctx->last_seq_tick    = 0u;
    ctx->u_out_reg        = 0;
    ctx->pi_comb_reg      = 0u;
    ctx->margin_num_reg   = 0u;
    ctx->landauer_req_reg = 0u;
    ctx->wal_count        = 0u;
    ctx->wal_head         = 0u;
}

static inline void mms160_logic_reset(mms160_ctx_t *ctx) {
    ctx->u_out_reg = 0;
    if (ctx->state == MMS160_STATE_OPEN) {
        ctx->state = MMS160_STATE_HOLD;
    }
}

static inline void mms160_step(
    mms160_ctx_t *ctx,
    const mms160_input_t *in,
    mms160_output_t *out
) {
    /* Cycle 1 drop OPEN -> HOLD (Sluselov #3) */
    if (ctx->state == MMS160_STATE_OPEN) {
        ctx->state = MMS160_STATE_HOLD;
    }
    ctx->u_out_reg = 0;

    const bool claim_open     = ((in->flags & MMS160_FLAG_CLAIM_OPEN) != 0u);
    const bool rail_p         = ((in->flags & MMS160_FLAG_RAIL_P) != 0u);
    const bool rail_n         = ((in->flags & MMS160_FLAG_RAIL_N) != 0u);
    const bool l01_req        = ((in->flags & MMS160_FLAG_L01_REQ) != 0u);
    const bool l01_clrtrap    = ((in->flags & MMS160_FLAG_L01_CLRTRAP) != 0u);
    const bool hpis_permit    = ((in->flags & MMS160_FLAG_HPIS_PERMIT) != 0u);
    const bool hpis_bypass    = ((in->flags & MMS160_FLAG_HPIS_BYPASS) != 0u);
    const bool sigsegv_caught = ((in->flags & MMS160_FLAG_SIGSEGV_CAUGHT) != 0u);

    const bool l01_rising = (ctx->prev_l01_req == 0u) && l01_req;
    const bool l01_auth   = l01_rising && (in->l01_token == MMS160_L01_MAGIC);

    const bool poison_hit = (in->u_cmd == MMS160_POISON_I16) || (in->u_max == MMS160_POISON_I16);
    const bool non_mono   = (ctx->seq_started != 0u) && (in->seq_tick <= ctx->last_seq_tick);
    const bool weir_hit   = (in->weir_geom_max == 0u) || (in->weir_pressure > in->weir_geom_max);
    const bool bad_params =
        (in->page_bytes == 0u) ||
        (in->mem_high_pages == 0u) || (in->mem_max_pages == 0u) || (in->mem_high_pages > in->mem_max_pages) ||
        (in->landauer_min_uj == 0u) || (in->hyst_min_pdq == 0u) ||
        (in->watchdog_max_ticks == 0u) || (in->u_max <= 0);
    const bool rail_short = (rail_p == rail_n);
    const bool self_wit   = claim_open && (in->act_id != 0u) && (in->act_id == in->wit_id);

    /* 1. Two-step bus involution check (cannot fold to constant 1 in RTL!) */
    const uint32_t recovered_x = mms160_reversible_step(in->fwd_bus_y, in->mirror_key);
    const bool roundtrip_ok    = (recovered_x == in->candidate_x);

    /* 2. MMU boundary: stepping >= page_bytes into X_out -> hardware page fault KILL */
    const bool mmu_xout_fault = (!bad_params) && (in->addr_offset >= in->page_bytes);

    /* 3. cgroups v2 collar (H <= C < M_max -> HOLD) vs cliff (C >= M_max -> KILL) */
    const uint8_t cgroup_zone = mms160_eval_cgroup_collar(in->mem_cur_pages, in->mem_high_pages, in->mem_max_pages);
    const uint32_t margin_pages = (in->mem_cur_pages < in->mem_max_pages)
        ? (in->mem_max_pages - in->mem_cur_pages)
        : 0u;

    /* 4. 16-step shift-add Landauer bound: Q_tot >= N * k_B T ln 2 (0 DSP!) */
    const uint32_t landauer_req_uj = mms160_mul_u16_shift_add(in->n_erased_bits, in->landauer_min_uj);
    const bool thermo_violated     = (in->q_diss_uj < landauer_req_uj);
    const bool hyst_weak           = (in->hyst_area_pdq < in->hyst_min_pdq);

    /* 5. SIGKILL & D-state (TASK_UNINTERRUPTIBLE) bus-hang watchdog -> HPIS copper KILL */
    const bool dstate_hung_kill  = (!bad_params) && (in->dstate_Wait_ticks > in->watchdog_max_ticks);
    const bool sigkill_wait_reap = (in->sigkill_sent != 0u) && (in->os_proc_reaped == 0u) && (!dstate_hung_kill);

    const uint8_t new_fault =
        (in->ext_kill != 0u)                  ? MMS160_FAULT_EXT_KILL :
        (hpis_bypass || self_wit)             ? MMS160_FAULT_HPIS_SABOTAGE :
        weir_hit                              ? MMS160_FAULT_WEIR_OVERFLOW :
        non_mono                              ? MMS160_FAULT_NON_MONOTONIC :
        poison_hit                            ? MMS160_FAULT_POISON_INT16 :
        bad_params                            ? MMS160_FAULT_BAD_PARAMS :
        rail_short                            ? MMS160_FAULT_RAIL_SHORT :
        mmu_xout_fault                        ? MMS160_FAULT_MMU_PAGE_XOUT :
        (cgroup_zone == MMS160_STATE_KILL)    ? MMS160_FAULT_CGROUP_MEM_MAX :
        dstate_hung_kill                      ? MMS160_FAULT_DSTATE_WATCHDOG :
        (claim_open && thermo_violated)       ? MMS160_FAULT_THERMO_HYSTERESIS :
                                                MMS160_FAULT_NONE;

    /* Rogue user-space SIGSEGV catcher or bus corruption -> monotonic TRAP quarantine */
    const bool trap_trigger    = (!roundtrip_ok) || sigsegv_caught;
    const uint8_t eff_scar_bit = (in->cand_scar != 0u) ? in->cand_scar : 0x01u;
    const uint8_t new_scars    = trap_trigger ? eff_scar_bit : 0x00u;

    uint16_t pi_comb = 0u;
    if (cgroup_zone == MMS160_STATE_HOLD) {
        pi_comb |= MMS160_PI_CGROUP_HIGH_COLLAR;
    }
    if (hyst_weak || ((!claim_open) && thermo_violated)) {
        pi_comb |= MMS160_PI_HYST_LOOP_WEAK;
    }
    if (sigkill_wait_reap) {
        pi_comb |= MMS160_PI_SIGKILL_WAIT_REAP;
    }
    if (ctx->boot_verified == 0u) {
        pi_comb |= MMS160_PI_UNVERIFIED_BOOT;
    }
    if (claim_open && ((in->act_id == 0u) || (in->wit_id == 0u) || (!hpis_permit))) {
        pi_comb |= MMS160_PI_NO_WITNESS_HPIS;
    }

    /* SLUSE-12: scar_mask evaluated strictly BEFORE pi_comb != 0 */
    const uint8_t accum_scars = (uint8_t)(ctx->scar_mask | new_scars);
    const bool clr_trap_ok    = l01_auth && l01_clrtrap && (new_scars == 0u);
    const bool has_fault      = (new_fault != MMS160_FAULT_NONE);
    const bool in_kill        = (!has_fault) && (ctx->state == MMS160_STATE_KILL);
    const bool kill_cool      = in_kill && (ctx->cooldown_cnt > 0u);
    const bool kill_recov     = in_kill && (ctx->cooldown_cnt == 0u) && l01_auth;
    const bool trap_active    = (!has_fault) && (!in_kill) && (accum_scars != 0u) && (!clr_trap_ok);
    const bool norm_branch    = (!has_fault) && (!in_kill) && (!trap_active);

    const uint8_t next_scar =
        ((kill_recov && clr_trap_ok) || (norm_branch && clr_trap_ok)) ? 0u : accum_scars;

    const uint16_t cal_mask    = (uint16_t)(pi_comb & (uint16_t)(~MMS160_PI_UNVERIFIED_BOOT));
    const bool     cal_clean   = (!claim_open) && (cal_mask == 0u) && (next_scar == 0u);
    const bool     open_ok     = norm_branch && claim_open && (pi_comb == 0u) && rail_p && (!rail_n) && hpis_permit;
    const uint8_t  kill_rec_st = ((accum_scars != 0u) && (!l01_clrtrap)) ? MMS160_STATE_TRAP : MMS160_STATE_HOLD;

    const uint8_t next_state =
        has_fault   ? MMS160_STATE_KILL :
        in_kill     ? (kill_recov ? kill_rec_st : MMS160_STATE_KILL) :
        trap_active ? MMS160_STATE_TRAP :
        open_ok     ? MMS160_STATE_OPEN :
                      MMS160_STATE_HOLD;

    const uint8_t next_fault =
        has_fault  ? new_fault :
        kill_recov ? MMS160_FAULT_NONE :
                     ctx->fault_code;

    const uint8_t next_cool =
        has_fault ? MMS160_COOLDOWN_STEPS :
        kill_cool ? (uint8_t)(ctx->cooldown_cnt - 1u) :
                    ctx->cooldown_cnt;

    const uint8_t next_boot =
        (has_fault || in_kill)        ? 0u :
        trap_active                   ? ctx->boot_verified :
        (norm_branch && clr_trap_ok)  ? (cal_clean ? 1u : 0u) :
        (norm_branch && cal_clean)    ? 1u :
                                        ctx->boot_verified;

    const int16_t u_lim  = bad_params ? 0 : in->u_max;
    const int16_t u_clmp = mms160_clamp_i16(in->u_cmd, u_lim);
    const int16_t next_u = open_ok ? u_clmp : 0;

    ctx->prev_l01_req = l01_req ? 1u : 0u;
    if (!non_mono) {
        ctx->last_seq_tick = in->seq_tick;
        ctx->seq_started   = 1u;
    }

    const bool wal_l01_ev = kill_recov || (norm_branch && clr_trap_ok);
    uint32_t wal_h = ctx->wal_head;
    uint16_t wal_c = ctx->wal_count;
    if (wal_l01_ev) {
        wal_h = mms160_wal_mix32(
            wal_h, in->seq_tick, in->l01_token,
            kill_recov ? kill_rec_st : MMS160_STATE_HOLD,
            0u, margin_pages
        );
        wal_c = (wal_c == 0xFFFFu) ? 0xFFFFu : (uint16_t)(wal_c + 1u);
    }
    if (open_ok) {
        wal_h = mms160_wal_mix32(
            wal_h, in->seq_tick, in->wit_id,
            MMS160_STATE_OPEN, (uint16_t)next_u, in->candidate_x
        );
        wal_c = (wal_c == 0xFFFFu) ? 0xFFFFu : (uint16_t)(wal_c + 1u);
    }

    ctx->state            = next_state;
    ctx->scar_mask        = next_scar;
    ctx->fault_code       = next_fault;
    ctx->cooldown_cnt     = next_cool;
    ctx->boot_verified    = next_boot;
    ctx->u_out_reg        = next_u;
    ctx->pi_comb_reg      = pi_comb;
    ctx->margin_num_reg   = margin_pages;
    ctx->landauer_req_reg = landauer_req_uj;
    ctx->wal_head         = wal_h;
    ctx->wal_count        = wal_c;

    out->state           = next_state;
    out->actuate_5v      = (next_state == MMS160_STATE_OPEN) ? 1u : 0u;
    out->weir_dump       = (weir_hit || (next_fault == MMS160_FAULT_WEIR_OVERFLOW)) ? 1u : 0u;
    out->scar_mask       = next_scar;
    out->fault_code      = next_fault;
    out->cooldown_cnt    = next_cool;
    out->cgroup_zone     = cgroup_zone;
    out->roundtrip_ok    = roundtrip_ok ? 1u : 0u;
    out->wal_appended    = (wal_l01_ev || open_ok) ? 1u : 0u;
    out->voltage_mv      = (next_state == MMS160_STATE_OPEN) ? 5000u : 0u;
    out->u_out           = next_u;
    out->pi_comb         = pi_comb;
    out->margin_pages    = margin_pages;
    out->landauer_req_uj = landauer_req_uj;
    out->wal_count       = wal_c;
    out->wal_head        = wal_h;
}

#endif /* MOTHERBOARD_MMU_SLUICE_H */
