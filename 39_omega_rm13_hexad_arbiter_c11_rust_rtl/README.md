# CARBON 148 — `omega_rm13_hexad_arbiter`

> **Evidensnivå:** `L1` deterministisk programvare-, RTL- og gate-nettliste-sluse (`INSPIRED_BY != IMPLEMENTS != PROVES`).

DSP-fri Reed–Muller `RM(1,3)` sekstett-arbiter (`d_H = 4`: `0x00 KILL`, `0x3C HOLD`, `0x5A TRAP`, `0xA5 OPEN`) som samler **CARBON 142–147** bak én felles hovedbryter med `< 1` klokkesyklus feilkutt, `0600` Durable-First POSIX vitnelogg (`WAL`) og 9-pinners SPI-innpakning for `iCE40UP5K-SG48`.

## Låste maskinvare- og kaskadegarantier

* **Eksakt `RM(1,3)`-kodeordsfilter (`6 x 256 = 1 536` testet):** Enhver av de `252` ugyldige byteverdiene på en hvilken som helst av de seks kanalene setter umiddelbart `fault_mask` bit `6` (`0x40`) + kanalbit `0..5` og tvinger `actuate_5v` / `voltage_mv_out` kombinatorisk til `0 mV` (`KILL 0x00`).
* **Streng prioritet (`KILL > TRAP > HOLD > OPEN`):** `kill_latched` overstyrer enhver etterfølgende `TRAP` både kombinatorisk og sekvensielt; `L01`-tilbakestilling er trip-free over 2-FF synkronisering og returnerer alltid til kald oppstarts-`HOLD`.
* **Ekte 6-celles C11-kaskade (`CARBON 142–147`):** [test_c148.c](./test_c148.c) inkluderer alle seks oppstrømshodene i samme binærfil og beviser både enstemmig `OPEN (5 000 mV)` og momentant 1-syklus kutt når én enkelt oppstrømscelle (f.eks. $\text{O}_2\text{-gjennombrudd}$ i `CARBON 146`) feiler.

## Kjørbar verifikasjon

```bash
make verify
```
