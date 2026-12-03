# CARBON 143 — Divisjonsfri Sjokkhorisont- & Gradienteksplosjonssluse (`0 float`, `0 DSP`)

Eksakt, glipefri heltallssluse for å stanse ikke-lineær sjokkdannelse ($u_x \to \infty$ ved $t_{\text{sjokk}}$) **før** karakteristikkene krysser og reversibiliteten ($F(F(s)) = s$) går tapt, verifisert med **5-veis bit-eksakt paritet (`XOR == 0` over `28/28` sykluser)** på tvers av Python, streng ISO C11 (`-pedantic -mgeneral-regs-only`, `ASan+UBSan`, `0 %xmm`), `#![no_std]` Rust, SystemVerilog RTL og syntetisert `Yosys synth_ice40` gate-nettliste (`0 SB_MAC16` DSP).

## Glipefri 3-trinns tallinjedekning

Over en 4-punkts bølgeprofil $c_0, c_1, c_2, c_3$ (`3` nabogap $\Delta c_i = c_i - c_{i+1}$, gitteravstand $\Delta x > 0$, horisont $K \in [1, 255]$, margin $J_{\min} \in [1, \Delta x]$):

| Prioritet | Eksakt betingelse | Heltallsform uten divisjon / overflyt | Slusedom |
| :---: | :--- | :--- | :--- |
| **1** | $J_1 = \Delta x - \Delta c_i \le 0$ | `c_i > c_{i+1} && dc >= dx` | **`KILL (0x00)`** *(overkjøring på ett slag — reversibilitet tapt)* |
| **2** | $J_1 > 0 \;\land\; J_K = \Delta x - K\Delta c_i < J_{\min}$ *(inkl. $J_K \le 0$)* | `c_i > c_{i+1} && dc < dx && K * dc > (dx - J_min)` *(72-bits skift-addisjon)* | **`HOLD (0x3C)`** $\to$ **`TRAP (0x5A)`** *(fortsatt reversibel, bremser før sjokk)* |
| **3** | $J_1 > 0 \;\land\; J_K \ge J_{\min}$ | `c_i <= c_{i+1}` *(fortynning)* eller `K * dc <= (dx - J_min)` | **`OPEN (0xA5)`** *(med oppstarts-`HOLD`, aktivt signal og `W_ext`)* |

## Verifikasjon

```bash
make verify
sluse --kort .
```

## Bevisgrense

`L1 / L1.5` lokalt verifisert programvare- og syntetiserbar RTL-referanse (`INSPIRED_BY != IMPLEMENTS != PROVES`).
