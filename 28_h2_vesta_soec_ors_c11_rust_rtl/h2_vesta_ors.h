/* ============================================================================
 * carbon-bench // Cell 28 — h2_vesta_ors.h
 * H2-VESTA: 9-Channel Solid-Oxide Electrolysis (SOEC) Kernel-Gated Interlock
 * Zero-Float ISO C11 Reference Sluice + 384 B POSIX fsync Forensic WAL
 *
 * Implements Section 11 of Document 244 (v2.0):
 *   - 9 normalized integer channels z_hat[0..8] in [-60, +60]:
 *     [dT_stack, grad_T, dV_cell, dI_stack, dp_H2, dchi_steam, r_EKF, D_imp, df_clk]
 *   - Exact two-time 2x2 Gram matrix K_gamma[n] = Z_hat^T Z_hat over (z[n-1], z[n])
 *     fitting losslessly in signed int16_t (9 * 60^2 = 32,400 <= 32,767).
 *   - Squared Frobenius drift N_drift = ||K_gamma - K_ref||_F^2 evaluated against
 *     rational tiers tau_1^2 < tau_2^2 via division-free cross-multiplication.
 *   - Strict One-Way Actuation Law: u_H2 != 0 => (OPEN && W_test != empty && Q_th >= tau).
 * ============================================================================ */

#ifndef H2_VESTA_ORS_H
#define H2_VESTA_ORS_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define H2V_GATE_OPEN 0xA5u
#define H2V_GATE_HOLD 0x3Cu
#define H2V_GATE_TRAP 0x5Au
#define H2V_GATE_KILL 0x00u

#define H2V_L01_MAGIC 0x5249534Fu
#define H2V_MAX_CHAN  60

/* Reason codes */
#define H2V_RSN_OPEN_ELECTROLYSIS 0x01u
#define H2V_RSN_L01_RECOVERED     0x02u
#define H2V_RSN_HOLD_DRIFT_BAND   0x10u
#define H2V_RSN_HOLD_THERMAL_WAIT 0x11u
#define H2V_RSN_HOLD_NO_WITNESS   0x12u
#define H2V_RSN_TRAP_SENSOR_DECOUP 0x20u
#define H2V_RSN_TRAP_LATCHED      0x21u
#define H2V_RSN_KILL_LATCHED      0x30u
#define H2V_RSN_KILL_EXT_ESTOP    0x31u
#define H2V_RSN_KILL_REPLAY_CLOCK 0x32u
#define H2V_RSN_KILL_HORIZON      0x33u
#define H2V_RSN_KILL_ENVELOPE_H   0x34u
#define H2V_RSN_KILL_CHAN_BOUND   0x35u
#define H2V_RSN_KILL_DRIFT_TAU2   0x36u
#define H2V_RSN_KILL_SELF_WITNESS 0x37u
#define H2V_RSN_KILL_BAD_PARAM    0x38u
#define H2V_RSN_KILL_BAD_L01      0x39u

typedef struct {
    int8_t   z[9];           /* 9 normalized integer SOEC channels in [-60, +60] */
    uint8_t  ext_kill;
    uint8_t  commit_req;
    uint8_t  ext_wit_ok;
    uint16_t cand_tag;
    uint16_t wit_tag;
    uint32_t n;
    uint32_t n_star;
    int32_t  n_h;            /* Strict interior safety margin h(x,K) > 0 */
    uint16_t q_thermal;      /* Available stack thermal state */
    uint16_t tau_soec;       /* Minimum thermal threshold for SOEC steam splitting */
    int16_t  kref00;         /* Steady-state reference Gram diagonal t_{n-1} */
    int16_t  kref01;         /* Steady-state reference Gram cross-correlation */
    int16_t  kref11;         /* Steady-state reference Gram diagonal t_n */
    uint16_t d_ref;          /* Positive reference denominator scale (> 0) */
    uint32_t n_tau1;         /* OPEN/HOLD squared threshold numerator */
    uint32_t n_tau2;         /* HOLD/KILL squared threshold numerator (> n_tau1) */
    uint16_t d_tau;          /* Squared threshold denominator (> 0) */
    uint8_t  l01_reset_stb;
    uint32_t l01_token;
} h2v_frame_t;

typedef struct {
    int8_t   z_prev[9];
    uint8_t  has_prev;
    uint32_t last_n;
    uint8_t  epoch_started;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint16_t commit_count;
    uint32_t wal_tag;
} h2v_state_t;

