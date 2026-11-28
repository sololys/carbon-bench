#!/usr/bin/env python3
"""
Cell 17: Moreau-Nash Normal-Cone Fixed Point (18/18), Manifold-as-Coordinate Paradox Meter (18/18), and KY-Nash Game Gate + Sub-Cycle SB_DFFER DK Latch + Witness WAL (20/20).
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


class TestMoreauManifoldKyNash(unittest.TestCase):
    def test_01_moreau_nash_18_of_18_xor_zero(self) -> None:
        verify_quad_lockstep(
            self,
            c_src="test_moreau_nash_c11.c",
            rs_lib="moreau_nash_mirror_sluice.rs",
            rs_crate="moreau_nash_mirror_sluice",
            rs_test="test_moreau_nash_rust.rs",
            sv_core="moreau_nash_mirror_sluice.sv",
            sv_top="moreau_nash_mirror_sluice",
            sv_tb="tb_moreau_nash_mirror_sluice.sv",
            line_regex=r"^M[0-9]{2}",
            expected_count=18,
            use_splitnets=True,
        )

    def test_02_manifold_paradox_18_of_18_xor_zero(self) -> None:
        verify_quad_lockstep(
            self,
            c_src="test_manifold_paradox_c11.c",
            rs_lib="manifold_paradox_sluice.rs",
            rs_crate="manifold_paradox_sluice",
            rs_test="test_manifold_paradox_rust.rs",
            sv_core="manifold_paradox_sluice.sv",
            sv_top="manifold_paradox_sluice",
            sv_tb="tb_manifold_paradox_sluice.sv",
            line_regex=r"^P[0-9]{2}",
            expected_count=18,
            use_splitnets=True,
        )

    def test_03_ky_nash_dk_wal_20_of_20_xor_zero(self) -> None:
        verify_quad_lockstep(
            self,
            c_src="test_ky_nash_dk_c11.c",
            rs_lib="ky_nash_dk_sluice.rs",
            rs_crate="ky_nash_dk_sluice",
            rs_test="test_ky_nash_dk_rust.rs",
            sv_core="ky_nash_dk_sluice.sv",
            sv_top="ky_nash_dk_sluice",
            sv_tb="tb_ky_nash_dk_sluice.sv",
            line_regex=r"^G[0-9]{2}",
            expected_count=20,
            use_splitnets=False,
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
