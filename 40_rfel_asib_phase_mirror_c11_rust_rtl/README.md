# CARBON 149 — `rfel_asib_phase_mirror_sluice`

> **Evidensnivå:** `L1` deterministisk programvare-, RTL- og gate-nettliste-sluse (`INSPIRED_BY != IMPLEMENTS != PROVES`).

45-graders sveis mellom **R-FEL 50 kWh vandig $\text{Na}_2\text{SO}_4\text{-batteri}$** (`1 441 kg` ASIB) og det gjennomskytingsfrie **34-bits 2D `(p, -e)`-fasespeilet** ($R^2 = I$) fra `CARBON 146` — helt uten flyttall og helt uten `SB_MAC16` DSP-blokker.

## Låste fysiske vinduer og direktivgarantier

* **Temperaturspeil $K_T = [278\,150,\; 308\,150]\ \text{mK}$ (`+5,000 .. +35,000 °C`):**
  * $r_T = -e_T > 0$ i Glaubersalt-kragen (`272 150 < T_min < 278 150 mK`) gir `BMS_DIR_3_MIRABILITE_HEAT (0x03)`.
  * $r_T = -e_T < 0$ i varmekragen (`308 150 < T_max <= 313 150 mK`) gir `BMS_DIR_4_ACTIVE_COOL (0x04)`.
* **Cellespenningsspeil $K_V = [1\,050,\; 1\,720]\ \text{mV}$:**
  * Divisjonsfri `64:1`-normalisering (`(|e_V| << 6) >= |e_T|`, siden `5 120 mK / 80 mV = 64`) lar spenningskragen vinne før vannspalting (`1 800 mV` $\to$ `BMS_DIR_1_CHARGE_TAPER 0x01`) eller dyputlading (`800 mV` $\to$ `BMS_DIR_2_SHED_LOAD 0x02`).
* **Streng `Candidate != Consequence` (`< 1` klokkesyklus):** Ved BOM-juks (`< 1 441 kg` eller `claimed_wh_kg * bom_sum > rated_wh`), eutektisk frys (`<= -1,000 °C`), overtemperatur (`> +40,000 °C`), vannspalting (`> 1 800 mV`), $\text{H}_2\text{-overtrykk}$ (`> 35 kPa_g`) eller sveiset kontaktor tømmes både `actuate_5v` og `bms_dir_out` kombinatorisk til `0x00`.

## Kjørbar verifikasjon

```bash
make verify
```
