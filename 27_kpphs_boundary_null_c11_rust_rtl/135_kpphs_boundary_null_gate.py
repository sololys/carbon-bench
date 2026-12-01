#!/usr/bin/env python3
"""
carbon-bench // Cell 27 — 135_kpphs_boundary_null_gate.py
Zero-Float Master Verification Gate for Kernel-Projected Port-Hamiltonian
Systems with Boundary-Null Selection (C11 + Rust + RTL + Yosys + 24 MHz STA).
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


class TestKpphsBoundaryNullGate(unittest.TestCase):
    def test_01_four_substrate_parity_fuzz_and_24mhz_sta(self) -> None:
        pat = re.compile(r"^VEC \d\d: [0-9A-Fa-f]{16}:\d+:-?\d+,-?\d+,-?\d+$")

        with tempfile.TemporaryDirectory() as td:
            t = Path(td)

            # 1. ISO C11 (-mgeneral-regs-only, 0 XMM/SSE instructions) + 384 B POSIX fsync WAL
            c_bin = t / "test_c11"
            wal_file = t / "kpphs.wal"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-Wconversion", "-Wsign-conversion",
                    "-I", str(HERE),
                    str(HERE / "test_kpphs_c11.c"), "-o", str(c_bin),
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
                    str(HERE / "test_kpphs_c11.c"), "-o", str(c_san),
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
            rs_src = (HERE / "kpphs_boundary_null.rs").read_text(encoding="utf-8")
            for ftok in ("f" + "32", "f" + "64"):
                self.assertNotIn(ftok, rs_src)
            rs_rlib = t / "libkpphs_boundary_null.rlib"
            rs_bin = t / "test_rust"
            subprocess.run(
                [
                    "rustc", "--edition=2021", "-O", "-D", "warnings",
                    "--crate-type=rlib", str(HERE / "kpphs_boundary_null.rs"), "-o", str(rs_rlib),
                ],
                check=True,
            )
            subprocess.run(
                [
                    "rustc", "--edition=2021", "-O", "-D", "warnings",
                    f"--extern=kpphs_boundary_null={rs_rlib}",
                    str(HERE / "test_kpphs_rust.rs"), "-o", str(rs_bin),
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
                        str(HERE / "kpphs_boundary_null_sluice.sv"),
                        str(HERE / "tb_kpphs_boundary_null.sv"),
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
                        str(HERE / "kpphs_boundary_null_sluice.sv"),
                        str(HERE / "upduino_kpphs_top.sv"),
                        str(HERE / "tb_upduino_kpphs_top.sv"),
                    ],
                    check=True,
                )
                spi_out = subprocess.check_output(["vvp", "-N", str(vvp_spi)], cwd=t, text=True)
                self.assertIn("[ALL_7_UPDUINO_KPPHS_TOP_TESTS_PASS]", spi_out)

                cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
                if shutil.which("yosys") and cells_sim.exists():
                    sv_synth = t / "core_synth.v"
                    ylog = subprocess.check_output(
                        [
                            "yosys", "-p",
                            f"read_verilog -sv {HERE / 'kpphs_boundary_null_sluice.sv'}; "
                            f"synth_ice40 -top kpphs_boundary_null_sluice; "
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
                            str(cells_sim), str(sv_synth), str(HERE / "tb_kpphs_boundary_null.sv"),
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
                                f"read_verilog -sv {HERE / 'kpphs_boundary_null_sluice.sv'} "
                                f"{HERE / 'upduino_kpphs_top.sv'}; "
                                f"synth_ice40 -top upduino_kpphs_top -json {top_json}; "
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
                                "--pcf", str(HERE / "upduino_kpphs_v3_1.pcf"),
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
        rng = random.Random(2026120127)
        vecs = []
        cur_n = 50
        for _ in range(200):
            p0 = rng.choice([-220, -180, -45, -12, 0, 12, 64, 180, 210]) if rng.randrange(100) < 12 else rng.randint(-120, 120)
            p1 = rng.choice([-180, -33, -8, 0, 8, 48, 180, 195]) if rng.randrange(100) < 12 else rng.randint(-120, 120)
            sh = rng.choice([0, 8]) if rng.randrange(100) < 4 else rng.randint(1, 5)
            ek = 1 if rng.randrange(100) < 4 else 0
            cr = 0 if rng.randrange(100) < 15 else 1
            ew = 0 if rng.randrange(100) < 15 else 1
            ctag = 0x0101
            wtag = 0x0101 if rng.randrange(100) < 4 else (0x0909 if ew else 0x0000)
            idef = 1 if rng.randrange(100) < 4 else 0
            cnorm = 0 if rng.randrange(100) < 8 else rng.randint(1, 50)
            l01 = 1 if rng.randrange(100) < 20 else 0
            tok = 0x5249534F if (l01 and rng.randrange(100) < 85) else 0
            if rng.randrange(100) < 86:
                cur_n = min(0xFFFFFFFF, cur_n + rng.randint(1, 15))
                n_in = cur_n
            else:
                n_in = max(0, cur_n - rng.randint(0, 3))
            n_star = (cur_n - 5) if (cur_n > 10 and rng.randrange(100) < 4) else (cur_n + 500)
            n_h = rng.choice([-10, 0]) if rng.randrange(100) < 5 else 100
            d_h = 100
            d_o = 0 if rng.randrange(100) < 2 else rng.choice([1, 10])
            n_tol = rng.choice([0, 500, 50000])
            d_tol = 1
            n_alpha = rng.choice([1, 5])
            d_alpha = 100
            vecs.append((p0, p1, sh, ek, cr, ew, ctag, wtag, idef, cnorm, n_in, n_star, n_h, d_h, d_o, n_tol, d_tol, n_alpha, d_alpha, l01, tok))

        c_rows = [
            f"{{{v[0]},{v[1]},{v[2]}u,{v[3]}u,{v[4]}u,{v[5]}u,0x{v[6]:04X}u,0x{v[7]:04X}u,"
            f"{v[8]}u,{v[9]}u,{v[10]}u,{v[11]}u,{v[12]},{v[13]}u,{v[14]}u,{v[15]}u,{v[16]}u,"
            f"{v[17]}u,{v[18]}u,{v[19]}u,0x{v[20]:08X}u}}"
            for v in vecs
        ]
        fz_c = t / "fuzz27.c"
        fz_bin = t / "fuzz27"
        fz_c.write_text(
            "#include <stdio.h>\n#include \"kpphs_boundary_null.h\"\n"
            "int main(void) {\n"
            "    kpphs_state_t st; kpphs_state_init(&st);\n"
            "    const kpphs_frame_t vecs[200] = {\n        " + ",\n        ".join(c_rows) + "\n    };\n"
            "    for (int i = 0; i < 200; ++i) {\n"
            "        kpphs_out_t o = kpphs_boundary_null_step(&st, &vecs[i]);\n"
            "        printf(\"%d:%016llX:%llu:%d,%d,%d\\n\", i, (unsigned long long)o.parity_word, "
            "(unsigned long long)o.n_o, (int)o.k00, (int)o.k01, (int)o.k11);\n"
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

        sv_calls = []
        for idx, v in enumerate(vecs):
            p0h = v[0] & 0xFFFF
            p1h = v[1] & 0xFFFF
            nhh = v[12] & 0xFFFFFFFF
            sv_calls.append(
                f"step_f({idx}, 16'sh{p0h:04X}, 16'sh{p1h:04X}, 8'd{v[2]}, 1'b{v[3]}, 1'b{v[4]}, 1'b{v[5]}, "
                f"16'h{v[6]:04X}, 16'h{v[7]:04X}, 16'd{v[8]}, 16'd{v[9]}, 32'd{v[10]}, 32'd{v[11]}, "
                f"32'sh{nhh:08X}, 16'd{v[13]}, 16'd{v[14]}, 32'd{v[15]}, 16'd{v[16]}, 16'd{v[17]}, 16'd{v[18]}, "
                f"1'b{v[19]}, 32'h{v[20]:08X});"
            )
        fz_sv = t / "tb_fuzz27.sv"
        fz_vvp = t / "tb_fuzz27.vvp"
        fz_sv.write_text(f"""`timescale 1ns/1ps
module tb_fuzz27;
    reg clk = 0; always #5 clk = ~clk;
    reg rst_n=0, es=0, fek=0, cr=1, ew=1, l01=0;
    reg signed [15:0] p0=0, p1=0;
    reg [7:0] sh=1;
    reg [15:0] ctag=0, wtag=0, idef=0, cnorm=10, dh=100, do_in=1, dtol=1, na=1, da=100;
    reg [31:0] n=0, ns=500, ntol=500, tok=0;
    reg signed [31:0] nh=100;
    wire busy, done, com, kl, tl, nd;
    wire [7:0] gate, rsn;
    wire [15:0] ccnt;
    wire signed [15:0] k00, k01, k11;
    wire [34:0] no_out;
    wire [31:0] wal;
    wire [63:0] par;
    kpphs_boundary_null_sluice dut(
        .clk(clk), .rst_n(rst_n), .logic_rst_n(rst_n), .eval_start(es), .ext_kill_in(1'b0), .frame_ext_kill(fek),
        .phi0(p0), .phi1(p1), .shift_in(sh), .commit_req(cr), .ext_wit_ok(ew), .cand_tag(ctag), .wit_tag(wtag),
        .inv_defect(idef), .comm_norm(cnorm), .n(n), .n_star(ns), .n_h(nh), .d_h(dh), .d_o(do_in),
        .n_tol(ntol), .d_tol(dtol), .n_alpha(na), .d_alpha(da), .l01_reset_stb(l01), .l01_token(tok),
        .busy(busy), .eval_done(done), .gate_out(gate), .reason_out(rsn), .commit_out(com),
        .kill_latched_out(kl), .trap_latched_out(tl), .null_dom_out(nd), .commit_count_out(ccnt),
        .k00_out(k00), .k01_out(k01), .k11_out(k11), .n_o_out(no_out), .wal_tag_out(wal), .parity_word_out(par)
    );
    task automatic step_f(
        input integer idx, input signed [15:0] ip0, input signed [15:0] ip1, input [7:0] ish,
        input iek, input icr, input iew, input [15:0] ict, input [15:0] iwt, input [15:0] iid,
        input [15:0] icn, input [31:0] in_v, input [31:0] ins, input signed [31:0] inh,
        input [15:0] idh, input [15:0] ido, input [31:0] intol, input [15:0] idtol,
        input [15:0] ina, input [15:0] ida, input il01, input [31:0] itok
    );
        integer g;
        begin
            @(negedge clk);
            p0=ip0; p1=ip1; sh=ish; fek=iek; cr=icr; ew=iew; ctag=ict; wtag=iwt;
            idef=iid; cnorm=icn; n=in_v; ns=ins; nh=inh; dh=idh; do_in=ido;
            ntol=intol; dtol=idtol; na=ina; da=ida; l01=il01; tok=itok; es=1'b1;
            @(negedge clk); es=1'b0;
            g = 0;
            while (!done && g < 80) begin @(posedge clk); g = g + 1; end
            #1;
            $display("%0d:%016X:%0d:%0d,%0d,%0d", idx, par, no_out, k00, k01, k11);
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
            ["iverilog", "-g2012", "-o", str(fz_vvp), str(HERE / "kpphs_boundary_null_sluice.sv"), str(fz_sv)],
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
            c_src = t / "rev27.c"
            c_bin = t / "rev27"
            c_src.write_text("""#include <assert.h>
#include "kpphs_boundary_null.h"
int main(void) {
    kpphs_state_t st; kpphs_state_init(&st);
    kpphs_frame_t f = {0,0,1,0,1,1,0x0101u,0x0909u,0u,10u,10u,100u,50,1u,1u,100u,1u,1u,10u,1u,0xDEADBEEFu};
    kpphs_out_t o = kpphs_boundary_null_step(&st, &f);
    assert(o.gate == KPPHS_GATE_KILL && o.kill_latched == 1u && o.committed == 0u);
    kpphs_state_init(&st);
    f.l01_token = KPPHS_L01_MAGIC; f.n = 0xFFFFFFFFu; f.n_star = 5u;
    o = kpphs_boundary_null_step(&st, &f);
    assert(o.gate == KPPHS_GATE_KILL && o.kill_latched == 1u);
    return 0;
}
""")
            subprocess.run(
                ["gcc", "-std=c11", "-O1", "-fsanitize=undefined,address", "-Werror", "-I", str(HERE), str(c_src), "-o", str(c_bin)],
                check=True,
            )
            subprocess.run([str(c_bin)], check=True)

            sv_src = t / "tb_rev27.sv"
            vvp = t / "tb_rev27.vvp"
            sv_src.write_text("""`timescale 1ns/1ps
