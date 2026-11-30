/* ============================================================================
 * carbon-bench // Cell 23 — etor_rawpacket_v02.h
 * Zero-Float 512-Byte Deterministic Forensic RawPacket & Reconstructor (ISO C11)
 *
 * Completes the three open engineering tasks from RawData-Spec v0.1 (2026-02-26):
 *   1. Exact 512-byte (1 disk sector == 1 iCE40 SB_RAM40_4K BRAM == 8 SHA-256
 *      blocks) binary offset map with ZERO implicit compiler padding (_Static_assert).
 *   2. Zero-float SI-integer & Q16.16 fixed-point replacement of all v0.1 float64
 *      blocks + 16-bit non-destructive ETTR ADC highlight-clipping guard.
 *   3. 10 kHz streaming budget: 512 B * 10,000 Hz = 5,120,000 B/s (5.12 MB/s,
 *      down 35.9x from v0.1's ~184 MB/s dense 32x32 float64 matrices).
 *
 * Enforces the constitutional laws of "Myth of the Non-Lying Kernel":
 *   - Explicit Irreversibility Declaration: r_commit_max <= 0 or slope_max <= 0 -> KILL
 *   - Store Measurement, Not Opinion: reconstructs Omega in {KILL, TRAP, HOLD, OPEN}
 *     purely from raw blocks and audits HardwareChannelBlock (welded relay / rogue cmd)
 *   - Wall-Clock Quarantine: wall_time_ns is hashed for provenance but has zero
 *     input wire into consequence reconstruction.
 * ============================================================================ */

#ifndef ETOR_RAWPACKET_V02_H
#define ETOR_RAWPACKET_V02_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>

#define ETOR_RAWPACKET_MAGIC       UINT32_C(0x52415732) /* "RAW2" LE */
#define ETOR_RAWPACKET_VERSION     UINT16_C(0x0002)
#define ETOR_RAWPACKET_SIZE        512u
#define ETOR_RAWPACKET_HASHED_LEN  480u /* Bytes 0..479 hashed into 480..511 */

/* Reed-Muller RM(1,3) Hamming-distance >= 4 phase/verdict codes */
#define ETOR_PHASE_KILL            UINT8_C(0x00)
#define ETOR_PHASE_HOLD            UINT8_C(0x3C)
#define ETOR_PHASE_TRAP            UINT8_C(0x5A)
#define ETOR_PHASE_REV             UINT8_C(0x66)
#define ETOR_PHASE_OPEN            UINT8_C(0xA5)
#define ETOR_PHASE_COLD            UINT8_C(0xC3)

/* 16-bit Non-Destructive ETTR ADC bounds */
#define ETOR_ADC16_SHORT_FLOOR     UINT16_C(0x0000)
#define ETOR_ADC16_ETTR_CLIP       UINT16_C(0xFFF0)

/* Supply & relay millivolt windows */
#define ETOR_SUPPLY_MIN_MV         UINT16_C(4750)
#define ETOR_SUPPLY_MAX_MV         UINT16_C(5250)
#define ETOR_RIPPLE_MAX_MV         UINT16_C(150)
#define ETOR_RELAY_SAFE_MAX_MV     INT32_C(80)
#define ETOR_RELAY_OPEN_MIN_MV     INT32_C(4750)
#define ETOR_TEMP_DIVERGENCE_MK    UINT32_C(5000)   /* 5.000 K max A/B sensor split */
#define ETOR_TEMP_HARD_MAX_MK      UINT32_C(358150) /* 85.000 C hard thermal KILL */

