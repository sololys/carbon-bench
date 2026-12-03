# CARBON 144 — Divisjonsfri Maxwell-Rute & Virvelpumpesluse (`32 -> 33 -> 64 -> 65` Bit, `0 float`)

Tredje blad i det divisjonsfrie **Helmholtz-trekløveret** på verkstedbenken (sammen med [CARBON 142](../33_radial_shell_symmetry_c11_rust_rtl/README.md) skallsymmetri og [CARBON 143](../34_shock_horizon_gradient_c11_rust_rtl/README.md) sjokkhorisont): vokter at to akser $(x, y)$ møtes i ett konservativt potensial uten skjult virvelpumpe ($\Delta_{\text{Maxwell}} = \delta X \cdot \Delta x - \delta Y \cdot \Delta y = 0$), med **5-veis bit-eksakt paritet (`XOR == 0` over `28/28` sykluser)** og stakkbasert Durable-First POSIX `fsync()` WAL.

## Registervekst uten overflyt eller divisjon

| Steg | Bredde | Mekanisk garanti |
| :---: | :---: | :--- |
| **1** | `int32_t` | `INT32_MIN`-giftvakt på $X_1, X_2, Y_1, Y_2, \Delta x, \Delta y$ + ekte ruteareal ($\Delta x \ge \Delta x_{\min} > 0$, $\Delta y \ge \Delta y_{\min} > 0$, ellers `KILL 0x00`) |
| **2** | `33` bit | $\delta X = \text{sext}_{33}(X_2) - \text{sext}_{33}(X_1) \in [-(2^{32}-2), +(2^{32}-2)]$ |
| **3** | `64` bit | $P_x = \delta X \cdot \Delta x \in [-(2^{63}-2^{33}+2), +(2^{63}-2^{33}+2)] \subset [-\text{INT64\_MAX}, +\text{INT64\_MAX}]$ (`0 __int128`, `0 UB`) |
| **4** | `65` bit | $\Delta_{\text{Maxwell}} = \text{sext}_{65}(P_x) - \text{sext}_{65}(P_y)$ fanger motfase-wraparound ($+9{,}22\cdot 10^{18} - (-9{,}22\cdot 10^{18}) \approx +1{,}84\cdot 10^{19}$, `C06`) |

## Verifikasjon

```bash
make verify
sluse --kort .
```

## Bevisgrense

`L1 / L1.5` lokalt verifisert programvare- og syntetiserbar RTL-referanse (`INSPIRED_BY != IMPLEMENTS != PROVES`).
