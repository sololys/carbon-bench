#!/usr/bin/env python3
"""verify_c145_parity.py — 5-veis bit-eksakt verifikasjon (0 float) for CARBON 145.

Verifiserer XOR == 0 for Joseph Henry gjensidig-induktans- & metningssluse:
  1. Python 0-float eksakt SI-heltallsreferanse (1 nWb == 1 uH * 1 mA)
  2. ISO C11 (-std=c11 -O2 -pedantic -Werror -mgeneral-regs-only + ASan/UBSan + 0 %xmm + /dev/full WAL)
  3. #![no_std] #![forbid(unsafe_code)] Rust (-D warnings -C overflow-checks=yes)
  4. SystemVerilog RTL (iverilog -g2012 -Wall + sub-syklus 0 mV-sjekk)
  5. Syntetisert Yosys synth_ice40 -dsp -noabc gate-nettliste (cells_sim.v)
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
import re
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
POISON_I32 = -0x8000_0000
MAX_I32 = 0x7FFF_FFFF
POISON_I64 = -0x8000_0000_0000_0000
MASK32 = 0xFFFF_FFFF
MASK64 = 0xFFFF_FFFF_FFFF_FFFF
L01_MAGIC = 0x4845_4E35

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

FPU_RE = re.compile(r"%(?:xmm|ymm|zmm)\d+|%st\(|cvtsi2s[sd]|adds[sd]|muls[sd]")


@dataclass
class PyHenryRegs:
    state_q: int = GATE_HOLD
    reason_q: int = 0x00
    kill_latched_q: bool = False
    trap_latched_q: bool = False
    boot_verified_q: bool = False
    asym_streak_q: int = 0
    commit_count_q: int = 0
    last_tick_q: int = 0
    l01_s1_q: bool = False
    l01_s2_q: bool = False
    l01_prev_q: bool = False


def _u32(v: int) -> int:
    return v & MASK32


def _u64(v: int) -> int:
    return v & MASK64


def py_step(r: PyHenryRegs, row: tuple) -> str:
    (
        ext_k, l01_k, l01_tok, ev, tick,
        i1, i2, di1, di2, p11, p21, p12,
        cid, wid, isat, ibleed, dimin, lkill, lwarn, mmin, tau, trap_lim,
    ) = row

    l01_rise = r.l01_s2_q and (not r.l01_prev_q)
    ns1, ns2, nprev = bool(l01_k), r.l01_s1_q, r.l01_s2_q

    cfg_poison = any(x == POISON_I32 for x in (isat, ibleed, dimin, lkill, lwarn, mmin)) or (tau == POISON_I64)
    cfg_bad = (
        cfg_poison or isat <= 0 or ibleed < 0 or ibleed >= isat
        or dimin <= 0 or lkill <= 0 or lwarn <= lkill or mmin <= 0
        or tau < 0 or tau == 0x7FFF_FFFF_FFFF_FFFF or trap_lim == 0
    )
    if not cfg_bad:
        min_rec_arm = mmin * dimin * dimin
        if min_rec_arm < (1 << 64) and tau >= min_rec_arm:
            cfg_bad = True
    in_poison = any(x == POISON_I32 for x in (i1, i2, di1, di2, p11, p21, p12))

    abs_i1 = abs(i1) if not in_poison else 0
    abs_i2 = abs(i2) if not in_poison else 0
    abs_di1 = abs(di1) if not in_poison else 0
    abs_di2 = abs(di2) if not in_poison else 0
    abs_p11 = abs(p11) if not in_poison else 0
    abs_p21 = abs(p21) if not in_poison else 0
    abs_p12 = abs(p12) if not in_poison else 0

    coil_cooled = (not in_poison and not cfg_bad) and (abs_i1 <= ibleed and abs_i2 <= ibleed)
    overcurrent = (not cfg_bad and not in_poison) and (abs_i1 > isat or abs_i2 > isat)
    dc_quiet = (not cfg_bad and not in_poison) and (abs_di1 < dimin or abs_di2 < dimin)

    sat_kill = False
    knee_or_asym = False
    if not cfg_bad and not in_poison and not overcurrent and not dc_quiet:
        sign_mis = (di1 > 0 and p11 <= 0) or (di1 < 0 and p11 >= 0)
        if sign_mis or abs_p11 < lkill * abs_di1:
            sat_kill = True
        elif ev:
            d_henry = p21 * di2 - p12 * di1
            if (
                abs_p11 < lwarn * abs_di1
                or abs_p21 < mmin * abs_di1
                or abs_p12 < mmin * abs_di2
                or abs(d_henry) > tau
            ):
                knee_or_asym = True

    imm = bool(ext_k) or cfg_bad or in_poison or overcurrent or sat_kill
    tick_ok = tick > r.last_tick_q
    l01_auth = l01_rise and (l01_tok == L01_MAGIC) and tick_ok and coil_cooled and (not imm)

    if imm:
        r.kill_latched_q, r.state_q = True, GATE_KILL
        r.reason_q = 0x0C if ext_k else (0x0D if (cfg_bad or in_poison) else 0x0E)
    elif r.kill_latched_q or r.trap_latched_q:
        wk = r.kill_latched_q
        if l01_auth and not ev:
            r.kill_latched_q = r.trap_latched_q = r.boot_verified_q = False
            r.asym_streak_q, r.last_tick_q = 0, tick
            r.state_q, r.reason_q = GATE_HOLD, 0x02
        else:
            r.state_q = GATE_KILL if wk else GATE_TRAP
            r.reason_q = 0x0B if wk else 0x0A
    elif not ev:
        r.state_q, r.reason_q = GATE_HOLD, 0x03
    elif not tick_ok:
        r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x09
    elif dc_quiet:
        r.last_tick_q = tick
        r.state_q, r.reason_q = GATE_HOLD, 0x04
    elif knee_or_asym:
        r.asym_streak_q = min(255, r.asym_streak_q + 1)
        r.last_tick_q = tick
        if r.asym_streak_q >= trap_lim:
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        else:
            r.state_q, r.reason_q = GATE_HOLD, 0x07
    else:
        r.asym_streak_q, r.last_tick_q = 0, tick
        if not r.boot_verified_q:
            r.boot_verified_q, r.state_q, r.reason_q = True, GATE_HOLD, 0x05
        elif wid == 0 or cid == 0 or wid == cid:
            r.state_q, r.reason_q = GATE_HOLD, 0x06
        else:
            r.state_q, r.reason_q = GATE_OPEN, 0x01
            r.commit_count_q = min(0xFFFF, r.commit_count_q + 1)

    r.l01_s1_q, r.l01_s2_q, r.l01_prev_q = ns1, ns2, nprev
    is_kill_comb = imm or r.kill_latched_q or (r.state_q == GATE_KILL)
    live_ok = (r.state_q == GATE_OPEN) and (not is_kill_comb)
    return (
        f"ST={r.state_q:02X} RSN={r.reason_q:02X} ACT={int(live_ok)} MV={5000 if live_ok else 0:04X} "
        f"KL={int(r.kill_latched_q)} TL={int(r.trap_latched_q)} BV={int(r.boot_verified_q)} "
        f"STR={r.asym_streak_q:02X} CNT={r.commit_count_q:04X}"
    )


def build_vectors() -> list[tuple]:
    # i_sat=5000 mA, i_bleed=50 mA, di_min=20 mA, L_kill=25 uH, L_warn=80 uH, M_min=40 uH, tau=0, trap_lim=2
    std = (5000, 50, 20, 25, 80, 40, 0, 2)

    return [
        # C00: Stille buss etter POR -> HOLD
        (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # C01: 0 Hz likestrom (i1=800 mA, di1=0, di2=0) -> galvanisk sperret i HOLD (RSN_QUIET_DC_BLOCK)!
        (0, 0, 0, 1, 1, 800, 400, 0, 0, 0, 0, 0, 10, 20, *std),
        # C02: Frisk Henry-puls (L=120 uH, M21=M12=60 uH: di1=+100, dphi11=+12000, dphi21=+6000, di2=-50, dphi12=-3000) -> oppstarts-HOLD (BV=1)
        (0, 0, 0, 1, 2, 500, -250, 100, -50, 12000, 6000, -3000, 10, 20, *std),
        # C03: Mangler eksternt vitne (wit==cand) -> HOLD
        (0, 0, 0, 1, 3, 500, -250, 100, -50, 12000, 6000, -3000, 10, 10, *std),
        # C04: Gyldig positiv halvperiode + vitne -> OPEN (5000 mV, cnt=1)
        (0, 0, 0, 1, 4, 500, -250, 100, -50, 12000, 6000, -3000, 11, 22, *std),
        # C05: Leyden-krukke svingende negativ halvperiode (di1=-100, dphi11=-12000, dphi21=-6000, di2=+50, dphi12=+3000) -> OPEN (cnt=2)!
        (0, 0, 0, 1, 5, -500, 250, -100, 50, -12000, -6000, 3000, 12, 24, *std),
        # C06: Mykt B-H-kne (dphi11=+6000 -> L_diff=60 uH < L_warn=80 uH, men >= L_kill=25 uH) -> HOLD (streak=1)
        (0, 0, 0, 1, 6, 3800, -250, 100, -50, 6000, 6000, -3000, 13, 26, *std),
        # C07: Kortsluttet vinding / virvelstromstyv over luftgapet (M21=45 uH != M12=60 uH -> d_henry != 0) -> TRAP (0x5A)!
        (0, 0, 0, 1, 7, 500, -250, 100, -50, 12000, 4500, -3000, 14, 28, *std),
        # C08..C10: 1/2*L*I^2 snubberbevis: L01 stigende flanke MENS spolen fortsatt er varm (i1=600 mA > 50 mA) -> NEKTER reset, forblir TRAP!
        (0, 1, L01_MAGIC, 0, 8, 600, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 8, 600, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 8, 600, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # C11..C15: Utlad spolen gjennom friløpsdiode til i1=20 mA <= 50 mA + ny L01 stigende flanke -> frigir TRAP -> HOLD!
        (0, 0, 0, 0, 8, 20, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 0, 8, 20, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 9, 20, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 9, 20, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 9, 20, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # C16..C17: Re-kalibrering + OPEN (cnt=3)
        (0, 0, 0, 1, 10, 500, -250, 100, -50, 12000, 6000, -3000, 15, 30, *std),
        (0, 0, 0, 1, 11, 500, -250, 100, -50, 12000, 6000, -3000, 16, 32, *std),
        # C18: Hard kjernemetning (dPhi/di -> 0: di1=+200 mA, men dphi11=+2000 nWb -> L_diff=10 uH < L_kill=25 uH!) -> klebrig KILL (0x00)!
        (0, 0, 0, 1, 12, 4800, -250, 200, -50, 2000, 12000, -3000, 17, 34, *std),
        # C19..C22: Trip-free bevis: L01 stigende flanke MENS ext_kill_in=1 -> forblir KILL!
        (0, 0, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # C23..C27: Slipp feil + utladet spole + ren L01 stigende flanke -> HOLD
        (0, 0, 0, 0, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 0, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # C28: Direkte overstrom i1 = 6000 mA > i_sat_max = 5000 mA -> KILL (RSN_CORE_SAT_KILL)
        (0, 0, 0, 1, 15, 6000, 0, 100, -50, 12000, 6000, -3000, 18, 36, *std),
        # C29..C31: L01-reset ved eval_valid=0 MENS INT32_MIN-gift star pa bussen -> NEKTER reset, forblir KILL!
        (0, 1, L01_MAGIC, 0, 16, POISON_I32, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 16, POISON_I32, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 16, POISON_I32, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # C32: Ugyldig tau_rec = INT64_MAX (forsok pa a skru av M12==M21) -> KILL (RSN_CFG_OR_POISON)!
        (0, 0, 0, 1, 17, 500, -250, 100, -50, 12000, 6000, -3000, 19, 38, *(5000, 50, 20, 25, 80, 40, 0x7FFF_FFFF_FFFF_FFFF, 2)),
        # C33: Ekstrem motfase-grense (MAX_I32 / -MAX_I32) -> KILL
        (0, 0, 0, 1, 18, MAX_I32, -MAX_I32, MAX_I32, -MAX_I32, MAX_I32, MAX_I32, -MAX_I32, 20, 40, *std),
    ]


def main() -> int:
    vecs = build_vectors()
    regs = PyHenryRegs()
    py_lines = [f"HCYC={i:02X} {py_step(regs, row)}" for i, row in enumerate(vecs)]

    assert "ST=3C RSN=04 ACT=0 MV=0000" in py_lines[1], py_lines[1]   # 0 Hz DC sperret i HOLD!
    assert "ST=A5 RSN=01 ACT=1 MV=1388" in py_lines[4], py_lines[4]   # Henry +puls -> OPEN
    assert "ST=A5 RSN=01 ACT=1 MV=1388" in py_lines[5], py_lines[5]   # Leyden -puls -> OPEN
    assert "ST=3C RSN=07 ACT=0 MV=0000" in py_lines[6], py_lines[6]   # Mykt B-H-kne -> HOLD
    assert "ST=5A RSN=08 ACT=0 MV=0000" in py_lines[7], py_lines[7]   # M21 != M12 -> TRAP!
    assert "ST=5A RSN=0A ACT=0 MV=0000" in py_lines[10], py_lines[10] # Varm spole nekter L01-reset!
    assert "ST=3C RSN=02 ACT=0 MV=0000" in py_lines[15], py_lines[15] # Kald spole godtar L01-reset!
    assert "ST=00 RSN=0E ACT=0 MV=0000" in py_lines[18], py_lines[18] # dPhi/di metning -> KILL!
    assert "ST=00 RSN=0C ACT=0 MV=0000" in py_lines[22], py_lines[22] # Trip-free KILL > L01!
    assert "ST=3C RSN=02 ACT=0 MV=0000" in py_lines[27], py_lines[27] # Gjenopprettet HOLD
    assert "ST=00 RSN=0E ACT=0 MV=0000" in py_lines[28], py_lines[28] # Overstrom -> KILL!

    with tempfile.TemporaryDirectory(prefix="c145_verify_") as tmp:
        td = Path(tmp)
        txt_path = td / "henry_trace.txt"
        hex_path = td / "henry_trace.hex"

        txt_path.write_text(
            "\n".join(
                f"{r[0]} {r[1]} {r[2]:08x} {r[3]} {r[4]} "
                f"{_u32(r[5]):08x} {_u32(r[6]):08x} {_u32(r[7]):08x} {_u32(r[8]):08x} "
                f"{_u32(r[9]):08x} {_u32(r[10]):08x} {_u32(r[11]):08x} {r[12]:08x} {r[13]:08x} "
                f"{_u32(r[14]):08x} {_u32(r[15]):08x} {_u32(r[16]):08x} "
                f"{_u32(r[17]):08x} {_u32(r[18]):08x} {_u32(r[19]):08x} {_u64(r[20]):016x} {r[21]}"
                for r in vecs
            ) + "\n",
            encoding="utf-8",
        )
        hex_path.write_text(
            "\n".join(
                f"{r[0]:02x}{r[1]:02x}{r[2]:08x}{r[3]:02x}{r[4]:08x}"
                f"{_u32(r[5]):08x}{_u32(r[6]):08x}{_u32(r[7]):08x}{_u32(r[8]):08x}"
                f"{_u32(r[9]):08x}{_u32(r[10]):08x}{_u32(r[11]):08x}{r[12]:08x}{r[13]:08x}"
                f"{_u32(r[14]):08x}{_u32(r[15]):08x}{_u32(r[16]):08x}"
                f"{_u32(r[17]):08x}{_u32(r[18]):08x}{_u32(r[19]):08x}{_u64(r[20]):016x}{r[21]:02x}"
                for r in vecs
            ) + "\n",
            encoding="utf-8",
        )

        # 2. ISO C11 (-pedantic -Werror -mgeneral-regs-only + ASan/UBSan + 0 %xmm + /dev/full WAL)
        c_obj = td / "c145.o"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-c", str(HERE / "test_c145.c"), "-o", str(c_obj),
            ],
            check=True,
        )
        dis = subprocess.check_output(["objdump", "-d", str(c_obj)], text=True)
        assert FPU_RE.search(dis) is None, "Fant FPU/XMM i C11!"

        c_bin = td / "test_c145"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                str(HERE / "test_c145.c"), "-o", str(c_bin),
            ],
            check=True,
        )
        c_out = subprocess.check_output([str(c_bin), str(txt_path), str(td / "wal.bin")], text=True)
        c_lines = [ln.strip() for ln in c_out.splitlines() if ln.startswith("HCYC=")]

        # 3. #![no_std] Rust (-D warnings -C overflow-checks=yes)
        rlib = td / "libhenry_mutual_inductance_sluice.rlib"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "--crate-type", "rlib",
                "-D", "warnings", "-C", "overflow-checks=yes",
                str(HERE / "henry_mutual_inductance_sluice.rs"), "-o", str(rlib),
            ],
            check=True,
        )
        rs_bin = td / "test_c145_rs"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "-D", "warnings", "-C", "overflow-checks=yes",
                "--extern", f"henry_mutual_inductance_sluice={rlib}",
                str(HERE / "test_c145_test.rs"), "-o", str(rs_bin),
            ],
            check=True,
        )
        rs_out = subprocess.check_output([str(rs_bin), str(txt_path)], text=True)
        rs_lines = [ln.strip() for ln in rs_out.splitlines() if ln.startswith("HCYC=")]

        # 4. SystemVerilog RTL (iverilog -g2012 -Wall)
        rvvp = td / "rtl.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-Wall", f"-Ptb_henry_mutual_inductance_sluice.NUM_VECS={len(vecs)}", "-o", str(rvvp),
                str(HERE / "henry_mutual_inductance_sluice.sv"),
                str(HERE / "tb_henry_mutual_inductance_sluice.sv"),
            ],
            check=True,
        )
        rout = subprocess.check_output(["vvp", "-N", str(rvvp)], cwd=str(td), text=True)
        rtl_lines = [ln.strip().upper() for ln in rout.splitlines() if ln.upper().startswith("HCYC=")]

        # 5. Syntetisert Yosys synth_ice40 -dsp -noabc Gate-Nettliste (cells_sim.v)
        gv = td / "gate.v"
        ycmd = (
            f"read_verilog -sv {HERE / 'henry_mutual_inductance_sluice.sv'}; "
            f"synth_ice40 -top henry_mutual_inductance_sluice -dsp -noabc; "
            f"write_verilog -noattr {gv}"
        )
        subprocess.run(["yosys", "-q", "-p", ycmd], check=True)

        cells_candidates = [
            Path("/usr/share/yosys/ice40/cells_sim.v"),
            Path("/usr/local/share/yosys/ice40/cells_sim.v"),
        ]
        cells_sim = next((p for p in cells_candidates if p.is_file()), cells_candidates[0])
        gvvp = td / "gate.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", f"-Ptb_henry_mutual_inductance_sluice.NUM_VECS={len(vecs)}",
                "-o", str(gvvp), str(cells_sim), str(gv),
                str(HERE / "tb_henry_mutual_inductance_sluice.sv"),
            ],
            check=True,
        )
        gout = subprocess.check_output(["vvp", "-N", str(gvvp)], cwd=str(td), text=True)
        gate_lines = [ln.strip().upper() for ln in gout.splitlines() if ln.upper().startswith("HCYC=")]

    for lbl, other in (("C11", c_lines), ("Rust", rs_lines), ("RTL", rtl_lines), ("Gate", gate_lines)):
        if py_lines != other:
            diffs = [(idx, a, b) for idx, (a, b) in enumerate(zip(py_lines, other)) if a != b]
            raise AssertionError(f"Py != {lbl}: {diffs[:3]}")

    print(
        f"[CARBON 145 OPEN 0xA5] {len(py_lines)}/{len(py_lines)} sykluser 5-veis XOR == 0 "
        "(Python == C11 ASan/UBSan/0-XMM == no_std Rust == SV RTL == Yosys iCE40 Gate "
        "+ 0Hz DC-sperre + dPhi/di metningsvakt + M12==M21 + 1/2*L*I^2 snubberlås + /dev/full WAL)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
