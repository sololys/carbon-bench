#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CARBON 150 v1.1 — 5-veis bit-eksakt paritets- og synteseverifikator (0 float, 0 DSP, XOR == 0)."""
from __future__ import annotations

from pathlib import Path
import re
import subprocess
import sys
import tempfile
from typing import List, Tuple

HERE = Path(__file__).resolve().parent
CELLS_SIM = Path("/usr/share/yosys/ice40/cells_sim.v")

TICK_MASK40 = 0xFFFFFFFFFF
T_TURNAROUND = 19_169_280

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

TDD_DL_TX = 0
TDD_GUARD_G = 1
TDD_UL_RX = 2

TDD_DIR_NONE = 0x00
TDD_DIR_1_EXTEND_GUARD = 0x01
TDD_DIR_2_STANDOFF_HOLD = 0x02
TDD_DIR_3_RANGE_TAPER = 0x03
TDD_DIR_4_WAIT_UL_SLOT = 0x04

# (por, ev, ek, l01, phase, pa, lna, lock_ok, sts_ok, aclr,
#  tx40, rx40, guard_ticks, tr_sw, min_st, max_fl, hard_fl, lease, lim, tick, cid, wid)
Vector = Tuple[
    int, int, int, int, int, int, int, int, int, int,
    int, int, int, int, int, int, int, int, int, int, int, int,
]
OutTuple = Tuple[int, int, int, int, int, int]


def u64(val: int) -> int:
    return val & 0xFFFFFFFFFFFFFFFF


