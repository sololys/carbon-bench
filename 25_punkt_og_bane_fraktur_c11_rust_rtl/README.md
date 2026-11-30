# Cell 25 — Punkt-og-Bane Fracture Compiler (`BAR` $\perp$ `NLK` & `400` Frisch Cycles)

Deterministic `0 float`, `0 DSP` hardware-software fracture cell enforcing separation of endpoint validity ($x^* \in K$) from trajectory viability ($\gamma \subset \operatorname{Viab}(K)$) and asymmetric time-domain bifurcation across ISO C11, `#![no_std]` Rust, and `iCE40UP5K-SG48 @ 24.00 MHz` SystemVerilog RTL (`28 / 28 XOR == 0`).

## Six Fractures Caught and Welded Shut

1. **Endpoint-only fallacy & `float sqrt` slew:** Evaluates all 4 waypoints $(x_0, x_1, x_2, x_3)$ against `box_limit`, enforces exact 6-bit LUT square thermal slew $(\operatorname{sq6}(\Delta_k) \ll t_0) \le \dot{Q}_{\text{cool,max}}$, checks 3D Stiefel column-space reachability, and cuts backwards-propagating ghost waves ($\omega = -k < 0$) via 1st-order directional wave lock.
2. **Unlatched `KILL`:** Register `KILL (0x00)` is sticky until physical `L01` recovery (`0x5249534F`) returns the gate strictly to `HOLD (0x3C)` at `0 mV`.
3. **Premature readout (*Primtegn-kuttet*):** Committed anchor stays frozen during `CAUSAL_HOLD` until `2,854 k-rJ/bit` shift-add Landauer floor, external witness `w_ext_id`, `400` Frisch cycles, and POSIX `fsync()` complete.
4. **Null-Work Illusion ($\Delta x = 0 \land L_{\text{path}} > 0$), $\text{Rev}^2$ & $\text{KY}^2$:** Rejects zero-work claims on non-trivial closed loops, `D2` rollback requests, upper-triangular $\text{KY}^2$ leaks, and underpaid quadratic dissipation; lawful round-trips lift epoch $e \to e + 1$ on the history helix.
5. **Genuine `400`-cycle asymmetric timer:** Counts `400` discrete `12.5 us` Frisch cycles (`300` clocks per cycle at `24.00 MHz` = `5.000 ms` exact) before `OPEN` ($\odot \prec 1$), while severing to `0 mV` on cycle `1` / sub-cycle `Pin 28` E-stop on fault ($1 \prec \odot$).
6. **Idempotent $\text{Punkt}^2$ rest:** Zero-motion queries remain in `HOLD (0x3C)` at `0 mV` without advancing epoch, while false work claims at rest trip `KILL (0x00)`.

## Verification

```bash
python3 -B 133_punkt_og_bane_fraktur_gate.py
```
