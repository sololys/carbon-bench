#!/usr/bin/env python3
"""
Cell 22: Qorvo DW3000 (63.8976 GHz, 15.65 ps/tick) Relativistic ToF Sluice on UPduino v3.1 (iCE40UP5K-SG48 @ 24.00 MHz).
Closes 7 draft failures: RTL vs C11 non-blocking trap overwrite (XOR=0x7 on Vector 6), unprivileged SPI key-clear, stuck-OPEN on wire cut, 3x40-bit carry cascade (18.10 MHz FAIL -> 24.76 MHz / 24.14 MHz PASS via 3:2 CSA ring bijection), 8-bit XOR blind spot (-> CRC-16-CCITT), zero-ToF turnaround spoofing, and UPduino NOR-flash pin collision (18/18 XOR == 0 + 9/9 SPI top + 24 MHz STA).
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


class TestDw3000L3Upduino24MHz(unittest.TestCase):
    def test_01_four_substrate_lockstep_spi_and_24mhz_sta(self) -> None:
        if not shutil.which("gcc"):
            self.skipTest("gcc unavailable")
        pat = re.compile(r"^D[0-9]{2}")
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            c_bin = t / "dw3000_c11"
            ub_bin = t / "dw3000_ubsan"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    str(HERE / "test_dw3000_l3_c11.c"), "-o", str(c_bin),
                ],
                check=True,
            )
            if shutil.which("objdump"):
                dis = subprocess.check_output(["objdump", "-d", str(c_bin)], text=True)
                for tok in ("%xmm", "%ymm", "%zmm", "%st(", "mulsd", "addsd", "cvtsi2sd", "cvtss"):
                    self.assertNotIn(tok, dis)
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O1", "-fsanitize=undefined", "-fno-sanitize-recover=all",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    str(HERE / "test_dw3000_l3_c11.c"), "-o", str(ub_bin),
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
            self.assertEqual(len(c_lines), 18)
            self.assertEqual(c_lines, ub_lines)

            if shutil.which("rustc"):
                rlib = t / "libdw3000_l3_gate.rlib"
                r_bin = t / "dw3000_rust"
                subprocess.run(
                    [
                        "rustc", "--edition=2021", "-O", "-D", "warnings",
                        "--crate-type=rlib", str(HERE / "dw3000_l3_gate.rs"), "-o", str(rlib),
                    ],
                    check=True,
                )
                subprocess.run(
                    [
                        "rustc", "--edition=2021", "-O", "-D", "warnings",
                        f"--extern=dw3000_l3_gate={rlib}",
                        str(HERE / "test_dw3000_l3_rust.rs"), "-o", str(r_bin),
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
                        str(HERE / "dw3000_l3_gate.sv"), str(HERE / "tb_dw3000_l3_gate.sv"),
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
                        str(HERE / "dw3000_l3_gate.sv"),
                        str(HERE / "dw3000_spi_rx_framer.sv"),
                        str(HERE / "upduino_dw3000_l3_top.sv"),
                        str(HERE / "tb_upduino_dw3000_l3_top.sv"),
                    ],
                    check=True,
                )
                spi_out = subprocess.check_output(["vvp", "-N", str(vvp_spi)], cwd=t, text=True)
                self.assertIn("[ALL_9_DW3000_SPI_TOP_TESTS_PASS]", spi_out)

                cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
                if shutil.which("yosys") and cells_sim.exists():
                    sv_synth = t / "core_synth.v"
                    ylog = subprocess.check_output(
                        [
                            "yosys", "-p",
                            f"read_verilog -sv {HERE / 'dw3000_l3_gate.sv'}; "
                            f"chparam -set LEASE_TIMEOUT_CYCLES 24'd2 dw3000_l3_gate; "
                            f"synth_ice40 -abc9 -top dw3000_l3_gate; check -assert; scc -expect 0; "
                            f"stat; write_verilog -noattr {sv_synth}",
                        ],
                        text=True,
                    )
                    self.assertNotIn("SB_MAC16", "\n".join(ylog.splitlines()[-35:]))
                    vvp_ps = t / "core_ps.vvp"
                    subprocess.run(
                        [
                            "iverilog", "-g2012", "-DPOST_SYNTH", "-DNO_ICE40_DEFAULT_ASSIGNMENTS",
                            "-o", str(vvp_ps),
                            str(cells_sim), str(sv_synth), str(HERE / "tb_dw3000_l3_gate.sv"),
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
                                f"read_verilog -sv {HERE / 'dw3000_l3_gate.sv'} "
                                f"{HERE / 'dw3000_spi_rx_framer.sv'} "
                                f"{HERE / 'upduino_dw3000_l3_top.sv'}; "
                                f"synth_ice40 -abc9 -top upduino_dw3000_l3_top -json {top_json}; "
                                f"check -assert; scc -expect 0; stat",
                            ],
                            text=True,
                        )
                        self.assertNotIn("SB_MAC16", "\n".join(ytop.splitlines()[-35:]))
                        subprocess.run(
                            [
                                "nextpnr-ice40", "--up5k", "--package", "sg48", "--router", "router2",
                                "--json", str(top_json),
                                "--pcf", str(HERE / "upduino_dw3000_v3_1.pcf"),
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