/* Fault reason bitmask (16-bit exact parity across C11, Rust, and RTL) */
#define ETOR_FAULT_NONE            UINT16_C(0x0000)
#define ETOR_FAULT_HEADER_OR_PAD   UINT16_C(0x0001) /* Bad magic/ver/size/non-zero pad/phase */
#define ETOR_FAULT_SEQ_OR_MONO     UINT16_C(0x0002) /* Non-monotonic clock or seq gap */
#define ETOR_FAULT_HASH_CHAIN      UINT16_C(0x0004) /* SHA-256 prev_hash or frame_hash mismatch */
#define ETOR_FAULT_UNDECLARED_R    UINT16_C(0x0008) /* "Undeclared irreversibility threshold": R_max/slope_max <= 0 */
#define ETOR_FAULT_IRREV_BREACH    UINT16_C(0x0010) /* R >= R_max or dR/dt > slope_max or abort */
#define ETOR_FAULT_HW_MISMATCH     UINT16_C(0x0020) /* Welded relay (>80 mV @ OFF) or rogue HW_EN */
#define ETOR_FAULT_THERMAL_OR_RAIL UINT16_C(0x0040) /* Temp > 85 C or supply rail out of window */
#define ETOR_FAULT_ESTIMATOR_TRAP  UINT16_C(0x0080) /* Zero/neg P_diag or NIS > NIS_max */
#define ETOR_FAULT_COMMIT_TAMPER   UINT16_C(0x0100) /* Unlocked script, future commit_ns, or 0 heat */
#define ETOR_FAULT_ADC_ETTR_CLIP   UINT16_C(0x0200) /* 16-bit ADC highlight clip (>=0xFFF0) or 0x0000 */
#define ETOR_FAULT_SENSOR_DRIFT    UINT16_C(0x0400) /* |TempA - TempB| > 5 K or confidence < min */
#define ETOR_FAULT_CURVATURE_HOLD  UINT16_C(0x0800) /* d2R/dt2 > 0 near R (>80% R_max) -> HOLD */
#define ETOR_FAULT_MISSING_W_EXT   UINT16_C(0x1000) /* No commit_flag or w_ext_id == 0 -> HOLD */

/* 1. [0..39] Global Capture Header (40 bytes) */
typedef struct {
    uint32_t magic;
    uint16_t spec_version;
    uint16_t struct_size;
    uint64_t monotonic_time_ns;
    uint64_t wall_time_ns;
    uint32_t node_id;
    uint32_t sequence_counter;
    uint8_t  power_domain_id;
    uint8_t  phase_state;
    uint8_t  reserved_hdr[6];
} etor_raw_header_t;

/* 2. [40..103] Sensor Primitive Block (64 bytes) */
typedef struct {
    uint16_t adc_raw16[8];
    uint32_t temp_a_mK;
    uint32_t temp_b_mK;
    uint32_t pressure_Pa;
    int32_t  vibration_ug;
    uint32_t flux_counts;
    int32_t  velocity_um_s;
    int32_t  actuator_current_uA;
    int32_t  actuator_voltage_mV;
    int32_t  custom_si[4];
} etor_sensor_block_t;

/* 3. [104..207] Estimator Pre-Gate Block (104 bytes) */
typedef struct {
    int32_t  x_hat_q16[8];
    uint32_t p_diag_q16[8];
    int32_t  innovation_q16[8];
    uint32_t nis_permille;
    uint32_t nis_max_permille;
} etor_estimator_block_t;

/* 4. [208..231] Irreversibility Core Block (24 bytes) */
typedef struct {
    int32_t  r_permille;
    int32_t  dr_dt_permille_s;
    int32_t  d2r_dt2_permille_s2;
    int32_t  r_commit_max_permille;
    int32_t  slope_max_permille_s;
    uint32_t min_effort_u_l1;
} etor_irreversibility_block_t;

/* 5. [232..247] Epistemic Metrics Block (16 bytes) */
typedef struct {
    uint16_t confidence_bp;
    uint16_t provenance_bp;
    uint16_t drift_bp;
    uint16_t uncertainty_calib_bp;
    uint16_t dist_shift_bp;
    uint16_t min_confidence_bp;
    uint32_t reserved_epi;
} etor_epistemic_block_t;

