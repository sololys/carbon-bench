#!/usr/bin/env python3
"""Cell 46 — 5-Substrate Zero-Float Parity & iCE40UP5K-SG48 STA Verifier.

Proves bit-exact XOR == 0 across 64 deterministic vectors over:
  1. Python 3 integer reference (0 float)
  2. ISO C11 (-std=c11 -mgeneral-regs-only -fsanitize=undefined,address, %xmm == 0)
  3. Rust (#![no_std] library, 0 float)
  4. SystemVerilog-2012 behavioral RTL (iverilog -g2012)
  5. Synthesized Yosys iCE40 gate-level netlist (synth_ice40 -abc9, 0 SB_MAC16 DSPs)
Plus physical place-and-route & static timing analysis (nextpnr-ice40 + icetime >= 12 MHz).
"""

from __future__ import annotations

import hashlib
from pathlib import Path
import re
import subprocess
import sys
import tempfile


HERE = Path(__file__).resolve().parent

STATE_KILL = 0x00
STATE_TRAP = 0x5A
STATE_HOLD = 0x3C
STATE_OPEN = 0xA5

PHI0_DEN_SCALED = 534_058_878
PHI0_NUM_SCALED = 1_104_345_025
SHAPIRO_TOL_5PV = 2_670_294_390
FREQ_MIN_KHZ = 1_000_000

BETA_PROD_MIN = 329_107
BETA_PROD_MAX = 658_212
CASIMIR_SLEW_MAX = 86
CASIMIR_KILL_MAX = 173
TEMP_CREEP_UK = 12_000
TEMP_CRIT_R_UK = 15_000
TEMP_MAX_VALID_UK = 500_000_000

FLAG_ZFC_INNER_OK = 0x01
FLAG_COPPER_LEAK = 0x02
FLAG_RDUMP_RELIEF_OK = 0x04
FLAG_CLAIM_OPEN = 0x08
FLAG_W_EXT_VALID = 0x10
FLAG_HPIS_PERMIT = 0x20
FLAG_HPIS_BYPASS_SENSE = 0x40
FLAG_L01_RESET = 0x80


