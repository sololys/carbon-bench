# CARBON 150 — `dw3000_tdd_guard_sluice`

> **Evidensnivå:** `L1` deterministisk programvare-, RTL- og gate-nettliste-sluse (`INSPIRED_BY != IMPLEMENTS != PROVES`).

45-graders sveis mellom **Qorvo DW3000** (`63,8976 GHz` 40-bits UWB-flytid fra `CARBON 128`), den **fortegnskorrigerte to-sidige lyskjeglen** og **3GPP TS 38.101 5G NR TDD-beskyttelsesintervallet** (`DL -> G -> UL` + `45 dB` ACLR nabokanalvern) — med `0 float` og `0` `SB_MAC16` DSP-blokker.

## Låste fysiske lover i eksakte heltall

* **Kausal nedre grense (`63,8976 GHz`, `15,65 ps/tick`):**
  * `raw_rtt = (rx40 - tx40) & 0xFFFFFFFFFF` håndterer 40-bits wrap-around (`17,207 s`) tapsfritt.
  * `raw_rtt < 19 169 280` (`300,000 µs` fast maskinvare-turnaround) eller `net_flight == 0` kutter kombinatorisk til `KILL (0x00)` mot takyonisk / Early-Detect reléforfalskning.
* **To-sidig TDD- og vernesonespeil $K_{\text{ToF}} = [d_{\min},\; \min(d_{\max},\; T_G - \tau_{\text{sw}})]$:**
  * `net_flight < min_standoff_ticks` (`426` ticks = `1,00 m`) gir `HOLD (0x3C)` med `TDD_DIR_2_STANDOFF_HOLD (0x02)` ($r > 0$).
  * `net_flight > tdd_guard_ticks - tr_switch_ticks` fanger ekko som lekker ut av **G**-intervallet og inn i **UL**-mottaksvinduet (`TDD_DIR_1_EXTEND_GUARD 0x01`, $r < 0$), uten at mellomsykluser i `DL_TX` eller `GUARD_G` får hvitvaske `guard_streak`.
* **RF selvblendings-, nabokanal- og leietidsvern (`3GPP TS 38.101` + `CARBON 128`):**
  * `pa_tx_en` er kun tillatt i `TDD_PHASE_DL_TX` (aldri i `GUARD_G` eller `UL_RX`); dupleksblødning eller `aclr_db < 30` kutter kombinatorisk (`< 1` klokkeslag) både `actuate_5v` og `tdd_dir_out` til `0x00`.
  * `30 <= aclr_db < 45` dB eller ugyldig IEEE 802.15.4z `STS` isolerer kanalen klebrig i `TRAP (0x5A)`.
  * Mellom gyldige UWB-rammer (`!eval_valid`) teller `lease_rem` monotont ned fra `lease_cycles` og legger `OPEN` tilbake til `HOLD (0 mV)` ved utløp, mens 36-byte kjedet POSIX WAL lagrer både `cand_id` og `wit_id` (`fsync < RAM < ACK`).

## Kjørbar verifikasjon

```bash
make verify
```