typedef struct {
    uint8_t  gate;
    uint8_t  reason;
    uint8_t  u_h2_active;
    uint8_t  kill_latched;
    uint8_t  trap_latched;
    uint16_t commit_count;
    int16_t  kg00;
    int16_t  kg01;
    int16_t  kg11;
    uint64_t n_drift;
    uint32_t wal_tag;
    uint64_t parity_word;
} h2v_out_t;

static inline void h2v_state_init(h2v_state_t *st) {
    for (int i = 0; i < 9; ++i) {
        st->z_prev[i] = 0;
    }
    st->has_prev      = 0u;
    st->last_n        = 0u;
    st->epoch_started = 0u;
    st->kill_latched  = 0u;
    st->trap_latched  = 0u;
    st->commit_count  = 0u;
    st->wal_tag       = 0x48325653u; /* "H2VS" */
}

static inline uint32_t h2v_wal_advance(
    uint32_t prev_wal,
    uint32_t n,
    uint8_t  gate,
    uint8_t  reason,
    uint64_t n_drift,
    int16_t  kg00,
    int16_t  kg01,
    int16_t  kg11,
    uint8_t  is_l01_rec
) {
    uint32_t u00 = (uint32_t)(uint16_t)kg00;
    uint32_t u01 = (uint32_t)(uint16_t)kg01;
    uint32_t u11 = (uint32_t)(uint16_t)kg11;
    uint32_t mix_in = n
        ^ ((uint32_t)gate << 24)
        ^ ((uint32_t)reason << 16)
        ^ (uint32_t)(n_drift & 0xFFFFULL)
        ^ ((u00 ^ (u01 << 5) ^ (u11 << 10)) & 0xFFFFFFFFu)
        ^ (is_l01_rec ? H2V_L01_MAGIC : 0u);
    uint32_t sum_a = (prev_wal + 0x9E3779B9u) & 0xFFFFFFFFu;
    uint32_t s32   = (sum_a + mix_in) & 0xFFFFFFFFu;
    uint32_t rot7  = ((s32 << 7) | (s32 >> 25)) & 0xFFFFFFFFu;
    return (rot7 ^ (s32 >> 11)) & 0xFFFFFFFFu;
}

static inline uint64_t h2v_pack_parity(
    uint8_t  gate,
    uint8_t  reason,
    uint8_t  u_act,
    uint8_t  kill_l,
    uint8_t  trap_l,
    uint16_t commit_cnt,
    uint32_t wal_tag
) {
    uint64_t flags = ((uint64_t)(u_act  & 1u) << 3)
                   | ((uint64_t)(kill_l & 1u) << 2)
                   | ((uint64_t)(trap_l & 1u) << 1);
    return ((uint64_t)gate << 56)
         | ((uint64_t)reason << 48)
         | (flags << 44)
         | ((uint64_t)(commit_cnt & 0x0FFFu) << 32)
         | (uint64_t)wal_tag;
}

