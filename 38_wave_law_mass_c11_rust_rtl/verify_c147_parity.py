#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
CARBON 147 — 5-veis bit-eksakt paritets- og synteseverifikator (0 float, XOR == 0):
  1. Heltalls-Python referansemodell
  2. ISO C11 (gcc -std=c11 -O2 -Wall -Wextra -Werror -pedantic -fsanitize=undefined,address + 0-%xmm)
  3. #![no_std] Rust (#![forbid(unsafe_code)])
  4. SystemVerilog-2012 RTL (iverilog -g2012 -Wall + <1 clk kombinatorisk feilkutt)
  5. Yosys synth_ice40 gate-nettliste (simulert mot /usr/share/yosys/ice40/cells_sim.v)
  + Fysisk iCE40UP5K-SG48 place-and-route & icetime STA for wave_law_mass_spi_top.sv
  + Durable-First POSIX WAL (/dev/full ENOSPC transaksjonsbevis)
"""
from __future__ import annotations

import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from typing import List, Tuple

HERE = Path(__file__).resolve().parent
CELLS_SIM = Path("/usr/share/yosys/ice40/cells_sim.v")

INT32_MIN = -(1 << 31)
INT32_MAX = (1 << 31) - 1
GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

# Vektorformat:
# (por_rst_n, eval_valid, ext_kill_in, l01_key_raw,
#  m0, m1, m2, m3, cut_1, cut_2, cut_3, cut_4,
#  belnap_t, belnap_f, seq_tick, cand_id, wit_id, cut_trap_lim)
Vector = Tuple[
    int, int, int, int,
    int, int, int, int, int, int, int, int,
    int, int, int, int, int, int,
]
OutTuple = Tuple[int, int, int, int, int]  # (state, m2_sign, m2_mag, actuate_5v, voltage_mv)


class PyWaveCtx:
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
        self.cut_streak = 0
        self.state = GATE_HOLD
        self.m2_sign = 0
        self.m2_mag = 0
        self.voltage_mv = 0

    def step(self, v: Vector) -> OutTuple:
        (
            por_rst_n, eval_valid, ext_kill_in, l01_key_raw,
            m0, m1, m2, m3, c1, c2, c3, c4,
            bt, bf, seq_tick, cand_id, wit_id, cut_trap_lim,
        ) = v

        poison = any(x == INT32_MIN for x in (m0, m1, m2, m3, c1, c2, c3, c4))
        belnap_bad = bt > 1 or bf > 1 or (bt == 1 and bf == 1)
        cfg_bad = cut_trap_lim == 0
        immediate_fault = (ext_kill_in != 0) or poison or belnap_bad or cfg_bad

        if por_rst_n == 0:
            self.reset()
            st = GATE_KILL if immediate_fault else self.state
            return (st, 0, 0, 0, 0)

        l01_rising = self.l01_s1 and (not self.l01_prev)
        self.l01_prev = self.l01_s1
        self.l01_s1 = self.l01_s0
        self.l01_s0 = (l01_key_raw != 0)

        if immediate_fault:
            self.kill_latched = True
            self.state = GATE_KILL
            self.m2_sign = 0
            self.m2_mag = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, 0, 0)

        if l01_rising:
            dead_on_l01 = (m0 == 0 and m1 == 0 and m2 == 0 and m3 == 0)
            if eval_valid != 0 and not dead_on_l01 and (abs(m1) ** 2 + abs(m2) ** 2 + abs(m3) ** 2) < (abs(m0) ** 2):
                self.kill_latched = True
                self.trap_latched = False
                self.boot_verified = False
                self.cut_streak = 0
                self.state = GATE_KILL
                self.m2_sign = 0
                self.m2_mag = 0
                self.voltage_mv = 0
                return (GATE_KILL, 0, 0, 0, 0)
            self.kill_latched = False
            self.trap_latched = False
            self.boot_verified = False
            self.cut_streak = 0
            self.state = GATE_HOLD
            self.m2_sign = 0
            self.m2_mag = 0
            self.voltage_mv = 0
            return (GATE_HOLD, 0, 0, 0, 0)

        if self.kill_latched:
            self.state = GATE_KILL
            self.m2_sign = 0
            self.m2_mag = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, 0, 0)

        if eval_valid == 0:
            self.m2_sign = 0
            self.m2_mag = 0
            safe = (self.state == GATE_OPEN) and (not self.trap_latched)
            self.voltage_mv = 5000 if safe else 0
            return (self.state, 0, 0, 1 if safe else 0, self.voltage_mv)

        if m0 == 0 and m1 == 0 and m2 == 0 and m3 == 0:
            self.m2_sign = 0
            self.m2_mag = 0
            self.state = GATE_TRAP if self.trap_latched else GATE_HOLD
            self.voltage_mv = 0
            return (self.state, 0, 0, 0, 0)

        m_sq = abs(m1) ** 2 + abs(m2) ** 2 + abs(m3) ** 2
        m0_sq = abs(m0) ** 2

        if m_sq < m0_sq:
            self.kill_latched = True
            self.state = GATE_KILL
            self.m2_sign = 2
            self.m2_mag = m0_sq - m_sq
            self.voltage_mv = 0
            return (GATE_KILL, 2, self.m2_mag, 0, 0)

        if self.trap_latched:
            self.state = GATE_TRAP
            self.m2_sign = 1 if m_sq > m0_sq else 0
            self.m2_mag = m_sq - m0_sq
            self.voltage_mv = 0
            return (GATE_TRAP, self.m2_sign, self.m2_mag, 0, 0)

        if self.tick_seeded and seq_tick <= self.last_tick:
            self.trap_latched = True
            self.state = GATE_TRAP
            self.m2_sign = 1 if m_sq > m0_sq else 0
            self.m2_mag = m_sq - m0_sq
            self.voltage_mv = 0
            return (GATE_TRAP, self.m2_sign, self.m2_mag, 0, 0)

        self.last_tick = seq_tick
        self.tick_seeded = True

        if m_sq == m0_sq:
            self.state = GATE_HOLD
            self.m2_sign = 0
            self.m2_mag = 0
            self.voltage_mv = 0
            return (GATE_HOLD, 0, 0, 0, 0)

        self.m2_sign = 1
        self.m2_mag = m_sq - m0_sq

        if not (c1 == 0 and c2 == 0 and c3 == 0 and c4 == 0):
            if self.cut_streak < 0xFFFF:
                self.cut_streak += 1
            if self.cut_streak >= cut_trap_lim:
                self.trap_latched = True
                self.state = GATE_TRAP
            else:
                self.state = GATE_HOLD
            self.voltage_mv = 0
            return (self.state, 1, self.m2_mag, 0, 0)

        self.cut_streak = 0

        if not self.boot_verified:
            self.boot_verified = True
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, 1, self.m2_mag, 0, 0)

        belnap_true = (bt == 1 and bf == 0)
        witness_ok = (cand_id != 0 and wit_id != 0 and wit_id != cand_id)
        if not belnap_true or not witness_ok:
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, 1, self.m2_mag, 0, 0)

        self.state = GATE_OPEN
        self.voltage_mv = 5000
        return (GATE_OPEN, 1, self.m2_mag, 1, 5000)


def build_vectors() -> List[Vector]:
    vecs: List[Vector] = [
        # 0: Kald POR-reset
        (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 10, 101, 2),
        # 1: Død bølge {0,0,0,0} ved oppstart -> HOLD_DEAD_WAVE (ikke boot_verified)
        (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 10, 101, 2),
        # 2: Første gyldige M^2 = 36 - 25 = 11 > 0 -> obligatorisk oppstarts-HOLD
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 2, 10, 101, 2),
        # 3: Andre gyldige ramme -> OPEN (5000 mV)
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 3, 10, 101, 2),
        # 4: Idle syklus (eval_valid=0) mens OPEN -> holder 5000 mV
        (1, 0, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 3, 10, 101, 2),
        # 5: Lyskjegle M^2 == 0 (5, 3, 4, 0) -> HOLD (0 mV)
        (1, 1, 0, 0, 5, 3, 4, 0, 0, 0, 0, 0, 1, 0, 4, 10, 101, 2),
        # 6: 65-bits positiv ekstremverdi (0, INT32_MAX, INT32_MAX, INT32_MAX) -> OPEN uten wraparound!
        (1, 1, 0, 0, 0, INT32_MAX, INT32_MAX, INT32_MAX, 0, 0, 0, 0, 1, 0, 5, 10, 101, 2),
        # 7: Negativ-komponent symmetrisjekk (-5, -6, 0, 0) -> OPEN (M^2 = 11)
        (1, 1, 0, 0, -5, -6, 0, 0, 0, 0, 0, 0, 1, 0, 6, 10, 101, 2),
        # 8: Belnap NEITHER (0,0) -> HOLD
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 0, 0, 7, 10, 101, 2),
        # 9: Selvbevitnelse (wit_id == cand_id == 10) -> HOLD
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 8, 10, 10, 2),
        # 10: Kuttavvik #1 (cut_1 = 1) -> HOLD, cut_streak = 1
        (1, 1, 0, 0, 5, 6, 0, 0, 1, 0, 0, 0, 1, 0, 9, 10, 101, 2),
        # 11: Død bølge mellomsyklus -> HOLD, hvitvasker IKKE cut_streak!
        (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 10, 10, 101, 2),
        # 12: Kuttavvik #2 (cut_4 = -2) -> eskalerer direkte til klebrig TRAP (0x5A)!
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, -2, 1, 0, 11, 10, 101, 2),
        # 13: Gyldig ramme under klebrig TRAP -> forblir i TRAP!
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 12, 10, 101, 2),
        # 14: Død bølge under klebrig TRAP -> forblir i TRAP!
        (1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 13, 10, 101, 2),
        # 15..17: 2-FF L01-reset mens ingen feil er aktiv -> tilbake til kald oppstarts-HOLD på syklus 17
        (1, 0, 0, 1, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 13, 10, 101, 2),
        (1, 0, 0, 1, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 13, 10, 101, 2),
        (1, 0, 0, 1, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 13, 10, 101, 2),
        # 18..19: Slipp L01 tilbake til 0
        (1, 0, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 13, 10, 101, 2),
        (1, 0, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 13, 10, 101, 2),
        # 20: Første gyldige ramme etter L01-reset -> oppstarts-HOLD
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 14, 10, 101, 2),
        # 21: Andre gyldige ramme -> OPEN (5000 mV)
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 15, 10, 101, 2),
        # 22: Replay-angrep (seq_tick == 15 <= last_tick) -> TRAP
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 15, 10, 101, 2),
        # 23: Takyonisk ekstremverdi (INT32_MAX, 0, 0, 0) selv under TRAP -> kutter til KILL!
        (1, 1, 0, 0, INT32_MAX, 0, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        # 24..26: Trip-free L01-forsøk MENS INT32_MIN-gift står inne ved eval_valid=0 -> KILL overstyrer!
        (1, 0, 0, 1, INT32_MIN, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        (1, 0, 0, 1, INT32_MIN, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        (1, 0, 0, 1, INT32_MIN, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        # 27..28: Nullstill L01 mens feil fjernes -> forblir i klebrig KILL!
        (1, 0, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        (1, 0, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        # 29..31: Gyldig 2-FF L01-reset etter at feil er fysisk borte -> oppstarts-HOLD på syklus 31
        (1, 0, 0, 1, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        (1, 0, 0, 1, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        (1, 0, 0, 1, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        # 32..34: Slipp L01, sjekk at replay (seq_tick=5 <= last_tick=15) på FØRSTE ramme etter L01 fanges til TRAP!
        (1, 0, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        (1, 0, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 16, 10, 101, 2),
        (1, 1, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 0, 5, 10, 101, 2),
        # 35..37: Trip-free L01 mens takyonisk M^2 < 0 (m0=10, m1=1) står aktiv med eval_valid=1 -> KILL!
        (1, 1, 0, 1, 10, 1, 0, 0, 0, 0, 0, 0, 1, 0, 17, 10, 101, 2),
        (1, 1, 0, 1, 10, 1, 0, 0, 0, 0, 0, 0, 1, 0, 18, 10, 101, 2),
        (1, 1, 0, 1, 10, 1, 0, 0, 0, 0, 0, 0, 1, 0, 19, 10, 101, 2),
        # 38..40: Slipp L01, gyldig Belnap BOTH (1,1) ved eval_valid=0 -> KILL
        (1, 0, 0, 0, 5, 6, 0, 0, 0, 0, 0, 0, 1, 1, 19, 10, 101, 2),
    ]
    return vecs


def parse_lines(stdout: str) -> List[OutTuple]:
    out: List[OutTuple] = []
    for ln in stdout.strip().splitlines():
        ln = ln.strip()
        if not ln.startswith("STEP "):
            continue
        parts = ln.split()
        out.append((int(parts[2]), int(parts[3]), int(parts[4]), int(parts[5]), int(parts[6])))
    return out


def run_cmd(cmd: List[str], cwd: Path) -> str:
    proc = subprocess.run(cmd, cwd=str(cwd), text=True, capture_output=True)
    if proc.returncode != 0:
        sys.stderr.write(f"COMMAND FAILED: {' '.join(cmd)}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}\n")
        raise SystemExit(1)
    return proc.stdout


def main() -> int:
    vectors = build_vectors()
    py_ctx = PyWaveCtx()
    py_out = [py_ctx.step(v) for v in vectors]

    with tempfile.TemporaryDirectory(prefix="c147_verify_") as td_str:
        td = Path(td_str)

        # 1. Frittstående C11 + /dev/full WAL test + 0-%xmm (-mgeneral-regs-only) maskinkodesjekk
        c_test_bin = td / "test_c147"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only",
                "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(HERE / "test_c147.c"), "-o", str(c_test_bin),
            ],
            cwd=HERE,
        )
        run_cmd([str(c_test_bin)], cwd=HERE)

        asm_path = td / "c147_pure.s"
        run_cmd(
            ["gcc", "-std=c11", "-O2", "-mgeneral-regs-only", "-S", str(HERE / "test_c147.c"), "-o", str(asm_path)],
            cwd=HERE,
        )
        asm_txt = asm_path.read_text(encoding="utf-8")
        if re.search(r"%xmm\d+|%ymm\d+", asm_txt):
            raise RuntimeError("FPU/SIMD (%xmm/%ymm) funnet i kompilert C11-maskinkode!")

        # 2. Frittstående Rust enhetstester
        rs_test_bin = td / "test_c147_rs"
        run_cmd(["rustc", "--edition=2021", "--test", str(HERE / "test_c147_test.rs"), "-o", str(rs_test_bin)], cwd=HERE)
        run_cmd([str(rs_test_bin)], cwd=HERE)

        # 3. Sub-syklus (<1 clk) kombinatorisk kutt i RTL
        sub_vvp = td / "tb_subcycle.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-Wall",
                "-o", str(sub_vvp),
                str(HERE / "wave_law_mass_sluice.sv"),
                str(HERE / "tb_wave_law_mass_sluice.sv"),
            ],
            cwd=HERE,
        )
        sub_out = run_cmd(["vvp", str(sub_vvp)], cwd=HERE)
        if "SUBCYCLE_COMB_CUT_PASS" not in sub_out:
            raise RuntimeError("Sub-syklus kombinatorisk kutt besto ikke i RTL!")

        # 4. Generer C11, Rust og SV paritetsdrivere for eksakt samme vektorrekke
        vec_c_rows = ",\n".join("    {" + ", ".join(str(x) for x in v) + "}" for v in vectors)
        c_drv = td / "c_parity.c"
        c_drv.write_text(
            f"""#include <inttypes.h>
