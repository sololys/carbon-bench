# carbon-bench — Deterministic Fracture-Test Workbench (0 float, 0 external deps)
.PHONY: verify verify-all c11 cpp17 rust py leak-check clean

verify: verify-all

verify-all: leak-check c11 cpp17 rust py
	@echo "[PASS] All 47 fracture cells verified (C11 + C++17 + Rust + RTL + iCE40 STA + AVR + Python)."

leak-check:
	@! grep -rnE "(/home/sololyset|AGENTS\.md|00_KANONISK_KJERNE|03_ENGINES|04_REALITY_FORGE|05_PATENTS|06_RESEARCH|07_BOKHYLLA|09_SYSTEM|CARBON/|Gemini-Core|SPEC-[0-9]{3})" \
		--exclude="Makefile" --exclude-dir=".git" --exclude-dir="__pycache__" . \
		|| (echo "[FAIL] Private path or internal reference found." && exit 1)
	@echo "[PASS] 0 LEAKS confirmed."

c11:
	$(MAKE) -C 01_omega_interlock_c11 test

cpp17:
	g++ -std=c++17 -O2 -Wall -Wextra -Werror -pedantic -Wconversion -Wsign-conversion \
		-fsanitize=address,undefined \
		02_doc78_airlock_cpp17/16_doc78_reversiblus_herdet_kjerne.cpp -o /tmp/cb_doc78
	/tmp/cb_doc78

rust:
	rustc --test -D warnings 03_ky_typestate_rust/26_ky_engine_v1_1_kappa27_herdet.rs -o /tmp/cb_ky_rust
	/tmp/cb_ky_rust

py:
	python3 -B 04_zero_volt_hold_py/28_reismann_core_c0_c6_verifikasjon.py
	python3 -B 05_galvanic_ascii_py/34_vertikal_loddsnor_galvanisk_sluse.py
	python3 -B 06_cayley_rotor_py/14_dok78_cayley_rotor_og_konveks_moteksempel.py
	python3 -B 07_si_dimension_lock_py/44_spraksluse_l1_gate.py
	python3 -B 07_si_dimension_lock_py/46_fysisk_dimensjonslas_x07_x09.py
	python3 -B 08_nlk_enigma_split_py/60_nlk_enigma_unified_gate.py
	python3 -B 09_unfolding_dimension_lock_py/84_utfoldelsesloven_dimensjonslas_gate.py
	python3 -B 10_k_filter_sluice_c11_rtl/97_k_filter_sluice_dual_track_gate.py
	python3 -B 11_bell_ky_7qubit_cptp_c11_rtl/98_bell_ky_7qubit_cptp_gate.py
	python3 -B 12_omni_crash3_linf_c11_rtl/99_omni_crash3_linf_gate.py
	python3 -B 13_nlk_enigma_board_c11_rtl/100_nlk_enigma_board_gate.py
	python3 -B 14_sheaf_rns_compact_nash_c11_rtl/106_sheaf_rns_compact_nash_gate.py
	python3 -B 15_dual_base_pfib_vk_c11_rtl/108_dual_base_pfib_vk_gate.py
	python3 -B 16_top_iks_4ebr_wh1000_c11_rtl/113_top_iks_4ebr_wh1000_gate.py
	python3 -B 17_moreau_manifold_ky_nash_c11_rtl/114_116_moreau_manifold_ky_nash_gate.py
	python3 -B 18_cvtk_cpca_boltzmann_uno_hil/117_119_cvtk_cpca_boltzmann_gate.py
	python3 -B 19_atomic_sluice_3600_c11_rtl/120_atomic_sluice_3600_gate.py
	python3 -B 20_de_rham_curvilinear_nabla_c11_rtl/121_122_de_rham_curvilinear_nabla_gate.py
	python3 -B 21_arithmetic_codex_c11_rust_rtl/123_arithmetic_codex_gate.py
	python3 -B 22_dw3000_l3_upduino_24mhz_c11_rust_rtl/128_dw3000_l3_upduino_24mhz_gate.py
	python3 -B 23_etor_rawpacket_512b_c11_rust_rtl/129_etor_rawpacket_512b_gate.py
	python3 -B 24_iks_rfm_etor_ifm_c11_rust_rtl/132_iks_rfm_etor_ifm_gate.py
	python3 -B 25_punkt_og_bane_fraktur_c11_rust_rtl/133_punkt_og_bane_fraktur_gate.py
	python3 -B 26_acc_gate_v03_spade_airlock_c11_rust_rtl/134_acc_gate_v03_spade_airlock_gate.py
	python3 -B 27_kpphs_boundary_null_c11_rust_rtl/135_kpphs_boundary_null_gate.py
	python3 -B 28_h2_vesta_soec_ors_c11_rust_rtl/136_h2_vesta_soec_ors_gate.py
	python3 -B 29_parallel_series_golgi_c11_rust_rtl/137_parallel_series_golgi_gate.py
	python3 -B 30_uwb_cir_chain_gate_c11_rust_rtl/138_uwb_cir_chain_gate.py
	python3 -B 31_sylvester_joseph_hw_gate_c11_rtl/139_sylvester_joseph_hw_gate.py
	python3 -B 32_nlk_proth_swar_upduino_c11_rust_rtl/140_nlk_proth_swar_upduino_gate.py
	python3 -B 33_radial_shell_symmetry_c11_rust_rtl/verify_c142_parity.py
	python3 -B 34_shock_horizon_gradient_c11_rust_rtl/verify_c143_parity.py
	python3 -B 35_maxwell_plaquette_c11_rust_rtl/verify_c144_parity.py
	python3 -B 36_henry_mutual_inductance_c11_rust_rtl/verify_c145_parity.py
	python3 -B 37_kpod_phase_mirror_kgs_c11_rust_rtl/verify_c146_parity.py
	python3 -B 38_wave_law_mass_c11_rust_rtl/verify_c147_parity.py
	python3 -B 39_omega_rm13_hexad_arbiter_c11_rust_rtl/verify_c148_parity.py
	python3 -B 40_rfel_asib_phase_mirror_c11_rust_rtl/verify_c149_parity.py
	python3 -B 41_dw3000_tdd_guard_c11_rust_rtl/verify_c150_parity.py
	python3 -B 42_antiparallel_p_np_c11_rust_rtl/verify_c151_parity.py
	python3 -B 43_gf256_zi_coupled_c11_rust_rtl/verify_c152_parity.py
	python3 -B 44_svingdor_gf27_hpis_c11_rust_rtl/verify_c153_parity.py
	python3 -B 45_ddb_gibbs_duhem_mxene_c11_rust_rtl/verify_c154_parity.py
	python3 -B 46_si2019_josephson_squid_meissner_c11_rust_rtl/verify_c155_parity.py
	python3 -B 47_mmu_cgroups_fsync_motherboard_c11_rust_rtl/verify_c160_parity.py

clean:
	$(MAKE) -C 01_omega_interlock_c11 clean
	rm -rf /tmp/cb_doc78 /tmp/cb_ky_rust */__pycache__
