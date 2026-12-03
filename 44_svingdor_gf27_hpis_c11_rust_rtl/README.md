# Svingdora: Infranett x Fase-speil x Internett (`GF(3)<->GF(27)`, `TGFSR B`, `Pi_K`, `HPIS`, `0 float`, `0 DSP`)

> **Evidens- og domeneskranke:** `L1` / `L1.5` lokalt demonstrert programvare-, RTL- og gate-nettliste-sluse (`INSPIRED_BY != IMPLEMENTS != PROVES`). Slusen hevder ikke $\text{P} = \text{NP}$; den bruker asymmetrien mellom breddeutforskning på et åpent forslagsrom (`NP`) og konstant-tids lokal verifikasjon på benken (`P`). Programvare-loggene er append-only hash-kjeder, ikke fysiske WORM-medier.

5-lags frakturtest og svingdørssluse som forener **$\mathrm{GF}(3) \leftrightarrow \mathrm{GF}(27)$ Frobenius-spaltning og Spor/Norm-trakt**, **full-rang 32-bits $\mathrm{GF}(2)$ klokke-generator $B$ med ikke-lineært `Keccak-chi` skall**, **ekte idempotent fasespeil $R_K(x) = 2\Pi_K(x) - x = x$**, **Sylvester positiv-definit kovariansvakt $\operatorname{tr}(\Lambda\Sigma) + \mu^\top\Lambda\mu \le Q_{\max}$**, **klebrig `HPIS`-interlock** og **`133 425 ps` kausal lyskjegle**.

---

## De 4 bruddene fra råutkastene som fanges og sveises tett

1. **Vieta-fortegnsfella ($x^3 - x + 1$ vs. $x^3 - x - 1$) og `27/27` Spor/Norm-tautologien:**
   For grad $3$ gir primitiv rot ($\operatorname{N}(\gamma) = \gamma^{13} = -1 \equiv 2 \pmod 3$) konstantledd $-\operatorname{N}(\gamma) = +1$ ($x^3 - x + 1$, orden `26`), mens $x^3 - x - 1$ kun gir orden `13`. Fordi $\operatorname{Tr}(\beta)$ og $\operatorname{N}(\beta)$ lander i $\mathrm{GF}(3)$ for *alle* `27/27` elementer, krever porten tre eksplisitte grener $(\beta_0, \beta_1, \beta_2)$ med ekte utvidelsesspaltning ($\beta_0 \notin \mathrm{GF}(3)$), eksakt Frobenius-lukking ($\beta_1 = \beta_0^3,\; \beta_2 = \beta_1^3$) og treff mot $(\operatorname{Tr}, \operatorname{N}) = (t_{\text{exp}}, n_{\text{exp}})$.
2. **Manglende $\Pi_K$, `TRAP -> HOLD` hvitvasking og ufullstendig `HPIS` i `inter_fasespeil_infra_gate.c`:**
   - Beregner $R_K(x_0, x_1, x_2, x_3) = (x_1, x_0, -x_3, -x_2) == x$ og Korollar 5 ($\mu_0 + \mu_1 == 0$) internt i porten.
   - Evaluerer `np_scar_mask` *før* `pi_comb != 0` slik at et brent spor i `TRAP (0x5A)` aldri kan hvitvaskes ned til `HOLD (0x3C)`, mens nabo-spor passerer uforstyrret ($\partial A_{\text{P}} / \partial C_{\text{NP}} \equiv 0$).
   - Skiller serietillatelse (`hpis_permit`: `OPEN + 0 -> OUT_HW_INCONSISTENCY` ved `0 mV`) fra kontakt-/skinnesabotasje (`hpis_bypass_sense == 1` utenfor `REALIZED ->` klebrig `OUT_SABOTAGE_BYPASS` + `KILL 0x00`).
3. **Lineær Berlekamp–Massey-lekkasje, $\det(B)=0$ masketap og absorberende null-hull $B \cdot 0 = 0$:**
   Bygger $B$ som full-rang bijeksjon på alle 32 flip-flops ($\det(B) \equiv 1 \pmod 2$), vokter `tgfsr_eff == 0 -> KILL`, og eksponerer kun ikke-lineær `chi16_shell`-tag (`0x2D14 -> 0xBC5F`) ut mot `Inter`.
4. **Flyttalls- og divisjonsfri Sylvester + kvadratisk forventningsenergi (`0 float`, `0 DSP`):**
   Verifiserer $\Lambda \succ 0$ ($\lambda_{00} > 0,\; \det\Lambda > 0$) og $\Sigma \succeq 0$ over `[-15, +15]` (`< -15 || > 15 -> KILL`), og regner eksakt $Q_{\text{tot}} = \operatorname{tr}(\Lambda\Sigma) + \mu^\top\Lambda\mu \le Q_{\max}$ med 1-LUT `abs_i5` / `sq_u4` uten én eneste `SB_MAC16` DSP.

---

## Verifiserte nøkkeltall (`iCE40UP5K-SG48`, `5-lags XOR == 0`)

| Lag / Målepunkt | Verktøy / Flagg | Resultat |
| :--- | :--- | :--- |
| **5-substrats paritet** | Python == ISO C11 (`-mgeneral-regs-only`, `UBSan/ASan`) == `#![no_std]` Rust == SV RTL == `Yosys` GateNet | **`62 / 62` sykluser (`XOR == 0`)** |
| **Kjerne-areal (`svingdor_gf27_hpis_sluice.sv`)** | `yosys synth_ice40 -abc9` | **`1 764` `SB_LUT4` (`0 / 8 SB_MAC16` DSP)** |
| **360-bits SPI-topp (`svingdor_gf27_hpis_spi_top.sv`)** | `nextpnr-ice40 --up5k --package sg48` (`9` pinner) | **`2 680 / 5 280` LC (`50 %`), `0` DSP** |
| **Statisk timing (`F_max`)** | `nextpnr-ice40` / `icetime -d up5k -mtr` | **`12,25 MHz` (`nextpnr`) / `12,63 MHz` (`icetime` STA)** |
| **Durable-First WAL (`svingdor_gf27_hpis_wal.h`)** | `0600` POSIX `fsync(fd)` + `fsync(dir_fd)` + `/dev/full` | **`ENOSPC -> KILL (0x00)`, uendret RAM-kjede** |
| **Sluse-revisjon** | `sluse` (`SLUSE-01..06`, `0 float`, `%xmm == 0`) | **`[OPEN 0xA5]` (`0` avvik)** |

## Verifikasjon

```bash
make verify
```