/* 6. [248..407] Distributed Quorum Node Reports (4 * 40 = 160 bytes) */
typedef struct {
    uint32_t node_id;
    uint16_t c_bp;
    uint16_t p_bp;
    int32_t  d_permille_s;
    int32_t  r_permille;
    uint64_t report_mono_ns;
    uint8_t  sig_tag[16];
} etor_node_report_t;

/* 7. [408..423] Hardware Channel Truth Block (16 bytes) */
typedef struct {
    uint8_t  hw_enable_pin;
    uint8_t  logical_enable_cmd;
    uint8_t  kill_latch_state;
    uint8_t  relay_state;
    int32_t  relay_measured_mV;
    uint16_t supply_mV;
    uint16_t rail_ripple_mV;
    uint32_t reserved_hw;
} etor_hardware_block_t;

/* 8. [424..447] Commitment Capture Block (24 bytes) */
typedef struct {
    uint8_t  commit_flag;
    uint8_t  script_id;
    uint8_t  script_locked;
    uint8_t  abort_flag;
    uint32_t w_ext_id;
    uint64_t commit_monotonic_ns;
    uint64_t landauer_heat_fJ;
} etor_commit_block_t;

/* 9. [448..511] Cryptographic SHA-256 Anchor Block (64 bytes) */
typedef struct {
    uint8_t  prev_hash[32];
    uint8_t  frame_hash[32];
} etor_hash_block_t;

/* Complete 512-byte ETOR_RawPacket_v02 */
typedef struct {
    etor_raw_header_t            header;
    etor_sensor_block_t          sensors;
    etor_estimator_block_t       estimator;
    etor_irreversibility_block_t irreversibility;
    etor_epistemic_block_t       epistemic;
    etor_node_report_t           nodes[4];
    etor_hardware_block_t        hardware;
    etor_commit_block_t          commit;
    etor_hash_block_t            hash;
} etor_rawpacket_v02_t;

/* Compile-time proof: exact 512 bytes and zero implicit compiler padding */
_Static_assert(sizeof(etor_raw_header_t)            ==  40u, "header != 40B");
_Static_assert(sizeof(etor_sensor_block_t)          ==  64u, "sensors != 64B");
_Static_assert(sizeof(etor_estimator_block_t)       == 104u, "estimator != 104B");
_Static_assert(sizeof(etor_irreversibility_block_t) ==  24u, "irreversibility != 24B");
_Static_assert(sizeof(etor_epistemic_block_t)       ==  16u, "epistemic != 16B");
_Static_assert(sizeof(etor_node_report_t)           ==  40u, "node_report != 40B");
_Static_assert(sizeof(etor_hardware_block_t)        ==  16u, "hardware != 16B");
_Static_assert(sizeof(etor_commit_block_t)          ==  24u, "commit != 24B");
_Static_assert(sizeof(etor_hash_block_t)            ==  64u, "hash != 64B");
_Static_assert(sizeof(etor_rawpacket_v02_t)         == 512u, "RawPacket != 512B");
_Static_assert(offsetof(etor_rawpacket_v02_t, sensors)         ==  40u, "off 40");
_Static_assert(offsetof(etor_rawpacket_v02_t, estimator)       == 104u, "off 104");
_Static_assert(offsetof(etor_rawpacket_v02_t, irreversibility) == 208u, "off 208");
_Static_assert(offsetof(etor_rawpacket_v02_t, epistemic)       == 232u, "off 232");
_Static_assert(offsetof(etor_rawpacket_v02_t, nodes)           == 248u, "off 248");
_Static_assert(offsetof(etor_rawpacket_v02_t, hardware)        == 408u, "off 408");
_Static_assert(offsetof(etor_rawpacket_v02_t, commit)          == 424u, "off 424");
_Static_assert(offsetof(etor_rawpacket_v02_t, hash)            == 448u, "off 448");
_Static_assert(offsetof(etor_rawpacket_v02_t, hash.frame_hash) == 480u, "off 480");

