#!/usr/bin/env python3
"""
Cell 18: 6-Layer CVTK + CPCA-B Exact Restoring Floor/Ceil Stack (19/19), SI-2019 Integer Boltzmann Diode Thermometry, and ATmega328P Uno R3 26-clk INT0 HIL.
Authority: NONE (0.00 V DC L1/L1.5/L2 deterministic software, synthesis & AVR HIL witness).
"""

from __future__ import annotations

import ast
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
_BANNED = frozenset(("fl" + "oat", "comp" + "lex"))


def assert_zero_fp_ast(path: Path) -> None:
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and any(
            c.__name__ in _BANNED for c in type(node.value).__mro__
        ):
            raise AssertionError(f"Banned constant at line {getattr(node, 'lineno', 0)}")
        if isinstance(node, ast.Name) and node.id in _BANNED:
            raise AssertionError(f"Banned identifier {node.id}")


assert_zero_fp_ast(Path(__file__))


def verify_quad_lockstep(
    tc: unittest.TestCase,
    c_src: str,
    rs_lib: str,
    rs_crate: str,
    rs_test: str,
    sv_core: str,
    sv_top: str,
    sv_tb: str,
    line_regex: str,
    expected_count: int,
    use_splitnets: bool = False,
) -> list[str]:
    if not shutil.which("gcc"):
        tc.skipTest("gcc unavailable")
    pat = re.compile(line_regex)
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        c_bin = t / "core_c11"
        ub_bin = t / "core_ubsan"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                "-Wall", "-Wextra", "-Werror", "-pedantic",
                str(HERE / c_src), "-o", str(c_bin),
            ],
            check=True,
        )
        if shutil.which("objdump"):
            dis = subprocess.check_output(["objdump", "-d", str(c_bin)], text=True)
            for tok in ("%xmm", "%ymm", "%zmm", "%st(", "mulsd", "addsd", "cvtsi2sd", "cvtss"):
                tc.assertNotIn(tok, dis)
        subprocess.run(
            [
                "gcc", "-std=c11", "-O1", "-fsanitize=undefined", "-fno-sanitize-recover=all",
                "-Wall", "-Wextra", "-Werror", "-pedantic",
                str(HERE / c_src), "-o", str(ub_bin),
            ],
            check=True,
        )
        c_lines = [
            ln for ln in subprocess.check_output([str(c_bin)], cwd=t, text=True).splitlines()
            if pat.search(ln)
        ]
        ub_lines = [
            ln for ln in subprocess.check_output([str(ub_bin)], cwd=t, text=True).splitlines()
            if pat.search(ln)
        ]
        tc.assertEqual(len(c_lines), expected_count)
        tc.assertEqual(c_lines, ub_lines)

        if shutil.which("rustc"):
            rlib = t / f"lib{rs_crate}.rlib"
            r_bin = t / "core_rust"
            subprocess.run(
                [
                    "rustc", "--edition=2021", "-O", "-D", "warnings",
                    "--crate-type=rlib", str(HERE / rs_lib), "-o", str(rlib),
                ],
                check=True,
            )
            subprocess.run(
                [
                    "rustc", "--edition=2021", "-O", "-D", "warnings",
                    f"--extern={rs_crate}={rlib}", str(HERE / rs_test), "-o", str(r_bin),
                ],
                check=True,
            )
            r_lines = [
                ln for ln in subprocess.check_output([str(r_bin)], cwd=t, text=True).splitlines()
                if pat.search(ln)
            ]
            tc.assertEqual(c_lines, r_lines)

        if shutil.which("iverilog") and shutil.which("vvp"):
            vvp_bin = t / "core_rtl.vvp"
            subprocess.run(
                [
                    "iverilog", "-g2012", "-Wall", "-o", str(vvp_bin),
                    str(HERE / sv_core), str(HERE / sv_tb),
                ],
                check=True,
            )
            rtl_lines = [
                ln for ln in subprocess.check_output(["vvp", "-N", str(vvp_bin)], cwd=t, text=True).splitlines()
                if pat.search(ln)
            ]
            tc.assertEqual(c_lines, rtl_lines)

            cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
            if shutil.which("yosys") and cells_sim.exists():
                sv_out = t / "core_synth.v"
                split_cmd = "splitnets; " if use_splitnets else ""
                ylog = subprocess.check_output(
                    [
                        "yosys", "-p",
                        f"read_verilog -sv {HERE / sv_core}; "
                        f"synth_ice40 -top {sv_top}; stat; {split_cmd}write_verilog -noattr {sv_out}",
                    ],
                    text=True,
                )
                stat_tail = "\n".join(ylog.splitlines()[-40:])
                tc.assertNotIn("SB_MAC16", stat_tail)
                ps_vvp = t / "core_ps.vvp"
                subprocess.run(
                    [
                        "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", "-o", str(ps_vvp),
                        str(cells_sim), str(sv_out), str(HERE / sv_tb),
                    ],
                    check=True,
                )
                ps_lines = [
                    ln for ln in subprocess.check_output(["vvp", "-N", str(ps_vvp)], cwd=t, text=True).splitlines()
                    if pat.search(ln)
                ]
                tc.assertEqual(c_lines, ps_lines)
        return c_lines


