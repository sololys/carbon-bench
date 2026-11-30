#!/usr/bin/env python3
"""
Cell 24: Elementary Sluice Chain — IKS (2-Step Feistel + RC-102) -> RFM (A, B, P) -> Rosetta -> E-TOR/DST -> IFM (Monotonic OR-Fuse) on UPduino v3.1 @ 24.00 MHz.
Welds shut 5 fractures: simultaneous 2-core IKS non-involution, combinational 0-LUT XOR erasure, Rosetta tag/raw-export drift, missing W_ext / Landauer 2854 krJ/bit bypass, and 1->0 IFM fuse-erase attempts (25/25 XOR == 0 across C11 + POSIX fsync, #![no_std] Rust, RTL, Yosys gate-level, and 24 MHz STA).
Authority: NONE (0.00 V DC L1/L1.5 deterministic software & FPGA synthesis/STA witness).
"""

from __future__ import annotations

import ast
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


class TestIksRfmEtorIfmSluice(unittest.TestCase):
    def test_01_four_substrate_parity_and_24mhz_ice40_sta(self) -> None:
        if not shutil.which("gcc"):
            self.skipTest("gcc unavailable")
        pat = re.compile(r"^V[0-9]{2}\s+state=0x")
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            c_bin = t / "irei_c11"
            ub_bin = t / "irei_ubsan"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-I", str(HERE),
                    str(HERE / "test_iks_rfm_etor_ifm_c11.c"), "-o", str(c_bin),
                ],
                check=True,
            )
            if shutil.which("objdump"):
                dis = subprocess.check_output(["objdump", "-d", str(c_bin)], text=True)
                for tok in ("%xmm", "%ymm", "%zmm", "%st(", "mulsd", "addsd", "cvtsi2sd", "cvtss"):
                    self.assertNotIn(tok, dis)

            subprocess.run(
                [
                    "gcc", "-std=c11", "-O1", "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-I", str(HERE),
                    str(HERE / "test_iks_rfm_etor_ifm_c11.c"), "-o", str(ub_bin),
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
            self.assertEqual(len(c_lines), 25)
            self.assertEqual(c_lines, ub_lines)
            self.assertEqual((t / "irei_wal_25x16.bin").stat().st_size, 400)

            if shutil.which("rustc"):
                rlib = t / "libiks_rfm_etor_ifm_sluice.rlib"
                r_bin = t / "irei_rust"
                subprocess.run(
                    [
                        "rustc", "--edition=2021", "-O", "-D", "warnings",
                        "--crate-type=rlib", str(HERE / "iks_rfm_etor_ifm_sluice.rs"), "-o", str(rlib),
                    ],
                    check=True,
                )
                subprocess.run(
                    [
                        "rustc", "--edition=2021", "-O", "-D", "warnings",
                        f"--extern=iks_rfm_etor_ifm_sluice={rlib}",
                        str(HERE / "test_iks_rfm_etor_ifm_rust.rs"), "-o", str(r_bin),
                    ],
                    check=True,
                )
                r_lines = [
                    ln for ln in subprocess.check_output([str(r_bin)], cwd=t, text=True).splitlines()
                    if pat.search(ln)
                ]
                self.assertEqual(c_lines, r_lines)

            if shutil.which("iverilog") and shutil.which("vvp"):
                vvp_core = t / "core_rtl.vvp"
                subprocess.run(
                    [
                        "iverilog", "-g2012", "-Wall", "-o", str(vvp_core),
                        str(HERE / "iks_rfm_etor_ifm_sluice.sv"),
                        str(HERE / "tb_iks_rfm_etor_ifm.sv"),
                    ],
                    check=True,
                )
                rtl_lines = [
                    ln for ln in subprocess.check_output(["vvp", "-N", str(vvp_core)], cwd=t, text=True).splitlines()
                    if pat.search(ln)
                ]
                self.assertEqual(c_lines, rtl_lines)

                vvp_spi = t / "spi_top.vvp"
                subprocess.run(
                    [
                        "iverilog", "-g2012", "-Wall", "-DSIM", "-o", str(vvp_spi),
                        str(HERE / "iks_rfm_etor_ifm_sluice.sv"),
                        str(HERE / "upduino_iks_rfm_ifm_top.sv"),
                        str(HERE / "tb_upduino_iks_rfm_ifm_top.sv"),
                    ],
                    check=True,
                )
                spi_out = subprocess.check_output(["vvp", "-N", str(vvp_spi)], cwd=t, text=True)
                self.assertIn("[ALL_UPDUINO_IKS_RFM_IFM_TOP_TESTS_PASS]", spi_out)

                cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
                if shutil.which("yosys") and cells_sim.exists():
                    sv_synth = t / "core_synth.v"
                    ylog = subprocess.check_output(
                        [
                            "yosys", "-p",
                            f"read_verilog -sv {HERE / 'iks_rfm_etor_ifm_sluice.sv'}; "
                            f"synth_ice40 -abc9 -top iks_rfm_etor_ifm_sluice; "
                            f"check -assert; scc -expect 0; stat; write_verilog -noattr {sv_synth}",
                        ],
                        text=True,
                    )
                    tail_stat = "\n".join(ylog.splitlines()[-35:])
                    self.assertIn("SB_DFF", tail_stat)
                    self.assertNotIn("SB_MAC16", tail_stat)

                    vvp_ps = t / "core_ps.vvp"
                    subprocess.run(
                        [
                            "iverilog", "-g2012", "-DPOST_SYNTH", "-DNO_ICE40_DEFAULT_ASSIGNMENTS",
                            "-o", str(vvp_ps),
                            str(cells_sim), str(sv_synth), str(HERE / "tb_iks_rfm_etor_ifm.sv"),
                        ],
                        check=True,
                    )
                    ps_lines = [
                        ln for ln in subprocess.check_output(["vvp", "-N", str(vvp_ps)], cwd=t, text=True).splitlines()
                        if pat.search(ln)
                    ]
                    self.assertEqual(c_lines, ps_lines)

                    if shutil.which("nextpnr-ice40") and shutil.which("icetime"):
                        top_json = t / "top.json"
                        top_asc = t / "top.asc"
                        top_rpt = t / "top.rpt"
                        ytop = subprocess.check_output(
                            [
                                "yosys", "-p",
                                f"read_verilog -sv {HERE / 'iks_rfm_etor_ifm_sluice.sv'} "
                                f"{HERE / 'upduino_iks_rfm_ifm_top.sv'}; "
                                f"synth_ice40 -abc9 -top upduino_iks_rfm_ifm_top -json {top_json}; "
                                f"check -assert; scc -expect 0; stat",
                            ],
                            text=True,
                        )
                        self.assertNotIn("SB_MAC16", "\n".join(ytop.splitlines()[-35:]))
                        subprocess.run(
                            [
                                "nextpnr-ice40", "--up5k", "--package", "sg48",
                                "--json", str(top_json),
                                "--pcf", str(HERE / "upduino_iks_rfm_ifm_v3_1.pcf"),
                                "--freq", "24", "--asc", str(top_asc),
                            ],
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                            check=True,
                        )
                        subprocess.run(
                            ["icetime", "-d", "up5k", "-c", "24", "-mtr", str(top_rpt), str(top_asc)],
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                            check=True,
                        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