def py_shapiro_pv_exact(freq_khz: int, step_n: int) -> int:
    return (step_n * PHI0_NUM_SCALED * freq_khz + (PHI0_DEN_SCALED // 2)) // PHI0_DEN_SCALED


def py_model(vectors: list[tuple[int, int, int, int, int, int, int, int, int, int]]) -> list[str]:
    state = STATE_HOLD
    scar_mask = 0
    fault_code = 0
    booted = 0
    prev_l01 = 0
    casimir_streak = 0
    last_tick = 0
    lines: list[str] = []

    for seq_tick, temp_uk, freq_khz, shapiro_pv, loop_ph, ic_na, bias_na, dphi_awb_ns, shapiro_n, flags in vectors:
        freq_24 = freq_khz & 0x00FFFFFF
        pv_26 = shapiro_pv & 0x03FFFFFF
        l_10 = loop_ph & 0x03FF
        ic_12 = ic_na & 0x0FFF
        n_3 = shapiro_n & 0x07

        l01_line = 1 if (flags & FLAG_L01_RESET) else 0
        l01_rising = (l01_line == 1) and (prev_l01 == 0)
        prev_l01 = l01_line

        tick_ok = (seq_tick >= 1) if booted == 0 else (seq_tick == ((last_tick + 1) & 0xFFFFFFFF))
        abs_bias = abs(bias_na)
        abs_dphi = abs(dphi_awb_ns)

        imm_fault = 0
        if not tick_ok:
            imm_fault = 1
        elif temp_uk < 0 or temp_uk > TEMP_MAX_VALID_UK:
            imm_fault = 2
        elif temp_uk > TEMP_CRIT_R_UK:
            imm_fault = 3
        elif ic_12 == 0 or abs_bias > ic_12:
            imm_fault = 4
        elif abs_dphi > CASIMIR_KILL_MAX:
            imm_fault = 5
        elif (flags & FLAG_COPPER_LEAK) != 0:
            imm_fault = 6
        elif (flags & FLAG_RDUMP_RELIEF_OK) == 0:
            imm_fault = 7
        elif (flags & FLAG_HPIS_BYPASS_SENSE) != 0:
            imm_fault = 8

        beta_prod = l_10 * ic_12
        lhs = PHI0_DEN_SCALED * pv_26
        rhs = PHI0_NUM_SCALED * freq_24 * n_3
        shapiro_ok = (1 <= n_3 <= 4) and (freq_24 >= FREQ_MIN_KHZ) and (abs(lhs - rhs) <= SHAPIRO_TOL_5PV)

        res_creep = 0x0001 if temp_uk > TEMP_CREEP_UK else 0
        res_shapiro = 0 if shapiro_ok else 0x0002
        res_low_b = 0x0004 if beta_prod < BETA_PROD_MIN else 0
        res_high_b = 0x0008 if beta_prod > BETA_PROD_MAX else 0
        res_casimir = 0x0010 if abs_dphi > CASIMIR_SLEW_MAX else 0
        res_vortex = 0x0020 if (flags & FLAG_ZFC_INNER_OK) == 0 else 0
        pi_comb = res_creep | res_shapiro | res_low_b | res_high_b | res_casimir | res_vortex

        zfc_ok = (flags & FLAG_ZFC_INNER_OK) != 0
        claim_open = (flags & FLAG_CLAIM_OPEN) != 0
        w_ext_valid = (flags & FLAG_W_EXT_VALID) != 0
        hpis_permit = (flags & FLAG_HPIS_PERMIT) != 0

        booted = 1
        last_tick = seq_tick & 0xFFFFFFFF

        if imm_fault != 0:
            state = STATE_KILL
            fault_code = imm_fault
            casimir_streak = 0
        elif l01_rising and temp_uk <= TEMP_CREEP_UK and zfc_ok and res_casimir == 0:
            state = STATE_HOLD
            scar_mask = 0
            fault_code = 0
            casimir_streak = 0
        elif state == STATE_KILL:
            state = STATE_KILL
        else:
            if not zfc_ok:
                scar_mask |= 0x01
            if res_casimir != 0:
                if casimir_streak >= 1:
                    scar_mask |= 0x02
                else:
                    casimir_streak = 1
            else:
                casimir_streak = 0

            if claim_open and (pi_comb != 0 or scar_mask != 0 or not w_ext_valid or not hpis_permit):
                state = STATE_KILL
                fault_code = 9
            elif scar_mask != 0:
                state = STATE_TRAP
            elif pi_comb != 0:
                state = STATE_HOLD
            elif w_ext_valid and hpis_permit:
                state = STATE_OPEN
            else:
                state = STATE_HOLD

        voltage_mv = 5000 if state == STATE_OPEN else 0
        crowbar = 1 if state == STATE_KILL else 0
        lines.append(
            f"{state:02x}:{voltage_mv:04x}:{crowbar:01x}:{pi_comb:04x}:{scar_mask:02x}:{fault_code:02x}:{beta_prod:06x}"
        )
    return lines


def build_vectors() -> list[tuple[int, int, int, int, int, int, int, int, int, int]]:
    base_f = 10_000_000  # 10.000 GHz
    v1 = py_shapiro_pv_exact(base_f, 1)  # 20_678_338 pV
    v2 = py_shapiro_pv_exact(base_f, 2)  # 41_356_677 pV
    f8 = 8_500_000
    v3_f8 = py_shapiro_pv_exact(f8, 3)

    ok_hold = FLAG_ZFC_INNER_OK | FLAG_RDUMP_RELIEF_OK
    ok_open = ok_hold | FLAG_W_EXT_VALID | FLAG_HPIS_PERMIT | FLAG_CLAIM_OPEN
    ok_passive = ok_hold | FLAG_W_EXT_VALID | FLAG_HPIS_PERMIT

    raw: list[tuple[int, int, int, int, int, int, int, int, int]] = [
        # 1..4: Startup HOLD, witnessed OPEN (n=1, n=2, n=3)
        (10_000, base_f, v1, 400, 1200, 200, 20, 1, ok_hold),
        (10_000, base_f, v1, 400, 1200, 200, 20, 1, ok_open),
        (9_800, base_f, v2 + 4, 420, 1150, -300, -35, 2, ok_open),
        (10_200, f8, v3_f8 - 3, 500, 1000, 400, 50, 3, ok_open),
        # 5..10: Flux creep (12_001..15_000 uK), Shapiro unlock, beta_L low/high boundaries
        (12_000, base_f, v1, 400, 1200, 100, 10, 1, ok_open),
        (12_001, base_f, v1, 400, 1200, 100, 10, 1, ok_passive),
        (14_999, base_f, v1, 400, 1200, 100, 10, 1, ok_passive),
        (10_000, base_f, v1 + 25, 400, 1200, 100, 10, 1, ok_passive),
        (10_000, base_f, v1, 329, 1000, 100, 10, 1, ok_passive),   # 329_000 < 329_107 -> NO_DOUBLE_WELL
        (10_000, base_f, v1, 659, 1000, 100, 10, 1, ok_passive),   # 659_000 > 658_212 -> HYSTERETIC_FREEZE
        # 11..16: Exact beta_L edges & Casimir single vs double-streak TRAP -> L01 scrub
        (10_000, base_f, v1, 307, 1072, 100, 86, 1, ok_open),      # 307*1072 = 329_104 < 329_107 -> unpaid KILL!
        (13_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),  # too warm reset rejected
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),      # drop reset line
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),  # valid rising L01 -> HOLD
        (10_000, base_f, v1, 301, 1094, 100, 86, 1, ok_open),      # 301*1094 = 329_294 -> OPEN
        (10_000, base_f, v1, 400, 1200, 100, 95, 1, ok_passive),   # Casimir slew #1 -> HOLD
        # 17..24: Second Casimir slew -> TRAP (0x5A), verify TRAP > HOLD (SLUSE-12), then L01 reset
        (10_000, base_f, v1, 400, 1200, 100, -110, 1, ok_passive), # Casimir slew #2 -> TRAP (0x5A)
        (13_500, base_f, v1 + 50, 200, 1200, 100, 10, 1, ok_passive), # pi!=0 while scarred -> stays TRAP (SLUSE-12)
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_passive),   # pi==0 while scarred -> stays TRAP
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),  # reset TRAP -> HOLD
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_open | FLAG_L01_RESET),  # held L01 line -> OPEN if valid
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),      # drop L01
        # 23..32: ZFC Meissner failure -> TRAP, unpaid claim on TRAP -> KILL, then reset
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, FLAG_RDUMP_RELIEF_OK),      # ZFC=0 -> TRAP
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_open),      # claim_open while scarred -> KILL!
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),  # L01 reset -> HOLD
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_open),      # back to OPEN
        # Hard fault matrix: Thermal R, Ic quench, Casimir > 173, Copper leak, Missing R_dump, HPIS bypass, Poison
        (15_001, base_f, v1, 400, 1200, 100, 10, 1, ok_open),      # Thermal R > 15_000 -> KILL
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),
        (10_000, base_f, v1, 400, 1200, -1201, 10, 1, ok_open),    # |bias| > Ic -> KILL
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),
        (10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),
        (10_000, base_f, v1, 400, 1200, 100, 174, 1, ok_open),     # Casimir > 173 -> KILL
    ]

    vecs: list[tuple[int, int, int, int, int, int, int, int, int, int]] = []
    tick = 0
    for row in raw:
        tick += 1
        vecs.append((tick, *row))

    # Add remaining deterministic fault & sweep vectors up to 64 total (including non-monotonic tick test)
    extra_faults = [
        (tick + 1, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),
        (tick + 2, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),
        (tick + 3, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_open | FLAG_COPPER_LEAK),
        (tick + 4, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),
        (tick + 5, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),
        (tick + 6, 10_000, base_f, v1, 400, 1200, 100, 10, 1, FLAG_ZFC_INNER_OK | FLAG_W_EXT_VALID | FLAG_HPIS_PERMIT),
        (tick + 7, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),
        (tick + 8, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),
        (tick + 9, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_open | FLAG_HPIS_BYPASS_SENSE),
        (tick + 10, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),
        (tick + 11, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),
        (tick + 12, -5, base_f, v1, 400, 1200, 100, 10, 1, ok_open),  # negative uK poison -> KILL
        (tick + 13, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),
        (tick + 14, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),
        (tick + 14, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_open),  # duplicate tick -> NON_MONOTONIC KILL!
        (tick + 15, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold),
        (tick + 16, 10_000, base_f, v1, 400, 1200, 100, 10, 1, ok_hold | FLAG_L01_RESET),
    ]
    vecs.extend(extra_faults)
    cur_tick = tick + 16
    idx = 0
    while len(vecs) < 64:
        cur_tick += 1
        idx += 1
        f_k = 2_000_000 + idx * 750_000
        step_n = (idx % 4) + 1
        pv = py_shapiro_pv_exact(f_k, step_n) + ((idx % 3) - 1) * 3
        l_ph = 360 + (idx * 17) % 180
        ic = 1100
        t_uk = 8_500 + (idx * 350) % 5_000
        dphi = ((idx * 23) % 110) - 55
        fl = ok_open if (t_uk <= 12_000 and abs(dphi) <= 86 and BETA_PROD_MIN <= l_ph * ic <= BETA_PROD_MAX) else ok_passive
        vecs.append((cur_tick, t_uk, f_k, pv, l_ph, ic, 250, dphi, step_n, fl))
    return vecs


