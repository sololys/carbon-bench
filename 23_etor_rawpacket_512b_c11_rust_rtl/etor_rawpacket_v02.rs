// ============================================================================
// carbon-bench // Cell 23 — etor_rawpacket_v02.rs
// Zero-Float, #![no_std], #![forbid(unsafe_code)] 512-Byte RawPacket v0.2 Kernel
//
// Bit-identical twin of etor_rawpacket_v02.h and etor_rawpacket_bram_sluice.sv.
// Decodes raw &[u8; 512] little-endian sectors without unsafe transmutes,
// verifies FIPS 180-4 SHA-256 over [0..480], enforces Wall-Clock Quarantine,
// 16-bit ETTR ADC clipping guards, HardwareChannelBlock truth checks, and
// mints a linear RawPacketOpenWitness token strictly when verdict == 0xA5.
// ============================================================================

#![no_std]
#![forbid(unsafe_code)]

pub const ETOR_RAWPACKET_MAGIC: u32 = 0x5241_5732; // "RAW2" LE
pub const ETOR_RAWPACKET_VERSION: u16 = 0x0002;
pub const ETOR_RAWPACKET_SIZE: usize = 512;
pub const ETOR_RAWPACKET_HASHED_LEN: usize = 480;

pub const ETOR_PHASE_KILL: u8 = 0x00;
pub const ETOR_PHASE_HOLD: u8 = 0x3C;
pub const ETOR_PHASE_TRAP: u8 = 0x5A;
pub const ETOR_PHASE_REV: u8 = 0x66;
pub const ETOR_PHASE_OPEN: u8 = 0xA5;
pub const ETOR_PHASE_COLD: u8 = 0xC3;

pub const ETOR_ADC16_SHORT_FLOOR: u16 = 0x0000;
pub const ETOR_ADC16_ETTR_CLIP: u16 = 0xFFF0;

pub const ETOR_SUPPLY_MIN_MV: u16 = 4750;
pub const ETOR_SUPPLY_MAX_MV: u16 = 5250;
pub const ETOR_RIPPLE_MAX_MV: u16 = 150;
pub const ETOR_RELAY_SAFE_MAX_MV: i32 = 80;
pub const ETOR_RELAY_OPEN_MIN_MV: i32 = 4750;
pub const ETOR_TEMP_DIVERGENCE_MK: u32 = 5000;
pub const ETOR_TEMP_HARD_MAX_MK: u32 = 358_150;

pub const ETOR_FAULT_NONE: u16 = 0x0000;
pub const ETOR_FAULT_HEADER_OR_PAD: u16 = 0x0001;
pub const ETOR_FAULT_SEQ_OR_MONO: u16 = 0x0002;
pub const ETOR_FAULT_HASH_CHAIN: u16 = 0x0004;
pub const ETOR_FAULT_UNDECLARED_R: u16 = 0x0008;
pub const ETOR_FAULT_IRREV_BREACH: u16 = 0x0010;
pub const ETOR_FAULT_HW_MISMATCH: u16 = 0x0020;
pub const ETOR_FAULT_THERMAL_OR_RAIL: u16 = 0x0040;
pub const ETOR_FAULT_ESTIMATOR_TRAP: u16 = 0x0080;
pub const ETOR_FAULT_COMMIT_TAMPER: u16 = 0x0100;
pub const ETOR_FAULT_ADC_ETTR_CLIP: u16 = 0x0200;
pub const ETOR_FAULT_SENSOR_DRIFT: u16 = 0x0400;
pub const ETOR_FAULT_CURVATURE_HOLD: u16 = 0x0800;
pub const ETOR_FAULT_MISSING_W_EXT: u16 = 0x1000;

const SHA256_K: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

