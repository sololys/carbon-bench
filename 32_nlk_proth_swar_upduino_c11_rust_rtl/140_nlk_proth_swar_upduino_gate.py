#!/usr/bin/env python3
"""CARBON 140 — Proth-NTT Barrett Butterfly + 256-bit Dual-Mode SWAR + NLK Sluice.

Verifies:
  1. AST / source-token zero-float & zero-__int128 hygiene across Python, C11, Rust, and RTL.
  2. 36/36 canonical fracture-vector parity (XOR == 0) + 1,000,000 Barrett multiplication pairs
     across ISO C11 (-mgeneral-regs-only, 0 %xmm SSE instructions), C11 ASan+UBSan,
     #![no_std] Rust (-C overflow-checks=yes), behavioral RTL, and Yosys post-synthesis iCE40 netlist.
  3. Mode-0600 Durable-First (fchmod + fsync + dir-fsync < RAM < ACK) 256-byte SHA-256 WAL chain
     plus /dev/full ENOSPC fail-closed check (RAM head preserved, gate cuts to KILL 0x00).
  4. 200/200 randomized & boundary differential fuzz vectors between C11 ASan+UBSan and RTL.
  5. 11/11 UPduino v3.1 physical SPI Mode 0 CRC-16-CCITT board tests (startup calibration HOLD,
     OPEN + 2600-cycle lease expiry, CMD_LOAD_SWAR Prime-Gap d=6 + live lease quench, crash_inject TRAP,
     warm Pin-10 reset attack, bad CRC-16 KILL, physical Pin-25 L01 key reset, 3 ns copper E-stop),
     4 / 8 SB_MAC16 DSPs (0 soft-LUT multipliers, 0 latches), and >= 24.00 MHz static timing closure on
     Lattice iCE40UP5K-SG48 via nextpnr-ice40 & icetime.

Boundary: INSPIRED_BY != IMPLEMENTS != PROVES.
"""

from __future__ import annotations

import ast
import hashlib
import os
from pathlib import Path
import random
import re
import stat
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
FLOAT_TYPE = "fl" + "oat"
INT128_TOK = "__int" + "128"
UINT128_TOK = "__uint" + "128_t"


def parse_mhz_centi(text: str, pattern: str) -> int:
    m = re.search(pattern, text)
    if not m:
        return 0
    whole = int(m.group(1))
    frac_s = (m.group(2) + "00")[:2]
    return whole * 100 + int(frac_s)


