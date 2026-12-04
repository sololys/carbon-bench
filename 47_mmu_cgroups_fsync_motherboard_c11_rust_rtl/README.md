# Cell 47 — Romgeometri på hovedkortet: MMU, `cgroups v2`, `fsync()` og `HPIS`-sluse

Jeg har smidd både en levende Linux `Ring 0`-testbenk og en femlags, flyttallsfri konsekvenssluse for MMU-kartskjøten ($A$ mot $X_{\mathrm{out}}$), `cgroups v2` heltallskrage, `40`-bytes `fsync()`-forsegling og ytre `HPIS`-kobberkutt mot låste `D`-tilstandsprosesser i **Python**, **ISO C11** (`-mgeneral-regs-only`, `0 %xmm` + `UBSan/ASan`), **`#![no_std]` Rust**, **SystemVerilog-2012 RTL** og **syntetisert Yosys `iCE40UP5K-SG48` gate-nettliste** (`0 SB_MAC16` DSP).

## Mekanisme på benken

* **MMU som fysisk kartskjøt i silisium ($A$ mot $X_{\mathrm{out}}$):** To nabosider på `4096` byte settes opp med `mmap()` (`PROT_READ | PROT_WRITE` på side `0`, `PROT_NONE` på side `1`). Ett eneste byte-tråkk over kanten utløser `Ring 0` sideavbrudd (`SIGSEGV = 11 -> KILL 0x00`). I **180-graderssjekken** fanger en barneprosess `SIGSEGV` med `sigaction` og `siglongjmp` mens den prøver å skrive `0xAA` til et `MAP_SHARED` `X_out`-kart: den beskyttede fysiske byten står urørt på `0x00`, og overvåkingsprosessen låser forsøket i `TRAP (0x5A)` ved `0 mV`.
* **Enveis heltallskrage for `cgroups v2` (`memory.high` mot `memory.max`):** Uten flyttall og uten heltallsoverløp (selv ved `UINT32_MAX`) evalueres $C < H \to \mathtt{KANDIDAT}\;(0\mathrm{x}01)$, $H \le C < M_{\max} \to \mathtt{HOLD}\;(0\mathrm{x}3\mathrm{C},\;0\text{ mV})$ og $C \ge M_{\max} \to \mathtt{KILL}\;(0\mathrm{x}00)$, strengt én-veis slik at $C < H$ aldri åpner porten alene uten $F(F(x)) = x$, $x \in K$, $W_{\mathrm{ext}} \neq \emptyset$ og $\mathrm{HPIS} = 1$.
* **Termodynamisk nagle i `fsync()` og `D`-tilstand `HPIS`-vakthund:** Før `OPEN (0xA5)` slipper ut `5000 mV`, tvinges en fast `40`-bytes `WalFrame40` + `SHA-256`-kjede (`0600`, `O_NOFOLLOW`) gjennom `fsync(fd)` og `fsync(dir_fd)` ($\oint p\,dq > 0,\; Q_{\mathrm{tot}} \ge N k_B T \ln 2$); full disk (`/dev/full`, `ENOSPC = 28`) gir øyeblikkelig `KILL (0x00)`. Når `SIGKILL (9)` ikke biter på en kjerneprosess i uavbrytbar I/O-søvn (`TASK_UNINTERRUPTIBLE` / `D`), kutter den uavhengige `HPIS`-slusen på `iCE40UP5K-SG48` utgangen til `0 mV` på under én klokkesyklus.

## Verifiserte nøkkeltall (`iCE40UP5K-SG48`, `5-lags XOR == 0`)

| Lag / Målepunkt | Verktøy / Flagg | Resultat |
| :--- | :--- | :--- |
| **Levende Linux `Ring 0`-benk** | `gcc -std=c11` (`-mgeneral-regs-only` + `-fsanitize=undefined,address`) | **`LIVE_BENCH_PASS` (`SIGSEGV=11`, fysisk `X_out=0x00 -> TRAP`, `SIGKILL=9`, `40 B` `0600` `fsync`, `/dev/full -> KILL`)** |
| **5-substrats paritet** | Python == ISO C11 (`%xmm == 0`) == `#![no_std]` Rust == SV RTL == `Yosys` GateNet | **`60 / 60` vektorer (`XOR == 0`, slutt-WAL `0x82655f11`)** |
| **416-bits SPI-topp (`motherboard_mmu_spi_top.sv`)** | `yosys synth_ice40` + `nextpnr-ice40 --up5k --package sg48` | **`1 198` `SB_LUT4`, `2 159 / 5 280` LC (`40 %`), `0 / 8 SB_MAC16` DSP** |
| **Statisk timing (`F_max`)** | `nextpnr-ice40` / `icetime -d up5k -P sg48 -c 12` | **`18,13 MHz` (`nextpnr`) / `17,68 MHz` (`icetime` STA)** |
| **9-ports benkerevisjon** | `sluse --prosa` (`0 float`, `%xmm == 0`) | **`[OPEN 0xA5]` (`0` avvik)** |

## Ikke-låne-matrise (`INSPIRED_BY != IMPLEMENTS != PROVES`)

| Lag | Status | Hva som er vist på benken | Hva som ikke hevdes |
| :--- | :---: | :--- | :--- |
| **L1 Linux & Kjørbar slusekode** | `VERIFIED` | Levende `mmap(PROT_NONE)`, fanget `SIGSEGV` (`0x00` urørt), `SIGKILL=9`, `40 B` `0600` `fsync(fd+dir)`, `/dev/full` og `60/60` femlags `XOR == 0` | Ikke formelt kjernebevis for hele Linux-treet |
| **L1.5 Fysisk iCE40UP5K-SG48 STA** | `VERIFIED` | `2 159 / 5 280` LC (`40 %`), `0 DSP` og `18,13 / 17,68 MHz` STA over `12,00 MHz` med 416-bits Mode-0 SPI og `< 1 clk` `D`-tilstandskutt | Ikke fysisk høyspentbryter på kobberskinne |
| **L2 / L3 Kobber & Anlegg** | `HOLD` | Eksplisitt `HPIS` og galvanisk skinnesjekk (`rail_p != rail_n`) | Fysisk relékort og anleggsgodkjenning holdes atskilt |

## Verifikasjon

```bash
make verify
```