#[inline]
fn sha256_compress(st: &mut [u32; 8], blk: &[u8; 64]) {
    let mut w = [0u32; 64];
    let mut i = 0usize;
    while i < 16 {
        let b = 4 * i;
        w[i] = u32::from_be_bytes([blk[b], blk[b + 1], blk[b + 2], blk[b + 3]]);
        i += 1;
    }
    while i < 64 {
        let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
        let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16]
            .wrapping_add(s0)
            .wrapping_add(w[i - 7])
            .wrapping_add(s1);
        i += 1;
    }
    let (mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut h) =
        (st[0], st[1], st[2], st[3], st[4], st[5], st[6], st[7]);
    let mut r = 0usize;
    while r < 64 {
        let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
        let ch = (e & f) ^ ((!e) & g);
        let t1 = h
            .wrapping_add(s1)
            .wrapping_add(ch)
            .wrapping_add(SHA256_K[r])
            .wrapping_add(w[r]);
        let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
        let mj = (a & b) ^ (a & c) ^ (b & c);
        let t2 = s0.wrapping_add(mj);
        h = g;
        g = f;
        f = e;
        e = d.wrapping_add(t1);
        d = c;
        c = b;
        b = a;
        a = t1.wrapping_add(t2);
        r += 1;
    }
    st[0] = st[0].wrapping_add(a);
    st[1] = st[1].wrapping_add(b);
    st[2] = st[2].wrapping_add(c);
    st[3] = st[3].wrapping_add(d);
    st[4] = st[4].wrapping_add(e);
    st[5] = st[5].wrapping_add(f);
    st[6] = st[6].wrapping_add(g);
    st[7] = st[7].wrapping_add(h);
}

pub fn etor_sha256_480(msg: &[u8; ETOR_RAWPACKET_HASHED_LEN]) -> [u8; 32] {
    let mut st: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    let mut b = 0usize;
    while b < 7 {
        let mut blk = [0u8; 64];
        blk.copy_from_slice(&msg[64 * b..64 * (b + 1)]);
        sha256_compress(&mut st, &blk);
        b += 1;
    }
    let mut tail = [0u8; 64];
    tail[0..32].copy_from_slice(&msg[448..480]);
    tail[32] = 0x80;
    let bits: u64 = (ETOR_RAWPACKET_HASHED_LEN as u64) * 8;
    tail[56..64].copy_from_slice(&bits.to_be_bytes());
    sha256_compress(&mut st, &tail);

    let mut out = [0u8; 32];
    let mut i = 0usize;
    while i < 8 {
        let be = st[i].to_be_bytes();
        out[4 * i..4 * (i + 1)].copy_from_slice(&be);
        i += 1;
    }
    out
}

pub fn etor_rawpacket_seal_bytes(pkt: &mut [u8; ETOR_RAWPACKET_SIZE], prev_hash: &[u8; 32]) {
    pkt[448..480].copy_from_slice(prev_hash);
    let mut prefix = [0u8; ETOR_RAWPACKET_HASHED_LEN];
    prefix.copy_from_slice(&pkt[0..ETOR_RAWPACKET_HASHED_LEN]);
    let digest = etor_sha256_480(&prefix);
    pkt[480..512].copy_from_slice(&digest);
}

#[inline]
fn rd_u16(p: &[u8; 512], off: usize) -> u16 {
    u16::from_le_bytes([p[off], p[off + 1]])
}

#[inline]
fn rd_u32(p: &[u8; 512], off: usize) -> u32 {
    u32::from_le_bytes([p[off], p[off + 1], p[off + 2], p[off + 3]])
}

#[inline]
fn rd_i32(p: &[u8; 512], off: usize) -> i32 {
    i32::from_le_bytes([p[off], p[off + 1], p[off + 2], p[off + 3]])
}

#[inline]
fn rd_u64(p: &[u8; 512], off: usize) -> u64 {
    u64::from_le_bytes([
        p[off],
        p[off + 1],
        p[off + 2],
        p[off + 3],
        p[off + 4],
        p[off + 5],
        p[off + 6],
        p[off + 7],
    ])
}

#[inline]
fn phase_code_valid(ph: u8) -> bool {
    matches!(
        ph,
        ETOR_PHASE_KILL
            | ETOR_PHASE_HOLD
            | ETOR_PHASE_TRAP
            | ETOR_PHASE_REV
            | ETOR_PHASE_OPEN
            | ETOR_PHASE_COLD
    )
}