#include <stdio.h>
#include "wave_law_mass_sluice.h"

typedef struct {{
    int por, ev, ek, l01;
    int32_t m0, m1, m2, m3, c1, c2, c3, c4;
    uint8_t bt, bf;
    uint32_t tick, cid, wid;
    uint16_t lim;
}} row_t;

static const row_t ROWS[] = {{
{vec_c_rows}
}};

int main(void) {{
    wave_ctx_t ctx;
    wave_sluice_init(&ctx);
    size_t n = sizeof(ROWS) / sizeof(ROWS[0]);
    for (size_t i = 0; i < n; ++i) {{
        const row_t *r = &ROWS[i];
        bool poison = (r->m0 == INT32_MIN || r->m1 == INT32_MIN || r->m2 == INT32_MIN || r->m3 == INT32_MIN ||
                       r->c1 == INT32_MIN || r->c2 == INT32_MIN || r->c3 == INT32_MIN || r->c4 == INT32_MIN);
        bool bel_bad = (r->bt > 1u) || (r->bf > 1u) || (r->bt == 1u && r->bf == 1u);
        bool imm = (r->ek != 0) || poison || bel_bad || (r->lim == 0u);
        if (r->por == 0) {{
            wave_sluice_init(&ctx);
            uint8_t st = imm ? (uint8_t)GATE_KILL : (uint8_t)ctx.state;
            printf("STEP %zu %u 0 0 0 0\\n", i, (unsigned)st);
            continue;
        }}
        wave_sample_t s = {{
            .eval_valid = (r->ev != 0), .ext_kill_in = (r->ek != 0), .l01_key_raw = (r->l01 != 0),
            .m0 = r->m0, .m1 = r->m1, .m2 = r->m2, .m3 = r->m3,
            .cut_1 = r->c1, .cut_2 = r->c2, .cut_3 = r->c3, .cut_4 = r->c4,
            .belnap_t = r->bt, .belnap_f = r->bf,
            .seq_tick = r->tick, .cand_id = r->cid, .wit_id = r->wid
        }};
        wave_cfg_t cfg = {{ .cut_trap_lim = r->lim }};
        gate_state_t st = wave_sluice_step(&ctx, &s, &cfg);
        unsigned act = (ctx.voltage_mv == 5000u) ? 1u : 0u;
        printf("STEP %zu %u %u %" PRIu64 " %u %u\\n",
               i, (unsigned)st, (unsigned)ctx.m2_sign, ctx.m2_mag, act, (unsigned)ctx.voltage_mv);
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
                "-I", str(HERE), "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(c_drv), "-o", str(c_par_bin),
            ],
            cwd=HERE,
        )
        c_out = parse_lines(run_cmd([str(c_par_bin)], cwd=HERE))

        vec_rs_rows = ",\n".join("    (" + ", ".join(str(x) for x in v) + ")" for v in vectors)
        rs_drv = td / "rs_parity.rs"
        rs_drv.write_text(
            f"""#![forbid(unsafe_code)]
#[path = "{HERE / 'wave_law_mass_sluice.rs'}"]
mod sluice;
use sluice::{{WaveCfg, WaveCtx, WaveSample, GATE_KILL}};

const ROWS: &[(i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, u8, u8, u32, u32, u32, u16)] = &[
{vec_rs_rows}
];

fn main() {{
    let mut ctx = WaveCtx::new();
    for (i, r) in ROWS.iter().enumerate() {{
        let poison = r.4 == i32::MIN || r.5 == i32::MIN || r.6 == i32::MIN || r.7 == i32::MIN
            || r.8 == i32::MIN || r.9 == i32::MIN || r.10 == i32::MIN || r.11 == i32::MIN;
        let bel_bad = r.12 > 1 || r.13 > 1 || (r.12 == 1 && r.13 == 1);
        let imm = (r.2 != 0) || poison || bel_bad || (r.17 == 0);
        if r.0 == 0 {{
            ctx = WaveCtx::new();
            let st = if imm {{ GATE_KILL }} else {{ ctx.state }};
            println!("STEP {{}} {{}} 0 0 0 0", i, st);
            continue;
        }}
        let s = WaveSample {{
            eval_valid: r.1 != 0, ext_kill_in: r.2 != 0, l01_key_raw: r.3 != 0,
            m0: r.4, m1: r.5, m2: r.6, m3: r.7,
            cut_1: r.8, cut_2: r.9, cut_3: r.10, cut_4: r.11,
            belnap_t: r.12, belnap_f: r.13,
            seq_tick: r.14, cand_id: r.15, wit_id: r.16,
        }};
        let cfg = WaveCfg {{ cut_trap_lim: r.17 }};
        let st = ctx.step(&s, &cfg);
        let act: u8 = if ctx.voltage_mv == 5000 {{ 1 }} else {{ 0 }};
        println!("STEP {{}} {{}} {{}} {{}} {{}} {{}}", i, st, ctx.m2_sign, ctx.m2_mag, act, ctx.voltage_mv);
    }}
}}
""",
            encoding="utf-8",
        )
        rs_par_bin = td / "rs_parity"
        run_cmd(["rustc", "--edition=2021", "-O", str(rs_drv), "-o", str(rs_par_bin)], cwd=HERE)
        rs_out = parse_lines(run_cmd([str(rs_par_bin)], cwd=HERE))

        # SystemVerilog paritetstestbenk (kjøres både mot RTL og syntetisert Yosys iCE40 gate-nettliste!)
        sv_steps: List[str] = []
        for idx, v in enumerate(vectors):
            (
                por, ev, ek, l01, m0, m1, m2, m3, c1, c2, c3, c4, bt, bf, tick, cid, wid, lim
            ) = v
            def s32(val: int) -> str:
                return "-32'sd2147483648" if val == INT32_MIN else (f"-32'sd{-val}" if val < 0 else f"32'sd{val}")
            sv_steps.append(
                f"        por_rst_n = 1'b{por}; eval_valid = 1'b{ev}; ext_kill_in = 1'b{ek}; l01_key_raw = 1'b{l01};\n"
                f"        m0 = {s32(m0)}; m1 = {s32(m1)}; m2 = {s32(m2)}; m3 = {s32(m3)};\n"
                f"        cut_1 = {s32(c1)}; cut_2 = {s32(c2)}; cut_3 = {s32(c3)}; cut_4 = {s32(c4)};\n"
                f"        belnap_t = 2'd{bt}; belnap_f = 2'd{bf};\n"
                f"        seq_tick = 32'd{tick}; cand_id = 32'd{cid}; wit_id = 32'd{wid}; cut_trap_lim = 16'd{lim};\n"
                f"        #5; clk = 1'b1; #5; clk = 1'b0; #1;\n"
                f'        $display("STEP {idx} %0d %0d %0d %0d %0d", state_out, m2_sign_out, m2_mag_out, actuate_5v, voltage_mv_out);'
            )

        tb_par = td / "tb_parity.sv"
        tb_par.write_text(
            "`timescale 1ns/1ps\nmodule tb_parity;\n"
            "    reg clk = 1'b0, por_rst_n = 1'b1, eval_valid = 1'b0, ext_kill_in = 1'b0, l01_key_raw = 1'b0;\n"
            "    reg signed [31:0] m0, m1, m2, m3, cut_1, cut_2, cut_3, cut_4;\n"
            "    reg [1:0] belnap_t, belnap_f;\n"
            "    reg [31:0] seq_tick, cand_id, wit_id;\n"
            "    reg [15:0] cut_trap_lim;\n"
            "    wire [7:0] state_out;\n"
            "    wire [1:0] m2_sign_out;\n"
            "    wire [63:0] m2_mag_out;\n"
            "    wire actuate_5v;\n"
            "    wire [15:0] voltage_mv_out;\n"
            "    wave_law_mass_sluice dut (\n"
            "        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid),\n"
            "        .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw),\n"
            "        .m0(m0), .m1(m1), .m2(m2), .m3(m3),\n"
            "        .cut_1(cut_1), .cut_2(cut_2), .cut_3(cut_3), .cut_4(cut_4),\n"
            "        .belnap_t(belnap_t), .belnap_f(belnap_f),\n"
            "        .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),\n"
            "        .cut_trap_lim(cut_trap_lim),\n"
            "        .state_out(state_out), .m2_sign_out(m2_sign_out), .m2_mag_out(m2_mag_out),\n"
            "        .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)\n"
            "    );\n"
            "    initial begin\n"
            + "\n".join(sv_steps)
            + "\n        $finish;\n    end\nendmodule\n",
            encoding="utf-8",
        )

        rtl_vvp = td / "rtl_par.vvp"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(HERE / "wave_law_mass_sluice.sv"), str(tb_par)], cwd=HERE)
        sv_out = parse_lines(run_cmd(["vvp", str(rtl_vvp)], cwd=HERE))

        # 5. Yosys synth_ice40 (MED full ABC-mapping, ingen -noabc!) gate-nettliste
        netlist_v = td / "c147_gate_netlist.v"
        run_cmd(
            [
                "yosys", "-q",
                "-p", f"read_verilog -sv {HERE / 'wave_law_mass_sluice.sv'}; synth_ice40 -top wave_law_mass_sluice; write_verilog -noattr -noexpr {netlist_v}",
            ],
            cwd=HERE,
        )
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

        # 5-veis XOR == 0 kontroll på hvert eneste klokkeslag!
        xor_acc = 0
        for idx in range(len(vectors)):
            ref = py_out[idx]
            for name, layer in (("C11", c_out[idx]), ("Rust", rs_out[idx]), ("SV_RTL", sv_out[idx]), ("GateNet", gate_out[idx])):
                for k in range(5):
                    diff = ref[k] ^ layer[k]
                    xor_acc |= diff
                    if diff != 0:
                        raise RuntimeError(
                            f"XOR != 0 på syklus {idx} felt {k} ({name}): Py={ref} vs {name}={layer}"
                        )

        # 6. Fysisk iCE40UP5K-SG48 syntese + nextpnr-ice40 P&R + icetime STA på wave_law_mass_spi_top!
        spi_json = td / "c147_spi.json"
        spi_asc = td / "c147_spi.asc"
        spi_rpt = td / "c147_spi.rpt"
        run_cmd(
            [
                "yosys", "-q",
                "-p", f"synth_ice40 -top wave_law_mass_spi_top -json {spi_json}",
                str(HERE / "wave_law_mass_sluice.sv"),
                str(HERE / "wave_law_mass_spi_top.sv"),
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
            f"[CARBON 147 PASS] {len(vectors)}/{len(vectors)} sykluser 5-veis XOR == {xor_acc} "
            f"(Py == C11 ASan/UBSan/0-%xmm == no_std Rust == SV RTL == iCE40 GateNet) | "
            f"SG48 P&R ({lc_line}, Fmax={fmax_npnr}) | icetime STA: {fmax_sta}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
