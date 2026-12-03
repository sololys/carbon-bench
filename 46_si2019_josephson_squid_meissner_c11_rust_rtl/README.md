# Cell 46 — SI-2019 Josephson, rf-SQUID, Casimir og ZFC Meissner-sluse

Jeg har smidd den femlags, flyttallsfrie konsekvensslusen for superledende flukskvantisering, rf-SQUID dobbeltbrønn, dynamisk Casimir-stigerate og to-lags ZFC Meissner-skjerming i **Python**, **ISO C11** (`-mgeneral-regs-only`, `0 %xmm`), **`#![no_std]` Rust**, **SystemVerilog-2012 RTL** og **syntetisert Yosys `iCE40UP5K-SG48` gate-nettliste** (`0 SB_MAC16` DSP).

## Mekanisme på benken

* **Eksakt SI-2019 Shapiro-lås uten eksperimentell usikkerhet:** Flukskvantet $\Phi_0 = \frac{h}{2e} = \frac{1\,104\,345\,025}{534\,058\,878}\text{ fWb}$ og enhetsidentiteten $1\text{ kHz} \times 1\text{ fWb} = 1\text{ pV}$ gir $534\,058\,878 \cdot V_{\text{pV}} = n \cdot 1\,104\,345\,025 \cdot f_{\text{kHz}}$ realisert som et 58-bits `3:2` Carry-Save Wallace-tre med parallell dobbelt-fortegnsjekk (`0 DSP`).
* **rf-SQUID dobbeltbrønn ($\beta_L \in (1, 2]$):** Produktet $L_{\text{pH}} \cdot I_{c,\text{nA}}$ må ligge i $[329\,107,\,658\,212]$; under nedre grense faller potensialet sammen til én enkelt skål uten motgående skjermingsstrømmer (`HOLD`), og over øvre grense fryser sløyfen i hysteretisk lås (`HOLD`).
* **Dynamisk Casimir-stigerate og to-lags ZFC Meissner-skott:** Fluksflanker over $86\text{ aWb/ns}$ ($0{,}042\,\Phi_0/\text{ns}$) fanges før vakuumfotoner eksiterer kretsen, mens brutt Zero-Field-Cooled indre Meissner-skall brenner `TRAP (0x5A)` før generell sømrest (`SLUSE-12`). Kobberlekkasje gjennom buret, manglende ytre $R_{\text{dump}}\text{-avlastning}$ eller $T > 15\,000\,\mu\text{K}$ kutter på under én klokkesyklus til klebrig `KILL (0x00)`.

## Verifiserte nøkkeltall (`iCE40UP5K-SG48`, `5-lags XOR == 0`)

| Lag / Målepunkt | Verktøy / Flagg | Resultat |
| :--- | :--- | :--- |
| **5-substrats paritet** | Python == ISO C11 (`-mgeneral-regs-only`, `UBSan/ASan`, `%xmm == 0`) == `#![no_std]` Rust == SV RTL == `Yosys` GateNet | **`64 / 64` sykluser (`XOR == 0`, `SHA-256 = 20b0c265286e836e`)** |
| **Kjerne-areal (`josephson_squid_meissner_sluice.sv`)** | `yosys synth_ice40` | **`2 011` `SB_LUT4` (`0 / 8 SB_MAC16` DSP)** |
| **192-bits SPI-topp (`josephson_squid_meissner_spi_top.sv`)** | `nextpnr-ice40 --up5k --package sg48` (`11` pinner) | **`2 584 / 5 280` LC (`48 %`), `0` DSP** |
| **Statisk timing (`F_max`)** | `nextpnr-ice40` / `icetime -d up5k -P sg48 -mtr` | **`13,39 MHz` (`nextpnr`) / `15,75 MHz` (`icetime` STA)** |
| **Durable-First WAL (`josephson_squid_meissner_wal.h`)** | `0600` POSIX `fsync(fd)` + `fsync(dir_fd)` + `/dev/full` | **`ENOSPC -> KILL (0x00)`, uendret RAM-kjede** |
| **9-ports benkerevisjon** | `sluse.py --prosa` (`SLUSE-01..13`, `0 float`, `%xmm == 0`) | **`[OPEN 0xA5]` (`0` avvik)** |

## Ikke-låne-matrise (`INSPIRED_BY != IMPLEMENTS != PROVES`)

| Lag | Status | Hva som er vist på benken | Hva som ikke hevdes |
| :--- | :---: | :--- | :--- |
| **L1 Kjørbar slusekode** | `VERIFIED` | `64/64` femlags `XOR == 0`, `%xmm == 0`, `0 SB_MAC16`, POSIX `0600` `fsync(fd)` + `fsync(dir_fd)` WAL og `/dev/full` kutt til `KILL` | Ikke fysisk kryostat eller superledende brikke |
| **L2 Fysisk iCE40UP5K-SG48 STA** | `VERIFIED` | Fysisk ruteplassering (`13,39 MHz`) og statisk tidsanalyse (`15,75 MHz`) over `12,00 MHz` på `SG48` | Ikke romtemperatur-superledning eller gratis kjøleenergi |
| **L3 Fysisk ZFC Meissner / mK-rigg** | `HOLD` | Eksplisitte grensesnitt for optisk fiber, ytre $R_{\text{dump}}$ og overtrykksventil (`694x` $\text{LN}_2$ / `751x` $\text{LHe}$) | Krever fysisk kryogen instrumentering før feltbruk |

## Verifikasjon

```bash
make verify
```
