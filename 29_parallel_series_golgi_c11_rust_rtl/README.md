# Cell 29 — `psg_golgi`: Parallel Spindle Impedance & Series Golgi Consequence Sluice

Deterministic zero-float hardware-software realization of **Parallel Impedance and Series Consequence Severance** across ISO C11 (`psg_golgi.h`), `#![no_std]` Rust (`psg_golgi.rs`), and synthesizable `iCE40UP5K` SystemVerilog RTL (`psg_golgi_sluice.sv` + `upduino_psg_top.sv` @ `24.00 MHz`).

## Five Fractures Caught & Welded Shut

1. **Isometric Stall Blindness in Pure Parallel Guardrails (`R_Sigma == 0` while `F_series >= F_Golgi`):** Pairs a parallel box-clamped haptic restoring loop (`F_haptic = k_imp * R_Sigma` in `HOLD 0x3C`, `u = 0 mV`) with an in-line series Golgi tension comparator (`f_series >= f_golgi_max -> 1-cycle KILL 0x00`), catching rigid interior stalls where position-only filters see zero excursion.
2. **Irrational $\sqrt{3}$ Drift in Cartesian $C_6$ Reflections:** Replaces lossy fixed-point $60^\circ$ rotation matrices with exact 3-axis hexagonal integer coordinates (`q1 + q2 + q3 == 0`) where all three reflections $\hat{R}_1, \hat{R}_2, \hat{R}_3$ are multiplier-free wire swaps (`XOR == 0` across `[-32768, 32767]^3`), isolating lattice defects (`|q1 + q2 + q3| != 0`) and damping exhaustion (`gamma < gamma_min`) into per-channel `TRAP (0x5A)`.
3. **Poincare Horizon Overflow at `INT16_MIN` & Ghost-Win Laundering:** Widens signed `int16_t` coordinates to 32-bit prior to negation so `r_sq = |q1|^2 + |q2|^2 + |q3|^2 <= 3,221,225,472 < 2^32` never overflows even at `-32768`, while quarantining locally positive moves with negative net integrity payoff (`U_net = u_gain - c_cost < 0`) to `TRAP (0x5A)` under `KILL > TRAP > HOLD > OPEN`.
4. **Welded-Stage Sabotage (`I_act > I_leak` Under Closed Gate) & Airlock Ordering:** Enforces biconditional leakage detection (`prev_gate != OPEN && i_act > i_leak_max -> KILL 0x00`) and evaluates all `KILL`/`TRAP` guards immediately while withholding only `OPEN (0xA5)` behind monotonic cycle dwell (`airlock_acc >= airlock_req`).
5. **Zero-DSP Single-Carry Silicon Pipeline & Monotonic `L01` Anti-Replay:** Implements a nine-stage shift-and-add FSM (`2,113 / 5,280` LCs = `40%`, `0 / 8 SB_MAC16` DSPs, `26.62 MHz` `nextpnr` / `26.90 MHz` `icetime` STA against `24.00 MHz` on `UPduino v3.1`), 192-bit `CRC-16-CCITT` SPI Mode 0 framing, strictly rising `n > last_n` on both normal and `L01` recovery frames, and a 256-byte `SHA-256` `POSIX fsync()` hash chain.

## Verification

```bash
python3 -B 137_parallel_series_golgi_gate.py
```
