# GF(2^8) + Z[i] Antiphase + 64-Bit Weak-Coupling Sluice (`0 float`, `0 DSP`, `XOR == 0`)

> **Evidens- og domeneskranke:** `L1` / `L1.5` lokalt demonstrert programvare-, RTL- og gate-nettliste-sluse (`INSPIRED_BY != IMPLEMENTS != PROVES`). Svak-koblingsvilkåret $100\lvert J\rvert \le 19\lvert\Delta\omega\rvert$ er en arkitektonisk kanal- og rammeblandingsvakt inspirert av det svake anharmoniske koblingsregimet ($J/\lvert\Delta\omega\rvert \le 0{,}19$), ikke et spektroskopisk bevis.

5-lags frakturtest og maskinvaresluse som forener **konstant-tids tabellfri $\mathrm{GF}(2^8)$ multiplikativ invers (`0x53 * 0xCA mod 0x11B == 0x01`)**, **to-kanals $\mathbb{Z}[i]$ $180^\circ$ motfasebro ($z_{\text{tx}} + z_{\text{rx}} = 0$)**, **40/64-bits multiplikatorfri svak-koblingslås ($100\lvert J\rvert \le 19\lvert\Delta\omega\rvert$)** og **to-takts sekvensielt `RFM`-faseminne**.

---

## Arkitektur og skille mellom asynkrone og synkrone feil

```text
  Beat 0 (HOLD 0,00 V DC):
    Kontraherer cand_state halvveis mot 0x0100 uten 32-bit fortegnsoverlop
    og fryser rfm_mirror_q = hold_state_q[15:0] ^ 0x5A5A i register.
                                         |
                                         v
  Beat 1 (Verifikasjon ved posedge clk):
    [ res_gf | res_xor | res_zi | res_coup == 0 ]  &  (rfm_mirror_q ^ return_mask == hold_low16)
      - async_hw_fault (ext_kill_in, !link_lock_ok, cfg_bad) -> KILL (0x00, < 1 clk)
      - sync_eval_fault (-32768 klipp, rfm_fault, ulovlig OPEN-krav) -> KILL (0x00, klebrig)
      - pi != 0 uten claim_open -> HOLD (0x3C) / ved gjentakelse TRAP (0x5A)
      - pi == 0 & boot_verified & claim_open & WAL -> OPEN (0xA5, 5000 mV)
```

## De 5 frakturene fra råutkastet som fanges og sveises tett

1. **Kompilator-tautologien `zi_rot90(zi_rot90(z0)) + z0 == 0` (`z0 = {0,0} -> 0xA5 OPEN`):**
   Å rotere samme variabel $180^\circ$ lokalt gir $(-x) + x \equiv 0$ på samtlige $2^{32}$ innganger (bortoptimalisert til `0` LUT-er). Sveiset ved å sjekke uavhengig mottatt motfase-vektor `z_rx` mot `z_tx` (`z_tx + z_rx == (0, 0)`), kreve $\lvert z_{\text{tx},\text{re}}\rvert + \lvert z_{\text{tx},\text{im}}\rvert \ge \text{zi\_min\_l1} > 0$, og kaste ut toerkomplement-klipping ved `-32768` (`0x8000`).
2. **32-bits heltallsoverløp `100u * 42949673u -> 4u` ($J/\Delta\omega = 429\,496{,}73 \implies \text{OPEN}$):**
   Sveiset med eksakt 40/64-bits DSP-fri skift-addisjon:
   $$(J \ll 6) + (J \ll 5) + (J \ll 2) \le (\Delta\omega \ll 4) + (\Delta\omega \ll 1) + \Delta\omega, \quad \Delta\omega > 0$$
3. **Udefinert `0xXX` / `5,00 V OPEN` under `por_rst_n == 0` og brudd på enveis-loven (`claim_open == 0 -> OPEN`):**
   Sveiset ved å koble `por_rst_n` direkte på utgangsmultiplekseren (`0x3C HOLD`, `0 mV`), håndheve `claim_open == false -> HOLD` selv ved $\pi == 0$, og kreve et fullstendig kalibreringspar (`boot_verified`) i `HOLD` etter oppstart og stigende `Level 01`-reset.
4. **Bortoptimalisert `(x ^ M ^ M2) == x` og kombinatorisk etter-flanke tilbakekobling på `rfm_loaded`:**
   Sveiset med sekvensielt to-takts `RFM` (`rfm_beat = 0` lagrer `rfm_mirror_q`; `rfm_beat = 1` sjekker `rfm_mirror_q ^ return_mask == hold_state_q[15:0]`) og rent skille mellom asynkrone pinnefeil (`async_hw_fault`, `< 1 clk`) og synkrone klokkeflankefeil (`sync_eval_fault`).
5. **`INT32_MIN` fortegnsoverløp (UBSan-krasj) i heltalls-halveringen:**
   Sveiset med 34/64-bits utvidet differanse mot `0x0100`.

---

## Filer i kammeret

| Fil | Rolle |
| :--- | :--- |
| `gf256_zi_coupled_sluice.h` | ISO C11 `0 float` referansekjerne (`-mgeneral-regs-only`, `UBSan/ASan`) |
| `gf256_zi_coupled_wal.h` | Durable-First 32-byte POSIX `fsync` vitne-WAL med `/dev/full`-vern |
| `gf256_zi_coupled_sluice.rs` | `#![no_std]` `#![forbid(unsafe_code)]` Rust-tvilling |
| `gf256_zi_coupled_sluice.sv` | Syntetiserbar SystemVerilog-2012 slusekjerne (`1 160 SB_LUT4`, `0 DSP`) |
| `gf256_zi_coupled_spi_top.sv` | 304-bits SPI-innpakning for `iCE40UP5K-SG48` (`1 908 / 5 280 LC = 36 %`, `13,50 / 14,30 MHz` STA) |
| `ice40up5k_sg48.pcf` | Fysisk pinnekart for UPduino v3.1 (`SG48`) |
| `verify_c152_parity.py` | 5-veis paritets- (`61/61 XOR == 0`), gate-nettliste- og `nextpnr-ice40`/`icetime` STA-verifikator |

## Verifikasjon

```bash
make verify
```
