# Antiparallel P-mot-NP Wheatstone Sluice (`0 float`, `0 DSP`, `XOR == 0`)

Deterministisk maskinvare- og programvaresluse der det åpne internettet behandles som et **utad-genererende, ubetrodd `NP`-nett** over en enveis optisk datadiode, mens **Infranett står antiparallelt som en motgående `P`-verifikator** i konstant tid ($O(1)$ klokkesykluser, `0 float`, `0 SB_MAC16` DSP).

> **Evidens- og domeneskranke:** `L1` / `L1.5` lokalt demonstrert og syntetisert referansesluse (`INSPIRED_BY != IMPLEMENTS != PROVES`). Arkitekturen hevder ikke $\text{P} = \text{NP}$; den utnytter nettopp asymmetrien mellom kostbar ekstern kandidatsøking (`NP`) og flat lokal verifikasjon (`P`).

---

## Arkitektur og fysisk skillevegg

```text
  Kanal + (Ubetrodd NP-nett -> enveis optisk datadiode -> HOLD-ram 0,00 V DC):
    Leverer ferdig utfylt stegkandidat (np_w_pre, np_step, np_w_post) på spor 0..15.
    Bruker 0,00 % lokal søkeenergi og kan aldri kommandere OPEN direkte.
                                         \
                                          +--> [ pi_pre | pi_trans | pi_syn | pi_mirror | pi_pop == 0 ]
                                         /      - pi != 0 fra NP   -> HOLD (0x3C) / spor-TRAP (0x5A)
  Kanal - (Motgående P-nett / Infranett):       - p_force @ pi!=0  -> KILL (0x00, < 1 clk)
    Holder lokal p_state_anchor, syndrom,       - pi == 0 + WAL    -> OPEN (0xA5, 5000 mV)
    UWB/safir lyskjegle (<= 133 425 ps) og
    fikspunktfri Keccak-chi speilkvittering.
```

### De fire bærende lovene i slusen

1. **Bitvis `|`-sammenslåing av søm-resten ($\pi == 0$ uten XOR-kansellering):**
   Slusen beregner i én klokkesyklus fem uavhengige heltallsrester:
   - $\pi_{\text{pre}} = W_{\text{pre}} \oplus P_{\text{anchor}}$
   - $\pi_{\text{trans}} = W_{\text{post}} \oplus T_\chi(W_{\text{pre}}, s)$
   - $\pi_{\text{syn}} = S_\chi(W_{\text{post}}, s) \oplus P_{\text{syndrome}}$
   - $\pi_{\text{mirror}} = M_\chi(P_{\text{stamp}}) \oplus (W_{\text{post}} \oplus \text{tick})$, der $M_\chi(M_\chi(x)) = x$ og $M_\chi(x) \neq x$ for alle $2^{32}$ tilstander
   - $\pi_{\text{pop}} = 0$ hvis $\text{popcount}_{16}(s_{15:0}) \in [w_{\min}, w_{\max}]$, ellers $\text{0x80000000} \mid \text{popcount}_{16}(s_{15:0})$

   Fordi alle fem leddene slås sammen med bitvis `OR` ($\pi = \pi_{\text{pre}} \mid \pi_{\text{trans}} \mid \pi_{\text{syn}} \mid \pi_{\text{mirror}} \mid \pi_{\text{pop}}$), kan to feil aldri oppheve hverandre slik de ville gjort under `XOR`.

2. **Suverenitetsskott ($\partial A_{\text{P}} / \partial C_{\text{NP}} \equiv 0$):**
   En rå pakke utenfra på `NP`-nettet får **aldri** utløse `KILL (0x00)` på selve anlegget. Gjentar et `NP`-spor ugyldige kandidater ($\ge \text{np\_trap\_lim}$), eller forsøker det et direkte hopp (`np_claim_direct_open == 1`), svis kun det aktuelle sporet inn i den monotone 16-bits masken `np_scar_mask` (`TRAP 0x5A`), mens nabo-spor og `P`-kjernen fortsetter uforstyrret. Innbrente arr i `np_scar_mask` overlever `Level 01`-reset.

3. **Kombinatorisk `< 1 clk` `KILL (0x00)` ved innside- eller fysisk barrierebrudd:**
   Bakstrøm i den optiske datadioden (`diode_reverse_leak`), tap av krystall-/safirlås (`!p_link_lock_ok`), romlig relébrudd på `P`-kanalen (`p_tof_ps == 0` eller `> p_hard_kill_tof_ps`), ekstern nødstopp (`ext_kill_in`), eller innside-forsøk på å tvinge `OPEN` ved $\pi \neq 0$ (`p_force_open_claim`) kutter utgangen kombinatorisk til `0 mV` (`KILL 0x00`).

4. **Obligatorisk oppstarts-`HOLD`, leietidsutløp og varig WAL (`fsync < RAM < ACK`):**
   Første gyldige ramme etter oppstart eller stigende `Level 01`-reset setter `boot_verified` mens utgangen holdes i `HOLD (0x3C, 0 mV)`. Ved stillhet (`!eval_valid`) teller `lease_rem` ned til `HOLD`. I C11-kjeden forsegles 40-byte CRC-32-kjedede vitneposter med `0600`, `fsync` og katalog-`fsync` før tilstanden oppdateres i RAM.

---

## Filer i kammeret

| Fil | Rolle |
| :--- | :--- |
| `antiparallel_p_np_sluice.h` | ISO C11 `0 float` referansekjerne (`-mgeneral-regs-only`, `UBSan/ASan`) |
| `antiparallel_p_np_wal.h` | Durable-First 40-byte POSIX `fsync` vitne-WAL med `/dev/full`-vern |
| `antiparallel_p_np_sluice.rs` | `#![no_std]` `#![forbid(unsafe_code)]` Rust-tvilling |
| `antiparallel_p_np_sluice.sv` | Syntetiserbar SystemVerilog-2012 slusekjerne (`0 DSP`) |
| `antiparallel_p_np_spi_top.sv` | 408-bits SPI-innpakning for `iCE40UP5K-SG48` (9 pinner, kald-POR `HOLD`) |
| `ice40up5k_sg48.pcf` | Fysisk pinnekart for UPduino v3.1 (`SG48`) |
| `verify_c151_parity.py` | 5-veis paritets-, gate-nettliste- og `nextpnr-ice40`/`icetime` STA-verifikator |

## Verifikasjon

```bash
make verify
```
