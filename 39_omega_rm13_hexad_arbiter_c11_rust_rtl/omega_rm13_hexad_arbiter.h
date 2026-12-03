#ifndef OMEGA_RM13_HEXAD_ARBITER_H
#define OMEGA_RM13_HEXAD_ARBITER_H

/* ============================================================================
 * CARBON 148 — omega_rm13_hexad_arbiter.h
 * Kanonisk Reed-Muller RM(1,3) Sekstett-Arbiter over CARBON 142-147
 * Hamming-avstand d_H = 4 ({0x00, 0x3C, 0x5A, 0xA5}), alle 252 ugyldige byter
 * kutter umiddelbart til klebrig KILL (0x00), 2-FF CDC L01-synkronisering,
 * trip-free KILL > TRAP > HOLD > OPEN, 0 float, kun usignerte skift.
 * ============================================================================ */

#include <stdint.h>
#include <stdbool.h>

typedef enum {
    RM13_GATE_KILL = 0x00u,
    RM13_GATE_HOLD = 0x3Cu,
    RM13_GATE_TRAP = 0x5Au,
    RM13_GATE_OPEN = 0xA5u
} rm13_gate_t;

#ifndef WAVE_LAW_MASS_SLUICE_H
#ifndef GATE_KILL
#define GATE_KILL RM13_GATE_KILL
#define GATE_HOLD RM13_GATE_HOLD
#define GATE_TRAP RM13_GATE_TRAP
#define GATE_OPEN RM13_GATE_OPEN
#endif
#endif

typedef struct {
    bool     eval_valid;
    bool     ext_kill_in;
    bool     l01_key_raw;
    bool     wit_valid;      /* Uavhengig HPIS / ekstern vitne-bekreftelse */
    uint8_t  ch_states[6];   /* [0]=C142, [1]=C143, [2]=C144, [3]=C145, [4]=C146, [5]=C147 */
    uint32_t seq_tick;
} hexad_sample_t;

typedef struct {
    bool        kill_latched;
    bool        trap_latched;
    bool        boot_verified;
    bool        tick_seeded;
    bool        l01_s0;
    bool        l01_s1;
    bool        l01_prev;
    uint32_t    last_tick;
    uint32_t    wal_crc_head;
    uint8_t     fault_mask;  /* Bit 0..5 = feilende kanal, Bit 6 = kodeordfeil, Bit 7 = ext/seq */
    rm13_gate_t state;
    uint16_t    voltage_mv;
} hexad_ctx_t;

static inline bool rm13_is_valid_codeword(uint8_t code) {
    return (code == (uint8_t)RM13_GATE_KILL) ||
           (code == (uint8_t)RM13_GATE_HOLD) ||
           (code == (uint8_t)RM13_GATE_TRAP) ||
           (code == (uint8_t)RM13_GATE_OPEN);
}

static inline void hexad_arbiter_init(hexad_ctx_t *ctx) {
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
    ctx->wal_crc_head  = 0x48313438u;
    ctx->fault_mask    = 0u;
    ctx->state         = RM13_GATE_HOLD;
    ctx->voltage_mv    = 0u;
}