module tb_rev27;
    reg clk=0; always #10 clk=~clk;
    reg rst_n=0, es=0, ek=0;
    wire busy, done, com, kl, tl, nd;
    wire [7:0] gate, rsn;
    wire [15:0] ccnt;
    wire signed [15:0] k00, k01, k11;
    wire [34:0] no_o;
    wire [31:0] wal;
    wire [63:0] par;
    kpphs_boundary_null_sluice dut(
        .clk(clk),.rst_n(rst_n),.logic_rst_n(rst_n),.eval_start(es),.ext_kill_in(ek),.frame_ext_kill(1'b0),
        .phi0(16'sd0),.phi1(16'sd0),.shift_in(8'd1),.commit_req(1'b1),.ext_wit_ok(1'b1),
        .cand_tag(16'h0101),.wit_tag(16'h0909),.inv_defect(16'd0),.comm_norm(16'd10),
        .n(32'd1),.n_star(32'd100),.n_h(32'sd50),.d_h(16'd1),.d_o(16'd1),.n_tol(32'd100),.d_tol(16'd1),
        .n_alpha(16'd1),.d_alpha(16'd10),.l01_reset_stb(1'b0),.l01_token(32'd0),
        .busy(busy),.eval_done(done),.gate_out(gate),.reason_out(rsn),.commit_out(com),
        .kill_latched_out(kl),.trap_latched_out(tl),.null_dom_out(nd),.commit_count_out(ccnt),
        .k00_out(k00),.k01_out(k01),.k11_out(k11),.n_o_out(no_o),.wal_tag_out(wal),.parity_word_out(par)
    );
    initial begin
        repeat(3) @(posedge clk); rst_n<=1'b1; repeat(2) @(posedge clk);
        es<=1'b1; @(posedge clk); es<=1'b0;
        wait(dut.st_q == 4'd13);
        ek<=1'b1; @(posedge clk); ek<=1'b0; @(posedge clk);
        if (gate!==8'h00 || kl!==1'b1 || ccnt!==16'd0 || par[63:56]!==8'h00) $fatal(1);
        $finish;
    end
endmodule
""")
            subprocess.run(["iverilog", "-g2012", "-o", str(vvp), str(HERE / "kpphs_boundary_null_sluice.sv"), str(sv_src)], check=True)
            subprocess.run(["vvp", "-N", str(vvp)], check=True)


if __name__ == "__main__":
    unittest.main(verbosity=2)