static inline h2v_out_t h2v_ors_step(h2v_state_t *st, const h2v_frame_t *f) {
    h2v_out_t o;
    o.kg00 = 0; o.kg01 = 0; o.kg11 = 0;
    o.n_drift = 0ULL;

    /* 1. External copper E-stop overrides everything in 1 cycle */
    if (f->ext_kill != 0u) {
        st->kill_latched = 1u;
        st->wal_tag = h2v_wal_advance(st->wal_tag, f->n, H2V_GATE_KILL, H2V_RSN_KILL_EXT_ESTOP, 0ULL, 0, 0, 0, 0u);
        o.gate = H2V_GATE_KILL; o.reason = H2V_RSN_KILL_EXT_ESTOP; o.u_h2_active = 0u;
        o.kill_latched = 1u; o.trap_latched = st->trap_latched;
        o.commit_count = st->commit_count; o.wal_tag = st->wal_tag;
        o.parity_word = h2v_pack_parity(o.gate, o.reason, 0u, 1u, st->trap_latched, st->commit_count, st->wal_tag);
        return o;
    }

    /* 2. Authenticated Level 01 recovery (strictly rising n, valid horizon & interior h > 0; forged/stale -> KILL) */
    if (f->l01_reset_stb != 0u) {
        int l01_ok = (f->l01_token == H2V_L01_MAGIC)
                  && (!st->epoch_started || f->n > st->last_n)
                  && (f->n <= f->n_star)
                  && (f->n_h > 0);
        if (l01_ok) {
            st->kill_latched  = 0u;
            st->trap_latched  = 0u;
            for (int i = 0; i < 9; ++i) st->z_prev[i] = 0;
            st->has_prev      = 0u;
            st->last_n        = f->n;
            st->epoch_started = 1u;
            st->wal_tag = h2v_wal_advance(st->wal_tag, f->n, H2V_GATE_HOLD, H2V_RSN_L01_RECOVERED, 0ULL, 0, 0, 0, 1u);
            o.gate = H2V_GATE_HOLD; o.reason = H2V_RSN_L01_RECOVERED; o.u_h2_active = 0u;
            o.kill_latched = 0u; o.trap_latched = 0u;
            o.commit_count = st->commit_count; o.wal_tag = st->wal_tag;
            o.parity_word = h2v_pack_parity(o.gate, o.reason, 0u, 0u, 0u, st->commit_count, st->wal_tag);
            return o;
        }
        st->kill_latched = 1u;
        st->wal_tag = h2v_wal_advance(st->wal_tag, f->n, H2V_GATE_KILL, H2V_RSN_KILL_BAD_L01, 0ULL, 0, 0, 0, 0u);
        o.gate = H2V_GATE_KILL; o.reason = H2V_RSN_KILL_BAD_L01; o.u_h2_active = 0u;
        o.kill_latched = 1u; o.trap_latched = st->trap_latched;
        o.commit_count = st->commit_count; o.wal_tag = st->wal_tag;
        o.parity_word = h2v_pack_parity(o.gate, o.reason, 0u, 1u, st->trap_latched, st->commit_count, st->wal_tag);
        return o;
    }

    /* 3. Sticky KILL latch */
    if (st->kill_latched != 0u) {
        st->wal_tag = h2v_wal_advance(st->wal_tag, f->n, H2V_GATE_KILL, H2V_RSN_KILL_LATCHED, 0ULL, 0, 0, 0, 0u);
        o.gate = H2V_GATE_KILL; o.reason = H2V_RSN_KILL_LATCHED; o.u_h2_active = 0u;
        o.kill_latched = 1u; o.trap_latched = st->trap_latched;
        o.commit_count = st->commit_count; o.wal_tag = st->wal_tag;
        o.parity_word = h2v_pack_parity(o.gate, o.reason, 0u, 1u, st->trap_latched, st->commit_count, st->wal_tag);
        return o;
    }

    /* 4. 1-Cycle Hard Pre-Checks */
    int chan_oob = 0;
    for (int i = 0; i < 9; ++i) {
        if (f->z[i] < -H2V_MAX_CHAN || f->z[i] > H2V_MAX_CHAN) {
            chan_oob = 1;
        }
    }

    uint8_t kill_rsn = 0u;
    if (st->epoch_started && f->n <= st->last_n) {
        kill_rsn = H2V_RSN_KILL_REPLAY_CLOCK;
    } else if (f->n > f->n_star) {
        kill_rsn = H2V_RSN_KILL_HORIZON;
    } else if (f->d_ref == 0u || f->d_tau == 0u || f->n_tau1 == 0u || f->n_tau2 <= f->n_tau1) {
        kill_rsn = H2V_RSN_KILL_BAD_PARAM;
    } else if (f->n_h <= 0) {
        kill_rsn = H2V_RSN_KILL_ENVELOPE_H;
    } else if (chan_oob) {
        kill_rsn = H2V_RSN_KILL_CHAN_BOUND;
    } else if (f->wit_tag != 0u && f->wit_tag == f->cand_tag) {
        kill_rsn = H2V_RSN_KILL_SELF_WITNESS;
    }

    if (kill_rsn != 0u) {
        st->kill_latched = 1u;
        st->wal_tag = h2v_wal_advance(st->wal_tag, f->n, H2V_GATE_KILL, kill_rsn, 0ULL, 0, 0, 0, 0u);
        o.gate = H2V_GATE_KILL; o.reason = kill_rsn; o.u_h2_active = 0u;
        o.kill_latched = 1u; o.trap_latched = st->trap_latched;
        o.commit_count = st->commit_count; o.wal_tag = st->wal_tag;
        o.parity_word = h2v_pack_parity(o.gate, o.reason, 0u, 1u, st->trap_latched, st->commit_count, st->wal_tag);
        return o;
    }

    st->last_n        = f->n;
    st->epoch_started = 1u;

    /* 5. Sticky TRAP latch (KILL > TRAP > HOLD > OPEN) */
    if (st->trap_latched != 0u) {
        st->wal_tag = h2v_wal_advance(st->wal_tag, f->n, H2V_GATE_TRAP, H2V_RSN_TRAP_LATCHED, 0ULL, 0, 0, 0, 0u);
        o.gate = H2V_GATE_TRAP; o.reason = H2V_RSN_TRAP_LATCHED; o.u_h2_active = 0u;
        o.kill_latched = 0u; o.trap_latched = 1u;
        o.commit_count = st->commit_count; o.wal_tag = st->wal_tag;
        o.parity_word = h2v_pack_parity(o.gate, o.reason, 0u, 0u, 1u, st->commit_count, st->wal_tag);
        return o;
    }

    /* 6. Sensor-decoupling TRAP guard: large EKF innovation |z[6]| >= 25 while V, I, Z_imp all read 0 */
    int16_t abs_ekf = (f->z[6] < 0) ? (int16_t)(-f->z[6]) : (int16_t)f->z[6];
    if (abs_ekf >= 25 && f->z[2] == 0 && f->z[3] == 0 && f->z[7] == 0) {
        st->trap_latched = 1u;
        st->wal_tag = h2v_wal_advance(st->wal_tag, f->n, H2V_GATE_TRAP, H2V_RSN_TRAP_SENSOR_DECOUP, 0ULL, 0, 0, 0, 0u);
        o.gate = H2V_GATE_TRAP; o.reason = H2V_RSN_TRAP_SENSOR_DECOUP; o.u_h2_active = 0u;
        o.kill_latched = 0u; o.trap_latched = 1u;
        o.commit_count = st->commit_count; o.wal_tag = st->wal_tag;
        o.parity_word = h2v_pack_parity(o.gate, o.reason, 0u, 0u, 1u, st->commit_count, st->wal_tag);
        return o;
    }

    /* 7. Two-time 9-channel Gram matrix K_gamma = Z_hat^T Z_hat in Sym(2, int16_t)
     * If first sample after boot/recovery (!has_prev), z_prev := z_curr (stationary window). */
    int8_t zp[9];
    for (int i = 0; i < 9; ++i) {
        zp[i] = st->has_prev ? st->z_prev[i] : f->z[i];
    }

    int32_t acc00 = 0, acc01 = 0, acc11 = 0;
    for (int i = 0; i < 9; ++i) {
        int32_t a = (int32_t)zp[i];
        int32_t b = (int32_t)f->z[i];
        acc00 += a * a;
        acc01 += a * b;
        acc11 += b * b;
    }
    int16_t kg00 = (int16_t)acc00;
    int16_t kg01 = (int16_t)acc01;
    int16_t kg11 = (int16_t)acc11;

    int32_t d00 = (int32_t)kg00 - (int32_t)f->kref00;
    int32_t d01 = (int32_t)kg01 - (int32_t)f->kref01;
    int32_t d11 = (int32_t)kg11 - (int32_t)f->kref11;

    uint64_t e00 = (uint64_t)((d00 < 0) ? -d00 : d00);
    uint64_t e01 = (uint64_t)((d01 < 0) ? -d01 : d01);
    uint64_t e11 = (uint64_t)((d11 < 0) ? -d11 : d11);

    uint64_t n_drift = (e00 * e00) + 2ULL * (e01 * e01) + (e11 * e11);

    /* 8. Exact rational three-tier comparison:
     *   KILL: N_drift * D_tau >= N_tau2 * D_ref
     *   HOLD: N_tau1 * D_ref <= N_drift * D_tau < N_tau2 * D_ref
     *   OPEN: N_drift * D_tau <  N_tau1 * D_ref  (&& Q_th >= tau_soec && commit_req && ext_wit_ok) */
    uint64_t lhs_d    = n_drift * (uint64_t)f->d_tau;
    uint64_t rhs_tau1 = (uint64_t)f->n_tau1 * (uint64_t)f->d_ref;
    uint64_t rhs_tau2 = (uint64_t)f->n_tau2 * (uint64_t)f->d_ref;

    if (lhs_d >= rhs_tau2) {
        st->kill_latched = 1u;
        st->wal_tag = h2v_wal_advance(
            st->wal_tag, f->n, H2V_GATE_KILL, H2V_RSN_KILL_DRIFT_TAU2,
            n_drift, kg00, kg01, kg11, 0u
        );
        o.gate = H2V_GATE_KILL; o.reason = H2V_RSN_KILL_DRIFT_TAU2; o.u_h2_active = 0u;
        o.kill_latched = 1u; o.trap_latched = 0u;
        o.commit_count = st->commit_count;
        o.kg00 = kg00; o.kg01 = kg01; o.kg11 = kg11; o.n_drift = n_drift;
        o.wal_tag = st->wal_tag;
        o.parity_word = h2v_pack_parity(o.gate, o.reason, 0u, 1u, 0u, st->commit_count, st->wal_tag);
        return o;
    }

    /* Update sliding window history z_prev <- z_curr inside non-KILL interior */
    for (int i = 0; i < 9; ++i) {
        st->z_prev[i] = f->z[i];
    }
    st->has_prev = 1u;

    uint8_t gate  = H2V_GATE_HOLD;
    uint8_t rsn   = H2V_RSN_HOLD_DRIFT_BAND;
    uint8_t u_act = 0u;

    if (lhs_d >= rhs_tau1) {
        gate = H2V_GATE_HOLD;
        rsn  = H2V_RSN_HOLD_DRIFT_BAND;
    } else if (f->q_thermal < f->tau_soec) {
        gate = H2V_GATE_HOLD;
        rsn  = H2V_RSN_HOLD_THERMAL_WAIT;
    } else if (f->commit_req == 0u || f->ext_wit_ok == 0u || f->wit_tag == 0u || st->commit_count == 0xFFFFu) {
        gate = H2V_GATE_HOLD;
        rsn  = H2V_RSN_HOLD_NO_WITNESS;
    } else {
        gate  = H2V_GATE_OPEN;
        rsn   = H2V_RSN_OPEN_ELECTROLYSIS;
        u_act = 1u;
        st->commit_count = (uint16_t)(st->commit_count + 1u);
    }

    st->wal_tag = h2v_wal_advance(
        st->wal_tag, f->n, gate, rsn, n_drift, kg00, kg01, kg11, 0u
    );

    o.gate = gate; o.reason = rsn; o.u_h2_active = u_act;
    o.kill_latched = 0u; o.trap_latched = 0u;
    o.commit_count = st->commit_count;
    o.kg00 = kg00; o.kg01 = kg01; o.kg11 = kg11; o.n_drift = n_drift;
    o.wal_tag = st->wal_tag;
    o.parity_word = h2v_pack_parity(gate, rsn, u_act, 0u, 0u, st->commit_count, st->wal_tag);
    return o;
}

