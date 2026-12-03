# CARBON 142 — Radialt Fasespeil: 3-Akses Skallsymmetri & 1-Kanals Palindromisk LIFO-Sluse (`0 float`, `0 DSP`)

To multiplikatorfrie heltallskjerner for det radiale fasespeilet ($\xi_{\text{inn}} \cdot \xi_{\text{ut}} = R^2$, dyadisk vektarm `(theta_ut << 2j) + theta_inn`) med **5-veis bit-eksakt paritet (`XOR == 0` over `103/103` sykluser)** på tvers av Python, streng ISO C11 (`-pedantic -mgeneral-regs-only`, `ASan+UBSan`, `0 %xmm`), `#![no_std]` Rust, SystemVerilog RTL (`iverilog -g2012`) og syntetisert `Yosys synth_ice40` gate-nettliste (`cells_sim.v`), paret med stakkbasert Durable-First POSIX `fsync()` WAL:

1. **`radial_shell_sluice` (`.h` / `.rs` / `.sv`):** Herdet 3-akses skallsymmetri-sluse (`radial_shift_k` $\in \{0..31\}$, inkludert $j \ge 16$).
2. **`radial_lifo_sluice` (`.h` / `.rs` / `.sv`):** 1-kanals 24-dyp palindromisk LIFO-stabel (`PUSH_IN` $\to$ `HINGE` $\to$ `POP_OUT`) med 4-slags `{0, 1, 2, 3}` klokke-som-koordinat og eksplisitt **pre-skift fortegnsbit-vakt ved `<< 2j`**.

## Åtte sprekker som er sveiset igjen

| # | Sprekk i råutkastet / naiv skiftlogikk | Fysisk konsekvens | Sveis i `CARBON 142` (`XOR == 0`) |
| :---: | :--- | :--- | :--- |
| **1** | **Maskert null-felle ved `<< 2j` ($j \ge 16$ eller høye biter)** | $\theta_{\text{ut}} = 2^{32}$ ved $j = 16$ (`<< 32 -> 0` mot `0`) eller $2^{62} + 1$ ved $j = 1$ (`<< 2 -> +4` mot `-4`) mister toppbitene og lurer summetesten til `0` | Eksplisitt pre-skift fortegnsbit-vakt (`((v << 2j) >>> 2j) == v && (v << 2j) != INT64_MIN`) før addisjon $\to$ øyeblikkelig `KILL (0x00)` |
| **2** | **Ekstern `state_in` uten intern lås + ubeskyttet `TRAP`** | Hvis verten holdt `state_in = 0x3C` etter en `KILL`, hoppet RTL rett til `OPEN (0xA5)` på neste slag; `GATE_TRAP (0x5A)` ble aldri voktet | Intern `kill_latched` / `trap_latched` + Hamming-tilstandsvakt (`!= 0x00, 0x3C, 0x5A, 0xA5 -> KILL`) |
| **3** | **Kuttet/død sensor (`0, 0, 0`) ga `OPEN (0xA5)`** | `0 + 0 = 0 <= pi_tol` la ut `5,00 V` på død linje, og `pi_tol` kunne settes større enn påtrykket | Krev aktiv energi `>= f_min_active > 0` og `pi_tol < f_min_active`; død linje hviler i `HOLD (0x3C)` |
| **4** | **Ubrukt `GATE_TRAP` tross lovet eskalering** | Vedvarende ensidig lekkasje ble aldri karantenesatt | Mettet teller `asym_streak` låser klebrig `TRAP (0x5A)` ved `>= asym_trap_limit` |
| **5** | **Ingen oppstarts-`HOLD`, ingen `seq_tick`-vakt, gratis `bool witness_ok`** | Kunne åpne `5,00 V` på første klokkeflanke, spille av gammel ramme om igjen og binde `witness_ok = 1` fast | Obligatorisk kalibreringsramme i `HOLD` (`boot_verified`), `seq_tick > last_tick` (`<= -> TRAP`) og `wit_id != 0 && wit_id != cand_id` |
| **6** | **Ikke-trip-free reset og uskjermet `actuate_5v`** | Varm reset kunne slette `KILL` midt i aktiv feil, og `5,00 V` ble stående til neste klokkeflanke ved nødstopp | Kun kald `por_rst_n`; 2-FF CDC `l01_key_raw` stigende flanke + `"RAD5"`-token overstyres alltid av aktiv feil, og `ext_kill_in` kutter `0 mV` kombinatorisk på `< 1` syklus |
| **7** | **GNU `__int128` feiler streng ISO C11 `-pedantic` og 32/8-bits MCU** | Ikke-portabel utvidelse på AVR / Cortex-M | Eksakt 65-bits toerkomplement i ren `uint64_t` (`0 __int128`, `0 UB`) |
| **8** | **Ingen Durable-First WAL mot `/dev/full`** | Manglet varig vitneforsegling før RAM-muterende kvittering | [radial_shell_wal.h](./radial_shell_wal.h) (`0600`, `EINTR`-sikker `write + fsync + close < RAM`, testet mot `/dev/full` -> `KILL`) |

## Verifikasjon

```bash
make verify
sluse --kort .
```

## Bevisgrense

`L1 / L1.5` lokalt verifisert programvare- og syntetiserbar RTL-referanse (`INSPIRED_BY != IMPLEMENTS != PROVES`) — ikke en sertifisert industriell sikkerhets-PLS eller påstand om ny fysisk lov.