/* ---- Self-contained FIPS 180-4 SHA-256 (0 external dependencies) ---- */
static inline uint32_t etor_rotr32(uint32_t x, unsigned n) {
    return (x >> n) | (x << (32u - n));
}

static inline void etor_sha256_compress(uint32_t st[8], const uint8_t blk[64]) {
    static const uint32_t K[64] = {
        0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
        0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
        0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
        0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
        0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
        0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
        0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
        0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
    };
    uint32_t w[64];
    for (unsigned i = 0u; i < 16u; ++i) {
        w[i] = ((uint32_t)blk[4u*i] << 24) | ((uint32_t)blk[4u*i+1u] << 16)
             | ((uint32_t)blk[4u*i+2u] << 8) | (uint32_t)blk[4u*i+3u];
    }
    for (unsigned i = 16u; i < 64u; ++i) {
        uint32_t s0 = etor_rotr32(w[i-15u], 7u) ^ etor_rotr32(w[i-15u], 18u) ^ (w[i-15u] >> 3);
        uint32_t s1 = etor_rotr32(w[i-2u], 17u) ^ etor_rotr32(w[i-2u], 19u) ^ (w[i-2u] >> 10);
        w[i] = w[i-16u] + s0 + w[i-7u] + s1;
    }
    uint32_t a=st[0], b=st[1], c=st[2], d=st[3], e=st[4], f=st[5], g=st[6], h=st[7];
    for (unsigned i = 0u; i < 64u; ++i) {
        uint32_t S1 = etor_rotr32(e, 6u) ^ etor_rotr32(e, 11u) ^ etor_rotr32(e, 25u);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + K[i] + w[i];
        uint32_t S0 = etor_rotr32(a, 2u) ^ etor_rotr32(a, 13u) ^ etor_rotr32(a, 22u);
        uint32_t mj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + mj;
        h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
    }
    st[0]+=a; st[1]+=b; st[2]+=c; st[3]+=d; st[4]+=e; st[5]+=f; st[6]+=g; st[7]+=h;
}

static inline void etor_sha256(const uint8_t *msg, size_t len, uint8_t out[32]) {
    uint32_t st[8] = {
        0x6a09e667u,0xbb67ae85u,0x3c6ef372u,0xa54ff53au,
        0x510e527fu,0x9b05688cu,0x1f83d9abu,0x5be0cd19u
    };
    size_t off = 0u;
    while (off + 64u <= len) {
        etor_sha256_compress(st, msg + off);
        off += 64u;
    }
    uint8_t tail[128];
    memset(tail, 0, sizeof(tail));
    size_t rem = len - off;
    if (rem > 0u) {
        memcpy(tail, msg + off, rem);
    }
    tail[rem] = 0x80u;
    size_t blocks = (rem < 56u) ? 1u : 2u;
    uint64_t bits = (uint64_t)len * UINT64_C(8);
    size_t len_pos = blocks * 64u - 8u;
    for (unsigned i = 0u; i < 8u; ++i) {
        tail[len_pos + i] = (uint8_t)((bits >> (56u - 8u * i)) & 0xFFu);
    }
    etor_sha256_compress(st, tail);
    if (blocks == 2u) {
        etor_sha256_compress(st, tail + 64u);
    }
    for (unsigned i = 0u; i < 8u; ++i) {
        out[4u*i]      = (uint8_t)(st[i] >> 24);
        out[4u*i + 1u] = (uint8_t)(st[i] >> 16);
        out[4u*i + 2u] = (uint8_t)(st[i] >> 8);
        out[4u*i + 3u] = (uint8_t)(st[i]);
    }
}

/* Seal prev_hash + compute frame_hash over bytes [0..479] */
static inline void etor_rawpacket_seal(
    etor_rawpacket_v02_t *pkt,
    const uint8_t prev_hash[32]
) {
    memcpy(pkt->hash.prev_hash, prev_hash, 32u);
    etor_sha256((const uint8_t *)pkt, ETOR_RAWPACKET_HASHED_LEN, pkt->hash.frame_hash);
}

