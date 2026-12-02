# Cell 30 — Time-Reversal UWB CIR Room Lock & Discrete 4-Link State Chain

## Fractures Caught and Welded Shut

1. **Carrier-phase drift & AGC scaling breaking raw impulse equality (`I == I_ref`):** Crystal offset ($\theta$) and receiver gain ($\alpha > 0$) rotate and scale 6.5 GHz IEEE 802.15.4z (`DW3000`) channel impulse responses on every packet. Welds phase- and scale-invariant Cauchy–Schwarz cross-multiplication $((|P_{\text{re}}|^2 + |P_{\text{im}}|^2) \ll 8) \ge p \cdot (E_h \cdot E_{\text{ref}})$ over $M = 16$ complex taps in pure integer arithmetic (`0 float`).
2. **20-DSP synthesis overflow & NBA limb skew (`65,536x` error):** Naive 4-stage wide squaring instantiates `20 / 8 SB_MAC16` (`250%` overflow on `iCE40UP5K`) and drops upper 16-bit limbs across non-blocking stage boundaries. Welds 6 time-shared `SB_MAC16` DSP blocks (`6 / 8 = 75%`, `0` soft-LUT multipliers, `0` latches) with disjoint even/odd 12-bit limb concatenation (`0 LSB` error, safe at `INT16_MIN = -32768` across all 16 taps: $P_{\text{re}} = +2^{35},\; E_h = 2^{35},\; \text{LHS}_{80} = \text{RHS}_{80} = 2^{78}$).
3. **Corrupted low-$E_{\text{ref}}$ bypass, stuck-high WAL ACK & shortcut jumps ($x_0 \to C$):** Enforces upper Cauchy–Schwarz sanity ($|P_{\text{re}}|^2 + |P_{\text{im}}|^2 > E_h \cdot E_{\text{ref}} \implies \text{KILL}$), bijective 16-bit $3\times\text{Keccak-}\chi_5 + \text{Feistel}$ 4-link chain ($4 \le W_H \le 16$, shortcut $x_0 \to C$ at $i < 4 \implies \text{KILL}$, 128-cycle stall watchdog $\implies \text{TRAP}$), rising-edge `MB85RS64V` FRAM commit before `OPEN (0xA5)`, and `0 ns` (`12.32 ns` pin-to-pin) combinational cut (`443/443` cycles 5-way `XOR == 0`, `18.54 MHz` `nextpnr` / `18.57 MHz` `icetime` STA against `16.00 MHz` on `iCE40UP5K-SG48`).

## Verification

```bash
python3 -B 138_uwb_cir_chain_gate.py
```

Boundary: `INSPIRED_BY != IMPLEMENTS != PROVES`.