def main() -> int:
    vecs = build_vectors()
    assert len(vecs) == 64
    py_out = py_model(vecs)
    py_sha = hashlib.sha256("\n".join(py_out).encode("utf-8")).hexdigest()

    with tempfile.TemporaryDirectory(prefix="c155_par_") as tmp:
        td = Path(tmp)

        # 1. C11 object check (-mgeneral-regs-only, %xmm == 0) + UBSan/ASan runner
        c_drv = td / "drv_c155.c"
        vec_inits = ",\n".join(
            f"    {{{t}u, {tu}, {fk}u, {pv}u, {lp}u, {ic}u, {bi}, {dp}, {sn}u, 0x{fl:02x}u}}"
            for (t, tu, fk, pv, lp, ic, bi, dp, sn, fl) in vecs
        )
        c_drv.write_text(
            f'''#include <stdio.h>
#include "josephson_squid_meissner_sluice.h"
static const jsm155_input_t VECS[64] = {{
{vec_inits}
}};
int main(void) {{
    jsm155_ctx_t ctx;
    jsm155_init(&ctx);
    for (int i = 0; i < 64; ++i) {{
        jsm155_output_t o = jsm155_step(&ctx, &VECS[i]);
        printf("%02x:%04x:%01x:%04x:%02x:%02x:%06x\\n",
               o.state, o.voltage_mv, o.crowbar_active, o.pi_comb, o.scar_mask, o.fault_code, o.beta_prod);
    }}
    return 0;
}}
''',
            encoding="utf-8",
        )
        obj_path = td / "drv_c155.o"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", f"-I{HERE}", "-c", str(c_drv), "-o", str(obj_path),
            ],
            check=True,
        )
        dis = subprocess.check_output(["objdump", "-d", str(obj_path)], text=True)
        if re.search(r"%(?:xmm|ymm|zmm)\d+", dis):
            print("[KILL] %xmm register found in C11 object!", file=sys.stderr)
            return 1

        c_bin = td / "drv_c155"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror",
                "-fsanitize=undefined,address", f"-I{HERE}", str(c_drv), "-o", str(c_bin),
            ],
            check=True,
        )
        c_out = subprocess.check_output([str(c_bin)], text=True).strip().splitlines()

        # Also run C11 WAL + /dev/full unit test
        c_unit = td / "test_c155"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror",
                "-D_POSIX_C_SOURCE=200809L", "-fsanitize=undefined,address",
                f"-I{HERE}", str(HERE / "test_c155.c"), "-o", str(c_unit),
            ],
            check=True,
        )
        subprocess.run([str(c_unit)], check=True)

        # 2. Rust #![no_std] crate + parity driver + unit test
        rlib = td / "libjsm155.rlib"
        subprocess.run(
            [
                "rustc", "--edition=2021", "--crate-type=rlib", "--crate-name=jsm155",
                "-D", "warnings", str(HERE / "josephson_squid_meissner_sluice.rs"), "-o", str(rlib),
            ],
            check=True,
        )
        rs_unit = td / "test_c155_rs"
        subprocess.run(
            [
                "rustc", "--edition=2021", "-D", "warnings", "--extern", f"jsm155={rlib}",
                str(HERE / "test_c155_test.rs"), "-o", str(rs_unit),
            ],
            check=True,
        )
        subprocess.run([str(rs_unit)], check=True)

        rs_drv = td / "drv_c155.rs"
        rs_vecs = ",\n".join(
            f"    Jsm155Input {{ seq_tick: {t}, temp_uk: {tu}, freq_khz: {fk}, shapiro_pv: {pv}, "
            f"loop_ph: {lp}, ic_na: {ic}, bias_na: {bi}, dphi_awb_ns: {dp}, shapiro_n: {sn}, flags: 0x{fl:02x} }}"
            for (t, tu, fk, pv, lp, ic, bi, dp, sn, fl) in vecs
        )
        rs_drv.write_text(
            f'''extern crate jsm155;
use jsm155::*;
fn main() {{
    let vecs: [Jsm155Input; 64] = [
{rs_vecs}
    ];
    let mut ctx = Jsm155Ctx::new();
    for v in vecs.iter() {{
        let o = jsm155_step(&mut ctx, v);
        println!("{{:02x}}:{{:04x}}:{{:01x}}:{{:04x}}:{{:02x}}:{{:02x}}:{{:06x}}",
                 o.state, o.voltage_mv, o.crowbar_active, o.pi_comb, o.scar_mask, o.fault_code, o.beta_prod);
    }}
}}
''',
            encoding="utf-8",
        )
        rs_bin = td / "drv_c155_rs"
        subprocess.run(
            ["rustc", "--edition=2021", "-O", "--extern", f"jsm155={rlib}", str(rs_drv), "-o", str(rs_bin)],
            check=True,
        )
        rs_out = subprocess.check_output([str(rs_bin)], text=True).strip().splitlines()

        # 3. SystemVerilog behavioral RTL + 4. Yosys iCE40 synthesized gate-level netlist
        sv_tb = td / "tb_parity.sv"
        sv_calls = []
        for t, tu, fk, pv, lp, ic, bi, dp, sn, fl in vecs:
            tu_s = f"-32'sd{abs(tu)}" if tu < 0 else f"32'sd{tu}"
            bi_s = f"-16'sd{abs(bi)}" if bi < 0 else f"16'sd{bi}"
            dp_s = f"-16'sd{abs(dp)}" if dp < 0 else f"16'sd{dp}"
            sv_calls.append(
                f"        run_vec(32'd{t}, {tu_s}, 24'd{fk & 0xFFFFFF}, 26'd{pv & 0x3FFFFFF}, "
                f"10'd{lp & 0x3FF}, 12'd{ic & 0xFFF}, {bi_s}, {dp_s}, 3'd{sn & 0x7}, 8'h{fl:02x});"
            )
        sv_calls_block = "\n".join(sv_calls)
        sv_tb.write_text(
            f'''`timescale 1ns/1ps
module tb_parity;
    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg rst_n = 1'b0;
    reg step_en = 1'b0;
    reg [31:0] seq_tick_in = 0;
    reg signed [31:0] temp_uk_in = 0;
    reg [23:0] freq_khz_in = 0;
    reg [25:0] shapiro_pv_in = 0;
    reg [9:0] loop_ph_in = 0;
    reg [11:0] ic_na_in = 0;
    reg signed [15:0] bias_na_in = 0;
    reg signed [15:0] dphi_awb_ns_in = 0;
    reg [2:0] shapiro_n_in = 0;
    reg [7:0] flags_in = 0;

    wire [7:0] state_out;
    wire [15:0] voltage_mv_out;
    wire actuate_5v;
    wire crowbar_out;
    wire [15:0] pi_comb_out;
    wire [7:0] scar_mask_out;
    wire [7:0] fault_code_out;
    wire [21:0] beta_prod_out;

    josephson_squid_meissner_sluice dut (
        .clk(clk), .rst_n(rst_n), .ext_kill_in(1'b0), .step_en(step_en),
        .seq_tick_in(seq_tick_in), .temp_uk_in(temp_uk_in),
        .freq_khz_in(freq_khz_in), .shapiro_pv_in(shapiro_pv_in),
        .loop_ph_in(loop_ph_in), .ic_na_in(ic_na_in),
        .bias_na_in(bias_na_in), .dphi_awb_ns_in(dphi_awb_ns_in),
        .shapiro_n_in(shapiro_n_in), .flags_in(flags_in),
        .state_out(state_out), .voltage_mv_out(voltage_mv_out),
        .actuate_5v(actuate_5v), .crowbar_out(crowbar_out),
        .pi_comb_out(pi_comb_out), .scar_mask_out(scar_mask_out),
        .fault_code_out(fault_code_out), .beta_prod_out(beta_prod_out)
    );

    task run_vec(
        input [31:0] t, input signed [31:0] tu, input [23:0] fk, input [25:0] pv,
        input [9:0] lp, input [11:0] ic, input signed [15:0] bi, input signed [15:0] dp,
        input [2:0] sn, input [7:0] fl
    );
        begin
            @(negedge clk);
            seq_tick_in = t; temp_uk_in = tu; freq_khz_in = fk; shapiro_pv_in = pv;
            loop_ph_in = lp; ic_na_in = ic; bias_na_in = bi; dphi_awb_ns_in = dp;
            shapiro_n_in = sn; flags_in = fl; step_en = 1'b1;
            @(posedge clk);
            #1;
            $display("VEC %02x:%04x:%01x:%04x:%02x:%02x:%06x",
                     state_out, voltage_mv_out, crowbar_out, pi_comb_out, scar_mask_out, fault_code_out, beta_prod_out);
            @(negedge clk);
            step_en = 1'b0;
        end
    endtask

    initial begin
        rst_n = 1'b0; #20; rst_n = 1'b1; #10;
{sv_calls_block}
        $finish;
    end
endmodule
''',
            encoding="utf-8",
        )

        # Standalone RTL self-check testbench
        vvp_unit = td / "tb_unit.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-Wall", "-o", str(vvp_unit),
                str(HERE / "josephson_squid_meissner_sluice.sv"),
                str(HERE / "tb_josephson_squid_meissner_sluice.sv"),
            ],
            check=True,
        )
        subprocess.run(["vvp", str(vvp_unit)], check=True)

        # Behavioral RTL parity
        vvp_rtl = td / "tb_rtl.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-Wall", "-o", str(vvp_rtl),
                str(HERE / "josephson_squid_meissner_sluice.sv"), str(sv_tb),
            ],
            check=True,
        )
        rtl_raw = subprocess.check_output(["vvp", str(vvp_rtl)], text=True)
        rtl_out = [ln[4:].strip() for ln in rtl_raw.splitlines() if ln.startswith("VEC ")]

        # Yosys iCE40 gate-level synthesis + netlist simulation
        synth_v = td / "jsm155_synth.v"
        stat_txt = td / "stat_core.txt"
        subprocess.run(
            [
                "yosys", "-q", "-p",
                f"read_verilog -sv {HERE / 'josephson_squid_meissner_sluice.sv'}; "
                f"synth_ice40 -top josephson_squid_meissner_sluice; "
                f"tee -o {stat_txt} stat; write_verilog -noattr {synth_v}",
            ],
            check=True,
        )
        stat_body = stat_txt.read_text(encoding="utf-8")
        if "SB_MAC16" in stat_body:
            print("[KILL] SB_MAC16 DSP inferred in core netlist!", file=sys.stderr)
            return 1
        m_lut = re.search(r"SB_LUT4\s+(\d+)", stat_body)
        lut_count = int(m_lut.group(1)) if m_lut else 0

        cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")
        vvp_gate = td / "tb_gate.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", "-o", str(vvp_gate),
                str(cells_sim), str(synth_v), str(sv_tb),
            ],
            check=True,
        )
        gate_raw = subprocess.check_output(["vvp", str(vvp_gate)], text=True)
        gate_out = [ln[4:].strip() for ln in gate_raw.splitlines() if ln.startswith("VEC ")]

        if not (py_out == c_out == rs_out == rtl_out == gate_out):
            for idx_v in range(len(py_out)):
                vals = (py_out[idx_v], c_out[idx_v], rs_out[idx_v], rtl_out[idx_v], gate_out[idx_v])
                if len(set(vals)) != 1:
                    print(f"[KILL] Mismatch at vector {idx_v + 1}: PY={vals[0]} C={vals[1]} RS={vals[2]} RTL={vals[3]} GATE={vals[4]}", file=sys.stderr)
                    break
            return 1

        # Physical SPI top synthesis + nextpnr-ice40 + icetime SG48 STA
        top_json = td / "top.json"
        top_asc = td / "top.asc"
        sta_rpt = td / "sta.rpt"
        top_stat = td / "stat_top.txt"
        subprocess.run(
            [
                "yosys", "-q", "-p",
                f"read_verilog -sv {HERE / 'josephson_squid_meissner_sluice.sv'} {HERE / 'josephson_squid_meissner_spi_top.sv'}; "
                f"synth_ice40 -top josephson_squid_meissner_spi_top -json {top_json}; tee -o {top_stat} stat",
            ],
            check=True,
        )
        if "SB_MAC16" in top_stat.read_text(encoding="utf-8"):
            print("[KILL] SB_MAC16 DSP inferred in SPI top!", file=sys.stderr)
            return 1
        pnr = subprocess.run(
            [
                "nextpnr-ice40", "--up5k", "--package", "sg48",
                "--pcf", str(HERE / "ice40up5k_sg48.pcf"),
                "--json", str(top_json), "--asc", str(top_asc),
                "--freq", "12", "--seed", "155",
            ],
            capture_output=True, text=True,
        )
        pnr_log = pnr.stdout + "\n" + pnr.stderr
        if pnr.returncode != 0:
            print(pnr_log, file=sys.stderr)
            return pnr.returncode
        pnr_freqs = [int(m.group(1)) * 100 + int(m.group(2)) for m in re.finditer(r"Max frequency for clock[^:]*:\s*(\d+)\.(\d+)\s*MHz", pnr_log)]
        pnr_min_centi = min(pnr_freqs) if pnr_freqs else 0
        m_lc = re.search(r"ICESTORM_LC:\s*(\d+)/\s*(\d+)", pnr_log)
        lc_used = int(m_lc.group(1)) if m_lc else 0
        lc_total = int(m_lc.group(2)) if m_lc else 5280

        sta_proc = subprocess.run(
            ["icetime", "-d", "up5k", "-P", "sg48", "-p", str(HERE / "ice40up5k_sg48.pcf"), "-mtr", str(sta_rpt), str(top_asc)],
            capture_output=True, text=True, check=True,
        )
        sta_txt = sta_proc.stdout + "\n" + sta_rpt.read_text(encoding="utf-8")
        m_sta = re.search(r"\((\d+)\.(\d+)\s*MHz\)", sta_txt)
        sta_centi = (int(m_sta.group(1)) * 100 + int(m_sta.group(2))) if m_sta else 0

        if not (py_out == c_out == rs_out == rtl_out == gate_out):
            for idx_v in range(len(py_out)):
                vals = (py_out[idx_v], c_out[idx_v], rs_out[idx_v], rtl_out[idx_v], gate_out[idx_v])
                if len(set(vals)) != 1:
                    print(f"[KILL] Mismatch at vector {idx_v + 1}: PY={vals[0]} C={vals[1]} RS={vals[2]} RTL={vals[3]} GATE={vals[4]}", file=sys.stderr)
                    break
            return 1

        if pnr_min_centi < 1200 or sta_centi < 1200:
            print(f"[KILL] Timing below 12.00 MHz: nextpnr={pnr_min_centi} cMHz, icetime={sta_centi} cMHz", file=sys.stderr)
            return 1

        print(
            f"[OPEN 0xA5] Cell 46 5-WAY PARITY: 64/64 XOR == 0 | SHA-256={py_sha[:16]} | "
            f"%xmm=0 | DSP=0 | SB_LUT4={lut_count} | LC={lc_used}/{lc_total} | "
            f"nextpnr={pnr_min_centi // 100}.{pnr_min_centi % 100:02d} MHz | "
            f"icetime={sta_centi // 100}.{sta_centi % 100:02d} MHz"
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
