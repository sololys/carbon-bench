# carbon-bench

> Før sjetongen slipper: kandidat (`NP`).  
> Klinket i bordplata: bruddprøve (`VS`).  
> Låst i regnskapet: realisert tilstand (`P`).

Dette er ikke et bibliotek og ikke et rammeverk. Det er **21 lukkede bruddprøver** som viser hvordan en konkret feil eller bløff i sanntids-, fysikk- eller portlogikk blir funnet, regnet ihjel og sveiset igjen i kjørbar kode.

- **Forfatter:** Marius Egerhei Torjusen (`ORCID: 0009-0006-0431-6637`)
- **Zenodo-arkiv:** [`10.5281/zenodo.24628735`](https://doi.org/10.5281/zenodo.24628735)
- **Lisens:** Apache-2.0
- **Epistemisk grense:** `L1 Deterministisk Programvare · L1.5 FPGA Syntese/STA · L2a Benk-Silisium` · `INSPIRED_BY != IMPLEMENTS != PROVES`

---

## Kontrakt

- **0 float:** Kun heltall, eksakte rasjonale brøker og bit-operasjoner (AST-, disassembler- og ELF-verifisert).
- **0 eksterne avhengigheter:** Ren C11, C++17, `#![no_std]` Rust, SystemVerilog, bar-metall AVR og Python stdlib.
- **Fail-Closed:** `OPEN` frigir. `HOLD` bevarer (`0.00 V DC`). `KILL` beskytter (`KILL > TRAP > HOLD > OPEN`).
- **0 LEAKS:** Innebygd `make leak-check` vokter mot private stier og interne referanser.

---

## De 21 bruddprøvene

| Celle | Språk / Substrat | Kjernebrudd (bløffen som drepes) | Søsterrom (`@sololys`) |
| :--- | :--- | :--- | :--- |
| **`01_omega_interlock_c11`** | C11 / KUnit | Kjernefrys holder vanlig GPIO `HØY`; krever AC-pulset `wdt_toggle` mot ladepumpe + autentisert buss-`CMD_KILL` | [omega-gate-qnx](https://github.com/sololys/omega-gate-qnx) |
| **`02_doc78_airlock_cpp17`** | C++17 | Tilstandsmutasjon før snapshot, `2^40`-kollisjon i `encode`, signed `int64_t` UB under ASan/UBSan | *(selvforsynt)* |
| **`03_ky_typestate_rust`** | Rust | `pub`-felt-bakdør forbi typestate, `f64` i portlogikk og tautologisk koherenstest | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) |
| **`04_zero_volt_hold_py`** | Python | `2.50 V DC` i `HOLD` bryter eget teorem; skiller lyskjegle (`ds^2 <= 0`) fra `20 m` geofence | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) |
| **`05_galvanic_ascii_py`** | Python | Uklokket snarvei og kryssende ledere i 2D PCB-skisse som kortslutter `HOLD`/`KILL` | [@sololys](https://github.com/sololys/sololys) |
| **`06_cayley_rotor_py`** | Python | Involusjonsbrudd på konveks mengde ($R_{N_K}(x)=\|x\|$) og uforkortede brøker i SHA-256 | *(selvforsynt)* |
| **`07_si_dimension_lock_py`** | Python | Enhetsbløff, lukkede intervallfeller og 7-tuppel SI-dimensjonslås (`X.01–X.09`) | [femos-biomimetic-nitrogenase](https://github.com/sololys/femos-biomimetic-nitrogenase) · [epistemic-architectures](https://github.com/sololys/epistemic-architectures) |
| **`08_nlk_enigma_split_py`** | Python | Sammensmelting av tilstandsløs transformasjon (Lag 1) og forrigling (Lag 2) skjuler krasj (`OUTCOME_UNKNOWN`) | *(selvforsynt)* |
| **`09_unfolding_dimension_lock_py`** | Python | Sirkulær $T^*_q M\text{-forutsetning}$ av 3D-rommet og 7D-oktonionbløff ($\dim\ker = 14$ spøkelsesplan, $\mathrm{SO}(7) \to G_2\text{-brudd}$ og brutt Jacobi-lås); utleder $V \cong \Lambda^2 V \otimes \Lambda^3 V \implies n = 3$ via Schurs lemma | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) |
| **`10_k_filter_sluice_c11_rtl`** | C11 / RTL / Python | Skrivefri `kill_latched`, kausal overtelling (`valid_steps > total_steps`), `-2^63` speilbrudd og spornorm-rot i $d \ge 3$; sveiser $(3,4,5)\to(7,24,25)$ $\mathbb{Q}\text{-rekobling}$ ($\Delta p = 576/625$) og `12/12 XOR == 0` mot `iCE40UP5K` (`14,87 MHz` post-PnR) | [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **`11_bell_ky_7qubit_cptp_c11_rtl`** | C11 / RTL / Python | Spor-divisjonsfelle ($M\rho M^\dagger / \operatorname{Tr}$), fortegnsblind $\lvert\Sigma_1^2 - \Sigma_2^2\rvert$ og `L1`-dekoherens i CHSH; sveiser sporlåst 128D 7-qubit $\mathbb{Q}\text{-CPTP}$, Frobenius-skraper og `22/22 XOR == 0` mot `iCE40UP5K` (`21,34 MHz` post-PnR) | [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **`12_omni_crash3_linf_c11_rtl`** | C11 / RTL / Python | IEEE-754 `NaN -> OPEN`-gjennomslipp, frakoblet $\dot{R} > \delta_R$ i vektet $L_1\text{-sum}$ og tautologisk `(s^r)^r == s`; sveiser eksakt gullsnittring $\mathbb{Z}[\varphi]$, konjunktiv $L_\infty\text{-sluse}$ og `22/22 XOR == 0` mot `iCE40UP5K` (`26,86 MHz` post-PnR) | [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **`13_nlk_enigma_board_c11_rtl`** | C11 / RTL / Python | Strandet `q_auth` ved LIFO-pop, koordinatbrett-omgåelse av `OUTCOME_UNKNOWN` og `5.00 V`-loggføring i krasjvinduet; sveiser to-takts mod-26 `KY-Enigma -> NLK`-sluse, 8-spors stål-koordinatbrett, tre-rotors LIFO-tilbakespoling og `24/24 XOR == 0` mot `iCE40UP5K` (`23,36 MHz` post-PnR, `17` nivåer) | [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **`14_sheaf_rns_compact_nash_c11_rtl`** | C11 / Rust / RTL / Python | Randdrift $+2g\,p_{\partial M}$ (`XOR = 0xe6`), ikke-kanonisk `res[c] == p_c`, rå `__int128` og 64-bits `% p`-divisjon; sveiser 3D 6-flaters + 3-plaketters skjelett-Grothendieck-sluse (`16/16 XOR == 0`, `12,62 MHz` STA), divisjonsfri pseudo-Mersenne RNS ($2^{31}-k_c$) og $\iota_!$ kompakt-støtte-involusjon | [gscx-battery-energy-network](https://github.com/sololys/gscx-battery-energy-network) |
| **`15_dual_base_pfib_vk_c11_rtl`** | C11 / Rust / RTL / Python | Bokføringstautologi $E_{\text{curr}} := E_{\text{prev}} - \Delta H$, falsk Gromov-`KILL` i hvile og 2D Townes-nullhelning ($\Delta Q = 0$); sveiser uavhengig $\delta E_{\text{shed}} \ge 0$ ($\Delta H_{B_1} + \Delta E_{\text{fiber}} = 0$), tangentramme-Gromov-areal og streng Vakhitov–Kolokolov-helling (`20/20 XOR == 0`, `14,94 MHz` STA) | [gscx-battery-energy-network](https://github.com/sololys/gscx-battery-energy-network) · [femos-biomimetic-nitrogenase](https://github.com/sololys/femos-biomimetic-nitrogenase) |
| **`16_top_iks_4ebr_wh1000_c11_rtl`** | C11 / RTL / Python | Asynkron `assign diag_rail_a = mem_a[...]` som drepte EBR-inferens (`0 SB_RAM40_4K`, `5 792 > 5 280` celler), halvskinne-vektkrasj (`~500 != 1000`) og fiktiv `arx_acc <= 0x3109_A228 ^ 0`-tautologi; sveiser synkron `4 / 30 SB_RAM40_4K` EBR (`556 SB_LUT4`), balansert `pop4` LUT4-tre ($W_H = 1000$) og ekte ARX-svamp fra `0x811C_9DC5` $\to$ `0x3109a228` (`18,78 MHz` STA) | [gscx-battery-energy-network](https://github.com/sololys/gscx-battery-energy-network) |
| **`17_moreau_manifold_ky_nash_c11_rtl`** | C11 / Rust / RTL / Python | `INT32_MAX + INT32_MAX`-wraparound i Moreau–Nash normal-kjeglen ($\Pi_K(\mathbf{x}+\mathbf{F})=\mathbf{x}$, `18/18`, `12,71 MHz` STA), tautologisk `kart_0_til_1(kart_1_til_0(u)) == u` og snudd Clausius/Landauer-fortegn i paradoksmåleren (`18/18`, `12,38 MHz` STA), samt negativ-kostnads «pengepresse» (`c_k = -500 -> KILL`) og uklokket mellomflanke-glipp uten `SB_DFFER` i `KY-Nash + DK + WAL`-slusen (`20/20 XOR == 0`, `18,60 MHz` STA) | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) · [ky-rox-public-demonstrators](https://github.com/sololys/ky-rox-public-demonstrators) |
| **`18_cvtk_cpca_boltzmann_uno_hil`** | C11 / Rust / RTL / AVR | `sdiv_q`-trunkering mot null som lekker negativ $b_t$ gjennom CBF-barrieren (`u = 0` i stedet for `-1`/`+1`), falsk `beta == 0`-blokkering og `100 nF AREF`-kondensatorfelle på `ATmega328P` `ADC8` silisiumdiode; sveiser 6-lags `CVTK + CPCA-B + DK-Snubber` (`19/19 XOR == 0`, `16,87 MHz` STA), eksakt SI-2019 $V_T = 25\,692\,579\text{ nV}$ og live Uno R3 `Pin 8 -> A0`-kobberløkke med `26 clk` (`1 625 ns -> 0 mV`) `INT0`-nødstopp | [Brahman.1](https://github.com/sololys/Brahman.1) · [omega-gate-qnx](https://github.com/sololys/omega-gate-qnx) |
| **`19_atomic_sluice_3600_c11_rtl`** | C11 / Rust / RTL / AVR | `TRAP`-nedgradering foran `KILL`, tautologisk `roundtrip_hash == s_anchor`, `INT32_MIN * 2` UB og `rho_min_pm <= 0` null-tillit i *Salon Note #8*; sveiser eksakt heltallsgitter $\operatorname{lcm}(1^2..6^2) = 3600$, dipolforbudt `2s -> 1s` mørk `HOLD`, Pauli-spinnkollisjon $\to$ `KILL` og `22/22 XOR == 0` over C11, `#![no_std]` Rust, `iCE40UP5K` (`14,05 MHz` STA) og live `ATmega328P` Uno R3 (`26 clk` `INT0`) | [epistemic-architectures-notes](https://github.com/sololys/epistemic-architectures-notes) |
| **`20_de_rham_curvilinear_nabla_c11_rtl`** | C11 / Rust / RTL / AVR | Sjakkbrett-blindhet i sentraldifferanser (`+5000/-5000 -> 0` i stedet for `-60 000`), pol-divisjon på sylinderaksen $s = 0$ / origo $r = 0$ / nordpolen $\theta = 0$, og falsk `s*s*d2_z`-utnulling; sveiser eksakt diskret 3D de Rham-kube ($d_1 d_0 \equiv 0,\; d_2 d_1 \equiv 0$, `18/18 XOR == 0`, `13,13 MHz` STA) og Hodge-vektet kartesisk/sylindrisk/sfærisk $\nabla$ med heltalls Coulomb-likevekt $\nabla^2(K/r) \equiv 0$ (`21/21 XOR == 0`, `13,77 MHz` STA + live Uno R3) | [KOSMOS](https://github.com/sololys/KOSMOS) |
| **`21_arithmetic_codex_c11_rust_rtl`** | C11 / Rust / RTL / AVR | IEEE-754 avrundingsglipp over intervallgrenser, trunkert divisjon i modulære ringer og enkeltbits fortegns-/nabobitglipp; sveiser Martin (1979) halvåpne rasjonale intervaller (`[27/64, 9/16)`) + 7-tuppel SI-lås, Hensels (1897) 2-adiske enhetsinvers i $\mathbb{Z}/2^{16}\mathbb{Z}$ (`0xFFFF == -1`, Newton–Hensel == 16-takts DSP-fri skift-subtraktor) og dual-rail balansert ternær (`2'b11 -> KILL`) + Zeckendorf-kode (`(z & (z >> 1)) == 0 -> TRAP`) med `24/24 XOR == 0` (`14,77 MHz` STA + live Uno R3) | [epistemic-architectures](https://github.com/sololys/epistemic-architectures) · [ky-rox-finans-gate](https://github.com/sololys/ky-rox-finans-gate) |

---

## Kjør alle 21 bruddprøver

```bash
make verify-all
```

Kommandoen kjører `leak-check` etterfulgt av samtlige 21 celler i C11 (`gcc -mgeneral-regs-only -Werror`), C++17 (`g++ -Werror -fsanitize=address,undefined`), `#![no_std]` Rust (`rustc -D warnings`), SystemVerilog RTL + iCE40 portnivå (`iverilog`/`yosys`), bar-metall AVR (`avr-gcc -mmcu=atmega328p`) og Python (`python3` stdlib med AST-flyttallssperre).
