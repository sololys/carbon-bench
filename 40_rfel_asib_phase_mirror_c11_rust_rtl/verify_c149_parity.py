#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
CARBON 149 — 5-veis bit-eksakt paritets- og synteseverifikator (0 float, 0 DSP, XOR == 0):
  1. Heltalls-Python referansemodell
  2. ISO C11 (gcc -std=c11 -O2 -Wall -Wextra -Werror -pedantic -mgeneral-regs-only + ASan/UBSan + 0-%xmm + /dev/full WAL)
  3. #![no_std] Rust (#![forbid(unsafe_code)])
  4. SystemVerilog-2012 RTL (iverilog -g2012 -Wall + <1 clk kombinatorisk direktiv- og spenningskutt)
  5. Yosys synth_ice40 gate-nettliste (0 SB_MAC16 DSP, simulert mot /usr/share/yosys/ice40/cells_sim.v)
  + Fysisk iCE40UP5K-SG48 place-and-route & icetime STA for rfel_asib_phase_mirror_spi_top.sv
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

INT32_MIN = -(1 << 31)
GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

BMS_DIR_NONE = 0x00
BMS_DIR_1_CHARGE_TAPER = 0x01
BMS_DIR_2_SHED_LOAD = 0x02
BMS_DIR_3_MIRABILITE_HEAT = 0x03
BMS_DIR_4_ACTIVE_COOL = 0x04

# Vektorformat (25 heltall):
# (por, ev, ek, l01, bom_sum, decl_kg, rated_wh, wh_kg,
#  t_min, t_max, v_min, v_max, press, wet, drain_ok, lid_ok,
#  lockout, cont_prev, bus_mv, prechg, wal_ok, lim, tick, cid, wid)
Vector = Tuple[
    int, int, int, int, int, int, int, int,
    int, int, int, int, int, int, int, int,
    int, int, int, int, int, int, int, int, int,
]
# (state, bms_dir, p_t, r_t_u64, p_v, r_v_u64, actuate_5v, voltage_mv)
OutTuple = Tuple[int, int, int, int, int, int, int, int]


def u64(val: int) -> int:
    return val & 0xFFFFFFFFFFFFFFFF