class PyDw3000TddCtx:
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
        self.lease_rem = 0
        self.guard_streak = 0
        self.state = GATE_HOLD
        self.tdd_dir = TDD_DIR_NONE
        self.net_flight = 0
        self.r_ticks = 0
        self.voltage_mv = 0

    def step(self, v: Vector) -> OutTuple:
        (
            por, ev, ek, l01, phase, pa, lna, lock_ok, sts_ok, aclr,
            tx40, rx40, guard_ticks, tr_sw, min_st, max_fl, hard_fl, lease, lim, tick, cid, wid,
        ) = v

        duplex_bleed = (
            (pa != 0 and lna != 0)
            or (pa != 0 and phase != TDD_DL_TX)
            or (lna != 0 and phase == TDD_DL_TX)
            or (phase > TDD_UL_RX)
        )
        spec_kill = (lock_ok == 0) or (aclr < 30)
        cfg_bad = (
            guard_ticks < (tr_sw + min_st)
            or min_st == 0
            or max_fl < min_st
            or hard_fl <= max_fl
            or lease == 0
            or lim == 0
        )

        raw_rtt = ((rx40 & TICK_MASK40) - (tx40 & TICK_MASK40)) & TICK_MASK40
        underflow = raw_rtt < T_TURNAROUND
        net40 = 0 if underflow else ((raw_rtt - T_TURNAROUND) & TICK_MASK40)
        tof_kill = underflow or (net40 == 0) or (net40 > hard_fl)

        immediate_fault = (ek != 0) or duplex_bleed or spec_kill or cfg_bad or (ev != 0 and tof_kill)
        aclr_trap = 30 <= aclr < 45
        sts_trap = (ev != 0) and (sts_ok == 0)
        imm_trap = aclr_trap or sts_trap

        if por == 0:
            self.reset()
            st = GATE_KILL if immediate_fault else self.state
            return (st, 0, 0, 0, 0, 0)

        l01_rising = self.l01_s1 and (not self.l01_prev)
        self.l01_prev = self.l01_s1
        self.l01_s1 = self.l01_s0
        self.l01_s0 = (l01 != 0)

        if immediate_fault:
            self.kill_latched = True
            self.lease_rem = 0
            self.state = GATE_KILL
            self.tdd_dir = TDD_DIR_NONE
            self.net_flight = 0
            self.r_ticks = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, 0, 0, 0)

        if l01_rising:
            self.kill_latched = False
            self.trap_latched = imm_trap
            self.boot_verified = False
            self.lease_rem = 0
            self.guard_streak = 0
            self.state = GATE_TRAP if imm_trap else GATE_HOLD
            self.tdd_dir = TDD_DIR_NONE
            self.net_flight = 0
            self.r_ticks = 0
            self.voltage_mv = 0
            return (self.state, 0, 0, 0, 0, 0)

        if self.kill_latched:
            self.lease_rem = 0
            self.state = GATE_KILL
            self.tdd_dir = TDD_DIR_NONE
            self.net_flight = 0
            self.r_ticks = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, 0, 0, 0)

        if imm_trap:
            self.trap_latched = True

        if ev == 0:
            if self.trap_latched:
                self.lease_rem = 0
                self.state = GATE_TRAP
                self.voltage_mv = 0
            elif self.state == GATE_OPEN:
                if self.lease_rem <= 1:
                    self.lease_rem = 0
                    self.state = GATE_HOLD
                    self.voltage_mv = 0
                else:
                    self.lease_rem -= 1
                    self.voltage_mv = 5000
            else:
                self.lease_rem = 0
                self.voltage_mv = 0
            act = 1 if (self.voltage_mv == 5000) else 0
            return (self.state, self.tdd_dir, self.net_flight, u64(self.r_ticks), act, self.voltage_mv)

        net32 = net40
        guard_air = guard_ticks - tr_sw
        eff_max = guard_air if (guard_air < max_fl) else max_fl

        under_min = net32 < min_st
        over_eff = (not under_min) and (net32 > eff_max)
        over_g = net32 > guard_air

        if under_min:
            r_val = min_st - net32
            tdir = TDD_DIR_2_STANDOFF_HOLD
        elif over_eff:
            r_val = -(net32 - eff_max)
            tdir = TDD_DIR_1_EXTEND_GUARD if over_g else TDD_DIR_3_RANGE_TAPER
        elif phase != TDD_UL_RX:
            r_val = 0
            tdir = TDD_DIR_4_WAIT_UL_SLOT
        else:
            r_val = 0
            tdir = TDD_DIR_NONE

        self.net_flight = net32
        self.r_ticks = r_val
        self.tdd_dir = tdir

        if self.tick_seeded and tick <= self.last_tick:
            self.trap_latched = True

        if self.trap_latched:
            self.lease_rem = 0
            self.state = GATE_TRAP
            self.voltage_mv = 0
            return (GATE_TRAP, tdir, net32, u64(r_val), 0, 0)

        self.last_tick = tick
        self.tick_seeded = True

        if under_min or over_eff:
            if self.guard_streak < 255:
                self.guard_streak += 1
            if self.guard_streak >= lim:
                self.trap_latched = True
                self.state = GATE_TRAP
            else:
                self.state = GATE_HOLD
            self.lease_rem = 0
            self.voltage_mv = 0
            return (self.state, tdir, net32, u64(r_val), 0, 0)

        if phase != TDD_UL_RX:
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, tdir, net32, u64(r_val), 0, 0)

        self.guard_streak = 0

        if not self.boot_verified:
            self.boot_verified = True
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, tdir, net32, u64(r_val), 0, 0)

        wit_ok = (cid != 0) and (wid != 0) and (wid != cid)
        if not wit_ok:
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, tdir, net32, u64(r_val), 0, 0)

        self.lease_rem = lease
        self.state = GATE_OPEN
        self.voltage_mv = 5000
        return (GATE_OPEN, tdir, net32, u64(r_val), 1, 5000)


def nom(tick: int, net_tof: int = 2130, **kw: int) -> Vector:
    tx = kw.pop("tx40", 10_000)
    rx = kw.pop("rx40", (tx + T_TURNAROUND + net_tof) & TICK_MASK40)
    d = {
        "por": 1, "ev": 1, "ek": 0, "l01": 0,
        "phase": TDD_UL_RX, "pa": 0, "lna": 1, "lock_ok": 1, "sts_ok": 1, "aclr": 50,
        "tx40": tx, "rx40": rx,
        "guard_ticks": 12_000, "tr_sw": 1_000,
        "min_st": 426, "max_fl": 8_525, "hard_fl": 17_050, "lease": 2, "lim": 3,
        "tick": tick, "cid": 10, "wid": 303,
    }
    d.update(kw)
    return (
        d["por"], d["ev"], d["ek"], d["l01"], d["phase"], d["pa"], d["lna"], d["lock_ok"], d["sts_ok"], d["aclr"],
        d["tx40"], d["rx40"], d["guard_ticks"], d["tr_sw"], d["min_st"], d["max_fl"], d["hard_fl"], d["lease"], d["lim"],
        d["tick"], d["cid"], d["wid"],
    )