static inline rm13_gate_t hexad_arbiter_step(
    hexad_ctx_t *ctx,
    const hexad_sample_t *in
) {
    if (!ctx) {
        return RM13_GATE_KILL;
    }
    if (!in) {
        ctx->kill_latched = true;
        ctx->fault_mask   = 0x80u;
        ctx->state        = RM13_GATE_KILL;
        ctx->voltage_mv   = 0u;
        return RM13_GATE_KILL;
    }

    /* 2-FF CDC L01-flankedetektor (eksakt syklusparitet mot RTL always_ff) */
    bool l01_rising = ctx->l01_s1 && !ctx->l01_prev;
    ctx->l01_prev   = ctx->l01_s1;
    ctx->l01_s1     = ctx->l01_s0;
    ctx->l01_s0     = in->l01_key_raw;

    uint8_t fmask          = 0u;
    bool    any_invalid_cw = false;
    bool    any_ch_kill    = false;
    bool    any_ch_trap    = false;
    bool    all_ch_open    = true;

    for (uint32_t i = 0u; i < 6u; ++i) {
        uint8_t  c   = in->ch_states[i];
        uint32_t bit = 1u << i;
        if (!rm13_is_valid_codeword(c)) {
            any_invalid_cw = true;
            fmask |= (uint8_t)bit;
        } else if (c == (uint8_t)RM13_GATE_KILL) {
            any_ch_kill = true;
            fmask |= (uint8_t)bit;
        } else if (c == (uint8_t)RM13_GATE_TRAP) {
            any_ch_trap = true;
            all_ch_open = false;
        } else if (c != (uint8_t)RM13_GATE_OPEN) {
            all_ch_open = false;
        }
    }

    if (any_invalid_cw) {
        fmask |= 0x40u;
    }
    if (in->ext_kill_in) {
        fmask |= 0x80u;
    }

    /* 1. Ubetinget hard_fault uavhengig av eval_valid (KILL > RESET) */
    bool hard_fault = in->ext_kill_in || any_invalid_cw || any_ch_kill;
    if (hard_fault) {
        ctx->kill_latched = true;
        ctx->fault_mask   = fmask;
        ctx->state        = RM13_GATE_KILL;
        ctx->voltage_mv   = 0u;
        return RM13_GATE_KILL;
    }

    /* 2. Trip-free L01-reset: aktiv TRAP på noen kanal overstyrer frigivelse av trap_latched! */
    if (l01_rising) {
        ctx->kill_latched  = false;
        ctx->boot_verified = false;
        ctx->fault_mask    = 0u;
        ctx->voltage_mv    = 0u;
        if (any_ch_trap) {
            ctx->trap_latched = true;
            ctx->state        = RM13_GATE_TRAP;
            return RM13_GATE_TRAP;
        }
        ctx->trap_latched = false;
        ctx->state        = RM13_GATE_HOLD;
        return RM13_GATE_HOLD;
    }

    if (ctx->kill_latched) {
        ctx->state      = RM13_GATE_KILL;
        ctx->voltage_mv = 0u;
        return RM13_GATE_KILL;
    }

    /* 3. TRAP fra vilkarlig kanal lases klebrig ogsa utenom eval_valid */
    if (any_ch_trap) {
        ctx->trap_latched = true;
        ctx->state        = RM13_GATE_TRAP;
        ctx->voltage_mv   = 0u;
        return RM13_GATE_TRAP;
    }

    if (!in->eval_valid) {
        ctx->voltage_mv = (ctx->state == RM13_GATE_OPEN && !ctx->trap_latched) ? 5000u : 0u;
        return ctx->state;
    }

    if (ctx->trap_latched) {
        ctx->state      = RM13_GATE_TRAP;
        ctx->voltage_mv = 0u;
        return RM13_GATE_TRAP;
    }

    /* 4. Strengt stigende sekvensteller (også på første ramme etter L01-reset!) */
    if (ctx->tick_seeded && in->seq_tick <= ctx->last_tick) {
        ctx->trap_latched = true;
        ctx->fault_mask  |= 0x80u;
        ctx->state        = RM13_GATE_TRAP;
        ctx->voltage_mv   = 0u;
        return RM13_GATE_TRAP;
    }
    ctx->last_tick   = in->seq_tick;
    ctx->tick_seeded = true;

    /* 5. Obligatorisk oppstarts-HOLD pa forste gyldige ramme */
    if (!ctx->boot_verified) {
        ctx->boot_verified = true;
        ctx->state         = RM13_GATE_HOLD;
        ctx->voltage_mv    = 0u;
        return RM13_GATE_HOLD;
    }

    /* 6. Enstemmig 6x RM(1,3) OPEN (0xA5) + uavhengig eksternt vitne */
    if (!all_ch_open || !in->wit_valid) {
        ctx->state      = RM13_GATE_HOLD;
        ctx->voltage_mv = 0u;
        return RM13_GATE_HOLD;
    }

    ctx->state      = RM13_GATE_OPEN;
    ctx->voltage_mv = 5000u;
    return RM13_GATE_OPEN;
}

#endif /* OMEGA_RM13_HEXAD_ARBITER_H */
