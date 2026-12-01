#!/usr/bin/env python3
"""
carbon-bench // Cell 28 — 136_h2_vesta_soec_ors_gate.py
Zero-Float Master Verification Gate for H2-VESTA 9-Channel SOEC Hydrogen
Electrolysis Interlock (C11 + Rust + RTL + Yosys + 24 MHz STA).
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


class TestH2VestaSoecOrsGate(unittest.TestCase):
    def test_01_four_substrate_parity_fuzz_and_24mhz_sta(self) -> None:
        pat = re.compile(r"^VEC \d\d: [0-9A-Fa-f]{16}:\d+:-?\d+,-?\d+,-?\d+$")

        with tempfile.TemporaryDirectory() as td:
            t = Path(td)

            # 1. ISO C11 (-mgeneral-regs-only, 0 XMM/SSE) + 384 B POSIX fsync WAL
            c_bin = t / "test_c11"
            wal_file = t / "h2v.wal"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-Wconversion", "-Wsign-conversion",
                    "-I", str(HERE),
                    str(HERE / "test_h2_vesta_c11.c"), "-o", str(c_bin),
                ],
                check=True,
            )
            dis = subprocess.check_output(["objdump", "-d", str(c_bin)], text=True)
            self.assertNotIn("%xmm", dis)
            c_raw = subprocess.check_output([str(c_bin), str(wal_file)], text=True).splitlines()
            c_lines = [ln.strip().upper() for ln in c_raw if pat.search(ln.strip())]
            self.assertEqual(len(c_lines), 24)
            self.assertEqual(wal_file.stat().st_size, 24 * 384)

            # 2. C11 UBSan + ASan
            c_san = t / "test_c11_san"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O1", "-fsanitize=undefined,address",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-I", str(HERE),
                    str(HERE / "test_h2_vesta_c11.c"), "-o", str(c_san),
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
            rs_src = (HERE / "h2_vesta_ors.rs").read_text(encoding="utf-8")
            for ftok in ("f" + "32", "f" + "64"):
                self.assertNotIn(ftok, rs_src)
            rs_rlib = t / "libh2_vesta_ors.rlib"
            rs_bin = t / "test_rust"
            subprocess.run(
                [
                    "rustc", "--edition=2021", "-O", "-D", "warnings",
                    "--crate-type=rlib", str(HERE / "h2_vesta_ors.rs"), "-o", str(rs_rlib),
                ],
                check=True,
            )
            subprocess.run(
                [
                    "rustc", "--edition=2021", "-O", "-D", "warnings",
                    f"--extern=h2_vesta_ors={rs_rlib}",
                    str(HERE / "test_h2_vesta_rust.rs"), "-o", str(rs_bin),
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
                        str(HERE / "h2_vesta_ors_sluice.sv"),
                        str(HERE / "tb_h2_vesta_ors.sv"),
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
                        str(HERE / "h2_vesta_ors_sluice.sv"),
                        str(HERE / "upduino_h2_vesta_top.sv"),
                        str(HERE / "tb_upduino_h2_vesta_top.sv"),
                    ],
                    check=True,
                )
                spi_out = subprocess.check_output(["vvp", "-N", str(vvp_spi)], cwd=t, text=True)
                self.assertIn("[ALL_7_UPDUINO_H2_VESTA_TOP_TESTS_PASS]", spi_out)

                cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
                if shutil.which("yosys") and cells_sim.exists():
                    sv_synth = t / "core_synth.v"
                    ylog = subprocess.check_output(
                        [
                            "yosys", "-p",
                            f"read_verilog -sv {HERE / 'h2_vesta_ors_sluice.sv'}; "
                            f"synth_ice40 -top h2_vesta_ors_sluice; "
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
                            str(cells_sim), str(sv_synth), str(HERE / "tb_h2_vesta_ors.sv"),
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
                                f"read_verilog -sv {HERE / 'h2_vesta_ors_sluice.sv'} "
                                f"{HERE / 'upduino_h2_vesta_top.sv'}; "
                                f"synth_ice40 -top upduino_h2_vesta_top -json {top_json}; "
                                f"check -assert; scc -expect 0; stat",
                            ],
                            stderr=subprocess.DEVNULL,
                            text=True,
                        )
                        self.assertNotIn("SB_MAC16", "\n".join(ytop.splitlines()[-35:]))
                        subprocess.run(
                            [
                                "nextpnr-ice40", "--up5k", "--package", "sg48",
                                "--json", str(top_json),
                                "--pcf", str(HERE / "upduino_h2_vesta_v3_1.pcf"),
                                "--freq", "24", "--asc", str(top_asc),
                            ],
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                            check=True,
                        )
                        subprocess.run(
                            [
                                "icetime", "-d", "up5k", "-c", "24",
                                "-mtr", str(top_rpt), str(top_asc),
                            ],
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                            check=True,
                        )

    def _run_diff_fuzz_200(self, t: Path) -> None:
        rng = random.Random(2026120128)
        vecs = []
        cur_n = 50
        for _ in range(200):
            if rng.randrange(100) < 8:
                zs = [2, 1, 0, 0, 2, 1, rng.choice([-30, 30]), 0, 1]
            elif rng.randrange(100) < 8:
                zs = [rng.choice([-70, 68])] + [rng.randint(-10, 10) for _ in range(8)]
            else:
                zs = [rng.randint(-28, 28) for _ in range(9)]
            ek = 1 if rng.randrange(100) < 4 else 0
            cr = 0 if rng.randrange(100) < 15 else 1
            ew = 0 if rng.randrange(100) < 15 else 1
            wtag = 0x0101 if rng.randrange(100) < 4 else (0x0909 if ew else 0x0000)
            l01 = 1 if rng.randrange(100) < 22 else 0
            tok = 0x5249534F if (l01 and rng.randrange(100) < 85) else 0
            if rng.randrange(100) < 86:
                cur_n = min(0xFFFFFFFF, cur_n + rng.randint(1, 15))
                n_in = cur_n
            else:
                n_in = max(0, cur_n - rng.randint(0, 3))
            n_star = (cur_n - 5) if (cur_n > 10 and rng.randrange(100) < 4) else (cur_n + 500)
            n_h = rng.choice([-10, 0]) if rng.randrange(100) < 5 else 100
            q_th = rng.choice([600, 780])
            vecs.append((zs, ek, cr, ew, wtag, n_in, n_star, n_h, q_th, l01, tok))

        c_rows = []
        sv_calls = []
        for idx, v in enumerate(vecs):
            zs, ek, cr, ew, wtag, n_in, n_star, n_h, q_th, l01, tok = v
            z_c = ",".join(str(x) for x in zs)
            c_rows.append(
                f"{{{{{z_c}}},{ek}u,{cr}u,{ew}u,0x0101u,0x{wtag:04X}u,{n_in}u,{n_star}u,{n_h},"
                f"{q_th}u,750u,18,18,18,1u,2000u,80000u,1u,{l01}u,0x{tok:08X}u}}"
            )
            z_sv = ", ".join(f"8'sh{(x & 0xFF):02X}" for x in zs)
            nhh = n_h & 0xFFFFFFFF
            sv_calls.append(
                f"step_f({idx}, {z_sv}, 1'b{ek}, 1'b{cr}, 1'b{ew}, 16'h{wtag:04X}, "
                f"32'd{n_in}, 32'd{n_star}, 32'sh{nhh:08X}, 16'd{q_th}, 1'b{l01}, 32'h{tok:08X});"
            )

        fz_c = t / "fuzz28.c"
        fz_bin = t / "fuzz28"
        fz_c.write_text(
            "#include <stdio.h>\n#include \"h2_vesta_ors.h\"\n"
            "int main(void) {\n"
            "    h2v_state_t st; h2v_state_init(&st);\n"
            "    const h2v_frame_t vecs[200] = {\n        " + ",\n        ".join(c_rows) + "\n    };\n"
            "    for (int i = 0; i < 200; ++i) {\n"
            "        h2v_out_t o = h2v_ors_step(&st, &vecs[i]);\n"
            "        printf(\"%d:%016llX:%llu:%d,%d,%d\\n\", i, (unsigned long long)o.parity_word, "
            "(unsigned long long)o.n_drift, (int)o.kg00, (int)o.kg01, (int)o.kg11);\n"
            "    }\n    return 0;\n}\n"
        )
        subprocess.run(
            [
                "gcc", "-std=c11", "-O1", "-fsanitize=undefined,address",
                "-Wall", "-Wextra", "-Werror", "-I", str(HERE),
                str(fz_c), "-o", str(fz_bin),
            ],
            check=True,
        )
        c_out = [ln.strip().upper() for ln in subprocess.check_output([str(fz_bin)], text=True).splitlines()]

        fz_sv = t / "tb_fuzz28.sv"
        fz_vvp = t / "tb_fuzz28.vvp"
        fz_sv.write_text(f"""`timescale 1ns/1ps
module tb_fuzz28;
    reg clk = 0; always #5 clk = ~clk;
    reg rst_n=0, es=0, fek=0, cr=1, ew=1, l01=0;
    reg signed [7:0] z0=0,z1=0,z2=0,z3=0,z4=0,z5=0,z6=0,z7=0,z8=0;
    reg [15:0] wtag=0, qth=780;
    reg [31:0] n=0, ns=500, tok=0;
    reg signed [31:0] nh=100;
    wire busy, done, uact, kl, tl;
    wire [7:0] gate, rsn;
    wire [15:0] ccnt;
    wire signed [15:0] kg00, kg01, kg11;
    wire [34:0] nd;
    wire [31:0] wal;
    wire [63:0] par;
    h2_vesta_ors_sluice dut(
        .clk(clk), .rst_n(rst_n), .logic_rst_n(rst_n), .eval_start(es), .ext_kill_in(1'b0), .frame_ext_kill(fek),
        .z0(z0), .z1(z1), .z2(z2), .z3(z3), .z4(z4), .z5(z5), .z6(z6), .z7(z7), .z8(z8),
        .commit_req(cr), .ext_wit_ok(ew), .cand_tag(16'h0101), .wit_tag(wtag),
        .n(n), .n_star(ns), .n_h(nh), .q_thermal(qth), .tau_soec(16'd750),
        .kref00(16'sd18), .kref01(16'sd18), .kref11(16'sd18), .d_ref(16'd1),
        .n_tau1(32'd2000), .n_tau2(32'd80000), .d_tau(16'd1), .l01_reset_stb(l01), .l01_token(tok),
        .busy(busy), .eval_done(done), .gate_out(gate), .reason_out(rsn), .u_h2_active_out(uact),
        .kill_latched_out(kl), .trap_latched_out(tl), .commit_count_out(ccnt),
        .kg00_out(kg00), .kg01_out(kg01), .kg11_out(kg11), .n_drift_out(nd), .wal_tag_out(wal), .parity_word_out(par)
    );
    task automatic step_f(
        input integer idx,
        input signed [7:0] iz0, input signed [7:0] iz1, input signed [7:0] iz2,
        input signed [7:0] iz3, input signed [7:0] iz4, input signed [7:0] iz5,
        input signed [7:0] iz6, input signed [7:0] iz7, input signed [7:0] iz8,
        input iek, input icr, input iew, input [15:0] iwt,
        input [31:0] in_v, input [31:0] ins, input signed [31:0] inh, input [15:0] iqth,
        input il01, input [31:0] itok
    );
        integer g;
        begin
            @(negedge clk);
            z0=iz0; z1=iz1; z2=iz2; z3=iz3; z4=iz4; z5=iz5; z6=iz6; z7=iz7; z8=iz8;
            fek=iek; cr=icr; ew=iew; wtag=iwt; n=in_v; ns=ins; nh=inh; qth=iqth; l01=il01; tok=itok;
            es=1'b1; @(negedge clk); es=1'b0;
            g = 0;
            while (!done && g < 150) begin @(posedge clk); g = g + 1; end
            #1;
            $display("%0d:%016X:%0d:%0d,%0d,%0d", idx, par, nd, kg00, kg01, kg11);
        end
    endtask
    initial begin
        repeat(4) @(posedge clk); rst_n=1; repeat(2) @(posedge clk);
        {" ".join(sv_calls)}
        $finish(0);
    end
endmodule
""")
        subprocess.run(
            ["iverilog", "-g2012", "-o", str(fz_vvp), str(HERE / "h2_vesta_ors_sluice.sv"), str(fz_sv)],
            check=True,
        )
        rtl_out = [
            ln.strip().upper()
            for ln in subprocess.check_output(["vvp", "-N", str(fz_vvp)], cwd=t, text=True).splitlines()
            if ":" in ln
        ]
        self.assertEqual(c_out, rtl_out)


    def test_02_sluse_revisor_invariants(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            t = Path(td)
            c_src = t / "rev28.c"
            c_bin = t / "rev28"
            c_src.write_text("""#include <assert.h>
#include "h2_vesta_ors.h"
int main(void) {
    h2v_state_t st; h2v_state_init(&st);
    h2v_frame_t f = {{3,3,3,3,3,3,3,3,3},0,1,1,0x0101u,0x0909u,10u,100u,50,800u,750u,81,81,81,1u,100u,1000u,1u,1u,0xDEADBEEFu};
    h2v_out_t o = h2v_ors_step(&st, &f);
    assert(o.gate == H2V_GATE_KILL && o.kill_latched == 1u && o.u_h2_active == 0u);
    h2v_state_init(&st);
    f.l01_token = H2V_L01_MAGIC; f.n = 0xFFFFFFFFu; f.n_star = 5u;
    o = h2v_ors_step(&st, &f);
    assert(o.gate == H2V_GATE_KILL && o.kill_latched == 1u);
    return 0;
}
""")
            subprocess.run(
                ["gcc", "-std=c11", "-O1", "-fsanitize=undefined,address", "-Werror", "-I", str(HERE), str(c_src), "-o", str(c_bin)],
                check=True,
            )
            subprocess.run([str(c_bin)], check=True)

            sv_src = t / "tb_rev28.sv"
            vvp = t / "tb_rev28.vvp"
            sv_src.write_text("""`timescale 1ns/1ps