static inline bool etor_phase_code_valid(uint8_t ph) {
    return (ph == ETOR_PHASE_KILL) || (ph == ETOR_PHASE_HOLD) ||
           (ph == ETOR_PHASE_TRAP) || (ph == ETOR_PHASE_REV)  ||
           (ph == ETOR_PHASE_OPEN) || (ph == ETOR_PHASE_COLD);
}

typedef struct {
    bool     chain_initialized;
    bool     kill_latched;
    bool     trap_latched;
    uint32_t last_seq;
    uint64_t last_mono_ns;
    uint8_t  last_frame_hash[32];
} etor_forensic_chain_t;

typedef struct {
    uint8_t  verdict;
    uint16_t fault_mask;
} etor_audit_result_t;

static inline void etor_forensic_chain_init(etor_forensic_chain_t *ch) {
    ch->chain_initialized = false;
    ch->kill_latched      = false;
    ch->trap_latched      = false;
    ch->last_seq          = UINT32_C(0);
    ch->last_mono_ns      = UINT64_C(0);
    memset(ch->last_frame_hash, 0, 32u);
}

/* Core Forensic Reconstructor: derives verdict strictly from RawPacket measurements
 * and audits HardwareChannelBlock against software commands (0 float). */
static inline etor_audit_result_t etor_rawpacket_audit_step(
    etor_forensic_chain_t      *ch,
    const etor_rawpacket_v02_t *pkt,
    bool                        verify_sha256_chain,
    bool                        l01_physical_reset
) {
    uint16_t faults = ETOR_FAULT_NONE;

    /* 1. Canonical header, zero-padding & RM(1,3) phase code check */
    bool pad_nonzero = false;
    for (unsigned i = 0u; i < 6u; ++i) {
        if (pkt->header.reserved_hdr[i] != 0u) pad_nonzero = true;
    }
    if (pkt->epistemic.reserved_epi != 0u || pkt->hardware.reserved_hw != 0u) {
        pad_nonzero = true;
    }
    if (pkt->header.magic != ETOR_RAWPACKET_MAGIC ||
        pkt->header.spec_version != ETOR_RAWPACKET_VERSION ||
        pkt->header.struct_size != ETOR_RAWPACKET_SIZE ||
        pkt->header.node_id == 0u ||
        pad_nonzero ||
        !etor_phase_code_valid(pkt->header.phase_state)) {
        faults |= ETOR_FAULT_HEADER_OR_PAD;
    }

    /* 2. Sequence continuity & monotonic nanosecond clock (wall_time_ns IGNORED!) */
    if (!ch->chain_initialized) {
        if (pkt->header.sequence_counter != 1u || pkt->header.monotonic_time_ns == 0u) {
            faults |= ETOR_FAULT_SEQ_OR_MONO;
        }
    } else {
        if (pkt->header.sequence_counter != (ch->last_seq + 1u) ||
            pkt->header.monotonic_time_ns <= ch->last_mono_ns) {
            faults |= ETOR_FAULT_SEQ_OR_MONO;
        }
    }

    /* 3. SHA-256 chain & self-hash verification */
    if (verify_sha256_chain) {
        uint8_t calc_hash[32];
        etor_sha256((const uint8_t *)pkt, ETOR_RAWPACKET_HASHED_LEN, calc_hash);
        uint8_t diff_acc = 0u;
        for (unsigned i = 0u; i < 32u; ++i) {
            diff_acc |= (uint8_t)(calc_hash[i] ^ pkt->hash.frame_hash[i]);
            diff_acc |= (uint8_t)(ch->last_frame_hash[i] ^ pkt->hash.prev_hash[i]);
        }
        if (diff_acc != 0u) {
            faults |= ETOR_FAULT_HASH_CHAIN;
        }
    }

    /* 4. Explicit Irreversibility Declaration ("Undeclared irreversibility threshold") & R-bounds */
    if (pkt->irreversibility.r_commit_max_permille <= 0 ||
        pkt->irreversibility.slope_max_permille_s <= 0) {
        faults |= ETOR_FAULT_UNDECLARED_R;
    } else {
        if (pkt->irreversibility.r_permille < 0 ||
            pkt->irreversibility.r_permille >= pkt->irreversibility.r_commit_max_permille ||
            pkt->irreversibility.dr_dt_permille_s > pkt->irreversibility.slope_max_permille_s ||
            pkt->commit.abort_flag != 0u) {
            faults |= ETOR_FAULT_IRREV_BREACH;
        }
    }

    /* 5. Thermal & supply rail physical limits */
    if (pkt->sensors.temp_a_mK > ETOR_TEMP_HARD_MAX_MK ||
        pkt->sensors.temp_b_mK > ETOR_TEMP_HARD_MAX_MK ||
        pkt->hardware.supply_mV < ETOR_SUPPLY_MIN_MV ||
        pkt->hardware.supply_mV > ETOR_SUPPLY_MAX_MV ||
        pkt->hardware.rail_ripple_mV > ETOR_RIPPLE_MAX_MV) {
        faults |= ETOR_FAULT_THERMAL_OR_RAIL;
    }

    /* 6. Hardware Truth Audit: welded relay, unauthorized HW enable, or kill latch */
    if (pkt->hardware.hw_enable_pin > 1u ||
        pkt->hardware.logical_enable_cmd > 1u ||
        pkt->hardware.kill_latch_state != 0u ||
        (pkt->hardware.hw_enable_pin == 1u && pkt->hardware.logical_enable_cmd == 0u) ||
        (pkt->hardware.hw_enable_pin == 0u && pkt->hardware.relay_measured_mV > ETOR_RELAY_SAFE_MAX_MV) ||
        (pkt->hardware.hw_enable_pin == 1u && pkt->hardware.relay_measured_mV < ETOR_RELAY_OPEN_MIN_MV)) {
        faults |= ETOR_FAULT_HW_MISMATCH;
    }

    /* 7. Estimator covariance sanity & NIS anomaly quarantine (TRAP) */
    bool cov_bad = false;
    for (unsigned i = 0u; i < 8u; ++i) {
        if (pkt->estimator.p_diag_q16[i] == 0u) cov_bad = true;
    }
    if (cov_bad || pkt->estimator.nis_max_permille == 0u ||
        pkt->estimator.nis_permille > pkt->estimator.nis_max_permille) {
        faults |= ETOR_FAULT_ESTIMATOR_TRAP;
    }

    /* 8. Commit integrity (TRAP if tampered commit metadata) */
    if (pkt->commit.commit_flag > 1u ||
        (pkt->commit.commit_flag == 1u && (
            pkt->commit.script_locked != 1u ||
            pkt->commit.commit_monotonic_ns == 0u ||
            pkt->commit.commit_monotonic_ns > pkt->header.monotonic_time_ns ||
            pkt->commit.landauer_heat_fJ == 0u))) {
        faults |= ETOR_FAULT_COMMIT_TAMPER;
    }

    /* 9. 16-bit Non-Destructive ETTR ADC guard (HOLD on highlight clip or rail short) */
    for (unsigned i = 0u; i < 8u; ++i) {
        uint16_t raw = pkt->sensors.adc_raw16[i];
        if (raw == ETOR_ADC16_SHORT_FLOOR || raw >= ETOR_ADC16_ETTR_CLIP) {
            faults |= ETOR_FAULT_ADC_ETTR_CLIP;
        }
    }

    /* 10. Dual-sensor divergence & epistemic confidence floor (HOLD) */
    uint32_t t_diff = (pkt->sensors.temp_a_mK >= pkt->sensors.temp_b_mK)
        ? (pkt->sensors.temp_a_mK - pkt->sensors.temp_b_mK)
        : (pkt->sensors.temp_b_mK - pkt->sensors.temp_a_mK);
    if (t_diff > ETOR_TEMP_DIVERGENCE_MK ||
        pkt->epistemic.confidence_bp < pkt->epistemic.min_confidence_bp) {
        faults |= ETOR_FAULT_SENSOR_DRIFT;
    }

    /* 11. Second-derivative curvature warning near R (>80% R_max with d2R/dt2 > 0 -> HOLD) */
    if (pkt->irreversibility.r_commit_max_permille > 0 &&
        pkt->irreversibility.d2r_dt2_permille_s2 > 0 &&
        (int64_t)pkt->irreversibility.r_permille * INT64_C(5) >=
        (int64_t)pkt->irreversibility.r_commit_max_permille * INT64_C(4)) {
        faults |= ETOR_FAULT_CURVATURE_HOLD;
    }

    /* 12. One-way gate law: OPEN requires explicit commit_flag == 1 && w_ext_id != 0 */
    if (pkt->commit.commit_flag != 1u || pkt->commit.w_ext_id == 0u) {
        faults |= ETOR_FAULT_MISSING_W_EXT;
    }

    /* Also catch software claiming physical HW_EN == 1 when ANY fault/hold bit is set! */
    if (pkt->hardware.hw_enable_pin == 1u && faults != ETOR_FAULT_NONE) {
        faults |= ETOR_FAULT_HW_MISMATCH;
    }

    const uint16_t kill_bits = (uint16_t)(
        ETOR_FAULT_HEADER_OR_PAD | ETOR_FAULT_SEQ_OR_MONO | ETOR_FAULT_HASH_CHAIN |
        ETOR_FAULT_UNDECLARED_R  | ETOR_FAULT_IRREV_BREACH | ETOR_FAULT_HW_MISMATCH |
        ETOR_FAULT_THERMAL_OR_RAIL
    );
    const uint16_t trap_bits = (uint16_t)(
        ETOR_FAULT_ESTIMATOR_TRAP | ETOR_FAULT_COMMIT_TAMPER
    );

    /* Advance chain tracking when sequence & hash are valid */
    if ((faults & (uint16_t)(ETOR_FAULT_SEQ_OR_MONO | ETOR_FAULT_HASH_CHAIN | ETOR_FAULT_HEADER_OR_PAD)) == 0u) {
        ch->chain_initialized = true;
        ch->last_seq          = pkt->header.sequence_counter;
        ch->last_mono_ns      = pkt->header.monotonic_time_ns;
        memcpy(ch->last_frame_hash, pkt->hash.frame_hash, 32u);
    }

    etor_audit_result_t res;
    res.fault_mask = faults;

    if ((faults & kill_bits) != 0u) {
        ch->kill_latched = true;
        res.verdict      = ETOR_PHASE_KILL;
        return res;
    }

    /* Physical Level 01 recovery disarms latches strictly to HOLD (0x3C), never OPEN */
    if (l01_physical_reset) {
        if ((faults & trap_bits) != 0u) {
            ch->trap_latched = true;
            res.verdict      = ETOR_PHASE_TRAP;
        } else {
            ch->kill_latched = false;
            ch->trap_latched = false;
            res.verdict      = ETOR_PHASE_HOLD;
        }
        return res;
    }

    if (ch->kill_latched) {
        res.verdict = ETOR_PHASE_KILL;
    } else if ((faults & trap_bits) != 0u || ch->trap_latched) {
        ch->trap_latched = true;
        res.verdict      = ETOR_PHASE_TRAP;
    } else if (faults != ETOR_FAULT_NONE) {
        res.verdict = ETOR_PHASE_HOLD;
    } else {
        res.verdict = ETOR_PHASE_OPEN;
    }
    return res;
}

#endif /* ETOR_RAWPACKET_V02_H */
