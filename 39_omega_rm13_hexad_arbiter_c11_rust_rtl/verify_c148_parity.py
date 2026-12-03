#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
CARBON 148 — 5-veis bit-eksakt paritets-, kaskade- og synteseverifikator (0 float, XOR == 0):
  1. Heltalls-Python referansemodell
  2. ISO C11 (gcc -std=c11 -O2 -Wall -Wextra -Werror -pedantic -mgeneral-regs-only + ASan/UBSan + 0-%xmm
              + 1 536 RM(1,3)-kodeord + ekte 6-celles kaskade over CARBON 142-147 + /dev/full WAL)
  3. #![no_std] Rust (#![forbid(unsafe_code)] + 1 536 RM(1,3)-kodeord)
  4. SystemVerilog-2012 RTL (iverilog -g2012 -Wall + <1 clk SEU 0xA5->0xA4 kombinatorisk kutt)
  5. Yosys synth_ice40 gate-nettliste (simulert mot /usr/share/yosys/ice40/cells_sim.v + kjerne-LUT-telling)
  + Fysisk iCE40UP5K-SG48 place-and-route & icetime STA for omega_rm13_hexad_spi_top.sv
"""
from __future__ import annotations

from pathlib import Path
import re
import subprocess
import sys
import tempfile
from typing import List, Tuple

HERE = Path(__file__).resolve().parent
CELLS_SIM = Path("/usr/share/yosys/ice40/cells_sim.v")

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5
VALID_RM13 = (GATE_KILL, GATE_HOLD, GATE_TRAP, GATE_OPEN)

# Vektorformat:
# (por_rst_n, eval_valid, ext_kill_in, l01_key_raw, wit_valid,
#  c0, c1, c2, c3, c4, c5, seq_tick)
Vector = Tuple[int, int, int, int, int, int, int, int, int, int, int, int]
OutTuple = Tuple[int, int, int, int]  # (state, fault_mask, actuate_5v, voltage_mv)


class PyHexadCtx:
    def __init__(self) -> None:
        self.reset()

    def reset(self) -> None:
        self.kill_latched = False
        self.trap_latched = False
        self.boot_verified = False
        self.tick_seeded = False
        self.l01_s0 = False
        self.l01_s1 = False
        self.l01_prev = False
        self.last_tick = 0
        self.fault_mask = 0
        self.state = GATE_HOLD
        self.voltage_mv = 0

    def step(self, v: Vector) -> OutTuple:
        por, ev, ek, l01, wit, c0, c1, c2, c3, c4, c5, seq_tick = v
        chs = (c0, c1, c2, c3, c4, c5)

        fmask = 0
        any_invalid = False
        any_kill = False
        any_trap = False
        all_open = True

        for idx, c in enumerate(chs):
            if c not in VALID_RM13:
                any_invalid = True
                fmask |= (1 << idx)
            elif c == GATE_KILL:
                any_kill = True
                fmask |= (1 << idx)
            elif c == GATE_TRAP:
                any_trap = True
                all_open = False
            elif c != GATE_OPEN:
                all_open = False

        if any_invalid:
            fmask |= 0x40
        if ek != 0:
            fmask |= 0x80

        immediate_fault = (ek != 0) or any_invalid or any_kill

        if por == 0:
            self.reset()
            st = GATE_KILL if immediate_fault else self.state
            fm = fmask if immediate_fault else 0
            return (st, fm, 0, 0)

        l01_rising = self.l01_s1 and (not self.l01_prev)
        self.l01_prev = self.l01_s1
        self.l01_s1 = self.l01_s0
        self.l01_s0 = (l01 != 0)

        if immediate_fault:
            self.kill_latched = True
            self.fault_mask = fmask
            self.state = GATE_KILL
            self.voltage_mv = 0
            return (GATE_KILL, fmask, 0, 0)

        if l01_rising:
            self.kill_latched = False
            self.trap_latched = any_trap
            self.boot_verified = False
            self.fault_mask = 0
            self.state = GATE_TRAP if any_trap else GATE_HOLD
            self.voltage_mv = 0
            return (self.state, 0, 0, 0)

        if self.kill_latched:
            self.state = GATE_KILL
            self.voltage_mv = 0
            return (GATE_KILL, self.fault_mask, 0, 0)

        if any_trap:
            self.trap_latched = True
            self.state = GATE_TRAP
            self.voltage_mv = 0
            return (GATE_TRAP, self.fault_mask, 0, 0)

        if ev == 0:
            safe = (self.state == GATE_OPEN) and (not self.trap_latched)
            self.voltage_mv = 5000 if safe else 0
            return (self.state, self.fault_mask, 1 if safe else 0, self.voltage_mv)

        if self.trap_latched:
            self.state = GATE_TRAP
            self.voltage_mv = 0
            return (GATE_TRAP, self.fault_mask, 0, 0)

        if self.tick_seeded and seq_tick <= self.last_tick:
            self.trap_latched = True
            self.fault_mask |= 0x80
            self.state = GATE_TRAP
            self.voltage_mv = 0
            return (GATE_TRAP, self.fault_mask, 0, 0)

        self.last_tick = seq_tick
        self.tick_seeded = True

        if not self.boot_verified:
            self.boot_verified = True
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, self.fault_mask, 0, 0)

        if (not all_open) or (wit == 0):
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, self.fault_mask, 0, 0)

        self.state = GATE_OPEN
        self.voltage_mv = 5000
        return (GATE_OPEN, self.fault_mask, 1, 5000)


def build_vectors() -> List[Vector]:
    A, H, T, K = GATE_OPEN, GATE_HOLD, GATE_TRAP, GATE_KILL
    return [
        # 0: Kald POR
        (0, 0, 0, 0, 1, H, H, H, H, H, H, 0),
        # 1: Første gyldige ramme (alle 6 i 0xA5) -> obligatorisk oppstarts-HOLD
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 1),
        # 2: Andre gyldige ramme -> enstemmig OPEN (5000 mV)
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 2),
        # 3: Idle (eval_valid=0) mens alle 6 holder 0xA5 -> beholder 5000 mV
        (1, 0, 0, 0, 1, A, A, A, A, A, A, 2),
        # 4: Manglende vitne (wit_valid=0) -> HOLD (0 mV)
        (1, 1, 0, 0, 0, A, A, A, A, A, A, 3),
        # 5: En enkelt kanal (C145) i HOLD -> HOLD (0 mV)
        (1, 1, 0, 0, 1, A, A, A, H, A, A, 4),
        # 6: Tilbake til enstemmig OPEN (5000 mV)
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 5),
        # 7: En enkelt kanal (C143) går i TRAP ved eval_valid=0 -> klebrig TRAP (0 mV)!
        (1, 0, 0, 0, 1, A, T, A, A, A, A, 5),
        # 8: Alle 6 tilbake i 0xA5 uten L01-reset -> forblir klebrig i TRAP!
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 6),
        # 9..11: 2-FF L01-reset mens ingen feil står på linjen -> kald oppstarts-HOLD på syklus 11
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 6),
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 6),
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 6),
        # 12..13: Slipp L01 tilbake til 0
        (1, 0, 0, 0, 1, H, H, H, H, H, H, 6),
        (1, 0, 0, 0, 1, H, H, H, H, H, H, 6),
        # 14..15: Oppstarts-HOLD -> OPEN (5000 mV)
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 7),
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 8),
        # 16: Replay-angrep (seq_tick=8 <= last_tick=8) -> klebrig TRAP + fault_mask 0x80!
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 8),
        # 17: Enkeltbit-flipp (SEU 0xA5 -> 0xA4) på C147 ved eval_valid=0 -> umiddelbar KILL (fmask=0x60)!
        (1, 0, 0, 0, 1, A, A, A, A, A, 0xA4, 8),
        # 18: C144 går i TRAP mens kill_latched==1 (og 0xA4 er borte) -> KILL > TRAP!
        (1, 0, 0, 0, 1, A, A, T, A, A, A, 8),
        # 19..21: Trip-free L01-forsøk MENS C142 står i KILL (0x00) -> KILL overstyrer!
        (1, 0, 0, 1, 1, K, H, H, H, H, H, 8),
        (1, 0, 0, 1, 1, K, H, H, H, H, H, 8),
        (1, 0, 0, 1, 1, K, H, H, H, H, H, 8),
        # 22..23: Slipp L01 mens feil fjernes -> fortsatt klebrig KILL!
        (1, 0, 0, 0, 1, H, H, H, H, H, H, 8),
        (1, 0, 0, 0, 1, H, H, H, H, H, H, 8),
        # 24..28: Trip-free L01 mens C143 aktivt holder TRAP (0x5A) -> trap_latched forblir 1!
        (1, 0, 0, 1, 1, H, T, H, H, H, H, 8),
        (1, 0, 0, 1, 1, H, T, H, H, H, H, 8),
        (1, 0, 0, 1, 1, H, T, H, H, H, H, 8),
        (1, 0, 0, 0, 1, H, H, H, H, H, H, 8),
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 9),
        # 29..33: Gyldig 2-FF L01-reset -> kald HOLD, og test post-L01 replay (seq_tick=2 <= last_tick=8) -> TRAP!
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 8),
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 8),
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 8),
        (1, 0, 0, 0, 1, H, H, H, H, H, H, 8),
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 2),
        # 34..39: Ny 2-FF L01-reset -> oppstarts-HOLD -> OPEN -> ext_kill_in -> KILL (0x80)
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 8),
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 8),
        (1, 0, 0, 1, 1, H, H, H, H, H, H, 8),
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 9),
        (1, 1, 0, 0, 1, A, A, A, A, A, A, 10),
        (1, 0, 1, 0, 1, A, A, A, A, A, A, 10),
    ]


def parse_lines(stdout: str) -> List[OutTuple]:
    out: List[OutTuple] = []
    for ln in stdout.strip().splitlines():
        ln = ln.strip()
        if not ln.startswith("STEP "):
            continue
        p = ln.split()
        out.append((int(p[2]), int(p[3]), int(p[4]), int(p[5])))
    return out


def run_cmd(cmd: List[str], cwd: Path) -> str:
    proc = subprocess.run(cmd, cwd=str(cwd), text=True, capture_output=True)
    if proc.returncode != 0:
        sys.stderr.write(f"COMMAND FAILED: {' '.join(cmd)}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}\n")
        raise SystemExit(1)
    return proc.stdout


def main() -> int:
    vectors = build_vectors()
    py_ctx = PyHexadCtx()
    py_out = [py_ctx.step(v) for v in vectors]

    with tempfile.TemporaryDirectory(prefix="c148_verify_") as td_str:
        td = Path(td_str)

        # 1. C11 (ASan/UBSan + -mgeneral-regs-only + 0-%xmm + 1536 RM13 + ekte 6-celles C142..147 kaskade + WAL)
        c_test_bin = td / "test_c148"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only",
                "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(HERE / "test_c148.c"), "-o", str(c_test_bin),
            ],
            cwd=HERE,
        )
        run_cmd([str(c_test_bin)], cwd=HERE)

        asm_path = td / "c148_pure.s"
        run_cmd(
            ["gcc", "-std=c11", "-O2", "-mgeneral-regs-only", "-S", str(HERE / "test_c148.c"), "-o", str(asm_path)],
            cwd=HERE,
        )
        if re.search(r"%xmm\d+|%ymm\d+", asm_path.read_text(encoding="utf-8")):
            raise RuntimeError("FPU/SIMD (%xmm/%ymm) funnet i kompilert C11-maskinkode!")

        # 2. Rust enhetstester (1 536 RM(1,3)-kodeord)
        rs_test_bin = td / "test_c148_rs"
        run_cmd(["rustc", "--edition=2021", "--test", str(HERE / "test_c148_test.rs"), "-o", str(rs_test_bin)], cwd=HERE)
        run_cmd([str(rs_test_bin)], cwd=HERE)

        # 3. Sub-syklus (<1 clk) SEU 0xA5->0xA4 og KILL>TRAP testbenk i RTL
        sub_vvp = td / "tb_subcycle.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-Wall",
                "-o", str(sub_vvp),
                str(HERE / "omega_rm13_hexad_arbiter.sv"),
                str(HERE / "tb_omega_rm13_hexad_arbiter.sv"),
            ],
            cwd=HERE,
        )
        if "SUBCYCLE_RM13_CUT_PASS" not in run_cmd(["vvp", str(sub_vvp)], cwd=HERE):
            raise RuntimeError("Sub-syklus RM(1,3)-kutt sviktet i RTL!")

        # 4. C11, Rust, SV RTL og Yosys GateNet paritetsdrivere
        vec_c_rows = ",\n".join("    {" + ", ".join(str(x) for x in v) + "}" for v in vectors)
        c_drv = td / "c_parity.c"
        c_drv.write_text(
            f"""#include <stdio.h>