#if defined(__unix__) || defined(__APPLE__)
#include <fcntl.h>
#include <unistd.h>
#include <string.h>

#define H2V_WAL_REC_BYTES 384u

static inline void h2v_put_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline void h2v_put_le64(uint8_t *p, uint64_t v) {
    h2v_put_le32(p, (uint32_t)(v & 0xFFFFFFFFULL));
    h2v_put_le32(p + 4, (uint32_t)(v >> 32));
}

static inline uint32_t h2v_crc32c_sw(const uint8_t *buf, size_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; ++i) {
        crc ^= (uint32_t)buf[i];
        for (int b = 0; b < 8; ++b) {
            uint32_t mask = (crc & 1u) ? 0x82F63B78u : 0u;
            crc = (crc >> 1) ^ mask;
        }
    }
    return ~crc;
}

static inline int h2v_wal_append_fsync(
    const char *path,
    uint32_t seq,
    const h2v_frame_t *f,
    const h2v_out_t *o
) {
    uint8_t rec[H2V_WAL_REC_BYTES];
    memset(rec, 0, sizeof(rec));
    h2v_put_le32(rec + 0,  0x48325731u); /* "H2W1" */
    h2v_put_le32(rec + 4,  seq);
    h2v_put_le32(rec + 8,  f->n);
    h2v_put_le32(rec + 12, f->n_star);
    h2v_put_le32(rec + 16, (uint32_t)f->n_h);
    for (int i = 0; i < 9; ++i) {
        rec[20 + i] = (uint8_t)f->z[i];
    }
    h2v_put_le64(rec + 32, o->n_drift);
    h2v_put_le64(rec + 40, o->parity_word);
    h2v_put_le32(rec + 48, ((uint32_t)(uint16_t)o->kg00) | (((uint32_t)(uint16_t)o->kg01) << 16));
    h2v_put_le32(rec + 52, (uint32_t)(uint16_t)o->kg11);
    h2v_put_le32(rec + 56, o->wal_tag);
    uint32_t crc = h2v_crc32c_sw(rec, H2V_WAL_REC_BYTES - 4u);
    h2v_put_le32(rec + (H2V_WAL_REC_BYTES - 4u), crc);

    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) return -1;
    ssize_t nw = write(fd, rec, sizeof(rec));
    int sync_rc = fsync(fd);
    int close_rc = close(fd);
    if (nw != (ssize_t)sizeof(rec) || sync_rc != 0 || close_rc != 0) return -1;
    return 0;
}
#endif

#ifdef __cplusplus
}
#endif

#endif /* H2_VESTA_ORS_H */
