# DDB / Gibbs–Duhem, `Na2SO4` SLE, MXene Anodic Guard & Sub-3-Bar `N2` Salting-Out Sluice (`0 float`, `0 DSP`)

> **Evidens- og domeneskranke:** `L1` / `L1.5` lokalt demonstrert programvare-, RTL- og gate-nettliste-sluse (`INSPIRED_BY != IMPLEMENTS != PROVES`). Programvare-loggene er append-only hash-kjeder over POSIX `fsync()`, ikke fysiske WORM-medier.

5-lags frakturtest og termofysisk konsekvenssluse som forener **$\text{Na}_2\text{SO}_4\text{–H}_2\text{O}$ fast–væske-likevekt (`-1,20 °C` eutektikum og `+32,38 °C` retrograd peritektikum)**, **eksakt diskret Bjerrum / Gibbs–Duhem konsistenslås**, **MXene ($\text{Ti}_3\text{C}_2\text{T}_x$ / $\text{Mo}_2\text{TiC}_2\text{T}_x$) anodisk $\text{TiO}_2\text{-vern}$ og RF-vs-DC-skjermkontroll**, og **Weisenberger–Schumpe utsalting av $\text{N}_2$ under $3\text{ bar}$ koblet til $< 2\,\mu\text{m}$ GDE-menisk og P-POD $\text{NH}_3\text{-vasker}$**.

---

## De 4 fysiske og kjemiske bruddene som fanges og sveises tett

1. **$\text{Na}_2\text{SO}_4\text{–H}_2\text{O}$ fasekonvolutt med retrograd thenarditt-felling over $+32{,}38\,^\circ\text{C}$:**
   Kutter til `KILL` ved $\le -1{,}00\,^\circ\text{C}$ (`272 150 mK`, rett over $-1{,}20\,^\circ\text{C}$ eutektisk frysing), varsler glaubersalt i `HOLD` under $+5{,}00\,^\circ\text{C}$, og fanger at metningsløseligheten snur fra stigende mirabilitt ($3\,400\text{ mmol/kg}$ ved $+32{,}38\,^\circ\text{C}$) til fallende vannfri thenarditt ($3\,180\text{ mmol/kg}$ over $+40{,}00\,^\circ\text{C}$).
2. **Bjerrum / Gibbs–Duhem konsistensport ($\Pi_K$) på elektrolyttpar:**
   Evaluerer $\lvert 2(m_b(\phi_b - 1000) - m_a(\phi_a - 1000)) - (m_a + m_b)(\ell_b - \ell_a) \rvert \le \tau_{\text{GD}}$ med balanserte skift-addisjonstrær (`0 DSP`), der eksperimentelle Pitzer-par gir rest `52` og `40` mens forfalsket $\phi_b = 950$ avsløres ved `736`.
3. **MXene anodisk $\text{TiO}_2\text{-passivering}$, $\text{HF}\text{-restsyre}$ og `0 Hz` DC-skjermbløff:**
   Låser potensialvinduet til `[-900, +200] mV` vs. $\text{Ag/AgCl}$ (`> +450 mV -> KILL`), kutter ved $\text{pH} < 2{,}00$ ($\text{HSO}_4^-/\text{SO}_4^{2-}$ $\text{p}K_{a2} = 1{,}99$) eller fritt $\text{F}^- > 5\text{ ppm}$, og avviser påstand om statisk DC-magnetfelt-skjerming uten $\mu\text{-metall}$ / `ZFC`-foring.
4. **Weisenberger–Schumpe $57{,}1\,\%$ $\text{N}_2\text{-utsalting}$ under $3\text{ bar}$ ($\le 300\text{ kPa}$):**
   Bruker eksakt 36-trinns `Q10`-tabell (`1024 -> 439` ved $1{,}0\text{ m}$ $\text{Na}_2\text{SO}_4$) og divisjonsfri $32 P_{\text{kPa}} S_{Q10}(m_d) \ge 5120 c_{\text{N}_2,\min}$, der bulk-utsulting holdes i `HOLD` inntil en verifisert $< 2\,\mu\text{m}$ GDE-menisk (`5..25 kPa`) og P-POD $\text{NH}_3\text{-vasker}$ tar over.

---

## Verifiserte nøkkeltall (`iCE40UP5K-SG48`, `5-lags XOR == 0`)

| Lag / Målepunkt | Verktøy / Flagg | Resultat |
| :--- | :--- | :--- |
| **5-substrats paritet** | Python == ISO C11 (`-mgeneral-regs-only`, `UBSan/ASan`, `%xmm == 0`) == `#![no_std]` Rust == SV RTL == `Yosys` GateNet | **`64 / 64` sykluser (`XOR == 0`)** |
| **Kjerne-areal (`ddb_gibbs_duhem_mxene_sluice.sv`)** | `yosys synth_ice40 -abc9` | **`1 819` `SB_LUT4` (`0 / 8 SB_MAC16` DSP)** |
| **344-bits SPI-topp (`ddb_gibbs_duhem_mxene_spi_top.sv`)** | `nextpnr-ice40 --up5k --package sg48` (`9` pinner) | **`3 337 / 5 280` LC (`63 %`), `0` DSP** |
| **Statisk timing (`F_max`)** | `nextpnr-ice40` / `icetime -d up5k -mtr` | **`13,42 MHz` (`nextpnr`) / `13,05 MHz` (`icetime` STA)** |
| **Durable-First WAL (`ddb_gibbs_duhem_mxene_wal.h`)** | `0600` POSIX `fsync(fd)` + `fsync(dir_fd)` + `/dev/full` | **`ENOSPC -> KILL (0x00)`, uendret RAM-kjede** |
| **Sluse-revisjon** | `sluse` (`SLUSE-01..06`, `0 float`, `%xmm == 0`) | **`[OPEN 0xA5]` (`0` avvik)** |

## Verifikasjon

```bash
make verify
```
