#!/usr/bin/env python3
"""verify_c143_parity.py — 5-veis bit-eksakt verifikasjon (0 float, 0 DSP) for CARBON 143.

Verifiserer XOR == 0 over alle grensepunkter pa tallinjen (J_1 <= 0, J_K <= 0 < J_1,
0 < J_K < J_min, J_K == J_min, J_min == dx og ekstrem fortynningsbolge -INT64_MAX..+INT64_MAX):
  1. Python 0-float heltallsreferanse
  2. ISO C11 (-std=c11 -O2 -pedantic -Werror -mgeneral-regs-only + ASan/UBSan + 0 %xmm)
  3. #![no_std] #![forbid(unsafe_code)] Rust (-D warnings -C overflow-checks=yes)
  4. SystemVerilog RTL (iverilog -g2012 -Wall + sub-syklus 0 mV-sjekk)
  5. Syntetisert Yosys synth_ice40 gate-nettliste (cells_sim.v, 0 SB_MAC16 DSP!)
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
import re
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
POISON_I64 = -0x8000_0000_0000_0000
MAX_I64 = 0x7FFF_FFFF_FFFF_FFFF
MASK64 = 0xFFFF_FFFF_FFFF_FFFF
L01_MAGIC = 0x5348_4B35

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

FPU_RE = re.compile(r"%(?:xmm|ymm|zmm)\d+|%st\(|cvtsi2s[sd]|adds[sd]|muls[sd]")


@dataclass
class PyShockRegs:
    state_q: int = GATE_HOLD
    reason_q: int = 0x00
    kill_latched_q: bool = False
    trap_latched_q: bool = False
    boot_verified_q: bool = False
    comp_streak_q: int = 0
    commit_count_q: int = 0
    last_tick_q: int = 0
    l01_s1_q: bool = False
    l01_s2_q: bool = False
    l01_prev_q: bool = False


def _u64(v: int) -> int:
    return v & MASK64


def py_step(r: PyShockRegs, row: tuple) -> str:
    (
        ext_k, l01_k, l01_tok, ev, tick,
        c0, c1, c2, c3, cid, wid,
        dx, jmin, cmin, k_hor, trap_lim,
    ) = row

    l01_rise = r.l01_s2_q and (not r.l01_prev_q)
    ns1, ns2, nprev = bool(l01_k), r.l01_s1_q, r.l01_s2_q

    cfg_poison = any(x == POISON_I64 for x in (dx, jmin, cmin))
    cfg_bad = cfg_poison or dx <= 0 or jmin < 1 or jmin > dx or cmin <= 0 or k_hor == 0 or trap_lim == 0
    c_prof = (c0, c1, c2, c3)
    poison = any(x == POISON_I64 for x in c_prof)
    max_c_mag = max((abs(x) for x in c_prof if x != POISON_I64), default=0)

    shock_1beat = False
    horizon_warn = False
    if not cfg_bad and not poison:
        for i in range(3):
            dc = c_prof[i] - c_prof[i + 1]
            j_1 = dx - dc
            j_k = dx - k_hor * dc
            if j_1 <= 0:
                shock_1beat = True
            elif ev and j_k < jmin:
                horizon_warn = True

    imm = bool(ext_k) or cfg_bad or poison or shock_1beat
    tick_ok = tick > r.last_tick_q
    l01_auth = l01_rise and (l01_tok == L01_MAGIC) and tick_ok and (not imm)

    if imm:
        r.kill_latched_q, r.state_q = True, GATE_KILL
        r.reason_q = 0x0C if ext_k else (0x0D if (cfg_bad or poison) else 0x0E)
    elif r.kill_latched_q or r.trap_latched_q:
        wk = r.kill_latched_q
        if l01_auth and not ev:
            r.kill_latched_q = r.trap_latched_q = r.boot_verified_q = False
            r.comp_streak_q, r.last_tick_q = 0, tick
            r.state_q, r.reason_q = GATE_HOLD, 0x02
        else:
            r.state_q = GATE_KILL if wk else GATE_TRAP
            r.reason_q = 0x0B if wk else 0x0A
    elif not ev:
        r.state_q, r.reason_q = GATE_HOLD, 0x03
    elif not tick_ok:
        r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x09
    elif horizon_warn:
        r.comp_streak_q = min(255, r.comp_streak_q + 1)
        r.last_tick_q = tick
        if r.comp_streak_q >= trap_lim:
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        else:
            r.state_q, r.reason_q = GATE_HOLD, 0x07
    elif max_c_mag < cmin:
        r.last_tick_q = tick
        r.state_q, r.reason_q = GATE_HOLD, 0x04
    else:
        r.comp_streak_q, r.last_tick_q = 0, tick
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
        f"STR={r.comp_streak_q:02X} CNT={r.commit_count_q:04X}"
    )


def build_vectors() -> list[tuple]:
    # dx=100, j_min=20, c_min=50, K=4, trap_lim=2 -> margin_cap = 80 (dc <= 20 OPEN, 21..99 HOLD/TRAP, >=100 KILL)
    std = (100, 20, 50, 4, 2)
    strict = (100, 100, 50, 4, 2)  # J_min == dx -> kun dc <= 0 (fortynning/konstant) gir OPEN!
    huge = (1 << 61, 100, 50, 16, 3)

    return [
        # C00: Stille buss etter POR -> HOLD
        (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # C01: Dod linje (0,0,0,0) -> HOLD (RSN_DEAD_LINE)
        (0, 0, 0, 1, 1, 0, 0, 0, 0, 10, 20, *std),
        # C02: Fortynningsbolge (-200 < -50 < 100 < 300) -> oppstartskalibrering i HOLD (BV=1)
        (0, 0, 0, 1, 2, -200, -50, 100, 300, 10, 20, *std),
        # C03: Ekstrem fortynningsbolge (-MAX_I64 -> +MAX_I64, dc = -2^64+2!) -> OPEN uten underflyt (cnt=1)
        (0, 0, 0, 1, 3, -MAX_I64, 0, MAX_I64, MAX_I64, 11, 22, *std),
        # C04: Eksakt grense dc = 20 (J_4 = 100 - 4*20 = 20 == J_min) -> OPEN (cnt=2)
        (0, 0, 0, 1, 4, 220, 200, 180, 160, 12, 24, *std),
        # C05: Eksakt 1 over grensen dc = 21 -> HOLD (streak=1)
        (0, 0, 0, 1, 5, 221, 200, 200, 200, 13, 26, *std),
        # Dod linje {0,0,0,0} imellom -> hvitvasker IKKE comp_streak=1!
        (0, 0, 0, 1, 6, 0, 0, 0, 0, 13, 26, *std),
        # Tidligere glipe dc = 30 -> eskalerer til klebrig TRAP (0x5A)!
        (0, 0, 0, 1, 7, 200, 200, 230, 200, 14, 28, *std),
        # Forsok pa vanlig fortynnings-OPEN mens TRAP er last -> forblir i TRAP (STR=02)!
        (0, 0, 0, 1, 8, 100, 200, 300, 400, 15, 30, *std),
        # 2-FF CDC L01 stigende flanke -> frigir TRAP -> HOLD
        (0, 1, L01_MAGIC, 0, 9, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 9, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 9, 0, 0, 0, 0, 0, 0, *std),
        # Re-kalibrering ved J_min == dx (strict: dc=0) -> HOLD (BV=1, aldri rett til OPEN!)
        (0, 0, 0, 1, 10, 500, 500, 500, 500, 16, 32, *strict),
        # J_min == dx med dc = 0 -> OPEN (cnt=3)
        (0, 0, 0, 1, 11, 500, 500, 600, 700, 17, 34, *strict),
        # J_min == dx med dc = 1 -> HOLD!
        (0, 0, 0, 1, 12, 501, 500, 600, 700, 18, 36, *strict),
        # 72-bits multiplikasjonstest: dc = 2^60, dx = 2^61, K = 16 -> K*dc = 2^64 -> HOLD!
        (0, 0, 0, 1, 13, 1 << 60, 0, 0, 0, 19, 38, *huge),
        # Eksakt 1 under 1-slags sjokk: dc = 99 < dx = 100 -> HOLD!
        (0, 0, 0, 1, 14, 199, 100, 100, 100, 20, 40, *(100, 20, 50, 4, 5)),
        # Eksakt 1-slags sjokk: dc = 100 == dx (J_1 = 0 <= 0!) -> direkte til klebrig KILL (0x00)!
        (0, 0, 0, 1, 15, 200, 100, 100, 100, 21, 42, *std),
        # Trip-free bevis 1: L01 stigende flanke MENS ext_kill_in=1 -> forblir KILL!
        (0, 0, 0, 0, 15, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 16, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 16, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 16, 0, 0, 0, 0, 0, 0, *std),
        # Trip-free bevis 2: L01 stigende flanke ved eval_valid=0 MENS INT64_MIN-gift star inne -> forblir KILL!
        (0, 0, 0, 0, 16, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 0, 16, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 17, POISON_I64, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 17, POISON_I64, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 17, POISON_I64, 0, 0, 0, 0, 0, *std),
        # Slipp feil + ren L01 stigende flanke -> HOLD
        (0, 0, 0, 0, 17, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 0, 17, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 18, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 18, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 18, 0, 0, 0, 0, 0, 0, *std),
        # Ugyldig konfigurasjon j_min = 101 > dx = 100 -> KILL
        (0, 0, 0, 1, 19, 100, 200, 300, 400, 22, 44, *(100, 101, 50, 4, 2)),
        # Motfase-sjokk (+MAX_I64 mot -MAX_I64) -> KILL
        (0, 0, 0, 1, 20, MAX_I64, -MAX_I64, 0, 0, 23, 46, *std),
    ]


def main() -> int:
    vecs = build_vectors()
    regs = PyShockRegs()
    py_lines = [f"SCYC={i:02X} {py_step(regs, row)}" for i, row in enumerate(vecs)]

    assert "ST=A5 RSN=01 ACT=1 MV=1388" in py_lines[3], py_lines[3]
    assert "ST=A5 RSN=01 ACT=1 MV=1388" in py_lines[4], py_lines[4]
    assert "ST=3C RSN=07 ACT=0 MV=0000" in py_lines[5], py_lines[5]
    assert "ST=3C RSN=04 ACT=0 MV=0000 KL=0 TL=0 BV=1 STR=01" in py_lines[6], py_lines[6]
    assert "ST=5A RSN=08 ACT=0 MV=0000 KL=0 TL=1 BV=1 STR=02" in py_lines[7], py_lines[7]
    assert "ST=5A RSN=0A ACT=0 MV=0000 KL=0 TL=1 BV=1 STR=02" in py_lines[8], py_lines[8]
    assert "ST=3C RSN=07 ACT=0 MV=0000" in py_lines[15], py_lines[15]
    assert "ST=3C RSN=07 ACT=0 MV=0000" in py_lines[16], py_lines[16]
    assert "ST=00 RSN=0E ACT=0 MV=0000" in py_lines[17], py_lines[17]
    assert "ST=00 RSN=0C ACT=0 MV=0000" in py_lines[21], py_lines[21]
    assert "ST=00 RSN=0D ACT=0 MV=0000" in py_lines[26], py_lines[26]
    assert "ST=3C RSN=02 ACT=0 MV=0000" in py_lines[31], py_lines[31]

    with tempfile.TemporaryDirectory(prefix="c143_verify_") as tmp:
        td = Path(tmp)
        txt_path = td / "shock_trace.txt"
        hex_path = td / "shock_trace.hex"

        txt_path.write_text(
            "\n".join(
                f"{r[0]} {r[1]} {r[2]:08x} {r[3]} {r[4]} "
                f"{_u64(r[5]):016x} {_u64(r[6]):016x} {_u64(r[7]):016x} {_u64(r[8]):016x} "
                f"{r[9]:08x} {r[10]:08x} {_u64(r[11]):016x} {_u64(r[12]):016x} {_u64(r[13]):016x} "
                f"{r[14]} {r[15]}"
                for r in vecs
            ) + "\n",
            encoding="utf-8",
        )
        hex_path.write_text(
            "\n".join(
                f"{r[0]:02x}{r[1]:02x}{r[2]:08x}{r[3]:02x}{r[4]:08x}"
                f"{_u64(r[5]):016x}{_u64(r[6]):016x}{_u64(r[7]):016x}{_u64(r[8]):016x}"
                f"{r[9]:08x}{r[10]:08x}{_u64(r[11]):016x}{_u64(r[12]):016x}{_u64(r[13]):016x}"
                f"{r[14]:02x}{r[15]:02x}"
                for r in vecs
            ) + "\n",
            encoding="utf-8",
        )

        # 2. ISO C11 (-pedantic -Werror -mgeneral-regs-only + ASan/UBSan + 0 %xmm)
        c_obj = td / "c143.o"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-c", str(HERE / "test_c143.c"), "-o", str(c_obj),
            ],
            check=True,
        )
        dis = subprocess.check_output(["objdump", "-d", str(c_obj)], text=True)
        assert FPU_RE.search(dis) is None, "Fant FPU/XMM i C11!"

        c_bin = td / "test_c143"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                str(HERE / "test_c143.c"), "-o", str(c_bin),
            ],
            check=True,
        )
        c_out = subprocess.check_output([str(c_bin), str(txt_path), str(td / "wal.bin")], text=True)
        c_lines = [ln.strip() for ln in c_out.splitlines() if ln.startswith("SCYC=")]

        # 3. #![no_std] Rust (-D warnings -C overflow-checks=yes)
        rlib = td / "libshock_horizon_sluice.rlib"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "--crate-type", "rlib",
                "-D", "warnings", "-C", "overflow-checks=yes",
                str(HERE / "shock_horizon_sluice.rs"), "-o", str(rlib),
            ],
            check=True,
        )
        rs_bin = td / "test_c143_rs"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "-D", "warnings", "-C", "overflow-checks=yes",
                "--extern", f"shock_horizon_sluice={rlib}",
                str(HERE / "test_c143_test.rs"), "-o", str(rs_bin),
            ],
            check=True,
        )
        rs_out = subprocess.check_output([str(rs_bin), str(txt_path)], text=True)
        rs_lines = [ln.strip() for ln in rs_out.splitlines() if ln.startswith("SCYC=")]

        # 4. SystemVerilog RTL (iverilog -g2012 -Wall)
        rvvp = td / "rtl.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-Wall", f"-Ptb_shock_horizon_sluice.NUM_VECS={len(vecs)}", "-o", str(rvvp),
                str(HERE / "shock_horizon_sluice.sv"), str(HERE / "tb_shock_horizon_sluice.sv"),
            ],
            check=True,
        )
        rout = subprocess.check_output(["vvp", "-N", str(rvvp)], cwd=str(td), text=True)
        rtl_lines = [ln.strip().upper() for ln in rout.splitlines() if ln.upper().startswith("SCYC=")]

        # 5. Syntetisert Yosys synth_ice40 Gate-Nettliste (verifiser 0 SB_MAC16 DSP!)
        gv = td / "gate.v"
        ycmd = (
            f"read_verilog -sv {HERE / 'shock_horizon_sluice.sv'}; "
            f"synth_ice40 -top shock_horizon_sluice -noabc; "
            f"write_verilog -noattr {gv}"
        )
        subprocess.run(["yosys", "-q", "-p", ycmd], check=True)
        assert "SB_MAC16" not in gv.read_text(encoding="utf-8"), "Brukte SB_MAC16 DSP i gate-nettliste!"

        cells_candidates = [
            Path("/usr/share/yosys/ice40/cells_sim.v"),
            Path("/usr/local/share/yosys/ice40/cells_sim.v"),
        ]
        cells_sim = next((p for p in cells_candidates if p.is_file()), cells_candidates[0])
        gvvp = td / "gate.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", f"-Ptb_shock_horizon_sluice.NUM_VECS={len(vecs)}",
                "-o", str(gvvp), str(cells_sim), str(gv), str(HERE / "tb_shock_horizon_sluice.sv"),
            ],
            check=True,
        )
        gout = subprocess.check_output(["vvp", "-N", str(gvvp)], cwd=str(td), text=True)
        gate_lines = [ln.strip().upper() for ln in gout.splitlines() if ln.upper().startswith("SCYC=")]

    for lbl, other in (("C11", c_lines), ("Rust", rs_lines), ("RTL", rtl_lines), ("Gate", gate_lines)):
        if py_lines != other:
            diffs = [(idx, a, b) for idx, (a, b) in enumerate(zip(py_lines, other)) if a != b]
            raise AssertionError(f"Py != {lbl}: {diffs[:3]}")

    print(
        f"[CARBON 143 OPEN 0xA5] {len(py_lines)}/{len(py_lines)} sykluser 5-veis XOR == 0 "
        "(Python == C11 ASan/UBSan/0-XMM == no_std Rust == SV RTL == Yosys iCE40 Gate, 0 SB_MAC16 DSP)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