/// Linear capability witness: unconstructible outside this module and minted
/// strictly when `verdict == ETOR_PHASE_OPEN (0xA5)` with `fault_mask == 0`.
#[derive(Debug, PartialEq, Eq)]
pub struct RawPacketOpenWitness {
    sequence_counter: u32,
    w_ext_id: u32,
    frame_hash_head: u32,
}

impl RawPacketOpenWitness {
    #[inline]
    pub fn sequence_counter(&self) -> u32 {
        self.sequence_counter
    }
    #[inline]
    pub fn w_ext_id(&self) -> u32 {
        self.w_ext_id
    }
    #[inline]
    pub fn frame_hash_head(&self) -> u32 {
        self.frame_hash_head
    }
}

#[derive(Debug)]
pub struct EtorAuditResult {
    pub verdict: u8,
    pub fault_mask: u16,
    pub witness: Option<RawPacketOpenWitness>,
}

#[derive(Clone, Debug)]
pub struct EtorForensicChain {
    pub chain_initialized: bool,
    pub kill_latched: bool,
    pub trap_latched: bool,
    pub last_seq: u32,
    pub last_mono_ns: u64,
    pub last_frame_hash: [u8; 32],
}

impl EtorForensicChain {
    pub const fn new() -> Self {
        Self {
            chain_initialized: false,
            kill_latched: false,
            trap_latched: false,
            last_seq: 0,
            last_mono_ns: 0,
            last_frame_hash: [0u8; 32],
        }
    }