def build_vectors() -> List[Vector]:
    tx_wrap = 0xFFFFF00000
    rx_wrap = (tx_wrap + T_TURNAROUND + 2130) & TICK_MASK40
    return [
        nom(0, por=0, ev=0),
        nom(1, tx40=tx_wrap, rx40=rx_wrap),
        nom(2, 2130),
        # Leietidsutløp ved radiosillhet (lease=2: syklus 1 holder 5000 mV, syklus 2 utløper til HOLD 0 mV!)
        nom(2, ev=0),
        nom(2, ev=0),
        # Forny OPEN på gyldig UL_RX-ramme
        nom(3, 2130),
        # Krage #1 (G-spillover) -> GUARD_G mellomsyklus (hvitvasker IKKE guard_streak!) -> Krage #2 -> Krage #3 -> TRAP!
        nom(4, 6500, guard_ticks=6_000),
        nom(5, 2130, phase=TDD_GUARD_G, pa=0, lna=0),
        nom(6, 9000),
        nom(7, 200),
        # 2-FF L01-reset -> slipp L01 -> post-L01 replay (tick=3 <= last_tick=7) -> TRAP!
        nom(7, ev=0, l01=1),
        nom(7, ev=0, l01=1),
        nom(7, ev=0, l01=1),
        nom(7, ev=0, l01=0),
        nom(3, 2130),
        # PA aktivert inne i GUARD_G ved eval_valid=0 -> umiddelbar KILL!
        nom(7, ev=0, phase=TDD_GUARD_G, pa=1, lna=0),
        # Trip-free L01 mens ACLR=40 dB (< 45 dB) -> trap_latched forblir 1!
        nom(7, ev=0, l01=1, aclr=40),
        nom(7, ev=0, l01=1, aclr=40),
        nom(7, ev=0, l01=1, aclr=40),
        nom(7, ev=0, l01=0, aclr=50),
        nom(8, 2130),
        # Gyldig 2-FF L01-reset -> oppstarts-HOLD -> OPEN (med 32-bits seq_tick > 65535!) -> STS-feil -> TRAP
        nom(8, ev=0, l01=1),
        nom(8, ev=0, l01=1),
        nom(8, ev=0, l01=1),
        nom(8, ev=0, l01=0),
        nom(70_000, 2130),
        nom(70_001, 2130),
        nom(70_002, 2130, sts_ok=0),
        # Takyonisk Early-Detect spoofing -> KILL, deretter L01 -> null-ToF -> KILL, deretter L01 -> >40 m relé -> KILL
        nom(70_003, tx40=50_000, rx40=(50_000 + T_TURNAROUND - 1) & TICK_MASK40),
        nom(70_003, ev=0, l01=1),
        nom(70_003, ev=0, l01=1),
        nom(70_003, ev=0, l01=1),
        nom(70_003, ev=0, l01=0),
        nom(70_004, 0),
        nom(70_004, ev=0, l01=1),
        nom(70_004, ev=0, l01=1),
        nom(70_004, ev=0, l01=1),
        nom(70_004, ev=0, l01=0),
        nom(70_005, 20_000),
    ]


def parse_lines(stdout: str) -> List[OutTuple]:
    out: List[OutTuple] = []
    for ln in stdout.strip().splitlines():
        ln = ln.strip()
        if not ln.startswith("STEP "):
            continue
        p = ln.split()
        out.append((int(p[2]), int(p[3]), int(p[4]), int(p[5]), int(p[6]), int(p[7])))
    return out


