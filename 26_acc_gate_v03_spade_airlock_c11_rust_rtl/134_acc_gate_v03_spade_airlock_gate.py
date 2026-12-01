#!/usr/bin/env python3
"""
Cell 26: Alphabet-Creative-Core v0.3 AI-to-AI Capsule DSL, Discrete Airlock (n, n0, Na),
TBF/MRN Retraction & Spade-Hage Trojan-Garden Sluice on UPduino v3.1 @ 24.00 MHz.
Verifies:
  1. Zero-float AST check + x86_64 zero-SSE/x87 disassembly check.
  2. 24/24 lockstep parity (XOR == 0) across ISO C11 (with EBNF v0.3 parser + 384 B POSIX fsync),
     UBSan+ASan, #![no_std] Rust, SystemVerilog RTL, and Yosys -abc9 gate-level netlist.
  3. 200/200 randomized differential UBSan+ASan C11 vs RTL fuzz (XOR == 0).
  4. UPduino v3.1 128-bit CRC-16-CCITT SPI top + sub-cycle E-stop + >= 24.00 MHz STA (0 DSP).
Authority: NONE (0.00 V DC L1/L1.5 deterministic software & FPGA synthesis/STA witness).
"""

from __future__ import annotations

import ast
from pathlib import Path
import random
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