    pub fn audit_step(
        &mut self,
        pkt: &[u8; ETOR_RAWPACKET_SIZE],
        verify_sha256_chain: bool,
        l01_physical_reset: bool,
    ) -> EtorAuditResult {
        let mut faults: u16 = ETOR_FAULT_NONE;

        // 1. Header [0..39] + zero-padding + RM(1,3) phase code
        let magic = rd_u32(pkt, 0);
        let spec_version = rd_u16(pkt, 4);
        let struct_size = rd_u16(pkt, 6);
        let monotonic_time_ns = rd_u64(pkt, 8);
        // Bytes [16..23] = wall_time_ns: intentionally quarantined (0 gate wires!)
        let node_id = rd_u32(pkt, 24);
        let sequence_counter = rd_u32(pkt, 28);
        let phase_state = pkt[33];

        let mut pad_nonzero = false;
        let mut i = 34usize;
        while i < 40 {
            if pkt[i] != 0 {
                pad_nonzero = true;
            }
            i += 1;
        }
        let reserved_epi = rd_u32(pkt, 244);
        let reserved_hw = rd_u32(pkt, 420);
        if reserved_epi != 0 || reserved_hw != 0 {
            pad_nonzero = true;
        }

        if magic != ETOR_RAWPACKET_MAGIC
            || spec_version != ETOR_RAWPACKET_VERSION
            || (struct_size as usize) != ETOR_RAWPACKET_SIZE
            || node_id == 0
            || pad_nonzero
            || !phase_code_valid(phase_state)
        {
            faults |= ETOR_FAULT_HEADER_OR_PAD;
        }

        // 2. Sequence continuity & monotonic nanosecond clock
        if !self.chain_initialized {
            if sequence_counter != 1 || monotonic_time_ns == 0 {
                faults |= ETOR_FAULT_SEQ_OR_MONO;
            }
        } else if sequence_counter != self.last_seq.wrapping_add(1)
            || monotonic_time_ns <= self.last_mono_ns
        {
            faults |= ETOR_FAULT_SEQ_OR_MONO;
        }

        // 3. FIPS 180-4 SHA-256 chain & frame digest check
        if verify_sha256_chain {
            let mut prefix = [0u8; ETOR_RAWPACKET_HASHED_LEN];
            prefix.copy_from_slice(&pkt[0..ETOR_RAWPACKET_HASHED_LEN]);
            let calc_hash = etor_sha256_480(&prefix);
            let mut diff_acc: u8 = 0;
            let mut k = 0usize;
            while k < 32 {
                diff_acc |= calc_hash[k] ^ pkt[480 + k];
                diff_acc |= self.last_frame_hash[k] ^ pkt[448 + k];
                k += 1;
            }
            if diff_acc != 0 {
                faults |= ETOR_FAULT_HASH_CHAIN;
            }
        }

        // 4. Explicit Irreversibility Declaration ("Undeclared irreversibility threshold") & R-bounds [208..231]
        let r_permille = rd_i32(pkt, 208);
        let dr_dt_permille_s = rd_i32(pkt, 212);
        let d2r_dt2_permille_s2 = rd_i32(pkt, 216);
        let r_commit_max_permille = rd_i32(pkt, 220);
        let slope_max_permille_s = rd_i32(pkt, 224);
        let abort_flag = pkt[427];

        if r_commit_max_permille <= 0 || slope_max_permille_s <= 0 {
            faults |= ETOR_FAULT_UNDECLARED_R;
        } else if r_permille < 0
            || r_permille >= r_commit_max_permille
            || dr_dt_permille_s > slope_max_permille_s
            || abort_flag != 0
        {
            faults |= ETOR_FAULT_IRREV_BREACH;
        }

        // 5. Thermal & supply rail physical limits
        let temp_a_mk = rd_u32(pkt, 56);
        let temp_b_mk = rd_u32(pkt, 60);
        let supply_mv = rd_u16(pkt, 416);
        let rail_ripple_mv = rd_u16(pkt, 418);

        if temp_a_mk > ETOR_TEMP_HARD_MAX_MK
            || temp_b_mk > ETOR_TEMP_HARD_MAX_MK
            || supply_mv < ETOR_SUPPLY_MIN_MV
            || supply_mv > ETOR_SUPPLY_MAX_MV
            || rail_ripple_mv > ETOR_RIPPLE_MAX_MV
        {
            faults |= ETOR_FAULT_THERMAL_OR_RAIL;
        }

        // 6. Hardware Truth Audit [408..423]
        let hw_enable_pin = pkt[408];
        let logical_enable_cmd = pkt[409];
        let kill_latch_state = pkt[410];
        let relay_measured_mv = rd_i32(pkt, 412);

        if hw_enable_pin > 1
            || logical_enable_cmd > 1
            || kill_latch_state != 0
            || (hw_enable_pin == 1 && logical_enable_cmd == 0)
            || (hw_enable_pin == 0 && relay_measured_mv > ETOR_RELAY_SAFE_MAX_MV)
            || (hw_enable_pin == 1 && relay_measured_mv < ETOR_RELAY_OPEN_MIN_MV)
        {
            faults |= ETOR_FAULT_HW_MISMATCH;
        }

        // 7. Estimator covariance sanity & NIS anomaly quarantine [136..207]
        let mut cov_bad = false;
        let mut c = 0usize;
        while c < 8 {
            if rd_u32(pkt, 136 + 4 * c) == 0 {
                cov_bad = true;
            }
            c += 1;
        }
        let nis_permille = rd_u32(pkt, 200);
        let nis_max_permille = rd_u32(pkt, 204);
        if cov_bad || nis_max_permille == 0 || nis_permille > nis_max_permille {
            faults |= ETOR_FAULT_ESTIMATOR_TRAP;
        }

        // 8. Commit integrity [424..447]
        let commit_flag = pkt[424];
        let script_locked = pkt[426];
        let w_ext_id = rd_u32(pkt, 428);
        let commit_monotonic_ns = rd_u64(pkt, 432);
        let landauer_heat_fj = rd_u64(pkt, 440);

        if commit_flag > 1
            || (commit_flag == 1
                && (script_locked != 1
                    || commit_monotonic_ns == 0
                    || commit_monotonic_ns > monotonic_time_ns
                    || landauer_heat_fj == 0))
        {
            faults |= ETOR_FAULT_COMMIT_TAMPER;
        }

        // 9. 16-bit Non-Destructive ETTR ADC guard [40..55]
        let mut a_idx = 0usize;
        while a_idx < 8 {
            let raw = rd_u16(pkt, 40 + 2 * a_idx);
            if raw == ETOR_ADC16_SHORT_FLOOR || raw >= ETOR_ADC16_ETTR_CLIP {
                faults |= ETOR_FAULT_ADC_ETTR_CLIP;
            }
            a_idx += 1;
        }

        // 10. Dual-sensor divergence & epistemic confidence floor [232..243]
        let t_diff = temp_a_mk.abs_diff(temp_b_mk);
        let confidence_bp = rd_u16(pkt, 232);
        let min_confidence_bp = rd_u16(pkt, 242);
        if t_diff > ETOR_TEMP_DIVERGENCE_MK || confidence_bp < min_confidence_bp {
            faults |= ETOR_FAULT_SENSOR_DRIFT;
        }

        // 11. Second-derivative curvature warning near R (>80% R_max with d2R/dt2 > 0)
        if r_commit_max_permille > 0
            && d2r_dt2_permille_s2 > 0
            && (r_permille as i64) * 5 >= (r_commit_max_permille as i64) * 4
        {
            faults |= ETOR_FAULT_CURVATURE_HOLD;
        }

        // 12. One-way gate law: OPEN requires explicit commit_flag == 1 && w_ext_id != 0
        if commit_flag != 1 || w_ext_id == 0 {
            faults |= ETOR_FAULT_MISSING_W_EXT;
        }

        // Catch physical HW_EN == 1 asserted while any fault/hold bit is active
        if hw_enable_pin == 1 && faults != ETOR_FAULT_NONE {
            faults |= ETOR_FAULT_HW_MISMATCH;
        }

        let kill_bits: u16 = ETOR_FAULT_HEADER_OR_PAD
            | ETOR_FAULT_SEQ_OR_MONO
            | ETOR_FAULT_HASH_CHAIN
            | ETOR_FAULT_UNDECLARED_R
            | ETOR_FAULT_IRREV_BREACH
            | ETOR_FAULT_HW_MISMATCH
            | ETOR_FAULT_THERMAL_OR_RAIL;
        let trap_bits: u16 = ETOR_FAULT_ESTIMATOR_TRAP | ETOR_FAULT_COMMIT_TAMPER;

        if (faults & (ETOR_FAULT_SEQ_OR_MONO | ETOR_FAULT_HASH_CHAIN | ETOR_FAULT_HEADER_OR_PAD))
            == 0
        {
            self.chain_initialized = true;
            self.last_seq = sequence_counter;
            self.last_mono_ns = monotonic_time_ns;
            self.last_frame_hash.copy_from_slice(&pkt[480..512]);
        }

        if (faults & kill_bits) != 0 {
            self.kill_latched = true;
            return EtorAuditResult {
                verdict: ETOR_PHASE_KILL,
                fault_mask: faults,
                witness: None,
            };
        }

        if l01_physical_reset {
            if (faults & trap_bits) != 0 {
                self.trap_latched = true;
                return EtorAuditResult {
                    verdict: ETOR_PHASE_TRAP,
                    fault_mask: faults,
                    witness: None,
                };
            }
            self.kill_latched = false;
            self.trap_latched = false;
            return EtorAuditResult {
                verdict: ETOR_PHASE_HOLD,
                fault_mask: faults,
                witness: None,
            };
        }

        if self.kill_latched {
            EtorAuditResult {
                verdict: ETOR_PHASE_KILL,
                fault_mask: faults,
                witness: None,
            }
        } else if (faults & trap_bits) != 0 || self.trap_latched {
            self.trap_latched = true;
            EtorAuditResult {
                verdict: ETOR_PHASE_TRAP,
                fault_mask: faults,
                witness: None,
            }
        } else if faults != ETOR_FAULT_NONE {
            EtorAuditResult {
                verdict: ETOR_PHASE_HOLD,
                fault_mask: faults,
                witness: None,
            }
        } else {
            let head = u32::from_be_bytes([pkt[480], pkt[481], pkt[482], pkt[483]]);
            EtorAuditResult {
                verdict: ETOR_PHASE_OPEN,
                fault_mask: faults,
                witness: Some(RawPacketOpenWitness {
                    sequence_counter,
                    w_ext_id,
                    frame_hash_head: head,
                }),
            }
        }
    }
}
