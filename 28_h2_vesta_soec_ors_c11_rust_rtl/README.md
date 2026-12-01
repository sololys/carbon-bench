# Cell 28 — `h2_vesta_soec_ors`: 9-Channel Solid-Oxide Hydrogen Electrolysis Sluice

Deterministic zero-float hardware-software realization of **H₂-VESTA** (Section 11 of *Kernel-Projected Port-Hamiltonian Systems with Boundary-Null Selection*, v2.0) across ISO C11 (`h2_vesta_ors.h`), `#![no_std]` Rust (`h2_vesta_ors.rs`), and synthesizable `iCE40UP5K` SystemVerilog RTL (`h2_vesta_ors_sluice.sv` + `upduino_h2_vesta_top.sv` @ `24.00 MHz`).

## Fractures Caught & Welded Shut

1. **False Biconditional Actuation (`u_H2 != 0 <=> ...`):** Replaces automatic current activation with strict one-way witness gating (`u_H2 != 0 => x_SOEC in A_SOEC && Q_thermal >= tau_SOEC && D_K^2 < tau_1^2 && W_test != empty`), keeping warm standby safely at `0.00 V DC` (`HOLD 0x3C`) when operator/witness authorization is absent.
2. **Float Tolerance Division & Square-Root Drift (`||K_gamma - K_ref||_F`):** Evaluates the 9 normalized integer channels (`dT_stack, grad_T, dV_cell, dI_stack, dp_H2, dchi_steam, r_EKF, D_imp, df_clk` in `[-60, +60]`) as an exact two-time `2x2` Gram matrix in `int16_t` (`9 * 60^2 = 32,400 <= 32,767`) and cross-multiplies squared Frobenius drift against rational $\tau_1^2 < \tau_2^2$ without division or `sqrt`.
3. **Matched-State History Blindness (`x_A(t) == x_B(t)`):** Proves on Vectors 02 vs. 04 that two runs with identical instantaneous 9-channel state $x(t)$ diverge deterministically (`OPEN 0xA5` vs. `HOLD 0x3C`) when upstream Gram history differs.
4. **Sensor Decoupling & Zero-DSP `iCE40UP5K` Timing:** Latches `TRAP (0x5A)` when EKF residual $|r_{\text{EKF}}| \ge 25$ occurs alongside dead voltage/current/impedance channels, and executes across a zero-DSP 1-bit shift-add pipeline verified at `2,625 / 5,280` LCs (`49%`), `0 / 8` DSPs, `33.51 MHz` `nextpnr-ice40` / `33.80 MHz` `icetime` STA (`24/24` + `200/200` `XOR == 0`, `7/7` 128-bit `CRC-16-CCITT` SPI Mode 0) on `UPduino v3.1`.

## Verification

```bash
python3 -B 136_h2_vesta_soec_ors_gate.py
```
