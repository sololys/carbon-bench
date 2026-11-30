// ============================================================================
// carbon-bench // Cell 23 — test_etor_rawpacket_rust.rs
// Replays the exact 8,192-byte fsync'ed binary ledger (build_ledger_16x512.bin)
// through the #![no_std], #![forbid(unsafe_code)] Rust RawPacket v0.2 kernel,
// verifies linear RawPacketOpenWitness minting, and emits lockstep stdout.
// ============================================================================

#![forbid(unsafe_code)]

extern crate etor_rawpacket_v02;

use etor_rawpacket_v02::{
    etor_rawpacket_seal_bytes, EtorForensicChain, ETOR_PHASE_OPEN, ETOR_RAWPACKET_SIZE,
};
use std::fs;

fn main() {
    let raw = fs::read("build_ledger_16x512.bin").expect("read build_ledger_16x512.bin");
    assert_eq!(raw.len(), 16 * ETOR_RAWPACKET_SIZE);

    let l01_txt = fs::read_to_string("build_l01_flags.hex").expect("read build_l01_flags.hex");
    let l01_flags: Vec<bool> = l01_txt
        .lines()
        .filter(|l| !l.trim().is_empty())
        .map(|l| l.trim() == "1")
        .collect();
    assert_eq!(l01_flags.len(), 16);

    // Self-check: re-sealing P01 in pure Rust matches C11's SHA-256 byte-for-byte
    let mut p01_copy = [0u8; ETOR_RAWPACKET_SIZE];
    p01_copy.copy_from_slice(&raw[0..ETOR_RAWPACKET_SIZE]);
    p01_copy[480..512].fill(0);
    etor_rawpacket_seal_bytes(&mut p01_copy, &[0u8; 32]);
    assert_eq!(&p01_copy[..], &raw[0..ETOR_RAWPACKET_SIZE]);

    let mut chain = EtorForensicChain::new();
    for v in 0..16usize {
        let mut sector = [0u8; ETOR_RAWPACKET_SIZE];
        sector.copy_from_slice(&raw[v * ETOR_RAWPACKET_SIZE..(v + 1) * ETOR_RAWPACKET_SIZE]);
        let res = chain.audit_step(&sector, true, l01_flags[v]);

        if v == 1 || v == 2 {
            assert_eq!(res.verdict, ETOR_PHASE_OPEN);
            let w = res.witness.expect("OPEN must mint RawPacketOpenWitness");
            assert_eq!(w.sequence_counter(), (v + 1) as u32);
            assert!(w.w_ext_id() != 0);
        } else {
            assert!(
                res.witness.is_none(),
                "Non-OPEN vector P{:02} must never mint RawPacketOpenWitness",
                v + 1
            );
        }

        println!(
            "P{:02} verdict=0x{:02x} faults=0x{:04x} kill={} trap={} seq={}",
            v + 1,
            res.verdict,
            res.fault_mask,
            u8::from(chain.kill_latched),
            u8::from(chain.trap_latched),
            chain.last_seq
        );
    }
}
