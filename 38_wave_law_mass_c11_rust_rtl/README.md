# CARBON 147 — `wave_law_mass_sluice`

> **Evidensnivå:** `L1` deterministisk programvare-, RTL- og gate-nettliste-sluse (`INSPIRED_BY != IMPLEMENTS != PROVES`).

Fem-lags flyttallsfri (`0 float`, `XOR == 0`) bølgelov-, død-bølge-, 4-kutts skrue- og 65-bits massesluse ($M^2 = \lvert\mathbf{m}\rvert^2 - m_0^2$) med `0600` Durable-First POSIX vitnelogg (`WAL`) og 8 bruker-I/O-pinners SPI-toppmodul for `iCE40UP5K-SG48`.

## Låste maskinvare- og tilstandsgarantier

* **Ubetinget `immediate_fault` (`KILL > RESET`, `< 1` klokkesyklus):** `INT32_MIN`-gift, `ext_kill_in`, `cut_trap_lim == 0` og Belnap `BOTH` (`(1, 1)`) kutter umiddelbart til klebrig `KILL (0x00)` og maskerer `actuate_5v` / `voltage_mv_out` kombinatorisk til `0 mV` uavhengig av `eval_valid`.
* **Død-bølge-sperre uten teller-hvitvasking:** Nullvektoren $(m_0, m_1, m_2, m_3) = (0, 0, 0, 0)$ fanges som `HOLD (0x3C)` (eller bevarer klebrig `TRAP`) uten å sette `boot_verified` og uten å nullstille `cut_streak`.
* **65-bits registervekst (`0 __int128`, `0 float`):** $\lvert\mathbf{m}\rvert^2 = m_1^2 + m_2^2 + m_3^2 < 3 \cdot 2^{62} < 2^{64}$ mot $m_0^2 < 2^{62}$ evalueres eksakt over hele 32-bits spennet $[-\text{INT32\_MAX}, +\text{INT32\_MAX}]$ uten fortegnsrulling:
  * $M^2 < 0 \implies$ klebrig `KILL (0x00)` ved `0 mV`
  * $M^2 = 0 \implies$ `HOLD (0x3C)` ved `0 mV`
  * $M^2 > 0 \land \Delta_K^{(1..4)} = 0 \land \text{Belnap TRUE} \land W_{\text{ext}} \neq \emptyset \implies$ `OPEN (0xA5)` ved `5000 mV` (etter obligatorisk oppstarts-`HOLD`).
* **Durable-First POSIX WAL (`fsync < RAM < ACK`):** [wave_law_mass_wal.h](./wave_law_mass_wal.h) synkroniserer 32-byte little-endian vitnepost + foreldrekatalog til disk før `ctx` i RAM oppdateres; ved `/dev/full` (`ENOSPC`) forblir `last_tick` urørt og slusen låser `KILL (0x00)`.

## Kjørbar verifikasjon

```bash
make verify
```
