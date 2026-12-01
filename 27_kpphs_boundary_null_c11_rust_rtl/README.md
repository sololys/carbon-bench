# Cell 27 — `kpphs_boundary_null`: Kernel-Projected Port-Hamiltonian Boundary-Null Sluice

Deterministic zero-float hardware-software realization of **Kernel-Projected Port-Hamiltonian Systems with Boundary-Null Selection** across ISO C11 (`kpphs_boundary_null.h`), `#![no_std]` Rust (`kpphs_boundary_null.rs`), and synthesizable `iCE40UP5K` SystemVerilog RTL (`kpphs_boundary_null_sluice.sv` + `upduino_kpphs_top.sv` @ `24.00 MHz`).

## Five Fractures Caught & Welded Shut

1. **Missing `$-\Lambda^\top P_K$` & Unbounded Costate in `$H_{\text{eff}}$`:** Couples $(q, p, K)$ in a joint block-diagonal Port-Hamiltonian Onsager dissipation structure (`\dot{H}_{\text{eff}} \le u^\top y`) and latches `TRAP (0x5A)` if structural misfit hides in a dark subspace (`N_O > 0` while `[H_X, O_K] == 0`).
2. **Trace Leak (`\sum E_i \neq I`) in Kernel-Weighted POVM:** Pairs pass weight $W_{\text{pass}} = D_\alpha D_{\mathcal{O}}$ with explicit complementary `HOLD`/null weight $W_\perp = N_\alpha N_{\mathcal{O}}$ so $W_{\text{pass}} + W_\perp \equiv W_{\text{tot}}$ (`\operatorname{Tr} = 1`) on every clock cycle.
3. **Closed-Boundary Pole (`h == 0`) & False Actuation Equivalence:** Enforces strict interior positivity $N_h > 0$ (`N_h <= 0 -> 1-cycle KILL`) and one-way witness gating (`O_K == 0` without `W_ext` rests safely in `HOLD 0x3C`, `u = 0`).
4. **Deadband Freeze & `INT_MIN` Negation UB in `trunc_s(Delta)`:** Replaces raw `|Delta| >> s` (which stalls forever when $0 < |\Delta| < 2^s$) with widened signed `step_s(Delta) = sgn(Delta) * max(1, |Delta| >> s)` for $\Delta \neq 0$, reaching exact $N_{\mathcal{O}} = 0$ with zero negative bias.
5. **Non-Portable `__int128` & 1-Cycle FPGA Multiplier Explosion:** Implements portable two-limb `kpphs_mul64_u128` in C11/Rust, 1-cycle emergency `KILL` quench ($1 \prec \odot$), and a zero-DSP (`0 / 8 SB_MAC16`) shift-add matrix/Frobenius/cross-multiplication pipeline (`3,174 / 5,280` LCs = `60%`, `0 / 8 SB_MAC16` DSPs, `27.41 MHz` `nextpnr` / `27.47 MHz` `icetime` STA against `24.00 MHz` on `UPduino v3.1`).

## Verification

```bash
python3 -B 135_kpphs_boundary_null_gate.py
```
