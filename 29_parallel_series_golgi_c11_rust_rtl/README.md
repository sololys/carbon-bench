# Cell 29 — `psg_golgi`: Parallel Spindle Impedance & Series Golgi Consequence Sluice

Deterministic zero-float hardware-software realization of **Parallel Impedance and Series Consequence Severance** across ISO C11 (`psg_golgi.h`), `#![no_std]` Rust (`psg_golgi.rs`), and synthesizable `iCE40UP5K` SystemVerilog RTL (`psg_golgi_sluice.sv` + `upduino_psg_top.sv` @ `24.00 MHz`).

## Six Fractures Caught & Welded Shut

1. **Isometric Stall Blindness in Pure Parallel Guardrails (`R_Sigma == 0` while `F_series >= F_Golgi`):** Pairs a parallel box-clamped haptic restoring loop (`F_haptic = k_imp * R_Sigma` in `HOLD 0x3C`, `u = 0 mV`) with an in-line series Golgi tension comparator (`f_series >= f_golgi_max -> 1-cycle KILL 0x00`), catching rigid interior stalls where position-only filters see zero excursion.
2. **Irrational $\sqrt{3}$ Drift in Cartesian $C_6$ Reflections:** Replaces lossy fixed-point $60^\circ$ rotation matrices with exact 3-axis hexagonal integer coordinates (`q1 + q2 + q3 == 0`) where all three reflections $\hat{R}_1, \hat{R}_2, \hat{R}_3$ are multiplier-free wire swaps (`XOR == 0` across `[-32768, 32767]^3`), isolating lattice defects (`|q1 + q2 + q3| != 0`) and damping exhaustion (`gamma < gamma_min`) into per-channel `TRAP (0x5A)`.
3. **Poincare Horizon Overflow at `INT16_MIN` & Ghost-Win Laundering:** Widens signed `int16_t` coordinates to 32-bit prior to negation so `r_sq = |q1|^2 + |q2|^2 + |q3|^2 <= 3,221,225,472 < 2^32` never overflows even at `-32768`, while quarantining locally positive moves with negative net integrity payoff (`U_net = u_gain - c_cost < 0`) to `TRAP (0x5A)` under `KILL > TRAP > HOLD > OPEN`.
4. **Warm Pin-10 Reset Bypass & 58-Cycle `OPEN` Hang Under Shift-Add:** Separates cold power-on reset (`!por_rst_n`) from warm Pin-10 reset (`!logic_rst_n` aborts in-flight FSM to `S_IDLE` + `0 mV` `HOLD` while preserving `kill_latched`, `trap_latched`, and `last_n`), drops `gate_out <= HOLD (0 mV)` on cycle 1 of `eval_start` prior to `S_MUL`, and aborts `S_MUL` to `S_IDLE + KILL` in 1 cycle on `ext_kill_in` or mid-`core_busy` SPI CRC collisions via strictly 2-FF synchronized CDC chains.
5. **Degenerate Zero-Threshold Bypass & 1-Frame Airlock Shortcut:** Rejects any zero safety threshold (`k_imp == 0`, `gamma_min == 0`, `airlock_req == 0`, `f_golgi_max == 0`, or `r_sq_max == 0` -> `KILL 0x00`, `PSG_RSN_ZERO_THRESHOLD`, while preserving `box_lim == 0` origin point-box), enforces a 4-frame mandatory cognitive airlock dwell (`25 * 4 = 100`) on `UPduino v3.1`, and saturates `commit_count` at `0xFFFF`.
6. **Durable-First (`fsync < RAM < ACK`) Mode-`0600` WAL:** Hashes full 3-axis coordinates `(q1, q2, q3)`, `wit_tag`, `cand_tag`, and `i_act` into a 256-byte `SHA-256` record written via an `EINTR`-safe loop and `POSIX fsync()` *before* updating `sha256_head` in RAM; verified against `/dev/full` `ENOSPC` fault injection (`2,119 / 5,280` LCs = `40%`, `0 / 8 SB_MAC16` DSPs, `26.62 MHz` `nextpnr` / `26.81 MHz` `icetime` STA against `24.00 MHz` on `UPduino v3.1`).

## Verification

```bash
python3 -B 137_parallel_series_golgi_gate.py
```