def run_cmd(cmd: List[str], cwd: Path) -> str:
    proc = subprocess.run(cmd, cwd=str(cwd), text=True, capture_output=True)
    if proc.returncode != 0:
        sys.stderr.write(f"COMMAND FAILED: {' '.join(cmd)}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}\n")
        raise SystemExit(1)
    return proc.stdout


def main() -> int:
    vectors = build_vectors()
    py_ctx = PyDw3000TddCtx()
    py_out = [py_ctx.step(v) for v in vectors]

    with tempfile.TemporaryDirectory(prefix="c150_verify_") as td_str:
        td = Path(td_str)

        c_test_bin = td / "test_c150"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only",
                "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(HERE / "test_c150.c"), "-o", str(c_test_bin),
            ],
            cwd=HERE,
        )
        run_cmd([str(c_test_bin)], cwd=HERE)

        asm_path = td / "c150_pure.s"
        run_cmd(["gcc", "-std=c11", "-O2", "-mgeneral-regs-only", "-S", str(HERE / "test_c150.c"), "-o", str(asm_path)], cwd=HERE)
        if re.search(r"%xmm\d+|%ymm\d+", asm_path.read_text(encoding="utf-8")):
            raise RuntimeError("FPU/SIMD (%xmm/%ymm) funnet i kompilert C11-maskinkode!")

        rs_test_bin = td / "test_c150_rs"
        run_cmd(["rustc", "--edition=2021", "--test", str(HERE / "test_c150_test.rs"), "-o", str(rs_test_bin)], cwd=HERE)
        run_cmd([str(rs_test_bin)], cwd=HERE)

        sub_vvp = td / "tb_subcycle.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-Wall",
                "-o", str(sub_vvp),
                str(HERE / "dw3000_tdd_guard_sluice.sv"),
                str(HERE / "dw3000_tdd_guard_spi_top.sv"),
                str(HERE / "tb_dw3000_tdd_guard_sluice.sv"),
            ],
            cwd=HERE,
        )
        if "SUBCYCLE_DW150_TDD_CUT_PASS" not in run_cmd(["vvp", str(sub_vvp)], cwd=HERE):
            raise RuntimeError("Sub-syklus og SPI-topp test sviktet i RTL!")

        vec_c_rows = ",\n".join(
            "    {" + ", ".join(f"UINT64_C({x})" if idx in (10, 11) else str(x) for idx, x in enumerate(v)) + "}"
            for v in vectors
        )
        c_drv = td / "c_parity.c"
        c_drv.write_text(
            f"""#include <inttypes.h>
#include <stdio.h>
#include "dw3000_tdd_guard_sluice.h"

typedef struct {{
    int por, ev, ek, l01;
    uint8_t phase;
    int pa, lna, lock_ok, sts_ok;
    uint8_t aclr;
    uint64_t tx40, rx40;
    uint32_t guard_ticks;
    uint16_t tr_sw;
    uint32_t min_st, max_fl, hard_fl;
    uint16_t lease;
    uint8_t lim;
    uint32_t tick, cid, wid;
}} row_t;

static const row_t ROWS[] = {{
{vec_c_rows}
}};

int main(void) {{
    dw3000_tdd_ctx_t ctx;
    dw3000_tdd_init(&ctx);
    size_t n = sizeof(ROWS) / sizeof(ROWS[0]);
    for (size_t i = 0; i < n; ++i) {{
        const row_t *r = &ROWS[i];
        dw3000_tdd_in_t s = {{
            .eval_valid = (r->ev != 0), .ext_kill_in = (r->ek != 0), .l01_key_raw = (r->l01 != 0),
            .tdd_phase = r->phase, .pa_tx_en = (r->pa != 0), .lna_rx_en = (r->lna != 0),
            .carrier_lock_ok = (r->lock_ok != 0), .sts_quality_ok = (r->sts_ok != 0),
            .aclr_db = r->aclr, .t_tx_ticks = r->tx40, .t_rx_ticks = r->rx40,
            .tdd_guard_ticks = r->guard_ticks, .tr_switch_ticks = r->tr_sw,
            .min_standoff_ticks = r->min_st, .max_flight_ticks = r->max_fl,
            .hard_kill_flight_ticks = r->hard_fl, .lease_cycles = r->lease, .guard_trap_lim = r->lim,
            .seq_tick = r->tick, .cand_id = r->cid, .wit_id = r->wid
        }};
        if (r->por == 0) {{
            dw3000_tdd_ctx_t tmp;
            dw3000_tdd_init(&tmp);
            uint8_t chk = dw3000_tdd_step(&tmp, &s);
            dw3000_tdd_init(&ctx);
            uint8_t st = (chk == DW150_GATE_KILL) ? DW150_GATE_KILL : ctx.state;
            printf("STEP %zu %u 0 0 0 0 0\\n", i, (unsigned)st);
            continue;
        }}
        uint8_t st = dw3000_tdd_step(&ctx, &s);
        unsigned act = (ctx.voltage_mv == 5000u) ? 1u : 0u;
        printf("STEP %zu %u %u %" PRIu32 " %" PRIu64 " %u %u\\n",
               i, (unsigned)st, (unsigned)ctx.tdd_dir, ctx.net_flight_ticks,
               (uint64_t)ctx.r_ticks, act, (unsigned)ctx.voltage_mv);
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

        vec_rs_rows = ",\n".join("    [" + ", ".join(str(x) for x in v) + "]" for v in vectors)
        rs_drv = td / "rs_parity.rs"
        rs_drv.write_text(
            f"""#![forbid(unsafe_code)]
#[path = "{HERE / 'dw3000_tdd_guard_sluice.rs'}"]
mod tdd;
use tdd::{{Dw3000TddCtx, Dw3000TddIn, GATE_KILL}};

const ROWS: &[[u64; 22]] = &[
{vec_rs_rows}
];

fn main() {{
    let mut ctx = Dw3000TddCtx::new();
    for (i, r) in ROWS.iter().enumerate() {{
        let s = Dw3000TddIn {{
            eval_valid: r[1] != 0, ext_kill_in: r[2] != 0, l01_key_raw: r[3] != 0,
            tdd_phase: r[4] as u8, pa_tx_en: r[5] != 0, lna_rx_en: r[6] != 0,
            carrier_lock_ok: r[7] != 0, sts_quality_ok: r[8] != 0,
            aclr_db: r[9] as u8, t_tx_ticks: r[10], t_rx_ticks: r[11],
            tdd_guard_ticks: r[12] as u32, tr_switch_ticks: r[13] as u16,
            min_standoff_ticks: r[14] as u32, max_flight_ticks: r[15] as u32,
            hard_kill_flight_ticks: r[16] as u32, lease_cycles: r[17] as u16, guard_trap_lim: r[18] as u8,
            seq_tick: r[19] as u32, cand_id: r[20] as u32, wit_id: r[21] as u32,
        }};
        if r[0] == 0 {{
            let mut tmp = Dw3000TddCtx::new();
            let chk = tmp.step(&s);
            ctx = Dw3000TddCtx::new();
            let st = if chk == GATE_KILL {{ GATE_KILL }} else {{ ctx.state }};
            println!("STEP {{}} {{}} 0 0 0 0 0", i, st);
            continue;
        }}
        let st = ctx.step(&s);
        let act: u8 = if ctx.voltage_mv == 5000 {{ 1 }} else {{ 0 }};
        println!("STEP {{}} {{}} {{}} {{}} {{}} {{}} {{}}",
                 i, st, ctx.tdd_dir, ctx.net_flight_ticks, ctx.r_ticks as u64, act, ctx.voltage_mv);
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
            (
                por, ev, ek, l01, phase, pa, lna, lock_ok, sts_ok, aclr,
                tx40, rx40, guard_ticks, tr_sw, min_st, max_fl, hard_fl, lease, lim, tick, cid, wid,
            ) = v
            sv_steps.append(
                f"        por_rst_n=1'b{por}; eval_valid=1'b{ev}; ext_kill_in=1'b{ek}; l01_key_raw=1'b{l01};\n"
                f"        tdd_phase=2'd{phase}; pa_tx_en=1'b{pa}; lna_rx_en=1'b{lna}; carrier_lock_ok=1'b{lock_ok}; sts_quality_ok=1'b{sts_ok};\n"
                f"        aclr_db=8'd{aclr}; t_tx_ticks=40'd{tx40}; t_rx_ticks=40'd{rx40};\n"
                f"        tdd_guard_ticks=32'd{guard_ticks}; tr_switch_ticks=16'd{tr_sw}; lease_cycles=16'd{lease};\n"
                f"        min_standoff_ticks=32'd{min_st}; max_flight_ticks=32'd{max_fl}; hard_kill_flight_ticks=32'd{hard_fl};\n"
                f"        guard_trap_lim=8'd{lim}; seq_tick=32'd{tick}; cand_id=32'd{cid}; wit_id=32'd{wid};\n"
                f"        #5; clk=1'b1; #5; clk=1'b0; #1;\n"
                f'        $display("STEP {idx} %0d %0d %0d %0d %0d %0d", state_out, tdd_dir_out, net_flight_out, $unsigned(r_ticks_out), actuate_5v, voltage_mv_out);'
            )

        tb_par = td / "tb_parity.sv"
        tb_par.write_text(
            "`timescale 1ns/1ps\nmodule tb_parity;\n"
            "    reg clk=1'b0, por_rst_n=1'b1, eval_valid=1'b0, ext_kill_in=1'b0, l01_key_raw=1'b0;\n"
            "    reg [1:0] tdd_phase;\n"
            "    reg pa_tx_en, lna_rx_en, carrier_lock_ok, sts_quality_ok;\n"
            "    reg [7:0] aclr_db, guard_trap_lim;\n"
            "    reg [39:0] t_tx_ticks, t_rx_ticks;\n"
            "    reg [31:0] tdd_guard_ticks, min_standoff_ticks, max_flight_ticks, hard_kill_flight_ticks, seq_tick, cand_id, wit_id;\n"
            "    reg [15:0] tr_switch_ticks, lease_cycles;\n"
            "    wire [7:0] state_out, tdd_dir_out;\n"
            "    wire [31:0] net_flight_out;\n"
            "    wire signed [63:0] r_ticks_out;\n"
            "    wire actuate_5v;\n"
            "    wire [15:0] voltage_mv_out;\n"
            "    dw3000_tdd_guard_sluice dut (\n"
            "        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid), .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw),\n"
            "        .tdd_phase(tdd_phase), .pa_tx_en(pa_tx_en), .lna_rx_en(lna_rx_en), .carrier_lock_ok(carrier_lock_ok), .sts_quality_ok(sts_quality_ok),\n"
            "        .aclr_db(aclr_db), .t_tx_ticks(t_tx_ticks), .t_rx_ticks(t_rx_ticks), .tdd_guard_ticks(tdd_guard_ticks), .tr_switch_ticks(tr_switch_ticks),\n"
            "        .min_standoff_ticks(min_standoff_ticks), .max_flight_ticks(max_flight_ticks), .hard_kill_flight_ticks(hard_kill_flight_ticks), .lease_cycles(lease_cycles),\n"
            "        .guard_trap_lim(guard_trap_lim), .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),\n"
            "        .state_out(state_out), .tdd_dir_out(tdd_dir_out), .net_flight_out(net_flight_out),\n"
            "        .r_ticks_out(r_ticks_out), .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)\n"
            "    );\n"
            "    initial begin\n"
            + "\n".join(sv_steps)
            + "\n        $finish;\n    end\nendmodule\n",
            encoding="utf-8",
        )

        rtl_vvp = td / "rtl_par.vvp"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(HERE / "dw3000_tdd_guard_sluice.sv"), str(tb_par)], cwd=HERE)
        rtl_out = parse_lines(run_cmd(["vvp", str(rtl_vvp)], cwd=HERE))

        gate_v = td / "gate_netlist.v"
        core_stat = run_cmd(
            [
                "yosys", "-p",
                f"read_verilog -sv {HERE / 'dw3000_tdd_guard_sluice.sv'}; "
                f"synth_ice40 -top dw3000_tdd_guard_sluice; stat; write_verilog -noattr {gate_v}",
            ],
            cwd=HERE,
        )
        stat_tail = core_stat.split("Printing statistics.")[-1]
        if re.search(r"SB_MAC16\s+\d+", stat_tail):
            raise RuntimeError("SB_MAC16 DSP funnet i CARBON 150 — skal vaere 0 DSP!")
        m_lut = re.search(r"SB_LUT4\s+(\d+)", stat_tail)
        core_luts = int(m_lut.group(1)) if m_lut else -1

        gate_vvp = td / "gate_par.vvp"
        run_cmd(
            ["iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", "-DSYNTHESIS", "-o", str(gate_vvp), str(CELLS_SIM), str(gate_v), str(tb_par)],
            cwd=HERE,
        )
        gate_out = parse_lines(run_cmd(["vvp", str(gate_vvp)], cwd=HERE))

        if not (len(py_out) == len(c_out) == len(rs_out) == len(rtl_out) == len(gate_out) == len(vectors)):
            raise RuntimeError("Ulik lengde pa utgangsvektorer!")

        xor_acc = 0
        for idx in range(len(vectors)):
            for a, b in ((py_out[idx], c_out[idx]), (py_out[idx], rs_out[idx]), (py_out[idx], rtl_out[idx]), (py_out[idx], gate_out[idx])):
                for x, y in zip(a, b):
                    xor_acc |= (x ^ y)
            if not (py_out[idx] == c_out[idx] == rs_out[idx] == rtl_out[idx] == gate_out[idx]):
                raise AssertionError(
                    f"PARITETSAVVIK pa syklus {idx}:\n"
                    f"  PY  : {py_out[idx]}\n  C11 : {c_out[idx]}\n"
                    f"  RUST: {rs_out[idx]}\n  RTL : {rtl_out[idx]}\n  GATE: {gate_out[idx]}"
                )

        top_json = td / "spi_top.json"
        top_asc = td / "spi_top.asc"
        sta_rpt = td / "icetime.rpt"
        run_cmd(
            [
                "yosys", "-q", "-p",
                f"read_verilog -sv {HERE / 'dw3000_tdd_guard_sluice.sv'} {HERE / 'dw3000_tdd_guard_spi_top.sv'}; "
                f"synth_ice40 -top dw3000_tdd_guard_spi_top -json {top_json}",
            ],
            cwd=HERE,
        )
        pnr_proc = subprocess.run(
            [
                "nextpnr-ice40", "--up5k", "--package", "sg48",
                "--pcf", str(HERE / "ice40up5k_sg48.pcf"),
                "--json", str(top_json), "--asc", str(top_asc),
                "--freq", "12",
            ],
            cwd=str(HERE), text=True, capture_output=True,
        )
        if pnr_proc.returncode != 0:
            sys.stderr.write(f"NEXTPNR FAILED:\n{pnr_proc.stderr}\n")
            raise SystemExit(1)

        m_npnr = re.findall(r"Max frequency for clock[^:]*:\s*([0-9]+\.[0-9]+)\s*MHz", pnr_proc.stderr + "\n" + pnr_proc.stdout)
        fmax_npnr = f"{m_npnr[0]} MHz" if m_npnr else "PASS"

        sta_out = run_cmd(["icetime", "-d", "up5k", "-P", "sg48", "-r", str(sta_rpt), str(top_asc)], cwd=HERE)
        m_freq = re.search(r"\(([0-9]+\.[0-9]+)\s*MHz\)", sta_out)
        fmax_sta = f"{m_freq.group(1)} MHz" if m_freq else "PASS"

        lc_line = ""
        for ln in (pnr_proc.stderr + "\n" + pnr_proc.stdout).splitlines():
            if "ICESTORM_LC:" in ln:
                lc_line = ln.strip()
                break

        print(
            f"[CARBON 150 v1.1 PASS] {len(vectors)}/{len(vectors)} sykluser 5-veis XOR == {xor_acc} | "
            f"Kjerne={core_luts} SB_LUT4 (0 DSP) | SG48 P&R ({lc_line}, Fmax={fmax_npnr}) | icetime STA: {fmax_sta}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
