# CARBON 145 — Joseph Henry Galvanisk Gjensidig-Induktans- & Kjernemetningssluse (`0 float`)

Klassisk elektrodynamisk benkesluse bygget direkte på Joseph Henrys fire funn (selvinduktans $L$, galvanisk isolert gjensidig induktans $M_{12} = M_{21}$, reléets hvilefjær og svingende utladning) — i rene SI-heltall (**`1 mV · 1 µs = 1 nWb = 1 µH · 1 mA`**) uten flyttall, uten divisjon og uten kvanteoptiske rekvisitter, verifisert med **5-veis bit-eksakt paritet (`XOR == 0` over `30/30` sykluser)** og Durable-First POSIX `fsync()` WAL.

## Fire fysiske Henry-vakter i slusen

| # | Fysisk mekanisme | Eksakt heltallstest (`0` divisjoner) | Slusedom |
| :---: | :--- | :--- | :--- |
| **1** | **Galvanisk `0 Hz` DC-sperre** | `\|di1\| < di_min \|\| \|di2\| < di_min` | **`HOLD (0x3C)`** *(likestrøm slipper aldri gjennom luftgapet, `C01`)* |
| **2** | **To-trinns kjernemetning ($\frac{d\Phi_{11}}{di_1}$)** | `\|i\| > i_sat_max` eller `\|dphi11\| < L_kill * \|di1\|` $\to$ **`KILL`**; `< L_warn * \|di1\|` $\to$ **`HOLD`/`TRAP`** | **`KILL (0x00)`** ved metningskortslutning (`C18`, `C28`); **`HOLD`** ved mykt $B\text{-}H\text{-kne}$ (`C06`) |
| **3** | **Henry-resiprositet ($M_{12} = M_{21}$)** | `\|dphi21 * di2 - dphi12 * di1\| <= tau_rec` + `\|dphi21\| >= M_min * \|di1\|` | **`HOLD` $\to$ `TRAP (0x5A)`** ved kortsluttet vinding / fremmed virvelstrøm (`C07`) |
| **4** | **$\frac{1}{2}LI^2$ friløps-/snubberlås** | `L01`-reset krever `\|i1\| <= i_bleed_max && \|i2\| <= i_bleed_max` | **Nekter reset på varm spole** (`C08`–`C10`), frigir etter utladning (`C15`) |

## Verifikasjon

```bash
make verify
sluse --kort .
```

## Bevisgrense

`L1 / L1.5` lokalt verifisert programvare- og syntetiserbar RTL-referanse (`INSPIRED_BY != IMPLEMENTS != PROVES`) — fysisk spole-, snubber- og oscilloskopmåling hører til `L2`-benk.
