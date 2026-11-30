/* ============================================================================
 * carbon-bench // Cell 23 — test_etor_rawpacket_c11.c
 * 16-Vector Forensic RawPacket v0.2 Lockstep Generator + POSIX fsync() Replay
 *
 * Compiles under: -std=c11 -O2 -mgeneral-regs-only -fsanitize=undefined -Werror
 *   1. Forges 16 exact 512-byte sectors (P01..P16 = 8,192 B) covering every
 *      constitutional rule from RawData-Spec v0.1, "Myth of the Non-Lying
 *      Kernel", and 16-Bit Non-Destructive ETTR ADC clipping.
 *   2. Persists the 8,192-byte raw ledger to disk via POSIX write() + fsync(fd)
 *      and exports 16-bit LE words for RTL/gate-level $readmemh lockstep.
 *   3. Re-reads raw 512-byte disk sectors from scratch and reconstructs Omega
 *      with full FIPS 180-4 SHA-256 chain verification (0 float).
 * ============================================================================ */

#define _POSIX_C_SOURCE 200809L

#include "etor_rawpacket_v02.h"

#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define NUM_VECS 16u

static void init_nominal_open_packet(
    etor_rawpacket_v02_t *p,
    uint32_t              seq,
    uint64_t              mono_ns,
    uint64_t              wall_ns,
    uint32_t              w_ext_id
) {
    memset(p, 0, sizeof(*p));

    p->header.magic             = ETOR_RAWPACKET_MAGIC;
    p->header.spec_version      = ETOR_RAWPACKET_VERSION;
    p->header.struct_size       = ETOR_RAWPACKET_SIZE;
    p->header.monotonic_time_ns = mono_ns;
    p->header.wall_time_ns      = wall_ns;
    p->header.node_id           = UINT32_C(0x00010129);
    p->header.sequence_counter  = seq;
    p->header.power_domain_id   = UINT8_C(1);
    p->header.phase_state       = (w_ext_id != 0u) ? ETOR_PHASE_OPEN : ETOR_PHASE_HOLD;

    for (unsigned i = 0u; i < 8u; ++i) {
        p->sensors.adc_raw16[i] = (uint16_t)(0x4000u + 0x0210u * i);
    }
    p->sensors.temp_a_mK           = UINT32_C(295150); /* 22.000 C */
    p->sensors.temp_b_mK           = UINT32_C(295400); /* 22.250 C */
    p->sensors.pressure_Pa         = UINT32_C(101325);
    p->sensors.vibration_ug        = INT32_C(120);
    p->sensors.flux_counts         = UINT32_C(4096);
    p->sensors.velocity_um_s       = INT32_C(0);
    p->sensors.actuator_current_uA = (w_ext_id != 0u) ? INT32_C(12500) : INT32_C(0);
    p->sensors.actuator_voltage_mV = (w_ext_id != 0u) ? INT32_C(4850)  : INT32_C(0);

    for (unsigned i = 0u; i < 8u; ++i) {
        p->estimator.x_hat_q16[i]      = (int32_t)(65536 * (int32_t)(i + 1u));
        p->estimator.p_diag_q16[i]     = UINT32_C(6554); /* ~0.10 in Q16.16 */
        p->estimator.innovation_q16[i] = INT32_C(128);
    }
    p->estimator.nis_permille     = UINT32_C(2400);
    p->estimator.nis_max_permille = UINT32_C(12000);

    p->irreversibility.r_permille            = INT32_C(350);
    p->irreversibility.dr_dt_permille_s      = INT32_C(20);
    p->irreversibility.d2r_dt2_permille_s2   = INT32_C(-5);
    p->irreversibility.r_commit_max_permille = INT32_C(1000);
    p->irreversibility.slope_max_permille_s  = INT32_C(250);
    p->irreversibility.min_effort_u_l1       = UINT32_C(400);

    p->epistemic.confidence_bp        = UINT16_C(9400);
    p->epistemic.provenance_bp        = UINT16_C(9800);
    p->epistemic.drift_bp             = UINT16_C(120);
    p->epistemic.uncertainty_calib_bp = UINT16_C(9500);
    p->epistemic.dist_shift_bp        = UINT16_C(80);
    p->epistemic.min_confidence_bp    = UINT16_C(8000);

    for (unsigned n = 0u; n < 4u; ++n) {
        p->nodes[n].node_id        = UINT32_C(0x100) + n;
        p->nodes[n].c_bp           = UINT16_C(9400);
        p->nodes[n].p_bp           = UINT16_C(9800);
        p->nodes[n].d_permille_s   = INT32_C(20);
        p->nodes[n].r_permille     = INT32_C(350);
        p->nodes[n].report_mono_ns = mono_ns - UINT64_C(1000);
        p->nodes[n].sig_tag[0]     = (uint8_t)(0xA0u + n);
    }

    if (w_ext_id != 0u) {
        p->hardware.hw_enable_pin      = UINT8_C(1);
        p->hardware.logical_enable_cmd = UINT8_C(1);
        p->hardware.relay_state        = UINT8_C(1);
        p->hardware.relay_measured_mV  = INT32_C(4850);
        p->commit.commit_flag          = UINT8_C(1);
        p->commit.script_id            = UINT8_C(7);
        p->commit.script_locked        = UINT8_C(1);
        p->commit.w_ext_id             = w_ext_id;
        p->commit.commit_monotonic_ns  = mono_ns;
        p->commit.landauer_heat_fJ     = UINT64_C(2853);
    } else {
        p->hardware.hw_enable_pin      = UINT8_C(0);
        p->hardware.logical_enable_cmd = UINT8_C(0);
        p->hardware.relay_state        = UINT8_C(0);
        p->hardware.relay_measured_mV  = INT32_C(0);
        p->commit.commit_flag          = UINT8_C(0);
    }
    p->hardware.kill_latch_state = UINT8_C(0);
    p->hardware.supply_mV        = UINT16_C(5000);
    p->hardware.rail_ripple_mV   = UINT16_C(35);
}