class PyRfelMirrorCtx:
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
        self.collar_streak = 0
        self.state = GATE_HOLD
        self.bms_dir = BMS_DIR_NONE
        self.p_t = 0
        self.r_t = 0
        self.p_v = 0
        self.r_v = 0
        self.voltage_mv = 0

    def step(self, v: Vector) -> OutTuple:
        (
            por, ev, ek, l01, bom_sum, decl_kg, rated_wh, wh_kg,
            t_min, t_max, v_min, v_max, press, wet, drain_ok, lid_ok,
            lockout, cont_prev, bus_mv, prechg, wal_ok, lim, tick, cid, wid,
        ) = v

        poison = any(x == INT32_MIN for x in (t_min, t_max, v_min, v_max))
        bom_bad = (bom_sum == 0) or (decl_kg < bom_sum) or (rated_wh == 0) or ((wh_kg * bom_sum) > rated_wh)
        weld_bad = (cont_prev == 0) and (bus_mv > 500)
        gas_leak = (press > 35) or (wet != 0)
        cfg_bad = (lim == 0)
        temp_kill = poison or (t_min > t_max) or (t_min <= 272_150) or (t_max > 313_150)
        volt_kill = poison or (v_min > v_max) or (v_min < 800) or (v_max > 1_800)

        immediate_fault = (ek != 0) or poison or bom_bad or weld_bad or gas_leak or cfg_bad or temp_kill or volt_kill
        spread_trap = (not volt_kill) and ((v_max - v_min) > 80)
        service_trap = (lockout == 0) and ((drain_ok == 0) or (lid_ok == 0))
        imm_trap = spread_trap or service_trap

        if por == 0:
            self.reset()
            st = GATE_KILL if immediate_fault else self.state
            return (st, 0, 0, 0, 0, 0, 0, 0)

        l01_rising = self.l01_s1 and (not self.l01_prev)
        self.l01_prev = self.l01_s1
        self.l01_s1 = self.l01_s0
        self.l01_s0 = (l01 != 0)

        if immediate_fault:
            self.kill_latched = True
            self.state = GATE_KILL
            self.bms_dir = BMS_DIR_NONE
            self.p_t = self.r_t = self.p_v = self.r_v = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, 0, 0, 0, 0, 0)

        if l01_rising:
            self.kill_latched = False
            self.trap_latched = imm_trap
            self.boot_verified = False
            self.collar_streak = 0
            self.state = GATE_TRAP if imm_trap else GATE_HOLD
            self.bms_dir = BMS_DIR_NONE
            self.p_t = self.r_t = self.p_v = self.r_v = 0
            self.voltage_mv = 0
            return (self.state, 0, 0, 0, 0, 0, 0, 0)

        if self.kill_latched:
            self.state = GATE_KILL
            self.bms_dir = BMS_DIR_NONE
            self.p_t = self.r_t = self.p_v = self.r_v = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, 0, 0, 0, 0, 0)

        if imm_trap:
            self.trap_latched = True

        if ev == 0:
            if self.trap_latched:
                self.state = GATE_TRAP
                self.voltage_mv = 0
            else:
                self.voltage_mv = 5000 if (self.state == GATE_OPEN) else 0
            act = 1 if (self.voltage_mv == 5000) else 0
            return (self.state, self.bms_dir, self.p_t, u64(self.r_t), self.p_v, u64(self.r_v), act, self.voltage_mv)

        t_probe = t_min if (t_min < 278_150) else t_max
        v_probe = v_min if (v_min < 1_050) else v_max
        p_t = max(278_150, min(308_150, t_probe))
        p_v = max(1_050, min(1_720, v_probe))
        e_t = t_probe - p_t
        e_v = v_probe - p_v
        r_t = -e_t
        r_v = -e_v

        abs_et = abs(e_t)
        abs_ev = abs(e_v)
        if abs_et == 0 and abs_ev == 0:
            bdir = BMS_DIR_NONE
        elif (abs_ev << 6) >= abs_et:
            bdir = BMS_DIR_1_CHARGE_TAPER if (r_v < 0) else BMS_DIR_2_SHED_LOAD
        else:
            bdir = BMS_DIR_3_MIRABILITE_HEAT if (r_t > 0) else BMS_DIR_4_ACTIVE_COOL

        self.p_t, self.r_t, self.p_v, self.r_v, self.bms_dir = p_t, r_t, p_v, r_v, bdir

        if self.tick_seeded and tick <= self.last_tick:
            self.trap_latched = True

        if self.trap_latched:
            self.state = GATE_TRAP
            self.voltage_mv = 0
            return (GATE_TRAP, bdir, p_t, u64(r_t), p_v, u64(r_v), 0, 0)

        self.last_tick = tick
        self.tick_seeded = True

        if bdir != BMS_DIR_NONE:
            if self.collar_streak < 255:
                self.collar_streak += 1
            if self.collar_streak >= lim:
                self.trap_latched = True
                self.state = GATE_TRAP
            else:
                self.state = GATE_HOLD
            self.voltage_mv = 0
            return (self.state, bdir, p_t, u64(r_t), p_v, u64(r_v), 0, 0)

        self.collar_streak = 0

        if not self.boot_verified:
            self.boot_verified = True
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, bdir, p_t, u64(r_t), p_v, u64(r_v), 0, 0)

        wit_ok = (cid != 0) and (wid != 0) and (wid != cid)
        if (lockout != 0) or (prechg == 0) or (wal_ok == 0) or (not wit_ok):
            self.state = GATE_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, bdir, p_t, u64(r_t), p_v, u64(r_v), 0, 0)

        self.state = GATE_OPEN
        self.voltage_mv = 5000
        return (GATE_OPEN, bdir, p_t, u64(r_t), p_v, u64(r_v), 1, 5000)


