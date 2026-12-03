# CARBON 146 — 2D Involutivt `(p, e)`-Fasespeil & `KGS-1..4` Mutasjonssluse (`0 float`, `0 DSP`)

Heltalls- og silisiumsveis mellom `FASE-SPEIL` (`205B`-kapselanker `0x783D988B`, $R^2 = I$, `HPIS`, Durable-First `fsync()` WAL) og `PROTOKOLL Fe-Mo-S` (`KGS-1..4` ligand-mutasjonsdirektiv på $[\text{Fe}_7\text{MoS}_9\text{C}]$), verifisert med **5-veis bit-eksakt paritet (`XOR == 0` over `28/28` sykluser)** og **`0` `SB_MAC16` DSP-blokker**.

## Tre lukkede hull

1. **To-delt `(p, e)`-register mot gjennomskyting og tapt tilbakespoling:** $p = \Pi_K(x) \in K$ og $r = -e = -(x - \Pi_K(x))$ holdes adskilt i `34`-bits signert aritmetikk, slik at $R(R(p, e)) = (p, e)$ gjelder eksakt for alle heltall og $\delta = 600\,\mu\text{m/s}$ gir $(p_\delta = 480, r_\delta = -120) \to \text{KGS-1}$ uten å skyte ut til $360 < 420$ (`C04`).
2. **Full 2D `(-e_δ, -e_{ΔEq})`-dekning med eksakt `5 : 1` vindusvekt (`0 DSP`):** Fordi $W_{\Delta E_Q} / W_\delta = 300 / 60 = 5$, sammenlignes `(|e_δ| << 2) + |e_δ|` direkte mot `|e_{ΔEq}|` (`C05`–`C07`), og begge komponentene forsegles i WAL-posten ([kpod_phase_mirror_wal.h](./kpod_phase_mirror_wal.h)).
3. **Kombinatorisk tvangstømming til `KGS_NONE (0x00)` ved `KILL (0x00)`:** Ved $\text{O}_2/\text{H}_2\text{O} \ge 1000\,\text{ppb}$ (`1,0 ppm`, `C14`), korrupt `205B`-anker (`C23`), `INT32_MIN`-gift eller `ext_kill_in` tømmes `kgs_dir_out` og speilbussen kombinatorisk på samme klokkesyklus.

## Verifikasjon

```bash
make verify
sluse --kort .
```

## Bevisgrense

`L1 / L1.5` deterministisk programvare- og RTL-sluse (`Candidate != Consequence`, `INSPIRED_BY != IMPLEMENTS != PROVES`); kjemisk effekt av `KGS-1..4` på $[\text{Fe}_7\text{MoS}_9\text{C}]$ krever våtlab (`L3`).