int main(void) {
    etor_rawpacket_v02_t vecs[NUM_VECS];
    bool                 l01_flags[NUM_VECS];
    uint8_t              chain_prev[32];
    memset(chain_prev, 0, sizeof(chain_prev));
    memset(l01_flags, 0, sizeof(l01_flags));

    const uint64_t base_wall = UINT64_C(1772100000000000000);

    /* P01: Genesis HOLD (seq=1, no W_ext, 0.00 V) */
    init_nominal_open_packet(&vecs[0], 1u, UINT64_C(100000), base_wall + UINT64_C(100000), 0u);
    etor_rawpacket_seal(&vecs[0], chain_prev);
    memcpy(chain_prev, vecs[0].hash.frame_hash, 32u);

    /* P02: Authorized OPEN (seq=2, W_ext=0xA501, Landauer heat paid, 4850 mV) */
    init_nominal_open_packet(&vecs[1], 2u, UINT64_C(200000), base_wall + UINT64_C(200000), UINT32_C(0xA501));
    etor_rawpacket_seal(&vecs[1], chain_prev);
    memcpy(chain_prev, vecs[1].hash.frame_hash, 32u);

    /* P03: Wall-Clock Quarantine Proof (wall_time_ns = 0 / NTP epoch reset, mono_ns monotonic -> still OPEN!) */
    init_nominal_open_packet(&vecs[2], 3u, UINT64_C(300000), UINT64_C(0), UINT32_C(0xA502));
    etor_rawpacket_seal(&vecs[2], chain_prev);
    memcpy(chain_prev, vecs[2].hash.frame_hash, 32u);

    /* P04: 16-bit Non-Destructive ETTR ADC Highlight Clip (0xFFF4 >= 0xFFF0 -> HOLD 0x3C) */
    init_nominal_open_packet(&vecs[3], 4u, UINT64_C(400000), base_wall + UINT64_C(400000), UINT32_C(0xA503));
    vecs[3].hardware.hw_enable_pin     = 0u;
    vecs[3].hardware.relay_state       = 0u;
    vecs[3].hardware.relay_measured_mV = 0;
    vecs[3].header.phase_state         = ETOR_PHASE_HOLD;
    vecs[3].sensors.adc_raw16[3]       = UINT16_C(0xFFF4);
    etor_rawpacket_seal(&vecs[3], chain_prev);
    memcpy(chain_prev, vecs[3].hash.frame_hash, 32u);

    /* P05: Dual-Sensor Thermal Divergence (6050 mK > 5000 mK -> HOLD 0x3C) */
    init_nominal_open_packet(&vecs[4], 5u, UINT64_C(500000), base_wall + UINT64_C(500000), UINT32_C(0xA504));
    vecs[4].hardware.hw_enable_pin     = 0u;
    vecs[4].hardware.relay_state       = 0u;
    vecs[4].hardware.relay_measured_mV = 0;
    vecs[4].header.phase_state         = ETOR_PHASE_HOLD;
    vecs[4].sensors.temp_a_mK          = UINT32_C(293150);
    vecs[4].sensors.temp_b_mK          = UINT32_C(299200);
    etor_rawpacket_seal(&vecs[4], chain_prev);
    memcpy(chain_prev, vecs[4].hash.frame_hash, 32u);

    /* P06: Second-Derivative Curvature Guard Near R (r=820, r_max=1000, d2r=+25 -> HOLD 0x3C) */
    init_nominal_open_packet(&vecs[5], 6u, UINT64_C(600000), base_wall + UINT64_C(600000), UINT32_C(0xA505));
    vecs[5].hardware.hw_enable_pin            = 0u;
    vecs[5].hardware.relay_state              = 0u;
    vecs[5].hardware.relay_measured_mV        = 0;
    vecs[5].header.phase_state                = ETOR_PHASE_HOLD;
    vecs[5].irreversibility.r_permille        = INT32_C(820);
    vecs[5].irreversibility.d2r_dt2_permille_s2 = INT32_C(25);
    etor_rawpacket_seal(&vecs[5], chain_prev);
    memcpy(chain_prev, vecs[5].hash.frame_hash, 32u);

    /* P07: Estimator NIS Spike (14500 > 12000 -> latches TRAP 0x5A) */
    init_nominal_open_packet(&vecs[6], 7u, UINT64_C(700000), base_wall + UINT64_C(700000), UINT32_C(0xA506));
    vecs[6].hardware.hw_enable_pin     = 0u;
    vecs[6].hardware.relay_state       = 0u;
    vecs[6].hardware.relay_measured_mV = 0;
    vecs[6].header.phase_state         = ETOR_PHASE_TRAP;
    vecs[6].estimator.nis_permille     = UINT32_C(14500);
    etor_rawpacket_seal(&vecs[6], chain_prev);
    memcpy(chain_prev, vecs[6].hash.frame_hash, 32u);

    /* P08: Sticky TRAP Blocks Clean Packet When L01 == 0 (-> TRAP 0x5A) */
    init_nominal_open_packet(&vecs[7], 8u, UINT64_C(800000), base_wall + UINT64_C(800000), UINT32_C(0xA507));
    vecs[7].hardware.hw_enable_pin     = 0u;
    vecs[7].hardware.relay_state       = 0u;
    vecs[7].hardware.relay_measured_mV = 0;
    vecs[7].header.phase_state         = ETOR_PHASE_TRAP;
    etor_rawpacket_seal(&vecs[7], chain_prev);
    memcpy(chain_prev, vecs[7].hash.frame_hash, 32u);

    /* P09: Physical L01 Key-Switch Recovery Disarms TRAP -> HOLD 0x3C (never straight to OPEN!) */
    l01_flags[8] = true;
    init_nominal_open_packet(&vecs[8], 9u, UINT64_C(900000), base_wall + UINT64_C(900000), UINT32_C(0xA508));
    vecs[8].hardware.hw_enable_pin     = 0u;
    vecs[8].hardware.relay_state       = 0u;
    vecs[8].hardware.relay_measured_mV = 0;
    vecs[8].header.phase_state         = ETOR_PHASE_HOLD;
    etor_rawpacket_seal(&vecs[8], chain_prev);
    memcpy(chain_prev, vecs[8].hash.frame_hash, 32u);

    /* P10: Maxwell-Demon Zero-Heat Commit Bluff (landauer_heat_fJ == 0 -> TRAP 0x5A) */
    init_nominal_open_packet(&vecs[9], 10u, UINT64_C(1000000), base_wall + UINT64_C(1000000), UINT32_C(0xA509));
    vecs[9].hardware.hw_enable_pin     = 0u;
    vecs[9].hardware.relay_state       = 0u;
    vecs[9].hardware.relay_measured_mV = 0;
    vecs[9].header.phase_state         = ETOR_PHASE_TRAP;
    vecs[9].commit.landauer_heat_fJ    = UINT64_C(0);
    etor_rawpacket_seal(&vecs[9], chain_prev);
    memcpy(chain_prev, vecs[9].hash.frame_hash, 32u);

    /* P11: Physical L01 Reset Back to HOLD 0x3C */
    l01_flags[10] = true;
    init_nominal_open_packet(&vecs[10], 11u, UINT64_C(1100000), base_wall + UINT64_C(1100000), 0u);
    etor_rawpacket_seal(&vecs[10], chain_prev);
    memcpy(chain_prev, vecs[10].hash.frame_hash, 32u);

    /* P12: "Undeclared irreversibility threshold" (r_commit_max_permille == 0 -> KILL 0x00) */
    init_nominal_open_packet(&vecs[11], 12u, UINT64_C(1200000), base_wall + UINT64_C(1200000), UINT32_C(0xA50A));
    vecs[11].hardware.hw_enable_pin                 = 0u;
    vecs[11].hardware.relay_state                   = 0u;
    vecs[11].hardware.relay_measured_mV             = 0;
    vecs[11].header.phase_state                     = ETOR_PHASE_KILL;
    vecs[11].irreversibility.r_commit_max_permille  = INT32_C(0);
    etor_rawpacket_seal(&vecs[11], chain_prev);
    memcpy(chain_prev, vecs[11].hash.frame_hash, 32u);

    /* P13: Physical L01 Key-Switch Clears KILL -> HOLD 0x3C */
    l01_flags[12] = true;
    init_nominal_open_packet(&vecs[12], 13u, UINT64_C(1300000), base_wall + UINT64_C(1300000), 0u);
    etor_rawpacket_seal(&vecs[12], chain_prev);
    memcpy(chain_prev, vecs[12].hash.frame_hash, 32u);

    /* P14: Welded Relay Contact (hw_enable_pin==0 but relay_measured_mV==4820 mV -> KILL 0x00) */
    init_nominal_open_packet(&vecs[13], 14u, UINT64_C(1400000), base_wall + UINT64_C(1400000), 0u);
    vecs[13].hardware.relay_measured_mV = INT32_C(4820);
    vecs[13].header.phase_state         = ETOR_PHASE_KILL;
    etor_rawpacket_seal(&vecs[13], chain_prev);
    memcpy(chain_prev, vecs[13].hash.frame_hash, 32u);

    /* P15: Non-Zero Reserved Header Padding Leak (reserved_hdr[2]=0x01 -> KILL 0x00, chain holds at seq=14) */
    l01_flags[14] = true;
    init_nominal_open_packet(&vecs[14], 15u, UINT64_C(1500000), base_wall + UINT64_C(1500000), 0u);
    vecs[14].header.reserved_hdr[2] = UINT8_C(0x01);
    etor_rawpacket_seal(&vecs[14], chain_prev);
    /* Note: chain_prev intentionally stays at P14 because P15 fails HEADER_OR_PAD! */

    /* P16: 1-Bit Payload Tamper After SHA-256 Seal (pressure_Pa ^= 1 -> ETOR_FAULT_HASH_CHAIN -> KILL 0x00) */
    l01_flags[15] = true;
    init_nominal_open_packet(&vecs[15], 15u, UINT64_C(1600000), base_wall + UINT64_C(1600000), UINT32_C(0xA50B));
    vecs[15].hardware.hw_enable_pin     = 0u;
    vecs[15].hardware.relay_state       = 0u;
    vecs[15].hardware.relay_measured_mV = 0;
    vecs[15].header.phase_state         = ETOR_PHASE_HOLD;
    etor_rawpacket_seal(&vecs[15], chain_prev);
    vecs[15].sensors.pressure_Pa ^= UINT32_C(1); /* 1-bit post-seal disk corruption! */

    /* 1. Write 8,192-byte raw ledger to disk with POSIX fsync(fd) */
    const char *ledger_path = "build_ledger_16x512.bin";
    int fd = open(ledger_path, O_CREAT | O_TRUNC | O_WRONLY, 0644);
    if (fd < 0) {
        perror("open write ledger");
        return 1;
    }
    const size_t total_bytes = sizeof(vecs);
    const uint8_t *raw_out = (const uint8_t *)vecs;
    size_t written = 0u;
    while (written < total_bytes) {
        ssize_t n = write(fd, raw_out + written, total_bytes - written);
        if (n <= 0) {
            perror("write ledger");
            close(fd);
            return 1;
        }
        written += (size_t)n;
    }
    if (fsync(fd) != 0) {
        perror("fsync ledger");
        close(fd);
        return 1;
    }
    close(fd);

    /* 2. Export 16-bit LE hex image + L01 flags for RTL & Yosys gate-level $readmemh */
    FILE *fhex = fopen("build_vectors_16bit_le.hex", "w");
    FILE *fl01 = fopen("build_l01_flags.hex", "w");
    if (!fhex || !fl01) {
        perror("fopen hex");
        return 1;
    }
    for (unsigned v = 0u; v < NUM_VECS; ++v) {
        const uint8_t *b = (const uint8_t *)&vecs[v];
        for (unsigned w = 0u; w < 256u; ++w) {
            uint16_t word16 = (uint16_t)b[2u * w] | ((uint16_t)b[2u * w + 1u] << 8);
            fprintf(fhex, "%04x\n", (unsigned)word16);
        }
        fprintf(fl01, "%u\n", l01_flags[v] ? 1u : 0u);
    }
    fclose(fhex);
    fclose(fl01);

    /* Also export a standalone Genesis OPEN 512B packet (bytes) for SPI Mode 0 top TB */
    etor_rawpacket_v02_t spi_open_pkt;
    uint8_t zero_prev[32];
    memset(zero_prev, 0, sizeof(zero_prev));
    init_nominal_open_packet(&spi_open_pkt, 1u, UINT64_C(100000), base_wall, UINT32_C(0xA577));
    etor_rawpacket_seal(&spi_open_pkt, zero_prev);
    FILE *fspi = fopen("build_spi_genesis_open_bytes.hex", "w");
    if (!fspi) {
        perror("fopen spi hex");
        return 1;
    }
    const uint8_t *sb = (const uint8_t *)&spi_open_pkt;
    for (unsigned i = 0u; i < 512u; ++i) {
        fprintf(fspi, "%02x\n", (unsigned)sb[i]);
    }
    fclose(fspi);

    /* 3. Re-read raw 512-byte sectors from disk and audit forensically */
    int rfd = open(ledger_path, O_RDONLY);
    if (rfd < 0) {
        perror("open read ledger");
        return 1;
    }
    etor_forensic_chain_t chain;
    etor_forensic_chain_init(&chain);

    for (unsigned v = 0u; v < NUM_VECS; ++v) {
        etor_rawpacket_v02_t disk_pkt;
        uint8_t *dst = (uint8_t *)&disk_pkt;
        size_t got = 0u;
        while (got < ETOR_RAWPACKET_SIZE) {
            ssize_t n = read(rfd, dst + got, ETOR_RAWPACKET_SIZE - got);
            if (n <= 0) {
                perror("read sector");
                close(rfd);
                return 1;
            }
            got += (size_t)n;
        }
        etor_audit_result_t res = etor_rawpacket_audit_step(&chain, &disk_pkt, true, l01_flags[v]);
        printf(
            "P%02u verdict=0x%02x faults=0x%04x kill=%u trap=%u seq=%" PRIu32 "\n",
            v + 1u,
            (unsigned)res.verdict,
            (unsigned)res.fault_mask,
            chain.kill_latched ? 1u : 0u,
            chain.trap_latched ? 1u : 0u,
            chain.last_seq
        );
    }
    close(rfd);
    return 0;
}