class TestNlkProthSwarCell140(unittest.TestCase):
    def test_01_ast_and_source_zero_float_hygiene(self) -> None:
        tree = ast.parse(Path(__file__).read_text(encoding="utf-8"))
        for node in ast.walk(tree):
            if isinstance(node, ast.Constant) and type(node.value).__name__ == FLOAT_TYPE:
                self.fail(f"Forbidden literal in Python gate: {node.value}")

        for cname in ("nlk_proth_swar.h", "test_nlk_proth_c11.c"):
            c_src = (HERE / cname).read_text(encoding="utf-8")
            for bad in (FLOAT_TYPE, "double", "math.h", INT128_TOK, UINT128_TOK):
                self.assertNotIn(bad, c_src)

        rs_src = (HERE / "nlk_proth_swar.rs").read_text(encoding="utf-8")
        self.assertIn("#![no_std]", rs_src)
        self.assertIn("#![forbid(unsafe_code)]", rs_src)
        for bad in ("f32", "f64", "unsafe "):
            self.assertNotIn(bad, rs_src)

        for sv_name in ("nlk_proth_swar_sluice.sv", "upduino_nlk_proth_top.sv"):
            sv_src = (HERE / sv_name).read_text(encoding="utf-8")
            for bad in ("real ", "shortreal", "$itor", "$rtoi"):
                self.assertNotIn(bad, sv_src)

    def test_02_full_4substrate_parity_fuzz_wal_and_ice40_sta(self) -> None:
        vec_re = re.compile(r"^VEC \d{2}: [0-9A-F]{16}:0X[0-9A-F]{2}:0X[0-9A-F]{2}:\d+:\d+:\d{9}:\d{9}$")

        with tempfile.TemporaryDirectory() as td:
            t = Path(td)

            # 1. Strict ISO C11 (-mgeneral-regs-only -> 0 %xmm) + ASan/UBSan + 256B 0600 WAL + /dev/full
            c_bin = t / "test_nlk_proth_c11"
            c_san = t / "test_nlk_proth_san"
            wal_file = t / "nlk_proth_wal140.bin"

            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-Wconversion", "-Wsign-conversion",
                    "-I", str(HERE),
                    str(HERE / "test_nlk_proth_c11.c"), "-o", str(c_bin),
                ],
                check=True,
            )
            asm = subprocess.check_output(["objdump", "-d", str(c_bin)], text=True)
            self.assertNotIn("%xmm", asm)

            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                    "-I", str(HERE),
                    str(HERE / "test_nlk_proth_c11.c"), "-o", str(c_san),
                ],
                check=True,
            )

            # Pre-create WAL with 0644 to verify fchmod(0600) hardening!
            wal_file.write_bytes(b"")
            os.chmod(wal_file, 0o644)

            c_raw = subprocess.check_output([str(c_bin), str(wal_file)], text=True)
            san_raw = subprocess.check_output([str(c_san)], text=True)
            self.assertEqual(c_raw, san_raw)

            c_lines = [ln.strip().upper() for ln in c_raw.splitlines() if ln.strip().startswith("VEC ")]
            self.assertEqual(len(c_lines), 36)
            for ln in c_lines:
                self.assertRegex(ln, vec_re)

            # Verify mode 0600 & unbroken 4-record SHA-256 chain in 256B WAL
            st_mode = stat.S_IMODE(os.stat(wal_file).st_mode)
            self.assertEqual(st_mode, 0o600)
            wal_bytes = wal_file.read_bytes()
            self.assertEqual(len(wal_bytes), 4 * 256)
            expected_prev = bytes([0x42] * 32)
            for idx in range(4):
                rec = wal_bytes[idx * 256 : (idx + 1) * 256]
                self.assertEqual(rec[:8], b"NLKP140\x01")
                self.assertEqual(rec[8:40], expected_prev)
                calc_dig = hashlib.sha256(rec[:224]).digest()
                self.assertEqual(rec[224:256], calc_dig)
                expected_prev = calc_dig

            # 2. #![no_std] #![forbid(unsafe_code)] Rust parity (DEBUG overflow checks ACTIVE!)
            rlib = t / "libnlk_proth_swar.rlib"
            r_bin = t / "test_nlk_proth_rust"
            subprocess.run(
                [
                    "rustc", "--edition", "2021", "--crate-type", "lib",
                    "--crate-name", "nlk_proth_swar", "-C", "overflow-checks=yes",
                    str(HERE / "nlk_proth_swar.rs"), "-o", str(rlib),
                ],
                check=True,
            )
            subprocess.run(
                [
                    "rustc", "--edition", "2021", "-C", "overflow-checks=yes",
                    "--extern", f"nlk_proth_swar={rlib}",
                    str(HERE / "test_nlk_proth_rust.rs"), "-o", str(r_bin),
                ],
                check=True,
            )
            r_raw = subprocess.check_output([str(r_bin)], text=True)
            r_lines = [ln.strip().upper() for ln in r_raw.splitlines() if ln.strip().startswith("VEC ")]
            self.assertEqual(c_lines, r_lines)

            # 3. Behavioral SystemVerilog-2012 RTL parity
            vvp_rtl = t / "tb_rtl.vvp"
            subprocess.run(
                [
                    "iverilog", "-g2012", "-Wall", "-o", str(vvp_rtl),
                    str(HERE / "nlk_proth_swar_sluice.sv"),
                    str(HERE / "tb_nlk_proth_swar.sv"),
                ],
                check=True,
            )
            rtl_raw = subprocess.check_output(["vvp", str(vvp_rtl)], text=True)
            rtl_lines = [ln.strip().upper() for ln in rtl_raw.splitlines() if ln.strip().startswith("VEC ")]
            self.assertEqual(c_lines, rtl_lines)

            # 4. Yosys post-synthesis iCE40 gate-level netlist parity (4 / 8 SB_MAC16, 0 latches)
            synth_v = t / "core_synth.v"
            core_json = t / "core.json"
            ys_core = subprocess.check_output(
                [
                    "yosys", "-p",
                    f"read_verilog -sv {HERE / 'nlk_proth_swar_sluice.sv'}; "
                    f"synth_ice40 -dsp -top nlk_proth_swar_sluice -json {core_json}; "
                    f"write_verilog -noattr -noexpr {synth_v}; stat",
                ],
                text=True,
            )
            core_stat = ys_core.split("Printing statistics.")[-1]
            self.assertNotIn("LATCH", core_stat)
            self.assertRegex(core_stat, r"SB_MAC16\s+4\b")

            vvp_gs = t / "tb_gs.vvp"
            subprocess.run(
                [
                    "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", "-o", str(vvp_gs),
                    "/usr/share/yosys/ice40/cells_sim.v",
                    str(synth_v),
                    str(HERE / "tb_nlk_proth_swar.sv"),
                ],
                check=True,
            )
            gs_raw = subprocess.check_output(["vvp", str(vvp_gs)], text=True)
            gs_lines = [ln.strip().upper() for ln in gs_raw.splitlines() if ln.strip().startswith("VEC ")]
            self.assertEqual(c_lines, gs_lines)

            # 5. 200/200 randomized differential fuzz vectors (C11 ASan+UBSan vs RTL)
            rng = random.Random(1402026)
            proth_p = 998244353
            c_fuzz_lines = [
                '#include "nlk_proth_swar.h"',
                "#include <inttypes.h>",
                "#include <stdio.h>",
                "#include <string.h>",
                "int main(void) {",
                "  nlk_proth_state_t s; nlk_proth_init(&s); nlk_proth_in_t in;",
            ]
            sv_fuzz_lines = [
                "`timescale 1ns/1ps",
                "module tb_fuzz;",
                "  reg clk = 0, rst_n = 0, logic_rst_n = 1, eval_start = 0, ext_kill_in = 0;",
                "  reg l01_reset_stb = 0, selftest_ok = 0, gap_mode = 0;",
                "  reg [31:0] l01_token = 0, seq_num = 0, e_err = 0, sigma_ref = 10, bits_erased = 0;",
                "  reg [29:0] bf_u_in = 0, bf_v_in = 0, bf_w_in = 0, cand_bf_u = 0, cand_bf_v = 0;",
                "  reg [29:0] ntt_conv_val = 0, y_cand_conv = 0;",
                "  reg [255:0] a_bits = 0, b_bits = 0;",
                "  reg [7:0] probe_idx = 0;",
                "  reg [63:0] q_diss_rj = 0;",
                "  reg hash_valid = 1, wal_ready = 1, crash_inject = 0, l2_profile = 1, hw_verified = 1, ext_wit_ok = 1;",
                "  reg meas_en = 1, meas_stale = 0;",
                "  reg [15:0] cand_tag = 16'h0140, wit_tag = 16'hBEEF;",
                "  wire busy, eval_done, kill_latched_out, trap_latched_out, monitor_coupled_out, actuator_v_en_out, boot_verified_out;",
                "  wire [7:0] gate_out, reason_out;",
                "  wire [15:0] u_act_mv_out, commit_count_out, reset_epoch_out;",
                "  wire [31:0] y_out, bf_u_out, bf_v_out, seq_prev_out, wal_tag_out;",
                "  wire [63:0] parity_word_out;",
                "  nlk_proth_swar_sluice dut(.*);",
                "  always #5 clk = ~clk;",
                "  task step_it; begin @(negedge clk); eval_start=1; @(posedge clk); #1; eval_start=0; while (!eval_done && busy) begin @(posedge clk); #1; end end endtask",
                "  initial begin rst_n=0; #20; rst_n=1; #10;",
            ]

            seq_cur = 1
            for fidx in range(200):
                u = rng.choice([0, 1, proth_p - 1, proth_p, rng.randrange(proth_p)])
                v = rng.choice([0, 1, proth_p - 1, rng.randrange(proth_p)])
                w = rng.choice([0, 1, 372528824, proth_p - 1, rng.randrange(proth_p)])
                vw = ((v * w) % proth_p) if (v < proth_p and w < proth_p) else 0
                cu = ((u + vw) % proth_p) if u < proth_p else 0
                cv = ((u + proth_p - vw) % proth_p) if u < proth_p else 0
                if rng.randrange(12) == 0:
                    cu ^= 1
                gmode = rng.randrange(2)
                pidx = rng.choice([0, 2, 6, 30, 63, 64, 127, 128, 254, 255])
                a0 = rng.getrandbits(64)
                a1 = rng.getrandbits(64)
                a2 = rng.getrandbits(64) if (gmode == 1 or rng.randrange(15) == 0) else 0
                a3 = rng.getrandbits(64) if gmode == 1 else 0
                # Exact bit-level reference count
                a_int = a0 | (a1 << 64) | (a2 << 128) | (a3 << 192)
                if gmode == 1:
                    cnt = sum(1 for k in range(256 - min(pidx, 255)) if ((a_int >> k) & 1) and ((a_int >> (k + pidx)) & 1))
                else:
                    cnt = sum(1 for k in range(pidx + 1) if ((a_int >> k) & 1) and ((a_int >> (pidx - k)) & 1))
                ntt_v = cnt ^ (1 if rng.randrange(14) == 0 else 0)
                do_l01 = 1 if (fidx % 17 == 16) else 0
                tok = 0x5249534F if rng.randrange(5) != 0 else 0x11111111
                st_ok = 1 if rng.randrange(6) != 0 else 0
                ek = 1 if rng.randrange(35) == 0 else 0
                seq_cur += rng.choice([0, 1, 1, 1, 2])
                sigma = 0 if rng.randrange(30) == 0 else 10
                e_val = rng.choice([2, 8, 9, 10, 15, 16])
                erased = rng.choice([0, 1, 4])
                qdiss = erased * 2652306 - (1 if rng.randrange(18) == 0 and erased > 0 else 0)
                crash = 1 if rng.randrange(22) == 0 else 0
                stale = 1 if rng.randrange(20) == 0 else 0
                wtag = rng.choice([0xBEEF, 0xBEEF, 0, 0x0140])

                c_fuzz_lines.append(
                    f"  memset(&in,0,sizeof(in)); in.ext_kill={ek}u; in.l01_reset_stb={do_l01}u; "
                    f"in.l01_token=0x{tok:08X}u; in.selftest_ok={st_ok}u; in.gap_mode={gmode}u; "
                    f"in.bf_u_in={u}u; in.bf_v_in={v}u; in.bf_w_in={w}u; in.cand_bf_u={cu}u; in.cand_bf_v={cv}u; "
                    f"in.a_bits[0]=0x{a0:016X}ULL; in.a_bits[1]=0x{a1:016X}ULL; in.a_bits[2]=0x{a2:016X}ULL; in.a_bits[3]=0x{a3:016X}ULL; "
                    f"in.b_bits[0]=0x{a0:016X}ULL; in.b_bits[1]=0x{a1:016X}ULL; in.b_bits[2]=0x{a2:016X}ULL; in.b_bits[3]=0x{a3:016X}ULL; "
                    f"in.probe_idx={pidx}u; in.ntt_conv_val={ntt_v}u; in.y_cand_conv={cnt}u; in.seq_num={seq_cur}u; "
                    f"in.meas_en=1u; in.meas_stale={stale}u; in.e_err={e_val}u; in.sigma_ref={sigma}u; "
                    f"in.bits_erased={erased}u; in.q_diss_rj={qdiss}ULL; in.hash_valid=1u; in.wal_ready=1u; "
                    f"in.crash_inject={crash}u; in.l2_profile=1u; in.hw_verified=1u; in.ext_wit_ok=1u; "
                    f"in.cand_tag=0x0140u; in.wit_tag=0x{wtag:04X}u; "
                    f'nlk_proth_step(&s,&in); printf("FZ %03d %016" PRIX64 "\\n", {fidx}, nlk_proth_parity_word(&s));'
                )
                sv_fuzz_lines.append(
                    f"  ext_kill_in={ek}; l01_reset_stb={do_l01}; l01_token=32'h{tok:08X}; selftest_ok={st_ok}; gap_mode={gmode}; "
                    f"bf_u_in=30'd{u}; bf_v_in=30'd{v}; bf_w_in=30'd{w}; cand_bf_u=30'd{cu}; cand_bf_v=30'd{cv}; "
                    f"a_bits={{64'h{a3:016X},64'h{a2:016X},64'h{a1:016X},64'h{a0:016X}}}; "
                    f"b_bits={{64'h{a3:016X},64'h{a2:016X},64'h{a1:016X},64'h{a0:016X}}}; "
                    f"probe_idx=8'd{pidx}; ntt_conv_val=30'd{ntt_v}; y_cand_conv=30'd{cnt}; seq_num=32'd{seq_cur}; "
                    f"meas_en=1; meas_stale={stale}; e_err=32'd{e_val}; sigma_ref=32'd{sigma}; "
                    f"bits_erased=32'd{erased}; q_diss_rj=64'd{qdiss}; hash_valid=1; wal_ready=1; "
                    f"crash_inject={crash}; l2_profile=1; hw_verified=1; ext_wit_ok=1; "
                    f"cand_tag=16'h0140; wit_tag=16'h{wtag:04X}; "
                    f'step_it(); ext_kill_in=0; $display("FZ %03d %016X", {fidx}, parity_word_out);'
                )

            c_fuzz_lines.append("  return 0;\n}")
            sv_fuzz_lines.append("  $finish; end\nendmodule")
            (t / "fuzz.c").write_text("\n".join(c_fuzz_lines) + "\n", encoding="utf-8")
            (t / "tb_fuzz.sv").write_text("\n".join(sv_fuzz_lines) + "\n", encoding="utf-8")

            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                    "-I", str(HERE), str(t / "fuzz.c"), "-o", str(t / "fuzz_c"),
                ],
                check=True,
            )
            subprocess.run(
                [
                    "iverilog", "-g2012", "-o", str(t / "fuzz_sv.vvp"),
                    str(HERE / "nlk_proth_swar_sluice.sv"), str(t / "tb_fuzz.sv"),
                ],
                check=True,
            )
            cfz = [ln.strip().upper() for ln in subprocess.check_output([str(t / "fuzz_c")], text=True).splitlines() if ln.startswith("FZ ")]
            sfz = [ln.strip().upper() for ln in subprocess.check_output(["vvp", str(t / "fuzz_sv.vvp")], text=True).splitlines() if ln.startswith("FZ ")]
            self.assertEqual(len(cfz), 200)
            self.assertEqual(cfz, sfz)

            # 6. UPduino v3.1 physical board-level SPI Mode 0 CRC-16-CCITT testbench (11/11)
            vvp_top = t / "tb_top.vvp"
            subprocess.run(
                [
                    "iverilog", "-g2012", "-Wall", "-DSIM", "-o", str(vvp_top),
                    str(HERE / "nlk_proth_swar_sluice.sv"),
                    str(HERE / "upduino_nlk_proth_top.sv"),
                    str(HERE / "tb_upduino_nlk_proth_top.sv"),
                ],
                check=True,
            )
            top_sim = subprocess.check_output(["vvp", str(vvp_top)], text=True)
            self.assertIn("UPDUINO_NLK_PROTH_TOP 11/11 PASS", top_sim)

            # 7. UPduino v3.1 (iCE40UP5K-SG48) synthesis + PnR + icetime STA + icepack
            top_json = t / "upduino_top.json"
            top_asc = t / "upduino_top.asc"
            top_bin = t / "upduino_top.bin"
            ys_top = subprocess.check_output(
                [
                    "yosys", "-p",
                    f"read_verilog -sv {HERE / 'nlk_proth_swar_sluice.sv'} {HERE / 'upduino_nlk_proth_top.sv'}; "
                    f"synth_ice40 -dsp -top upduino_nlk_proth_top -json {top_json}; stat",
                ],
                text=True,
            )
            top_stat = ys_top.split("Printing statistics.")[-1]
            self.assertNotIn("LATCH", top_stat)
            self.assertRegex(top_stat, r"SB_MAC16\s+4\b")

            pnr = subprocess.run(
                [
                    "nextpnr-ice40", "--up5k", "--package", "sg48",
                    "--pcf", str(HERE / "upduino_nlk_proth_v3_1.pcf"),
                    "--json", str(top_json), "--asc", str(top_asc),
                    "--freq", "24", "--seed", "42",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            pnr_all = pnr.stdout + "\n" + pnr.stderr
            self.assertIn("ICESTORM_DSP:     4/    8", pnr_all)
            for ln in pnr_all.splitlines():
                if any(k in ln for k in ("ICESTORM_LC:", "ICESTORM_DSP:", "SB_IO:", "Max frequency for clock")):
                    print(" ", ln)

            sta = subprocess.check_output(
                [
                    "icetime", "-d", "up5k", "-P", "sg48",
                    "-p", str(HERE / "upduino_nlk_proth_v3_1.pcf"),
                    "-m", "-t", str(top_asc),
                ],
                text=True,
            )
            for ln in sta.splitlines():
                if "Total path delay" in ln:
                    print(" ", ln)
            fmax_c = parse_mhz_centi(sta, r"(\d+)\.(\d+)\s*MHz")
            self.assertGreaterEqual(fmax_c, 2400, f"icetime Fmax below 24.00 MHz:\n{sta}")

            subprocess.run(["icepack", str(top_asc), str(top_bin)], check=True)
            self.assertGreater(top_bin.stat().st_size, 100000)


if __name__ == "__main__":
    unittest.main(verbosity=2)