class TestAccGateV03SpadeAirlock(unittest.TestCase):
    def test_01_four_substrate_parity_fuzz_and_24mhz_sta(self) -> None:
        if not shutil.which("gcc"):
            self.skipTest("gcc unavailable")
        pat = re.compile(r"^V[0-9]{2}\s+state=0x")
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            c_bin = t / "acc_c11"
            ub_bin = t / "acc_ubsan"
            subprocess.run(
                [
                    "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                    "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-I", str(HERE),
                    str(HERE / "test_acc_gate_v03_c11.c"), "-o", str(c_bin),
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
                    str(HERE / "test_acc_gate_v03_c11.c"), "-o", str(ub_bin),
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
            self.assertEqual(len(c_lines), 24)
            self.assertEqual(c_lines, ub_lines)
            self.assertEqual((t / "acc_v03_wal_24x16.bin").stat().st_size, 384)

            if shutil.which("rustc"):
                rlib = t / "libacc_gate_v03.rlib"
                r_bin = t / "acc_rust"
                subprocess.run(
                    [
                        "rustc", "--edition=2021", "-O", "-D", "warnings",
                        "--crate-type=rlib", str(HERE / "acc_gate_v03.rs"), "-o", str(rlib),
                    ],
                    check=True,
                )
                subprocess.run(
                    [
                        "rustc", "--edition=2021", "-O", "-D", "warnings",
                        f"--extern=acc_gate_v03={rlib}",
                        str(HERE / "test_acc_gate_v03_rust.rs"), "-o", str(r_bin),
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
                        str(HERE / "acc_gate_v03_sluice.sv"),
                        str(HERE / "tb_acc_gate_v03.sv"),
                    ],
                    check=True,
                )
                rtl_lines = [
                    ln for ln in subprocess.check_output(["vvp", "-N", str(vvp_core)], cwd=t, text=True).splitlines()
                    if pat.search(ln)
                ]
                self.assertEqual(c_lines, rtl_lines)

                # 200-step randomized differential UBSan+ASan C11 vs RTL fuzz (XOR == 0)
                self._run_diff_fuzz_200(t)

                vvp_spi = t / "spi_top.vvp"
                subprocess.run(
                    [
                        "iverilog", "-g2012", "-Wall", "-DSIM", "-o", str(vvp_spi),
                        str(HERE / "acc_gate_v03_sluice.sv"),
                        str(HERE / "upduino_acc_gate_v03_top.sv"),
                        str(HERE / "tb_upduino_acc_gate_v03_top.sv"),
                    ],
                    check=True,
                )
                spi_out = subprocess.check_output(["vvp", "-N", str(vvp_spi)], cwd=t, text=True)
                self.assertIn("[ALL_7_UPDUINO_ACC_GATE_V03_TOP_TESTS_PASS]", spi_out)

                cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
                if shutil.which("yosys") and cells_sim.exists():
                    sv_synth = t / "core_synth.v"
                    ylog = subprocess.check_output(
                        [
                            "yosys", "-p",
                            f"read_verilog -sv {HERE / 'acc_gate_v03_sluice.sv'}; "
                            f"synth_ice40 -top acc_gate_v03_sluice; "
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
                            str(cells_sim), str(sv_synth), str(HERE / "tb_acc_gate_v03.sv"),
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
                                f"read_verilog -sv {HERE / 'acc_gate_v03_sluice.sv'} "
                                f"{HERE / 'upduino_acc_gate_v03_top.sv'}; "
                                f"synth_ice40 -top upduino_acc_gate_v03_top -json {top_json}; "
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
                                "--pcf", str(HERE / "upduino_acc_gate_v03_v3_1.pcf"),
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
        rng = random.Random(2026120126)
        vecs = []
        cur_n = 100
        for _ in range(200):
            id_ok = 0 if rng.randrange(100) < 4 else 1
            ext_p = 0 if rng.randrange(100) < 15 else 1
            creq = 0 if rng.randrange(100) < 8 else 1
            br = 0x00 if rng.randrange(100) < 25 else 0x3C
            ctag = 0x0101
            stag = 0 if rng.randrange(100) < 8 else 0x0202
            wtag = 0x0101 if rng.randrange(100) < 5 else (0 if not ext_p else 0x0909)
            val = rng.choice([-2147483648, -4123, 0, 4123, 35000])
            l01 = 1 if rng.randrange(100) < 18 else 0
            tok = 0x5249534F if (l01 and rng.randrange(100) < 85) else 0
            if rng.randrange(100) < 85:
                cur_n = min(0xFFFFFFFF, cur_n + rng.randint(1, 20))
                n_in = cur_n
            else:
                n_in = max(0, cur_n - rng.randint(0, 3))
            n0 = max(1, cur_n - rng.randint(0, 10))
            na = 5
            dt = rng.choice([1, 2, 4, 7]) if rng.randrange(100) < 12 else 1
            lim = 30000
            sh = 20 if rng.randrange(100) < 4 else rng.randint(0, 4)
            dnum = rng.choice([20, 66, 150])
            dden = 0 if rng.randrange(100) < 3 else 10000
            gnum = rng.choice([1, 6, 393, 394, 65535])
            gden = 1
            nnum, nden = 6, 1000
            tnum, tden = 10, 1000
            dc = rng.choice([-10, 500, 800, 1200]) if rng.randrange(100) < 12 else 800
            da, de = 600, 1000
            mc = rng.choice([100, 780, 800])
            ma, me = 600, 1000
            tol = 50
            vecs.append((id_ok, ext_p, creq, br, ctag, stag, wtag, val, n_in, n0, na, dt, 1, 4, lim, sh,
                         dnum, dden, gnum, gden, nnum, nden, tnum, tden, dc, da, de, mc, ma, me, tol, l01, tok))

        c_rows = [
            f"{{{v[0]},{v[1]},{v[2]},0x{v[3]:02X}u,{v[4]}u,{v[5]}u,{v[6]}u,"
            f"(int32_t){v[7]}LL,{v[8]}u,{v[9]}u,{v[10]}u,{v[11]}u,{v[12]}u,{v[13]}u,(int32_t){v[14]}LL,{v[15]}u,"
            f"{v[16]}u,{v[17]}u,{v[18]}u,{v[19]}u,{v[20]}u,{v[21]}u,{v[22]}u,{v[23]}u,"
            f"{v[24]},{v[25]},{v[26]},{v[27]},{v[28]},{v[29]},{v[30]},{v[31]}u,0x{v[32]:08X}u}}"
            for v in vecs
        ]
        c_body = ",\n        ".join(c_rows)
        fz_c = t / "fuzz26.c"
        fz_bin = t / "fuzz26"
        fz_c.write_text(f"""#include <stdio.h>
#include "acc_gate_v03.h"
int main(void) {{
    acc_sluice_state_t st;
    acc_sluice_init(&st);
    const acc_frame_v03_t vecs[200] = {{
        {c_body}
    }};
    for (int i = 0; i < 200; ++i) {{
        acc_step_out_t o = acc_gate_v03_step(&st, &vecs[i]);
        printf("%d:%016llX:%d\\n", i, (unsigned long long)o.parity_word, (int)o.s_bar);
    }}
    return 0;
}}
""")
        subprocess.run(
            ["gcc", "-std=c11", "-O1", "-fsanitize=undefined,address", "-Wall", "-Wextra", "-Werror",
             "-I", str(HERE), str(fz_c), "-o", str(fz_bin)],
            check=True,
        )
        c_out = subprocess.check_output([str(fz_bin)], text=True).strip().splitlines()

        sv_calls = []
        for idx, v in enumerate(vecs):
            val_hex = v[7] & 0xFFFFFFFF
            dc_hex = v[24] & 0xFFFF
            sv_calls.append(
                f"step_f({idx}, 1'b{v[0]}, 1'b{v[1]}, 1'b{v[2]}, 8'h{v[3]:02X}, "
                f"16'h{v[4]:04X}, 16'h{v[5]:04X}, 16'h{v[6]:04X}, 32'sh{val_hex:08X}, "
                f"32'd{v[8]}, 32'd{v[9]}, 16'd{v[11]}, 8'd{v[15]}, 16'd{v[16]}, 16'd{v[17]}, "
                f"16'd{v[18]}, 16'sh{dc_hex:04X}, 16'sd{v[27]}, 1'b{v[31]}, 32'h{v[32]:08X});"
            )
        sv_body = "\n        ".join(sv_calls)
        fz_sv = t / "tb_fuzz26.sv"
        fz_vvp = t / "tb_fuzz26.vvp"
        fz_sv.write_text(f"""`timescale 1ns/1ps
module tb_fuzz26;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n = 0, es = 0, id_ok = 1, ext_p = 1, creq = 1, l01 = 0;
    reg [7:0] br = 8'h3C, sh = 8'd2;
    reg [15:0] ctag=0, stag=0, wtag=0, dt=1, dnum=66, dden=10000, gnum=6;
    reg signed [31:0] val = 0;
    reg [31:0] n=0, n0=0, tok=0;
    reg signed [15:0] dc=800, mc=800;
    wire busy, done, com, kl, tl;
    wire [7:0] g, q, r;
    wire [15:0] ccnt, l1;
    wire signed [31:0] sbar;
    wire [31:0] ln, wal;
    wire [63:0] pw;

    acc_gate_v03_sluice dut (
        .clk(clk), .rst_n(rst_n), .logic_rst_n(1'b1), .eval_start(es), .ext_kill_in(1'b0),
        .id_chain_valid(id_ok), .ext_wit_prefix(ext_p), .commit_req(creq), .breach_action(br),
        .cand_tag(ctag), .subj_tag(stag), .wit_tag(wtag),
        .val(val), .n(n), .n0(n0), .na(16'd5), .dt(dt), .dt_min(16'd1), .dt_max(16'd4),
        .limit(32'sd30000), .mrn_shift(sh),
        .drift_num(dnum), .drift_den(dden), .gain_num(gnum), .gain_den(16'd1),
        .noise_num(16'd6), .noise_den(16'd1000), .tau_num(16'd10), .tau_den(16'd1000),
        .decl_c(dc), .decl_a(16'sd600), .decl_e(16'sd1000),
        .meas_c(mc), .meas_a(16'sd600), .meas_e(16'sd1000), .tol_k(16'sd50),
        .l01_reset_stb(l01), .l01_token(tok),
        .busy(busy), .eval_done(done), .gate_out(g), .q_n_out(q), .reason_out(r),
        .commit_out(com), .kill_latched_out(kl), .trap_latched_out(tl),
        .commit_count_out(ccnt), .s_bar_out(sbar), .profile_l1_out(l1),
        .last_n_out(ln), .wal_tag_out(wal), .parity_word_out(pw)
    );

    task step_f(
        input integer idx, input b_id, input b_ex, input b_cr, input [7:0] v_br,
        input [15:0] v_ct, input [15:0] v_st, input [15:0] v_wt, input signed [31:0] v_val,
        input [31:0] v_n, input [31:0] v_n0, input [15:0] v_dt, input [7:0] v_sh,
        input [15:0] v_dn, input [15:0] v_dd, input [15:0] v_gn,
        input signed [15:0] v_dc, input signed [15:0] v_mc, input b_l01, input [31:0] v_tok
    );
    begin
        @(negedge clk);
        id_ok=b_id; ext_p=b_ex; creq=b_cr; br=v_br; ctag=v_ct; stag=v_st; wtag=v_wt;
        val=v_val; n=v_n; n0=v_n0; dt=v_dt; sh=v_sh; dnum=v_dn; dden=v_dd; gnum=v_gn;
        dc=v_dc; mc=v_mc; l01=b_l01; tok=v_tok; es=1'b1;
        @(posedge clk); @(negedge clk); es=1'b0;
        wait(done == 1'b1);
        #1;
        $display("%0d:%016X:%0d", idx, pw, sbar);
    end
    endtask

    initial begin
        rst_n = 0; repeat(3) @(posedge clk); @(negedge clk); rst_n = 1;
        {sv_body}
        $finish;
    end
endmodule
""")
        subprocess.run(
            ["iverilog", "-g2012", "-o", str(fz_vvp), str(HERE / "acc_gate_v03_sluice.sv"), str(fz_sv)],
            check=True,
        )
        sv_out = [ln for ln in subprocess.check_output(["vvp", "-N", str(fz_vvp)], text=True).splitlines() if ":" in ln]
        self.assertEqual(len(c_out), 200)
        self.assertEqual([x.upper() for x in c_out], [y.upper() for y in sv_out])


    def test_02_sluse_revisor_invariants(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            c_src = t / "rev26.c"
            c_bin = t / "rev26"
            c_src.write_text("""#include <assert.h>
#include "acc_gate_v03.h"
int main(void) {
    acc_sluice_state_t st; acc_sluice_init(&st);
    acc_frame_v03_t f = {1,1,1,ACC_STATE_KILL,0x0101,0x0202,0x0909,100,10,1,5,1,1,4,1000,2,1,100,1,1,1,10,10,100,500,500,500,500,500,500,150,1,0xDEADBEEFu};
    acc_step_out_t o = acc_gate_v03_step(&st, &f);
    assert(o.gate == ACC_STATE_KILL && o.kill_latched == 1u && o.commit == 0u);
    return 0;
}
""")
            subprocess.run(
                ["gcc", "-std=c11", "-O1", "-fsanitize=undefined,address", "-Werror", "-I", str(HERE), str(c_src), "-o", str(c_bin)],
                check=True,
            )
            subprocess.run([str(c_bin)], check=True)

            sv_src = t / "tb_rev26.sv"
            vvp = t / "tb_rev26.vvp"
            sv_src.write_text("""`timescale 1ns/1ps
module tb_rev26;
    reg clk=0; always #10 clk=~clk;
    reg rst_n=0, es=0, ek=0;
    wire busy, done, com, kl, tl;
    wire [7:0] gate, qn, rsn;
    wire [15:0] ccnt, l1;
    wire signed [31:0] sbar;
    wire [31:0] ln, wal;
    wire [63:0] pw;
    acc_gate_v03_sluice dut(
        .clk(clk),.rst_n(rst_n),.logic_rst_n(rst_n),.eval_start(es),.ext_kill_in(ek),
        .id_chain_valid(1'b1),.ext_wit_prefix(1'b1),.commit_req(1'b1),.breach_action(8'h00),
        .cand_tag(16'h0101),.subj_tag(16'h0202),.wit_tag(16'h0909),.val(32'sd100),
        .n(32'd10),.n0(32'd1),.na(16'd5),.dt(16'd1),.dt_min(16'd1),.dt_max(16'd4),
        .limit(32'sd1000),.mrn_shift(8'd2),.drift_num(16'd1),.drift_den(16'd100),
        .gain_num(16'd1),.gain_den(16'd1),.noise_num(16'd1),.noise_den(16'd10),
        .tau_num(16'd10),.tau_den(16'd100),.decl_c(16'sd500),.decl_a(16'sd500),.decl_e(16'sd500),
        .meas_c(16'sd500),.meas_a(16'sd500),.meas_e(16'sd500),.tol_k(16'sd150),
        .l01_reset_stb(1'b0),.l01_token(32'd0),
        .busy(busy),.eval_done(done),.gate_out(gate),.q_n_out(qn),.reason_out(rsn),
        .commit_out(com),.kill_latched_out(kl),.trap_latched_out(tl),.commit_count_out(ccnt),
        .s_bar_out(sbar),.profile_l1_out(l1),.last_n_out(ln),.wal_tag_out(wal),.parity_word_out(pw)
    );
    initial begin
        repeat(3) @(posedge clk); rst_n<=1'b1; repeat(2) @(posedge clk);
        es<=1'b1; @(posedge clk); es<=1'b0;
        wait(dut.state == 3'd5);
        ek<=1'b1; @(posedge clk); ek<=1'b0; @(posedge clk);
        if (gate!==8'h00 || kl!==1'b1 || ccnt!==16'd0 || ln!==32'd0 || pw[63:56]!==8'h00) $fatal(1);
        $finish;
    end
endmodule
""")
            subprocess.run(["iverilog", "-g2012", "-o", str(vvp), str(HERE / "acc_gate_v03_sluice.sv"), str(sv_src)], check=True)
            subprocess.run(["vvp", "-N", str(vvp)], check=True)


if __name__ == "__main__":
    unittest.main(verbosity=2)