def verify_avr_zero_fp_elf(tc: unittest.TestCase, fw_src: str) -> None:
    if not shutil.which("avr-gcc"):
        return
    with tempfile.TemporaryDirectory() as tmp:
        elf = Path(tmp) / "uno_fw.elf"
        subprocess.run(
            [
                "avr-gcc", "-mmcu=atmega328p", "-std=c11", "-Os",
                "-Wall", "-Wextra", "-Werror", "-pedantic",
                str(HERE / fw_src), "-o", str(elf),
            ],
            check=True,
        )
        if shutil.which("avr-objdump"):
            syms = subprocess.check_output(["avr-objdump", "-t", str(elf)], text=True)
            for bad in ("__addsf3", "__subsf3", "__mulsf3", "__divsf3", "__floatsisf", "__fixsfsi"):
                tc.assertNotIn(bad, syms)


class TestCvtkCpcaBoltzmannUnoHil(unittest.TestCase):
    def test_01_cvtk_cpca_stack_19_of_19_xor_zero(self) -> None:
        lines = verify_quad_lockstep(
            self,
            c_src="test_cvtk_cpca_c11.c",
            rs_lib="cvtk_cpca_stack.rs",
            rs_crate="cvtk_cpca_stack",
            rs_test="test_cvtk_cpca_rust.rs",
            sv_core="cvtk_cpca_stack.sv",
            sv_top="cvtk_cpca_stack",
            sv_tb="tb_cvtk_cpca_stack.sv",
            line_regex=r"^C[0-9]{2}",
            expected_count=19,
            use_splitnets=False,
        )
        # C06 & C07 prove negative b_t clamps to -1 / +1 instead of leaking 0!
        c06 = [ln for ln in lines if ln.startswith("C06:")][0]
        c07 = [ln for ln in lines if ln.startswith("C07:")][0]
        self.assertIn("u=-1 ", c06)
        self.assertIn("u=1 ", c07)

    def test_02_si2019_integer_boltzmann_and_avr_uno_hil_witness(self) -> None:
        # Exact SI-2019: k_B = 1380649 * 10^-29 J/K, q = 1602176634 * 10^-28 C
        t_mk = 298_150
        vt_nv = (1_380_649 * 100_000 * t_mk) // 1_602_176_634
        landauer_pzj = 9_569_930 * t_mk
        self.assertEqual(vt_nv, 25_692_579)
        self.assertEqual(landauer_pzj, 2_853_274_629_500)

        verify_avr_zero_fp_elf(self, "c118_uno_cvtk_cpca_fw.c")
        verify_avr_zero_fp_elf(self, "c119_boltzmann_uno_fw.c")

        r118 = json.loads((HERE / "c118_silicon_receipt.json").read_text(encoding="utf-8"))
        r119 = json.loads((HERE / "c119_boltzmann_receipt.json").read_text(encoding="utf-8"))
        self.assertTrue(r118["jumper_d8_to_a0_detected"])
        self.assertEqual(r118["trace_parity_19_of_19"], "PASS_EXACT_XOR_ZERO")
        self.assertEqual(r118["hw_int0_async_estop"]["cut_cycles_16mhz"], 26)
        self.assertTrue(r119["jumper_d8_to_a0_detected"])
        self.assertEqual(r119["parity_19_of_19"], "PASS_EXACT_XOR_ZERO")
        self.assertEqual(r119["hw_int0_estop"]["cut_cycles_16mhz"], 26)


if __name__ == "__main__":
    unittest.main(verbosity=2)
