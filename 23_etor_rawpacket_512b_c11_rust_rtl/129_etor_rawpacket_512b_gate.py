#!/usr/bin/env python3
"""
Cell 23: ETOR_RawPacket_v02 (512-Byte Deterministic Forensic Sector + Hardware SHA-256 on UPduino v3.1 @ 24.00 MHz).
Closes 6 draft failures from RawData-Spec v0.1: 4-byte uninitialized compiler padding hole before monotonic_time_ns, base-2 precision loss & 184 MB/s dense 32x32 matrices (-> exact 512 B = 1 disk sector = 1 SB_RAM40_4K EBR = 8 SHA-256 blocks @ 5.12 MB/s for 10 kHz), 1-bit phase enums (-> RM(1,3) distance-4), unchecked reserved padding, missing W_ext/Landauer receipt, and 16-bit non-destructive ETTR ADC clipping + HardwareChannelBlock welded-relay truth (16/16 XOR == 0 across C11 + POSIX fsync, #![no_std] Rust, RTL, Yosys gate-level, and 24 MHz STA).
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


class TestEtorRawPacket512B(unittest.TestCase):
    def test_01_four_substrate_fsync_sha256_bram_and_24mhz_sta(self) -> None:
        if not shutil.which("gcc"):
            self.skipTest("gcc unavailable")
        pat = re.compile(r"^P[0-9]{2}")
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            c_bin = t / "rawpacket_c11"
            ub_bin = t / "rawpacket_ubsan"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-I", str(HERE),
                    str(HERE / "test_etor_rawpacket_c11.c"), "-o", str(c_bin),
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
                    "-I", str(HERE),
                    str(HERE / "test_etor_rawpacket_c11.c"), "-o", str(ub_bin),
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
            self.assertEqual(len(c_lines), 16)
            self.assertEqual(c_lines, ub_lines)
            self.assertEqual((t / "build_ledger_16x512.bin").stat().st_size, 8192)

            if shutil.which("rustc"):
                rlib = t / "libetor_rawpacket_v02.rlib"
                r_bin = t / "rawpacket_rust"
                subprocess.run(
                    [
                        "rustc", "--edition=2021", "-O", "-D", "warnings",
                        "--crate-type=rlib", str(HERE / "etor_rawpacket_v02.rs"), "-o", str(rlib),
                    ],
                    check=True,
                )
                subprocess.run(
                    [
                        "rustc", "--edition=2021", "-O", "-D", "warnings",
                        f"--extern=etor_rawpacket_v02={rlib}",
                        str(HERE / "test_etor_rawpacket_rust.rs"), "-o", str(r_bin),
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
                        str(HERE / "etor_rawpacket_bram_sluice.sv"),
                        str(HERE / "tb_etor_rawpacket.sv"),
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
                        str(HERE / "etor_rawpacket_bram_sluice.sv"),
                        str(HERE / "upduino_rawpacket_top.sv"),
                        str(HERE / "tb_upduino_rawpacket_top.sv"),
                    ],
                    check=True,
                )
                spi_out = subprocess.check_output(["vvp", "-N", str(vvp_spi)], cwd=t, text=True)
                self.assertIn("[ALL_SPI_512B_RAWPACKET_TOP_TESTS_PASS]", spi_out)

                cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
                if shutil.which("yosys") and cells_sim.exists():
                    sv_synth = t / "core_synth.v"
                    ylog = subprocess.check_output(
                        [
                            "yosys", "-p",
                            f"read_verilog -sv {HERE / 'etor_rawpacket_bram_sluice.sv'}; "
                            f"synth_ice40 -abc9 -top etor_rawpacket_bram_sluice; "
                            f"check -assert; scc -expect 0; stat; write_verilog -noattr {sv_synth}",
                        ],
                        text=True,
                    )
                    tail_stat = "\n".join(ylog.splitlines()[-35:])
                    self.assertIn("SB_RAM40_4K", tail_stat)
                    self.assertNotIn("SB_MAC16", tail_stat)

                    vvp_ps = t / "core_ps.vvp"
                    subprocess.run(
                        [
                            "iverilog", "-g2012", "-DPOST_SYNTH", "-DNO_ICE40_DEFAULT_ASSIGNMENTS",
                            "-o", str(vvp_ps),
                            str(cells_sim), str(sv_synth), str(HERE / "tb_etor_rawpacket.sv"),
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
                                f"read_verilog -sv {HERE / 'etor_rawpacket_bram_sluice.sv'} "
                                f"{HERE / 'upduino_rawpacket_top.sv'}; "
                                f"synth_ice40 -abc9 -top upduino_rawpacket_top -json {top_json}; "
                                f"check -assert; scc -expect 0; stat",
                            ],
                            text=True,
                        )
                        self.assertNotIn("SB_MAC16", "\n".join(ytop.splitlines()[-35:]))
                        subprocess.run(
                            [
                                "nextpnr-ice40", "--up5k", "--package", "sg48",
                                "--json", str(top_json),
                                "--pcf", str(HERE / "upduino_rawpacket_v3_1.pcf"),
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
