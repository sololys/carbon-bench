# Cell 26 — `acc_gate_v03`: AI-to-AI Capsule DSL, Airlock & Spade–Hage Sluice

Deterministic hardware-software co-design realization of **Alphabet–Creative-Core v0.3** across ISO C11 (`acc_gate_v03.h`), `#![no_std]` Rust (`acc_gate_v03.rs`), and synthesizable `iCE40UP5K` SystemVerilog RTL (`acc_gate_v03_sluice.sv` + `upduino_acc_gate_v03_top.sv` @ `24.00 MHz`).

## Six Fractures Caught & Welded Shut

1. **Signed `int64_t` Overflow on `gain.den * 65535` & Non-Portable `__int128`:** Canonicalizes rational bounds in `u16 / u16` (`(2^16 - 1)^3 < 2^48`), evaluated in portable `uint64_t` (`-std=c11 -pedantic`) with zero overflow.
2. **4x `64x64->128` DSP Explosion on `iCE40UP5K`:** Replaces combinational 128-bit multipliers (`> 8 SB_MAC16` DSPs) with a 20-cycle 5-stage shift-add MDU + split `24+24` `65,535` comparator (`2,146 / 5,280` LCs = `40%`, `0 / 8 SB_MAC16` DSPs, `35.11 MHz` `nextpnr` / `34.98 MHz` `icetime` STA against `24.00 MHz`).
3. **Stateless `n >= n0` Replay:** Enforces hardware-latched `last_n` monotonicity (`n <= last_n -> KILL`) across both candidate frames and Level 01 (`0x5249534F`) recovery (`n <= last_n` or forged `l01_token` -> immediate `KILL`).
4. **Unlatched Trojan-Garden (`False Spade`) `TRAP`:** Latches `trap_latched` (`0x5A`) whenever `declared >= 700` promille meets `measured <= 300` promille or $L_1 > \text{tol}_k$, under strict `KILL > TRAP > HOLD > OPEN` priority.
5. **`INT32_MIN` Negation UB in `TBF`/`MRN`:** Uses 33-bit / 64-bit signed bounds and zero-ward power-of-two retraction (`-4123 -> -4120`).
6. **Self-Witnessing & Unsynchronized Reset:** Rejects `wit == cand` (`SELF_WITNESS -> KILL`), requires `"w_ext_"` prefix (`HOLD` otherwise), and isolates raw `async_kill_n_pin` behind a single 2-FF synchronizer + sub-cycle `SB_DFFES` cut.

## Verification

```bash
python3 -B 134_acc_gate_v03_spade_airlock_gate.py
```
