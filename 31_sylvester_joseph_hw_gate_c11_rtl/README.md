# Cell 31 — Full 3x3 Q12 Joseph-Form Covariance & Division-Free Sylvester Sluice

## Fractures Caught and Welded Shut

1. **Standard $(I - KH)P$ covariance loss of symmetry/PSD & premature `Q12` truncation of $KR$:** Under small sensor noise ($R = 4$) and high gain ($K_3 = 4095$), premature `sar12(K*R)` collapses $KRK^\top$ to `0` and triggers false singular `KILL`. Welds unshifted 32-bit exact $KR$ followed by single-stage `sar24((KR) * K^T)` (`p33_post = 3`, $\Delta_3 = 48{,}979{,}968 > 0$, while degenerate $R = 0 \implies \Delta_3 = 0 \implies \text{KILL}$).
2. **Negative-identity $-I_3$ determinant trap & $> 8$ DSP explosion:** Checking $\det(P) > 0$ alone admits non-SPD matrices such as $\operatorname{diag}(-1, -1, +1)$. Welds all three leading principal minors ($\Delta_1 > 0,\; \Delta_2 > 0,\; \Delta_3 > 0$ in exact 52-bit signed arithmetic, safe at `INT16_MIN = -32768`) time-multiplexed onto `6 / 8 SB_MAC16` DSP blocks (`0` soft-LUT multipliers, `0` latches).
3. **Mid-pipeline TOCTOU mutation, stuck `0xFFFF` sensor bus & welded relay:** Freezes all frame inputs (`w_*`) atomically inside `u_core`, quarantines `0xFFFF` bus faults to `GATE_TRAP (0x5A)`, enforces `WAL < OPEN`, 64-cycle `OPEN` lease, monotonic `tick` on both `frame_start` and trip-free `L01` reset, and `0 ns` raw-copper clamping (`28/28` vectors, `659/659` cycles 4-way `XOR == 0`, `16.30 MHz` `nextpnr` / `16.25 MHz` `icetime` STA on `iCE40UP5K-SG48`).

## Verification

```bash
python3 -B 139_sylvester_joseph_hw_gate.py
```

Boundary: `INSPIRED_BY != IMPLEMENTS != PROVES`.