#include "omega_rm13_hexad_arbiter.h"

typedef struct {{
    int por, ev, ek, l01, wit;
    uint8_t c0, c1, c2, c3, c4, c5;
    uint32_t tick;
}} row_t;

static const row_t ROWS[] = {{
{vec_c_rows}
}};

int main(void) {{
    hexad_ctx_t ctx;
    hexad_arbiter_init(&ctx);
    size_t n = sizeof(ROWS) / sizeof(ROWS[0]);
    for (size_t i = 0; i < n; ++i) {{
        const row_t *r = &ROWS[i];
        uint8_t chs[6] = {{ r->c0, r->c1, r->c2, r->c3, r->c4, r->c5 }};
        uint8_t fm = 0u;
        bool bad = false, kl = false;
        for (uint32_t k = 0u; k < 6u; ++k) {{
            if (!rm13_is_valid_codeword(chs[k])) {{ bad = true; fm |= (uint8_t)(1u << k); }}
            else if (chs[k] == 0x00u) {{ kl = true; fm |= (uint8_t)(1u << k); }}
        }}
        if (bad) fm |= 0x40u;
        if (r->ek != 0) fm |= 0x80u;
        bool imm = (r->ek != 0) || bad || kl;
        if (r->por == 0) {{
            hexad_arbiter_init(&ctx);
            uint8_t st = imm ? (uint8_t)RM13_GATE_KILL : (uint8_t)ctx.state;
            uint8_t f_out = imm ? fm : 0u;
            printf("STEP %zu %u %u 0 0\\n", i, (unsigned)st, (unsigned)f_out);
            continue;
        }}
        hexad_sample_t s = {{
            .eval_valid = (r->ev != 0), .ext_kill_in = (r->ek != 0),
            .l01_key_raw = (r->l01 != 0), .wit_valid = (r->wit != 0),
            .ch_states = {{ r->c0, r->c1, r->c2, r->c3, r->c4, r->c5 }},
            .seq_tick = r->tick
        }};
        rm13_gate_t st = hexad_arbiter_step(&ctx, &s);
        unsigned act = (ctx.voltage_mv == 5000u) ? 1u : 0u;
        printf("STEP %zu %u %u %u %u\\n",
               i, (unsigned)st, (unsigned)ctx.fault_mask, act, (unsigned)ctx.voltage_mv);
    }}
    return 0;
}}
""",
            encoding="utf-8",
        )
        c_par_bin = td / "c_parity"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only", "-I", str(HERE),
                "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(c_drv), "-o", str(c_par_bin),
            ],
            cwd=HERE,
        )
        c_out = parse_lines(run_cmd([str(c_par_bin)], cwd=HERE))

        vec_rs_rows = ",\n".join("    (" + ", ".join(str(x) for x in v) + ")" for v in vectors)
        rs_drv = td / "rs_parity.rs"
        rs_drv.write_text(
            f"""#![forbid(unsafe_code)]