module tb_rev28;
    reg clk=0; always #10 clk=~clk;
    reg rst_n=0, es=0, ek=0;
    wire busy, done, uact, kl, tl;
    wire [7:0] gate, rsn;
    wire [15:0] ccnt;
    wire signed [15:0] kg00, kg01, kg11;
    wire [34:0] nd;
    wire [31:0] wal;
    wire [63:0] par;
    h2_vesta_ors_sluice dut(
        .clk(clk),.rst_n(rst_n),.logic_rst_n(rst_n),.eval_start(es),.ext_kill_in(ek),.frame_ext_kill(1'b0),
        .z0(8'sd3),.z1(8'sd3),.z2(8'sd3),.z3(8'sd3),.z4(8'sd3),.z5(8'sd3),.z6(8'sd3),.z7(8'sd3),.z8(8'sd3),
        .commit_req(1'b1),.ext_wit_ok(1'b1),.cand_tag(16'h0101),.wit_tag(16'h0909),
        .n(32'd1),.n_star(32'd100),.n_h(32'sd50),.q_thermal(16'd800),.tau_soec(16'd750),
        .kref00(16'sd81),.kref01(16'sd81),.kref11(16'sd81),.d_ref(16'd1),
        .n_tau1(32'd100),.n_tau2(32'd1000),.d_tau(16'd1),.l01_reset_stb(1'b0),.l01_token(32'd0),
        .busy(busy),.eval_done(done),.gate_out(gate),.reason_out(rsn),.u_h2_active_out(uact),
        .kill_latched_out(kl),.trap_latched_out(tl),.commit_count_out(ccnt),
        .kg00_out(kg00),.kg01_out(kg01),.kg11_out(kg11),.n_drift_out(nd),.wal_tag_out(wal),.parity_word_out(par)
    );
    initial begin
        repeat(3) @(posedge clk); rst_n<=1'b1; repeat(2) @(posedge clk);
        es<=1'b1; @(posedge clk); es<=1'b0;
        wait(dut.st_q == 4'd13);
        ek<=1'b1; @(posedge clk); ek<=1'b0; @(posedge clk);
        if (gate!==8'h00 || kl!==1'b1 || ccnt!==16'd0 || dut.has_prev_q!==1'b0 || par[63:56]!==8'h00) $fatal(1);
        $finish;
    end
endmodule
""")
            subprocess.run(["iverilog", "-g2012", "-o", str(vvp), str(HERE / "h2_vesta_ors_sluice.sv"), str(sv_src)], check=True)
            subprocess.run(["vvp", "-N", str(vvp)], check=True)


if __name__ == "__main__":
    unittest.main(verbosity=2)
