#!/usr/bin/env python3
"""
carbon-bench // Cell 29 — 137_parallel_series_golgi_gate.py
Zero-Float Master Verification Gate for Parallel Spindle Impedance &
Series Golgi Consequence Sluice (C11 + Rust + RTL + Yosys + 24 MHz STA).
"""

from __future__ import annotations

import ast
import random
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
_BANNED_FP = "fl" + "oat"
_BANNED_CX = "comp" + "lex"
_BANNED_NAMES = frozenset((_BANNED_FP, _BANNED_CX))


def assert_zero_fp_ast(path: Path) -> None:
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and any(
            c.__name__ in _BANNED_NAMES for c in type(node.value).__mro__
        ):
            raise AssertionError(f"Banned numeric constant in {path.name}:{getattr(node, 'lineno', 0)}")
        if isinstance(node, ast.Name) and node.id in _BANNED_NAMES:
            raise AssertionError(f"Banned identifier {node.id} in {path.name}")
        if isinstance(node, ast.Attribute) and node.attr in _BANNED_NAMES:
            raise AssertionError(f"Banned attribute {node.attr} in {path.name}")


assert_zero_fp_ast(Path(__file__))


class TestParallelSeriesGolgiGate(unittest.TestCase):
    def test_01_four_substrate_parity_fuzz_and_24mhz_sta(self) -> None:
        pat = re.compile(r"^VEC \d\d: [0-9A-Fa-f]{16}:\d+:\d+:\d+$")

        with tempfile.TemporaryDirectory() as td:
            t = Path(td)

            # 1. ISO C11 (-mgeneral-regs-only, 0 XMM/SSE instructions) + 256 B POSIX fsync WAL
            c_bin = t / "test_c11"
            wal_file = t / "psg.wal"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-Wconversion", "-Wsign-conversion",
                    "-I", str(HERE),
                    str(HERE / "test_psg_c11.c"), "-o", str(c_bin),
                ],
                check=True,
            )
            dis = subprocess.check_output(["objdump", "-d", str(c_bin)], text=True)
            self.assertNotIn("%xmm", dis)
            c_raw = subprocess.check_output([str(c_bin), str(wal_file)], text=True).splitlines()
            c_lines = [ln.strip().upper() for ln in c_raw if pat.search(ln.strip())]
            self.assertEqual(len(c_lines), 24)
            self.assertEqual(wal_file.stat().st_size, 24 * 256)

            # 2. C11 UBSan + ASan
            c_san = t / "test_c11_san"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O1", "-fsanitize=undefined,address",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-I", str(HERE),
                    str(HERE / "test_psg_c11.c"), "-o", str(c_san),
                ],
                check=True,
            )
            san_lines = [
                ln.strip().upper()
                for ln in subprocess.check_output([str(c_san)], text=True).splitlines()
                if pat.search(ln.strip())
            ]
            self.assertEqual(c_lines, san_lines)

            # 3. #![no_std] #![forbid(unsafe_code)] Rust twin
            rs_src = (HERE / "psg_golgi.rs").read_text(encoding="utf-8")
            for ftok in ("f" + "32", "f" + "64"):
                self.assertNotIn(ftok, rs_src)
            rs_rlib = t / "libpsg_golgi.rlib"
            rs_bin = t / "test_rust"
            subprocess.run(
                [
                    "rustc", "--edition=2021", "-O", "-D", "warnings",
                    "--crate-type=rlib", str(HERE / "psg_golgi.rs"), "-o", str(rs_rlib),
                ],
                check=True,
            )
            subprocess.run(
                [
                    "rustc", "--edition=2021", "-O", "-D", "warnings",
                    f"--extern=psg_golgi={rs_rlib}",
                    str(HERE / "test_psg_rust.rs"), "-o", str(rs_bin),
                ],
                check=True,
            )
            rs_lines = [
                ln.strip().upper()
                for ln in subprocess.check_output([str(rs_bin)], text=True).splitlines()
                if pat.search(ln.strip())
            ]
            self.assertEqual(c_lines, rs_lines)

            # 4. SystemVerilog RTL + 200-vector UBSan+ASan vs RTL fuzz + SPI top + Yosys + 24 MHz STA
            if shutil.which("iverilog") and shutil.which("vvp"):
                vvp_core = t / "core.vvp"
                subprocess.run(
                    [
                        "iverilog", "-g2012", "-o", str(vvp_core),
                        str(HERE / "psg_golgi_sluice.sv"),
                        str(HERE / "tb_psg_golgi.sv"),
                    ],
                    check=True,
                )
                rtl_lines = [
                    ln.strip().upper()
                    for ln in subprocess.check_output(["vvp", "-N", str(vvp_core)], cwd=t, text=True).splitlines()
                    if pat.search(ln.strip())
                ]
                self.assertEqual(c_lines, rtl_lines)

                self._run_diff_fuzz_200(t)

                vvp_spi = t / "spi_top.vvp"
                subprocess.run(
                    [
                        "iverilog", "-g2012", "-DSIM", "-o", str(vvp_spi),
                        str(HERE / "psg_golgi_sluice.sv"),
                        str(HERE / "upduino_psg_top.sv"),
                        str(HERE / "tb_upduino_psg_top.sv"),
                    ],
                    check=True,
                )
                spi_out = subprocess.check_output(["vvp", "-N", str(vvp_spi)], cwd=t, text=True)
                self.assertIn("[ALL_7_UPDUINO_PSG_TOP_TESTS_PASS]", spi_out)

                cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
                if shutil.which("yosys") and cells_sim.exists():
                    sv_synth = t / "core_synth.v"
                    ylog = subprocess.check_output(
                        [
                            "yosys", "-p",
                            f"read_verilog -sv {HERE / 'psg_golgi_sluice.sv'}; "
                            f"synth_ice40 -top psg_golgi_sluice; "
                            f"check -assert; scc -expect 0; stat; write_verilog -noattr {sv_synth}",
                        ],
                        stderr=subprocess.DEVNULL,
                        text=True,
                    )
                    self.assertNotIn("SB_MAC16", "\n".join(ylog.splitlines()[-35:]))

                    vvp_ps = t / "core_ps.vvp"
                    subprocess.run(
                        [
                            "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS",
                            "-o", str(vvp_ps),
                            str(cells_sim), str(sv_synth), str(HERE / "tb_psg_golgi.sv"),
                        ],
                        check=True,
                    )
                    ps_lines = [
                        ln.strip().upper()
                        for ln in subprocess.check_output(["vvp", "-N", str(vvp_ps)], cwd=t, text=True).splitlines()
                        if pat.search(ln.strip())
                    ]
                    self.assertEqual(c_lines, ps_lines)

                    if shutil.which("nextpnr-ice40") and shutil.which("icetime"):
                        top_json = t / "top.json"
                        top_asc = t / "top.asc"
                        top_rpt = t / "top.rpt"
                        ytop = subprocess.check_output(
                            [
                                "yosys", "-p",
                                f"read_verilog -sv {HERE / 'psg_golgi_sluice.sv'} "
                                f"{HERE / 'upduino_psg_top.sv'}; "
                                f"synth_ice40 -top upduino_psg_top -json {top_json}; "
                                f"check -assert; scc -expect 0; stat",
                            ],
                            stderr=subprocess.DEVNULL,
                            text=True,
                        )
                        self.assertNotIn("SB_MAC16", "\n".join(ytop.splitlines()[-35:]))
                        pnr_res = subprocess.run(
                            [
                                "nextpnr-ice40", "--up5k", "--package", "sg48",
                                "--json", str(top_json),
                                "--pcf", str(HERE / "upduino_psg_v3_1.pcf"),
                                "--freq", "24", "--asc", str(top_asc),
                            ],
                            capture_output=True,
                            text=True,
                            check=True,
                        )
                        ice_res = subprocess.run(
                            [
                                "icetime", "-d", "up5k", "-c", "24",
                                "-mtr", str(top_rpt), str(top_asc),
                            ],
                            capture_output=True,
                            text=True,
                            check=True,
                        )
                        lc_match = [ln.strip() for ln in (pnr_res.stderr + "\n" + pnr_res.stdout).splitlines() if "ICESTORM_LC:" in ln]
                        fmax_match = [ln.strip() for ln in (pnr_res.stderr + "\n" + pnr_res.stdout).splitlines() if "Max frequency for clock" in ln]
                        ice_match = [ln.strip() for ln in (ice_res.stdout + "\n" + ice_res.stderr).splitlines() if "Total path delay" in ln]
                        print(
                            f"[PASS] Cell 29 PSG-Golgi verified: 24/24 4-substrate + 200/200 fuzz + "
                            f"7/7 UPduino SPI + 0 DSPs | {lc_match[-1] if lc_match else ''} | "
                            f"{fmax_match[-1] if fmax_match else ''} | {ice_match[-1] if ice_match else ''}"
                        )

    def _run_diff_fuzz_200(self, t: Path) -> None:
        rng = random.Random(2026120129)
        vecs = []
        cur_n = 10
        for _ in range(200):
            if rng.randrange(100) < 65:
                q1 = rng.choice([-32768, -140, -60, -10, 0, 10, 60, 140])
                q2 = rng.choice([-16384, -80, -20, 0, 20, 80, 16384])
                q3_raw = -(q1 + q2)
                q3 = q3_raw if -32768 <= q3_raw <= 32767 else rng.randint(-120, 120)
            else:
                q1 = rng.randint(-180, 180)
                q2 = rng.randint(-180, 180)
                q3 = rng.randint(-180, 180)

            box_lim = rng.choice([50, 100, 200])
            k_imp = rng.randint(1, 25)
            f_series = rng.choice([0, 250, 1199, 1200, 1800]) if rng.randrange(100) < 25 else rng.randint(0, 900)
            f_golgi = 1200
            i_act = rng.choice([0, 2, 15]) if rng.randrange(100) < 15 else 0
            i_leak = 5
            r_sq_max = rng.choice([40000, 80000, 500000])
            u_gain = rng.randint(-20, 80)
            c_cost = rng.randint(0, 90)
            noise = rng.choice([5, 20, 450, 880]) if rng.randrange(100) < 20 else rng.randint(0, 40)
            rest = rng.randint(0, 30)
            gmin = 200
            astep = rng.choice([40, 60, 120])
            areq = 100
            ek = 1 if rng.randrange(100) < 4 else 0
            nom = 1 if rng.randrange(100) < 4 else 0
            cr = 0 if rng.randrange(100) < 15 else 1
            ew = 0 if rng.randrange(100) < 15 else 1
            ctag = 0x0101
            wtag = 0x0101 if rng.randrange(100) < 4 else (0x0909 if ew else 0x0000)
            l01 = 1 if rng.randrange(100) < 22 else 0
            ltok = 0x4C303152 if (l01 and rng.randrange(100) < 85) else 0x11111111

            if rng.randrange(100) < 6:
                n_val = cur_n
            else:
                cur_n += rng.randint(1, 25)
                n_val = cur_n
            n_star = cur_n - 2 if rng.randrange(100) < 4 else cur_n + 500

            vecs.append(
                (
                    q1, q2, q3, box_lim, k_imp, f_series, f_golgi, i_act, i_leak,
                    r_sq_max, u_gain, c_cost, noise, rest, gmin, astep, areq,
                    ek, nom, cr, ew, ctag, wtag, n_val, n_star, l01, ltok,
                )
            )

        c_fuzz = t / "fuzz_c.c"
        sv_fuzz = t / "fuzz_tb.sv"

        c_rows = []
        sv_rows = []
        for idx, v in enumerate(vecs):
            (
                q1, q2, q3, bl, ki, fs, fg, ia, il, rsqm, ug, cc, nl, rg, gm,
                ast_v, arq, ek, nom, cr, ew, ct, wt, nv, ns, l01, lt,
            ) = v
            c_rows.append(
                f"{{{q1},{q2},{q3},{bl}u,{ki}u,{fs}u,{fg}u,{ia}u,{il}u,{rsqm}u,"
                f"{ug},{cc}u,{nl}u,{rg}u,{gm}u,{ast_v}u,{arq}u,{ek}u,{nom}u,{cr}u,{ew}u,"
                f"0x{ct:04X}u,0x{wt:04X}u,{nv}u,{ns}u,{l01}u,0x{lt:08X}u}}"
            )
            q1_sv = f"-16'sd{abs(q1)}" if q1 != -32768 and q1 < 0 else (f"16'sh8000" if q1 == -32768 else f"16'sd{q1}")
            q2_sv = f"-16'sd{abs(q2)}" if q2 != -32768 and q2 < 0 else (f"16'sh8000" if q2 == -32768 else f"16'sd{q2}")
            q3_sv = f"-16'sd{abs(q3)}" if q3 != -32768 and q3 < 0 else (f"16'sh8000" if q3 == -32768 else f"16'sd{q3}")
            ug_sv = f"-16'sd{abs(ug)}" if ug < 0 else f"16'sd{ug}"
            sv_rows.append(
                f"        run_vec({idx}, {q1_sv}, {q2_sv}, {q3_sv}, 16'd{bl}, 8'd{ki}, "
                f"32'd{fs}, 32'd{fg}, 16'd{ia}, 16'd{il}, 32'd{rsqm}, {ug_sv}, 16'd{cc}, "
                f"16'd{nl}, 16'd{rg}, 16'd{gm}, 16'd{ast_v}, 16'd{arq}, 1'b{ek}, 1'b{nom}, "
                f"1'b{cr}, 1'b{ew}, 16'h{ct:04X}, 16'h{wt:04X}, 32'd{nv}, 32'd{ns}, "
                f"1'b{l01}, 32'h{lt:08X});"
            )

        c_fuzz.write_text(
            "#include <stdio.h>\n#include <inttypes.h>\n#include \"psg_golgi.h\"\n"
            "int main(void) {\n"
            f"    const psg_frame_t v[200] = {{\n        " + ",\n        ".join(c_rows) + "\n    };\n"
            "    psg_state_t st; psg_state_init(&st);\n"
            "    for (int i = 0; i < 200; ++i) {\n"
            "        psg_out_t o = psg_golgi_step(&st, &v[i]);\n"
            "        printf(\"FZ %03d: %016\" PRIX64 \":%u:%u:%u\\n\", i, o.parity_word, o.f_haptic, (unsigned)o.u_act_mv, (unsigned)o.gamma_out);\n"
            "    }\n    return 0;\n}\n",
            encoding="utf-8",
        )

        tb_base = (HERE / "tb_psg_golgi.sv").read_text(encoding="utf-8")
        head = tb_base.split("run_vec( 0,")[0]
        sv_src = (
            head.replace("VEC %02d:", "FZ %03d:")
            + "\n".join(sv_rows)
            + "\n        $finish(0);\n    end\nendmodule\n"
        )
        sv_fuzz.write_text(sv_src, encoding="utf-8")

        fz_bin = t / "fuzz_c"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O1", "-fsanitize=undefined,address",
                "-Wall", "-Wextra", "-Werror", "-I", str(HERE),
                str(c_fuzz), "-o", str(fz_bin),
            ],
            check=True,
        )
        fz_vvp = t / "fuzz_sv.vvp"
        subprocess.run(
            ["iverilog", "-g2012", "-o", str(fz_vvp), str(HERE / "psg_golgi_sluice.sv"), str(sv_fuzz)],
            check=True,
        )
        c_fz = [ln.strip().upper() for ln in subprocess.check_output([str(fz_bin)], text=True).splitlines() if ln.startswith("FZ ")]
        v_fz = [ln.strip().upper() for ln in subprocess.check_output(["vvp", "-N", str(fz_vvp)], cwd=t, text=True).splitlines() if ln.startswith("FZ ")]
        self.assertEqual(len(c_fz), 200)
        self.assertEqual(c_fz, v_fz)


if __name__ == "__main__":
    unittest.main()