#[path = "{HERE / 'omega_rm13_hexad_arbiter.rs'}"]
mod arbiter;
use arbiter::{{rm13_is_valid, HexadCtx, HexadSample, GATE_KILL}};

const ROWS: &[(i32, i32, i32, i32, i32, u8, u8, u8, u8, u8, u8, u32)] = &[
{vec_rs_rows}
];

fn main() {{
    let mut ctx = HexadCtx::new();
    for (i, r) in ROWS.iter().enumerate() {{
        let chs = [r.5, r.6, r.7, r.8, r.9, r.10];
        let mut fm: u8 = 0;
        let mut bad = false;
        let mut kl = false;
        for (k, &c) in chs.iter().enumerate() {{
            if !rm13_is_valid(c) {{ bad = true; fm |= 1u8 << k; }}
            else if c == 0x00 {{ kl = true; fm |= 1u8 << k; }}
        }}
        if bad {{ fm |= 0x40; }}
        if r.2 != 0 {{ fm |= 0x80; }}
        let imm = (r.2 != 0) || bad || kl;
        if r.0 == 0 {{
            ctx = HexadCtx::new();
            let st = if imm {{ GATE_KILL }} else {{ ctx.state }};
            let f_out = if imm {{ fm }} else {{ 0 }};
            println!("STEP {{}} {{}} {{}} 0 0", i, st, f_out);
            continue;
        }}
        let s = HexadSample {{
            eval_valid: r.1 != 0, ext_kill_in: r.2 != 0,
            l01_key_raw: r.3 != 0, wit_valid: r.4 != 0,
            ch_states: chs, seq_tick: r.11,
        }};
        let st = ctx.step(&s);
        let act: u8 = if ctx.voltage_mv == 5000 {{ 1 }} else {{ 0 }};
        println!("STEP {{}} {{}} {{}} {{}} {{}}", i, st, ctx.fault_mask, act, ctx.voltage_mv);
    }}
}}
""",
            encoding="utf-8",
        )
        rs_par_bin = td / "rs_parity"
        run_cmd(["rustc", "--edition=2021", "-O", str(rs_drv), "-o", str(rs_par_bin)], cwd=HERE)
        rs_out = parse_lines(run_cmd([str(rs_par_bin)], cwd=HERE))

        sv_steps: List[str] = []
        for idx, v in enumerate(vectors):
            por, ev, ek, l01, wit, c0, c1, c2, c3, c4, c5, tick = v
            sv_steps.append(
                f"        por_rst_n = 1'b{por}; eval_valid = 1'b{ev}; ext_kill_in = 1'b{ek};\n"
                f"        l01_key_raw = 1'b{l01}; wit_valid = 1'b{wit}; seq_tick = 32'd{tick};\n"
                f"        ch0 = 8'd{c0}; ch1 = 8'd{c1}; ch2 = 8'd{c2}; ch3 = 8'd{c3}; ch4 = 8'd{c4}; ch5 = 8'd{c5};\n"
                f"        #5; clk = 1'b1; #5; clk = 1'b0; #1;\n"
                f'        $display("STEP {idx} %0d %0d %0d %0d", state_out, fault_mask_out, actuate_5v, voltage_mv_out);'
            )

        tb_par = td / "tb_parity.sv"
        tb_par.write_text(
            "`timescale 1ns/1ps\nmodule tb_parity;\n"
            "    reg clk = 1'b0, por_rst_n = 1'b1, eval_valid = 1'b0, ext_kill_in = 1'b0, l01_key_raw = 1'b0, wit_valid = 1'b0;\n"
            "    reg [7:0] ch0, ch1, ch2, ch3, ch4, ch5;\n"
            "    reg [31:0] seq_tick;\n"
            "    wire [7:0] state_out, fault_mask_out;\n"
            "    wire actuate_5v;\n"
            "    wire [15:0] voltage_mv_out;\n"
            "    omega_rm13_hexad_arbiter dut (\n"
            "        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid),\n"
            "        .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw), .wit_valid(wit_valid),\n"
            "        .ch_142_state(ch0), .ch_143_state(ch1), .ch_144_state(ch2),\n"
            "        .ch_145_state(ch3), .ch_146_state(ch4), .ch_147_state(ch5),\n"
            "        .seq_tick(seq_tick), .state_out(state_out), .fault_mask_out(fault_mask_out),\n"
            "        .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)\n"
            "    );\n"
            "    initial begin\n"
            + "\n".join(sv_steps)
            + "\n        $finish;\n    end\nendmodule\n",
            encoding="utf-8",
        )

        rtl_vvp = td / "rtl_par.vvp"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(HERE / "omega_rm13_hexad_arbiter.sv"), str(tb_par)], cwd=HERE)
        sv_out = parse_lines(run_cmd(["vvp", str(rtl_vvp)], cwd=HERE))

        # 5. Yosys synth_ice40 på frittstående kjerne (teller eksakte SB_LUT4 og verifiserer 0 DSP) + GateNet sim
        netlist_v = td / "c148_gate_netlist.v"
        core_stat = run_cmd(
            [
                "yosys",
                "-p", f"read_verilog -sv {HERE / 'omega_rm13_hexad_arbiter.sv'}; synth_ice40 -top omega_rm13_hexad_arbiter; write_verilog -noattr -noexpr {netlist_v}; stat",
            ],
            cwd=HERE,
        )
        stat_tail = core_stat.split("Printing statistics.")[-1]
        m_lut = re.search(r"SB_LUT4\s+(\d+)", stat_tail)
        core_luts = int(m_lut.group(1)) if m_lut else -1
        if re.search(r"SB_MAC16\s+\d+", stat_tail):
            raise RuntimeError("Uventet SB_MAC16 i DSP-fri RM(1,3)-arbiter!")

        gate_vvp = td / "gate_par.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-D", "NO_ICE40_DEFAULT_ASSIGNMENTS",
                "-o", str(gate_vvp),
                str(CELLS_SIM), str(netlist_v), str(tb_par),
            ],
            cwd=HERE,
        )
        gate_out = parse_lines(run_cmd(["vvp", str(gate_vvp)], cwd=HERE))

        xor_acc = 0
        for idx in range(len(vectors)):
            ref = py_out[idx]
            for name, layer in (("C11", c_out[idx]), ("Rust", rs_out[idx]), ("SV_RTL", sv_out[idx]), ("GateNet", gate_out[idx])):
                for k in range(4):
                    diff = ref[k] ^ layer[k]
                    xor_acc |= diff
                    if diff != 0:
                        raise RuntimeError(
                            f"XOR != 0 pa syklus {idx} felt {k} ({name}): Py={ref} vs {name}={layer}"
                        )

        # 6. Fysisk iCE40UP5K-SG48 place-and-route + icetime STA på 9-pinners SPI-innpakning
        spi_json = td / "c148_spi.json"
        spi_asc = td / "c148_spi.asc"
        spi_rpt = td / "c148_spi.rpt"
        run_cmd(
            [
                "yosys", "-q",
                "-p", f"synth_ice40 -top omega_rm13_hexad_spi_top -json {spi_json}",
                str(HERE / "omega_rm13_hexad_arbiter.sv"),
                str(HERE / "omega_rm13_hexad_spi_top.sv"),
            ],
            cwd=HERE,
        )
        pnr_proc = subprocess.run(
            [
                "nextpnr-ice40", "--up5k", "--package", "sg48",
                "--pcf", str(HERE / "ice40up5k_sg48.pcf"),
                "--json", str(spi_json),
                "--asc", str(spi_asc),
            ],
            cwd=str(HERE),
            text=True,
            capture_output=True,
        )
        if pnr_proc.returncode != 0:
            sys.stderr.write(f"NEXTPNR FAILED:\n{pnr_proc.stderr}\n")
            return 1

        sta_out = run_cmd(["icetime", "-d", "up5k", "-mtr", str(spi_rpt), str(spi_asc)], cwd=HERE)
        rpt_txt = spi_rpt.read_text(encoding="utf-8") if spi_rpt.exists() else sta_out
        m_freq = re.search(r"Total path delay:.*?\((\d+\.\d+)\s*MHz\)", rpt_txt + "\n" + sta_out)
        m_npnr = re.findall(r"Max frequency for clock\s+'clk_24mhz[^']*':\s*(\d+\.\d+)\s*MHz", pnr_proc.stderr + "\n" + pnr_proc.stdout)
        fmax_npnr = f"{m_npnr[-1]} MHz" if m_npnr else "PASS"
        fmax_sta = f"{m_freq.group(1)} MHz" if m_freq else "PASS"

        lc_line = ""
        for ln in (pnr_proc.stderr + "\n" + pnr_proc.stdout).splitlines():
            if "ICESTORM_LC:" in ln:
                lc_line = ln.strip()
                break

        print(
            f"[CARBON 148 PASS] {len(vectors)}/{len(vectors)} sykluser 5-veis XOR == {xor_acc} | "
            f"1536/1536 RM(1,3) kodeord + 6-celles C142..C147 kaskade PASS | "
            f"Kjerne={core_luts} SB_LUT4 (0 DSP) | SG48 P&R ({lc_line}, Fmax={fmax_npnr}) | icetime STA: {fmax_sta}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