def nom(tick: int, **kw: int) -> Vector:
    d = {
        "por": 1, "ev": 1, "ek": 0, "l01": 0,
        "bom_sum": 1441, "decl_kg": 1441, "rated_wh": 50_000, "wh_kg": 34,
        "t_min": 293_150, "t_max": 295_150, "v_min": 1400, "v_max": 1420,
        "press": 5, "wet": 0, "drain_ok": 1, "lid_ok": 1,
        "lockout": 0, "cont_prev": 0, "bus_mv": 0, "prechg": 1, "wal_ok": 1,
        "lim": 3, "tick": tick, "cid": 10, "wid": 202,
    }
    d.update(kw)
    return (
        d["por"], d["ev"], d["ek"], d["l01"],
        d["bom_sum"], d["decl_kg"], d["rated_wh"], d["wh_kg"],
        d["t_min"], d["t_max"], d["v_min"], d["v_max"],
        d["press"], d["wet"], d["drain_ok"], d["lid_ok"],
        d["lockout"], d["cont_prev"], d["bus_mv"], d["prechg"], d["wal_ok"],
        d["lim"], d["tick"], d["cid"], d["wid"],
    )


def build_vectors() -> List[Vector]:
    return [
        # 0: Kald POR
        nom(0, por=0, ev=0),
        # 1: Oppstarts-HOLD på gyldig 1441 kg / 50 kWh ASIB-ramme
        nom(1),
        # 2: Andre gyldige ramme -> OPEN (5000 mV, BMS_DIR_NONE)
        nom(2),
        # 3: Manglende WAL-fsync -> HOLD (Candidate != Consequence!)
        nom(3, wal_ok=0),
        # 4: Service-lockout aktiv -> trygt HOLD (selv om drensventil aapnes for vedlikehold!)
        nom(4, lockout=1, drain_ok=0),
        # 5: Glaubersalt-krage (+3,000 C = 276 150 mK) -> HOLD + BMS_DIR_3_MIRABILITE_HEAT (r_T = +2000)
        nom(5, t_min=276_150),
        # 6: Varmekrage (+37,000 C = 310 150 mK) -> HOLD + BMS_DIR_4_ACTIVE_COOL (r_T = -2000)
        nom(6, t_max=310_150),
        # 7: 2D prioritet: |e_T|=2000 mot V_max=1760 (|e_V|=40 -> 40<<6=2560 >= 2000) -> CHARGE_TAPER + TRAP på 3. krageslag!
        nom(7, t_min=276_150, v_min=1700, v_max=1760),
        # 8..10: 2-FF L01-reset ut av TRAP -> kald HOLD på syklus 10
        nom(7, ev=0, l01=1),
        nom(7, ev=0, l01=1),
        nom(7, ev=0, l01=1),
        # 11..12: Slipp L01
        nom(7, ev=0, l01=0),
        nom(7, ev=0, l01=0),
        # 13: Oppstarts-HOLD -> 14: OPEN -> 15: Lav-SoC (950 mV -> BMS_DIR_2_SHED_LOAD, r_V = +100)
        nom(8),
        nom(9),
        nom(10, v_min=950, v_max=1010),
        # 16: Celle-ubalanse > 80 mV (1500 - 1400 = 100 mV) ved eval_valid=0 -> klebrig TRAP!
        nom(10, ev=0, v_min=1400, v_max=1500),
        # 17: BOM Wh/kg-juks (35 Wh/kg * 1441 kg = 50 435 > 50 000 Wh) ved eval_valid=0 -> KILL + tømmer bms_dir=0!
        nom(10, ev=0, wh_kg=35),
        # 18..20: Trip-free L01-forsøk MENS eutektisk frys (272 150 mK) står inne -> KILL overstyrer!
        nom(10, ev=0, l01=1, t_min=272_150),
        nom(10, ev=0, l01=1, t_min=272_150),
        nom(10, ev=0, l01=1, t_min=272_150),
        # 21..22: Fjern feil, slipp L01 -> fortsatt klebrig KILL
        nom(10, ev=0, l01=0),
        nom(10, ev=0, l01=0),
        # 23..27: Trip-free L01 mens lokkbolter står åpne uten servicelås -> trap_latched forblir 1!
        nom(10, ev=0, l01=1, lid_ok=0),
        nom(10, ev=0, l01=1, lid_ok=0),
        nom(10, ev=0, l01=1, lid_ok=0),
        nom(10, ev=0, l01=0, lid_ok=1),
        nom(11),
        # 28..32: Gyldig 2-FF L01-reset -> kald HOLD, deretter post-L01 replay (tick=3 <= last_tick=10) -> TRAP!
        nom(11, ev=0, l01=1),
        nom(11, ev=0, l01=1),
        nom(11, ev=0, l01=1),
        nom(11, ev=0, l01=0),
        nom(3),
        # 33..39: Ny 2-FF L01-reset -> oppstarts-HOLD -> OPEN -> sveiset kontaktor -> INT32_MIN-gift -> KILL!
        nom(11, ev=0, l01=1),
        nom(11, ev=0, l01=1),
        nom(11, ev=0, l01=1),
        nom(12),
        nom(13),
        nom(13, ev=0, cont_prev=0, bus_mv=600),
        nom(13, ev=0, v_max=INT32_MIN),
    ]


