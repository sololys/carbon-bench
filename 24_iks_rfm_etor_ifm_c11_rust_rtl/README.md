# Cell 24 — Elementary Sluice Chain (`IKS -> RFM -> Rosetta -> E-TOR -> IFM`)

Cycle-accurate, zero-float, zero-DSP consequence sluice across **ISO C11**, **`#![no_std]` Rust**, **SystemVerilog RTL**, and **Lattice `iCE40UP5K-SG48 @ 24.00 MHz`** (`541 / 5,280 LC = 10%`, `0 EBR`, `0 DSP`, `28.72 MHz` `nextpnr-ice40` / `27.77 MHz` `icetime` STA).

- **Evidence Boundary (`INSPIRED_BY != IMPLEMENTS != PROVES`):** Bounded `L1` / `L1.5` deterministic software and FPGA synthesis/STA witness (`0 mV` / `5000 mV` integer states; POSIX `fsync()` software log, not physical WORM media).

---

## Fractures Caught & Welded Shut

| Stage | Draft Bluff Caught | Welded Hardware / Software Invariant |
| :--- | :--- | :--- |
| **`D0` `IKS`** | Simultaneous two-core update $S'_A = S_A \oplus (S_B \land M_{BA}),\; S'_B = S_B \oplus (S_A \land M_{AB})$ breaks involution ($S''_A \neq S_A$) when $(M_{AB} \land M_{BA}) \neq 0$ | Two-step sequential Feistel ladder ($T_A = S_A \oplus \operatorname{rotl}_5(S_B \land M_{BA}),\; T_B = S_B \oplus \operatorname{rotl}_{11}(T_A \land M_{AB})$) + `RC-102` anti-revariance (`claim_d2_reversible != 0 -> KILL`) |
| **`D1` `RFM (A, B, P)`** | Combinational `((x ^ M) ^ M == x)` constant-folds in `Yosys` to `1'b1` (`0` LUTs, `0` FFs) | Sequential two-beat `(* keep = "true" *)` register bank `(rfm_a, rfm_b, rfm_p)`: Beat `P = 0` loads in `HOLD (0x3C, 0 mV)`, Beat `P = 1` verifies inverse Feistel across return bus (`1`-bit flip $\to$ `TRAP 0x5A`) |
| **`Rosetta`** | Cross-plane tag drift or unlatched raw-export `KILL` recovering on next clock tick | Three-plane equality (`tag_sym == tag_ctl == tag_hw == rosetta_tag_q`) + power-cycle-latched `req_raw_export -> KILL (0x00)` |
| **`D1.5` `E-TOR / DST`** | Treating $x \in K \iff u \neq 0$ or ignoring temporal latency bounds | Strict one-way gate (`w_ext_id == 0 -> HOLD 0x3C`), temporal window (`<= 25 000` active, `25 001..30 000 -> TRAP 0x5A`, `> 30 000 -> KILL 0x00`), and shift-add `2 854 k-rJ/bit` Landauer check (`0 DSP`) |
| **`D2` `IFM`** | Using `XOR` in irreversible memory allows `1 -> 0` scar erasure | Monotonic bitwise `OR`-fuse $P_{t+1} = P_t \lor (M_{\text{cand}} \land \neg P_t)$: any `1 -> 0` clear attempt latches sticky `KILL (0x00)`, and burned bits survive `L01` recovery |

---

## Run Verification

```bash
python3 -B 132_iks_rfm_etor_ifm_gate.py
```
