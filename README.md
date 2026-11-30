# carbon-bench

[![DOI](https://img.shields.io/badge/DOI-10.5281%2Fzenodo.24628735-4a5568?style=flat-square)](https://doi.org/10.5281/zenodo.24628735)
[![ORCID](https://img.shields.io/badge/ORCID-0009--0006--0431--6637-333333?style=flat-square)](https://orcid.org/0009-0006-0431-6637)
[![License](https://img.shields.io/badge/License-Apache__2.0-2d3748?style=flat-square)](LICENSE)

> Before the chip leaves your fingers: candidate (`NP`).  
> Clinked against the table: fracture test (`VS`).  
> Locked in the ledger: realized state (`P`).

This is neither a library nor a framework. Most repositories show only the finished facade; **carbon-bench** is the workshop room behind it: **24 standalone fracture tests** where concrete bluffs, silent overflows, timing violations, and safety shortcuts in real-time control, physics, and hardware gates are caught, calculated to failure, and welded shut in runnable code.

- **Author:** Marius Egerhei Torjusen · Risør, Norway (`ORCID: 0009-0006-0431-6637`)
- **Zenodo Archive:** [`10.5281/zenodo.24628735`](https://doi.org/10.5281/zenodo.24628735)
- **License:** Apache-2.0
- **Evidence Boundary:** `L1 Deterministic Software · L1.5 FPGA Synthesis & STA · L2a Bench Silicon HIL` (`INSPIRED_BY != IMPLEMENTS != PROVES`; software SHA-256 chains are append-only ledgers, never physical WORM media)

---

## Bench Contract

```text
+----------------------------------------------------------------------------+
| CARBON-BENCH // ZERO-FLOAT FRACTURE-TEST CONTRACT                          |
+----------------------------------------------------------------------------+
| ARITHMETIC    0 float : Exact integers, reduced rationals, bit operations  |
| DEPENDENCIES  0 crates: Pure ISO C11, C++17, #![no_std] Rust, Verilog, Py  |
| SLUICE LAW    KILL > TRAP > HOLD > OPEN   |   HOLD & KILL rest at 0.00 V   |
| PROVENANCE    make leak-check             |   make verify-all (24 / 24)    |
+----------------------------------------------------------------------------+
```

- **Zero floating-point (`0 float`):** Verified across Python AST scanners, `x86_64` disassembled object code (`gcc -mgeneral-regs-only`), and `ATmega328P` AVR ELF symbol tables.
- **Zero external packages:** Standard compilers and open HDL tools only (`gcc`, `g++`, `rustc`, `iverilog`, `yosys`, `nextpnr-ice40`, `icetime`, `avr-gcc`, `python3`).
- **Fail-closed actuation:** `OPEN` releases (`5.00 V`). `HOLD` preserves (`0.00 V DC`). `KILL` severs (`0.00 V DC`, `KILL > TRAP > HOLD > OPEN`).

---

## The 24 Fracture Tests

| Cell | Substrates | Bluff Caught & Welded Shut | Sibling Room (`@sololys`) |
| :--- | :--- | :--- | :--- |
| **[`01_omega_interlock_c11`](01_omega_interlock_c11)** | C11 | Frozen Linux CPU holds a static GPIO pin `HIGH`; welded with an AC-pulsed charge-pump toggle (`wdt_toggle` active only in `OPEN`, flat `0.00 V` in `HOLD`/`KILL`) + 64-byte little-endian SPI frame with Castagnoli `CRC32C` | [omega-gate-qnx](https://github.com/sololys/omega-gate-qnx) |
| **[`02_doc78_airlock_cpp17`](02_doc78_airlock_cpp17)** | C++17 | State mutation prior to snapshot, $2^{40}$ bit-mask collision in SHA-256 encoding, and signed `int64_t` undefined behavior; verified clean under `-fsanitize=address,undefined` | *(self-contained)* |
| **[`03_ky_typestate_rust`](03_ky_typestate_rust)** | Rust | Open `pub` struct fields bypassing compile-time typestate, `f64` inside gate thresholds, and tautological coherence check (`0` external crates, `0` float tokens) | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) |
| **[`04_zero_volt_hold_py`](04_zero_volt_hold_py)** | Python | Holding a relay coil at `2.50 V DC` in `HOLD` violates its own sabotage-interlock theorem; clamped to `0.00 V DC` and separated relativistic light-cone ($ds^2 \le 0$) from `20 m` perimeter bound | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) |
| **[`05_galvanic_ascii_py`](05_galvanic_ascii_py)** | Python | Unclocked bypass wire and crossing traces in 2D PCB layout shorting `HOLD`/`KILL` across the isolation barrier | [@sololys](https://github.com/sololys/sololys) |
| **[`06_cayley_rotor_py`](06_cayley_rotor_py)** | Python | Exact rational ($\mathbb{Q}$) counterexample proving $R_{N_K}(x) = \lVert x \rVert$ breaks involution on $K = [0, \infty)$, plus canonical fraction reduction before SHA-256 hashing | *(self-contained)* |
| **[`07_si_dimension_lock_py`](07_si_dimension_lock_py)** | Python | Unit spoofing, closed-interval boundary traps, and 7-tuple SI dimension lock ($M \cap K = \varnothing \to \text{KILL}$, $M \not\subseteq K \to \text{HOLD}$, $M \subseteq K \to \text{OPEN}$) | [femos-biomimetic-nitrogenase](https://github.com/sololys/femos-biomimetic-nitrogenase) · [epistemic-architectures](https://github.com/sololys/epistemic-architectures) |
| **[`08_nlk_enigma_split_py`](08_nlk_enigma_split_py)** | Python | Conflating stateless transformation (Layer 1) with stateful interlock (Layer 2) hides crash windows (`OUTCOME_UNKNOWN -> HOLD`, never silent replay) | *(self-contained)* |
| **[`09_unfolding_dimension_lock_py`](09_unfolding_dimension_lock_py)** | Python | Circular cotangent-bundle assumption of 3D space and 7D octonion cross-product bluff ($\dim\ker = 14$ ghost planes, $\mathrm{SO}(7) \to G_2$ symmetry break, broken Jacobi identity); derives $V \cong \Lambda^2 V \otimes \Lambda^3 V \implies n = 3$ via Schur's lemma | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) |
| **[`10_k_filter_sluice_c11_rtl`](10_k_filter_sluice_c11_rtl)** | C11 / RTL / Python | Unwritten `kill_latched`, causal overcounting (`valid_steps > total_steps`), $-2^{63}$ negation UB, and trace-norm bug in $d \ge 3$; welds exact $(3,4,5) \to (7,24,25)$ rational relinking ($\Delta p = 576/625$) and `12/12 XOR == 0` on `iCE40UP5K` (`14.87 MHz` post-PnR) | [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **[`11_bell_ky_7qubit_cptp_c11_rtl`](11_bell_ky_7qubit_cptp_c11_rtl)** | C11 / RTL / Python | Trace-division trap ($M\rho M^\dagger / \operatorname{Tr}$), sign-blind $\lvert \Sigma_1^2 - \Sigma_2^2 \rvert$, and `L1` decoherence in CHSH; welds trace-locked 128D 7-qubit $\mathbb{Q}$ CPTP channel and `22/22 XOR == 0` on `iCE40UP5K` (`21.34 MHz` post-PnR) | [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **[`12_omni_crash3_linf_c11_rtl`](12_omni_crash3_linf_c11_rtl)** | C11 / RTL / Python | IEEE-754 `NaN -> OPEN` bypass, masked $\dot{R} > \delta_R$ inside weighted $L_1$ sums, and tautological `(s^r)^r == s`; welds exact golden-ratio ring $\mathbb{Z}[\varphi]$, conjunctive $L_\infty$ gate, and `22/22 XOR == 0` on `iCE40UP5K` (`26.86 MHz` post-PnR) | [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **[`13_nlk_enigma_board_c11_rtl`](13_nlk_enigma_board_c11_rtl)** | C11 / RTL / Python | Stranded `q_auth` on LIFO pop, coordinate-board bypass of `OUTCOME_UNKNOWN`, and `5.00 V` logging during crash window; welds two-stroke mod-26 `KY-Enigma -> NLK` gate, 3-rotor LIFO rollback, and `24/24 XOR == 0` on `iCE40UP5K` (`23.36 MHz` post-PnR) | [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **[`14_sheaf_rns_compact_nash_c11_rtl`](14_sheaf_rns_compact_nash_c11_rtl)** | C11 / Rust / RTL / Python | Boundary drift $+2g\,p_{\partial M}$ (`XOR = 0xe6`), non-canonical `res[c] == p_c`, non-portable `__int128`, and 64-bit `% p` hardware division; welds 3D 6-face + 3-plaquette sheaf sluice (`16/16 XOR == 0`, `12.62 MHz` STA), division-free pseudo-Mersenne RNS ($2^{31}-k_c$), and $\iota_!$ compact-support involution | [gscx-battery-energy-network](https://github.com/sololys/gscx-battery-energy-network) |
| **[`15_dual_base_pfib_vk_c11_rtl`](15_dual_base_pfib_vk_c11_rtl)** | C11 / Rust / RTL / Python | Accounting tautology $E_{\text{curr}} := E_{\text{prev}} - \Delta H$, false Gromov `KILL` at rest, and 2D Townes zero-slope ($\Delta Q = 0$); welds independent measured $\delta E_{\text{shed}} \ge 0$, 2-vector tangent-frame Gromov area, and strict Vakhitov–Kolokolov slope (`20/20 XOR == 0`, `14.94 MHz` STA) | [gscx-battery-energy-network](https://github.com/sololys/gscx-battery-energy-network) · [femos-biomimetic-nitrogenase](https://github.com/sololys/femos-biomimetic-nitrogenase) |
| **[`16_top_iks_4ebr_wh1000_c11_rtl`](16_top_iks_4ebr_wh1000_c11_rtl)** | C11 / RTL / Python | Asynchronous `assign` that destroyed BRAM inference (`0 SB_RAM40_4K`, `5,792 > 5,280` LCs), half-rail weight crash (`~500 != 1000`), and tautological `0x3109_A228 ^ 0` digest; welds synchronous `4 / 30 SB_RAM40_4K` EBR (`556 SB_LUT4`), balanced `pop4` tree ($W_H = 1000$), and real ARX sponge (`18.78 MHz` STA) | [gscx-battery-energy-network](https://github.com/sololys/gscx-battery-energy-network) |
| **[`17_moreau_manifold_ky_nash_c11_rtl`](17_moreau_manifold_ky_nash_c11_rtl)** | C11 / Rust / RTL / Python | `INT32_MAX + INT32_MAX` overflow in Moreau–Nash normal cone ($\Pi_K(\mathbf{x}+\mathbf{F})=\mathbf{x}$, `18/18`, `12.71 MHz` STA), inverted Clausius/Landauer sign in 3-seam paradox meter (`18/18`, `12.38 MHz` STA), and negative-cost utility printer (`c_k = -500 -> KILL`) + sub-cycle `SB_DFFER` E-stop in `KY-Nash + DK + WAL` (`20/20 XOR == 0`, `18.60 MHz` STA) | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) · [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **[`18_cvtk_cpca_boltzmann_uno_hil`](18_cvtk_cpca_boltzmann_uno_hil)** | C11 / Rust / RTL / AVR | Truncation-toward-zero in `sdiv_q` leaking negative $b_t$ across the CBF barrier (`u = 0` instead of `-1`/`+1`) and `100 nF AREF` capacitor settling trap on `ATmega328P` silicon diode; welds 6-layer `CVTK + CPCA-B` (`19/19 XOR == 0`, `16.87 MHz` STA), exact SI-2019 $V_T = 25\,692\,579\text{ nV}$, and live Uno R3 `Pin 8 -> A0` copper loop (`26 clk = 1,625 ns -> 0 mV` `INT0` cut) | [Brahman.1](https://github.com/sololys/Brahman.1) · [omega-gate-qnx](https://github.com/sololys/omega-gate-qnx) |
| **[`19_atomic_sluice_3600_c11_rtl`](19_atomic_sluice_3600_c11_rtl)** | C11 / Rust / RTL / AVR | `TRAP` downgrade masking `KILL`, tautological `roundtrip_hash == s_anchor`, `INT32_MIN * 2` UB, and `rho_min_pm <= 0` zero-trust pass; welds exact $\operatorname{lcm}(1^2..6^2) = 3600$ Rydberg shell lattice, dipole-forbidden `2s -> 1s` dark `HOLD`, Pauli spin collision $\to$ `KILL`, and `22/22 XOR == 0` across C11, Rust, `iCE40UP5K` (`14.05 MHz` STA), and live Uno R3 | [epistemic-architectures-notes](https://github.com/sololys/epistemic-architectures-notes) |
| **[`20_de_rham_curvilinear_nabla_c11_rtl`](20_de_rham_curvilinear_nabla_c11_rtl)** | C11 / Rust / RTL / AVR | Checkerboard blindness in central differences (`+5000/-5000 -> 0` instead of `-60,000`) and pole division by zero at $s = 0$, $r = 0$, $\theta = 0$; welds exact discrete 3D de Rham cube ($d_1 d_0 \equiv 0,\; d_2 d_1 \equiv 0$, `18/18 XOR == 0`, `13.13 MHz` STA) and Hodge-weighted curvilinear $\nabla$ proving integer Coulomb equilibrium $\nabla^2(K/r) \equiv 0$ (`21/21 XOR == 0`, `13.77 MHz` STA + live Uno R3) | [KOSMOS](https://github.com/sololys/KOSMOS) |
| **[`21_arithmetic_codex_c11_rust_rtl`](21_arithmetic_codex_c11_rust_rtl)** | C11 / Rust / RTL / AVR | Floating-point boundary rounding, truncated modular division, and adjacent-bit glitches; welds Martin (1979) half-open rationals (`[27/64, 9/16)`) + 7-tuple SI lock, Hensel (1897) 2-adic inverse in $\mathbb{Z}/2^{16}\mathbb{Z}$ (`0xFFFF == -1`, `0 DSP`), and dual-rail balanced ternary (`2'b11 -> KILL`) + Zeckendorf code (`24/24 XOR == 0`, `14.77 MHz` STA + live Uno R3) | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) · [ky-rox-finans-gate](https://github.com/sololys/ky-rox-finans-gate) |
| **[`22_dw3000_l3_upduino_24mhz_c11_rust_rtl`](22_dw3000_l3_upduino_24mhz_c11_rust_rtl)** | C11 / Rust / RTL / iCE40 STA | Non-blocking `always_ff` overwrite (`RTL = 0x6` vs. `C11 = 0x1`, `XOR = 0x7` on Vector 6) permanently bricking `TRAP` over SPI, unprivileged software `key_clear`, `5.00 V` stuck `OPEN` on wire cut, 8-bit XOR blind to 2-bit column errors, and $3 \times 40\text{-bit}$ carry cascade failing `24 MHz` STA at `18.10 MHz`; welds `3:2` carry-save ring bijection $d_{\text{ring}} \equiv t_{\text{rx}} - t_{\text{tx}} - T_{\text{turn}} \pmod{2^{40}}$ (`8,525` ticks = `20.00 m` radius @ `63.8976 GHz`), 22-byte `CRC-16-CCITT` SPI Mode 0, cycle lease + `8 ns` sub-cycle E-stop, and `18/18 XOR == 0` + `9/9` SPI top (`24.76 MHz` `nextpnr` / `24.14 MHz` `icetime` STA on `UPduino v3.1`, `0 DSP`) | [omega-gate-qnx](https://github.com/sololys/omega-gate-qnx) · [FASE_SPEIL_v0_1](https://github.com/sololys/FASE_SPEIL_v0_1) |
| **[`23_etor_rawpacket_512b_c11_rust_rtl`](23_etor_rawpacket_512b_c11_rust_rtl)** | C11 / Rust / RTL / iCE40 STA | Uninitialized 4-byte compiler padding hole before `monotonic_time_ns` corrupting binary SHA-256 dumps, `float64` timestamp precision loss & `184 MB/s` dense $32 \times 32$ covariance matrices at `10 kHz`, 1-bit phase codes, unchecked `reserved` padding, undeclared $R_{\max} \le 0$, and welded relay contacts (`> 80 mV` at `OFF`); welds exact `512 B` forensic sector (`1` disk sector = `1` `SB_RAM40_4K` BRAM = `8` FIPS 180-4 SHA-256 blocks at `5.12 MB/s`), wall-clock quarantine (`wall_time_ns` hashed with `0` gate wires), 16-bit non-destructive `ETTR` ADC guard, and genuine 64-round hardware `SHA-256` inside `iCE40UP5K` (`16/16 XOR == 0` + POSIX `fsync` + `4,096`-bit SPI Mode 0, `26.05 MHz` `nextpnr` / `24.40 MHz` `icetime` STA on `UPduino v3.1`, `1 EBR`, `0 DSP`) | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) · [omega-gate-qnx](https://github.com/sololys/omega-gate-qnx) |

| **[`24_iks_rfm_etor_ifm_c11_rust_rtl`](24_iks_rfm_etor_ifm_c11_rust_rtl)** | C11 / Rust / RTL / iCE40 STA | Simultaneous two-core `IKS` update breaking involution when $(M_{AB} \land M_{BA}) \neq 0$, combinational `((x ^ M) ^ M == x)` constant-folding to `0` LUTs in `Yosys`, unlatched raw-export `KILL`, missing `W_ext` / `2,854 k-rJ/bit` Landauer bypass, and `XOR` scar erasure in `D2`; welds two-step Feistel `IKS` + `RC-102`, two-beat `RFM (A, B, P)`, 3-plane Rosetta seal, `25,000 / 30,000` temporal `DST` window, and monotonic `IFM` bitwise `OR`-fuse surviving `L01` recovery (`20/20 XOR == 0` + `320 B` POSIX `fsync` + 64-bit `CRC-16-CCITT` SPI Mode 0 + sub-cycle `Pin 28` E-stop, `541 LC = 10%`, `28.72 MHz` `nextpnr` / `27.77 MHz` `icetime` STA on `UPduino v3.1`, `0 DSP`) | [rosetta-omni-codex](https://github.com/sololys/rosetta-omni-codex) |

---

## Run All 24 Fracture Tests

```bash
make verify-all
```

Runs `make leak-check` followed by all 24 cells across ISO C11 (`gcc -mgeneral-regs-only -Werror -pedantic` + `UBSan` + `objdump` zero-SSE check), C++17 (`g++ -Werror -fsanitize=address,undefined`), `#![no_std]` Rust (`rustc -D warnings`), SystemVerilog RTL + `Yosys` gate-level + `nextpnr-ice40`/`icetime` static timing (`iverilog`/`yosys`), bare-metal AVR (`avr-gcc -mmcu=atmega328p`), and zero-float AST-checked Python (`python3` stdlib).