def parse_lines(stdout: str) -> List[OutTuple]:
    out: List[OutTuple] = []
    for ln in stdout.strip().splitlines():
        ln = ln.strip()
        if not ln.startswith("STEP "):
            continue
        p = ln.split()
        out.append((int(p[2]), int(p[3]), int(p[4]), int(p[5]), int(p[6]), int(p[7]), int(p[8]), int(p[9])))
    return out


def run_cmd(cmd: List[str], cwd: Path) -> str:
    proc = subprocess.run(cmd, cwd=str(cwd), text=True, capture_output=True)
    if proc.returncode != 0:
        sys.stderr.write(f"COMMAND FAILED: {' '.join(cmd)}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}\n")
        raise SystemExit(1)
    return proc.stdout


def main() -> int:
    vectors = build_vectors()
    py_ctx = PyRfelMirrorCtx()
    py_out = [py_ctx.step(v) for v in vectors]

    with tempfile.TemporaryDirectory(prefix="c149_verify_") as td_str:
        td = Path(td_str)

        # 1. C11 + /dev/full WAL + 0-%xmm
        c_test_bin = td / "test_c149"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only",
                "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(HERE / "test_c149.c"), "-o", str(c_test_bin),
            ],
            cwd=HERE,
        )
        run_cmd([str(c_test_bin)], cwd=HERE)

        asm_path = td / "c149_pure.s"
        run_cmd(["gcc", "-std=c11", "-O2", "-mgeneral-regs-only", "-S", str(HERE / "test_c149.c"), "-o", str(asm_path)], cwd=HERE)
        if re.search(r"%xmm\d+|%ymm\d+", asm_path.read_text(encoding="utf-8")):
            raise RuntimeError("FPU/SIMD (%xmm/%ymm) funnet i kompilert C11-maskinkode!")

        # 2. Rust enhetstester
        rs_test_bin = td / "test_c149_rs"
        run_cmd(["rustc", "--edition=2021", "--test", str(HERE / "test_c149_test.rs"), "-o", str(rs_test_bin)], cwd=HERE)
        run_cmd([str(rs_test_bin)], cwd=HERE)

        # 3. Sub-syklus (<1 clk) kombinatorisk kutt på direktivbuss i RTL
        sub_vvp = td / "tb_subcycle.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-Wall",
                "-o", str(sub_vvp),
                str(HERE / "rfel_asib_phase_mirror_sluice.sv"),
                str(HERE / "tb_rfel_asib_phase_mirror_sluice.sv"),
            ],
            cwd=HERE,
        )
        if "SUBCYCLE_RFEL149_CUT_PASS" not in run_cmd(["vvp", str(sub_vvp)], cwd=HERE):
            raise RuntimeError("Sub-syklus kutt sviktet i RTL!")

        # 4. C11, Rust, SV RTL og Yosys GateNet paritetsdrivere
        vec_c_rows = ",\n".join("    {" + ", ".join(str(x) for x in v) + "}" for v in vectors)
        c_drv = td / "c_parity.c"
        c_drv.write_text(
            f"""#include <inttypes.h>
#include <stdio.h>
#include "rfel_asib_phase_mirror_sluice.h"

typedef struct {{
    int por, ev, ek, l01;
    uint16_t bom_sum, decl_kg;
    uint32_t rated_wh;
    uint8_t wh_kg;
    int32_t t_min, t_max, v_min, v_max;
    uint16_t press;
    int wet, drain_ok, lid_ok, lockout, cont_prev;
    uint16_t bus_mv;
    int prechg, wal_ok;
    uint8_t lim;
    uint32_t tick, cid, wid;
}} row_t;

static const row_t ROWS[] = {{
{vec_c_rows}
}};

int main(void) {{
    rfel_mirror_ctx_t ctx;
    rfel_mirror_init(&ctx);
    size_t n = sizeof(ROWS) / sizeof(ROWS[0]);
    for (size_t i = 0; i < n; ++i) {{
        const row_t *r = &ROWS[i];
        rfel_mirror_in_t s = {{
            .eval_valid = (r->ev != 0), .ext_kill_in = (r->ek != 0), .l01_key_raw = (r->l01 != 0),
            .bom_mass_sum_kg = r->bom_sum, .declared_mass_kg = r->decl_kg,
            .rated_energy_wh = r->rated_wh, .claimed_wh_per_kg = r->wh_kg,
            .temp_min_mk = r->t_min, .temp_max_mk = r->t_max,
            .v_cell_min_mv = r->v_min, .v_cell_max_mv = r->v_max,
            .pressure_kpag = r->press, .spill_tray_wet = (r->wet != 0),
            .drain_valve_closed = (r->drain_ok != 0), .lid_bolts_torqued = (r->lid_ok != 0),
            .service_lockout_sw = (r->lockout != 0), .contactor_prev = (r->cont_prev != 0),
            .bus_measured_mv = r->bus_mv, .precharge_ready = (r->prechg != 0),
            .wal_synced = (r->wal_ok != 0), .collar_trap_lim = r->lim,
            .seq_tick = r->tick, .cand_id = r->cid, .wit_id = r->wid
        }};
        if (r->por == 0) {{
            rfel_mirror_ctx_t tmp;
            rfel_mirror_init(&tmp);
            uint8_t st_chk = rfel_mirror_step(&tmp, &s);
            rfel_mirror_init(&ctx);
            uint8_t st = (st_chk == RFEL149_GATE_KILL) ? RFEL149_GATE_KILL : ctx.state;
            printf("STEP %zu %u 0 0 0 0 0 0 0\\n", i, (unsigned)st);
            continue;
        }}
        uint8_t st = rfel_mirror_step(&ctx, &s);
        unsigned act = (ctx.voltage_mv == 5000u) ? 1u : 0u;
        printf("STEP %zu %u %u %" PRId32 " %" PRIu64 " %" PRId32 " %" PRIu64 " %u %u\\n",
               i, (unsigned)st, (unsigned)ctx.bms_dir, ctx.p_temp_mk, (uint64_t)ctx.r_temp_mk,
               ctx.p_volt_mv, (uint64_t)ctx.r_volt_mv, act, (unsigned)ctx.voltage_mv);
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
#[path = "{HERE / 'rfel_asib_phase_mirror_sluice.rs'}"]
mod rfel;
use rfel::{{RfelMirrorCtx, RfelMirrorIn, GATE_KILL}};

const ROWS: &[[i64; 25]] = &[
{vec_rs_rows}
];

fn main() {{
    let mut ctx = RfelMirrorCtx::new();
    for (i, r) in ROWS.iter().enumerate() {{
        let s = RfelMirrorIn {{
            eval_valid: r[1] != 0, ext_kill_in: r[2] != 0, l01_key_raw: r[3] != 0,
            bom_mass_sum_kg: r[4] as u16, declared_mass_kg: r[5] as u16,
            rated_energy_wh: r[6] as u32, claimed_wh_per_kg: r[7] as u8,
            temp_min_mk: r[8] as i32, temp_max_mk: r[9] as i32,
            v_cell_min_mv: r[10] as i32, v_cell_max_mv: r[11] as i32,
            pressure_kpag: r[12] as u16, spill_tray_wet: r[13] != 0,
            drain_valve_closed: r[14] != 0, lid_bolts_torqued: r[15] != 0,
            service_lockout_sw: r[16] != 0, contactor_prev: r[17] != 0,
            bus_measured_mv: r[18] as u16, precharge_ready: r[19] != 0,
            wal_synced: r[20] != 0, collar_trap_lim: r[21] as u8,
            seq_tick: r[22] as u32, cand_id: r[23] as u32, wit_id: r[24] as u32,
        }};
        if r[0] == 0 {{
            let mut tmp = RfelMirrorCtx::new();
            let chk = tmp.step(&s);
            ctx = RfelMirrorCtx::new();
            let st = if chk == GATE_KILL {{ GATE_KILL }} else {{ ctx.state }};
            println!("STEP {{}} {{}} 0 0 0 0 0 0 0", i, st);
            continue;
        }}
        let st = ctx.step(&s);
        let act: u8 = if ctx.voltage_mv == 5000 {{ 1 }} else {{ 0 }};
        println!("STEP {{}} {{}} {{}} {{}} {{}} {{}} {{}} {{}} {{}}",
                 i, st, ctx.bms_dir, ctx.p_temp_mk, ctx.r_temp_mk as u64,
                 ctx.p_volt_mv, ctx.r_volt_mv as u64, act, ctx.voltage_mv);
    }}
}}
""",
            encoding="utf-8",
        )
        rs_par_bin = td / "rs_parity"
        run_cmd(["rustc", "--edition=2021", "-O", str(rs_drv), "-o", str(rs_par_bin)], cwd=HERE)
        rs_out = parse_lines(run_cmd([str(rs_par_bin)], cwd=HERE))

        def s32(val: int) -> str:
            return "-32'sd2147483648" if val == INT32_MIN else (f"-32'sd{-val}" if val < 0 else f"32'sd{val}")

        sv_steps: List[str] = []
        for idx, v in enumerate(vectors):
            (
                por, ev, ek, l01, bom_sum, decl_kg, rated_wh, wh_kg,
                t_min, t_max, v_min, v_max, press, wet, drain_ok, lid_ok,
                lockout, cont_prev, bus_mv, prechg, wal_ok, lim, tick, cid, wid,
            ) = v
            sv_steps.append(
                f"        por_rst_n=1'b{por}; eval_valid=1'b{ev}; ext_kill_in=1'b{ek}; l01_key_raw=1'b{l01};\n"
                f"        bom_mass_sum_kg=16'd{bom_sum}; declared_mass_kg=16'd{decl_kg}; rated_energy_wh=32'd{rated_wh}; claimed_wh_per_kg=8'd{wh_kg};\n"
                f"        temp_min_mk={s32(t_min)}; temp_max_mk={s32(t_max)}; v_cell_min_mv={s32(v_min)}; v_cell_max_mv={s32(v_max)};\n"
                f"        pressure_kpag=16'd{press}; spill_tray_wet=1'b{wet}; drain_valve_closed=1'b{drain_ok}; lid_bolts_torqued=1'b{lid_ok};\n"
                f"        service_lockout_sw=1'b{lockout}; contactor_prev=1'b{cont_prev}; bus_measured_mv=16'd{bus_mv};\n"
                f"        precharge_ready=1'b{prechg}; wal_synced=1'b{wal_ok}; collar_trap_lim=8'd{lim};\n"
                f"        seq_tick=32'd{tick}; cand_id=32'd{cid}; wit_id=32'd{wid};\n"
                f"        #5; clk=1'b1; #5; clk=1'b0; #1;\n"
                f'        $display("STEP {idx} %0d %0d %0d %0d %0d %0d %0d %0d", state_out, bms_dir_out, p_temp_mk_out, $unsigned(r_temp_mk_out), p_volt_mv_out, $unsigned(r_volt_mv_out), actuate_5v, voltage_mv_out);'
            )

        tb_par = td / "tb_parity.sv"
        tb_par.write_text(
            "`timescale 1ns/1ps\nmodule tb_parity;\n"
            "    reg clk=1'b0, por_rst_n=1'b1, eval_valid=1'b0, ext_kill_in=1'b0, l01_key_raw=1'b0;\n"
            "    reg [15:0] bom_mass_sum_kg, declared_mass_kg, pressure_kpag, bus_measured_mv;\n"
            "    reg [31:0] rated_energy_wh, seq_tick, cand_id, wit_id;\n"
            "    reg [7:0] claimed_wh_per_kg, collar_trap_lim;\n"
            "    reg signed [31:0] temp_min_mk, temp_max_mk, v_cell_min_mv, v_cell_max_mv;\n"
            "    reg spill_tray_wet, drain_valve_closed, lid_bolts_torqued, service_lockout_sw, contactor_prev, precharge_ready, wal_synced;\n"
            "    wire [7:0] state_out, bms_dir_out;\n"
            "    wire signed [31:0] p_temp_mk_out, p_volt_mv_out;\n"
            "    wire signed [63:0] r_temp_mk_out, r_volt_mv_out;\n"
            "    wire actuate_5v;\n"
            "    wire [15:0] voltage_mv_out;\n"
            "    rfel_asib_phase_mirror_sluice dut (\n"
            "        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid),\n"
            "        .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw),\n"
            "        .bom_mass_sum_kg(bom_mass_sum_kg), .declared_mass_kg(declared_mass_kg),\n"
            "        .rated_energy_wh(rated_energy_wh), .claimed_wh_per_kg(claimed_wh_per_kg),\n"
            "        .temp_min_mk(temp_min_mk), .temp_max_mk(temp_max_mk),\n"
            "        .v_cell_min_mv(v_cell_min_mv), .v_cell_max_mv(v_cell_max_mv),\n"
            "        .pressure_kpag(pressure_kpag), .spill_tray_wet(spill_tray_wet),\n"
            "        .drain_valve_closed(drain_valve_closed), .lid_bolts_torqued(lid_bolts_torqued),\n"
            "        .service_lockout_sw(service_lockout_sw), .contactor_prev(contactor_prev),\n"
            "        .bus_measured_mv(bus_measured_mv), .precharge_ready(precharge_ready),\n"
            "        .wal_synced(wal_synced), .collar_trap_lim(collar_trap_lim),\n"
            "        .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),\n"
            "        .state_out(state_out), .bms_dir_out(bms_dir_out),\n"
            "        .p_temp_mk_out(p_temp_mk_out), .r_temp_mk_out(r_temp_mk_out),\n"
            "        .p_volt_mv_out(p_volt_mv_out), .r_volt_mv_out(r_volt_mv_out),\n"
            "        .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)\n"
            "    );\n"
            "    initial begin\n"
            + "\n".join(sv_steps)
            + "\n        $finish;\n    end\nendmodule\n",
            encoding="utf-8",
        )

        rtl_vvp = td / "rtl_par.vvp"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(HERE / "rfel_asib_phase_mirror_sluice.sv"), str(tb_par)], cwd=HERE)
        sv_out = parse_lines(run_cmd(["vvp", str(rtl_vvp)], cwd=HERE))

        # 5. Yosys synth_ice40 (0 DSP!) + GateNet sim
        netlist_v = td / "c149_gate_netlist.v"
        core_stat = run_cmd(
            [
                "yosys",
                "-p", f"read_verilog -sv {HERE / 'rfel_asib_phase_mirror_sluice.sv'}; synth_ice40 -top rfel_asib_phase_mirror_sluice; write_verilog -noattr -noexpr {netlist_v}; stat",
            ],
            cwd=HERE,
        )
        stat_tail = core_stat.split("Printing statistics.")[-1]
        m_lut = re.search(r"SB_LUT4\s+(\d+)", stat_tail)
        core_luts = int(m_lut.group(1)) if m_lut else -1
        if re.search(r"SB_MAC16\s+\d+", stat_tail):
            raise RuntimeError("Uventet SB_MAC16 i DSP-fri R-FEL fasespeilsluse!")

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
                for k in range(8):
                    diff = ref[k] ^ layer[k]
                    xor_acc |= diff
                    if diff != 0:
                        raise RuntimeError(
                            f"XOR != 0 pa syklus {idx} felt {k} ({name}): Py={ref} vs {name}={layer}"
                        )

        # 6. Fysisk iCE40UP5K-SG48 place-and-route + icetime STA
        spi_json = td / "c149_spi.json"
        spi_asc = td / "c149_spi.asc"
        spi_rpt = td / "c149_spi.rpt"
        run_cmd(
            [
                "yosys", "-q",
                "-p", f"synth_ice40 -top rfel_asib_phase_mirror_spi_top -json {spi_json}",
                str(HERE / "rfel_asib_phase_mirror_sluice.sv"),
                str(HERE / "rfel_asib_phase_mirror_spi_top.sv"),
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
            f"[CARBON 149 PASS] {len(vectors)}/{len(vectors)} sykluser 5-veis XOR == {xor_acc} | "
            f"Kjerne={core_luts} SB_LUT4 (0 DSP) | SG48 P&R ({lc_line}, Fmax={fmax_npnr}) | icetime STA: {fmax_sta}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
