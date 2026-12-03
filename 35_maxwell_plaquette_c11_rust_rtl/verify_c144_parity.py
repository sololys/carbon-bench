#!/usr/bin/env python3
"""verify_c144_parity.py — 5-veis bit-eksakt verifikasjon (0 float) for CARBON 144.

Verifiserer XOR == 0 for maxwell_plaquette_sluice (32 -> 33 -> 64 -> 65 bit):
  1. Python 0-float eksakt heltallsreferanse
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
L01_MAGIC = 0x4D41_5835

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

FPU_RE = re.compile(r"%(?:xmm|ymm|zmm)\d+|%st\(|cvtsi2s[sd]|adds[sd]|muls[sd]")


@dataclass
class PyMaxwRegs:
    state_q: int = GATE_HOLD
    reason_q: int = 0x00
    kill_latched_q: bool = False
    trap_latched_q: bool = False
    boot_verified_q: bool = False
    curl_streak_q: int = 0
    commit_count_q: int = 0
    last_tick_q: int = 0
    l01_s1_q: bool = False
    l01_s2_q: bool = False
    l01_prev_q: bool = False


def _u32(v: int) -> int:
    return v & MASK32


def _u64(v: int) -> int:
    return v & MASK64


def py_step(r: PyMaxwRegs, row: tuple) -> str:
    (
        ext_k, l01_k, l01_tok, ev, tick,
        x1, x2, y1, y2, dx, dy,
        cid, wid, dxmin, dymin, fmin, tau, trap_lim,
    ) = row

    l01_rise = r.l01_s2_q and (not r.l01_prev_q)
    ns1, ns2, nprev = bool(l01_k), r.l01_s1_q, r.l01_s2_q

    cfg_poison = (dxmin == POISON_I32) or (dymin == POISON_I32) or (fmin == POISON_I32) or (tau == POISON_I64)
    cfg_bad = cfg_poison or dxmin <= 0 or dymin <= 0 or fmin <= 0 or tau < 0 or trap_lim == 0
    if not cfg_bad and (tau >= fmin * dxmin or tau >= fmin * dymin):
        cfg_bad = True

    poison = any(v == POISON_I32 for v in (x1, x2, y1, y2, dx, dy))
    area_fail = (not cfg_bad and not poison) and (dx < dxmin or dy < dymin)

    max_f = 0
    curl_fail = False
    if ev and not cfg_bad and not poison and not area_fail:
        max_f = max(abs(x1), abs(x2), abs(y1), abs(y2))
        d_maxwell = (x2 - x1) * dx - (y2 - y1) * dy
        if abs(d_maxwell) > tau:
            curl_fail = True

    imm = bool(ext_k) or cfg_bad or poison or area_fail
    tick_ok = tick > r.last_tick_q
    l01_auth = l01_rise and (l01_tok == L01_MAGIC) and tick_ok and (not imm)

    if imm:
        r.kill_latched_q, r.state_q = True, GATE_KILL
        r.reason_q = 0x0C if ext_k else (0x0D if (cfg_bad or poison) else 0x0E)
    elif r.kill_latched_q or r.trap_latched_q:
        wk = r.kill_latched_q
        if l01_auth and not ev:
            r.kill_latched_q = r.trap_latched_q = r.boot_verified_q = False
            r.curl_streak_q, r.last_tick_q = 0, tick
            r.state_q, r.reason_q = GATE_HOLD, 0x02
        else:
            r.state_q = GATE_KILL if wk else GATE_TRAP
            r.reason_q = 0x0B if wk else 0x0A
    elif not ev:
        r.state_q, r.reason_q = GATE_HOLD, 0x03
    elif not tick_ok:
        r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x09
    elif curl_fail:
        r.curl_streak_q = min(255, r.curl_streak_q + 1)
        r.last_tick_q = tick
        if r.curl_streak_q >= trap_lim:
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        else:
            r.state_q, r.reason_q = GATE_HOLD, 0x07
    elif max_f < fmin:
        r.last_tick_q = tick
        r.state_q, r.reason_q = GATE_HOLD, 0x04
    else:
        r.curl_streak_q, r.last_tick_q = 0, tick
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
        f"STR={r.curl_streak_q:02X} CNT={r.commit_count_q:04X}"
    )


def build_vectors() -> list[tuple]:
    # dx_min=5, dy_min=5, f_min=100, tau=0 (eksakt potensial!), trap_lim=2
    exact = (5, 5, 100, 0, 2)
    # Bred konfig for a teste 64-bits wraparound-angrepet der |wrap| = 17.18e9 < tau = 20e9 < min_arm = 50e9!
    wide_tau = (100_000, 100_000, 500_000, 20_000_000_000, 2)

    # Bilineaert potensial Phi(x,y) = 7*x*y med dx=37, dy=113:
    # X(x,y)=7*y -> x1=700, x2=700 + 7*113=1491 (dX=791, dX*dx = 791*37 = 29267)
    # Y(x,y)=7*x -> y1=350, y2=350 + 7*37 =609  (dY=259, dY*dy = 259*113 = 29267) -> d_maxwell == 0!
    return [
        # C00: Stille buss etter POR -> HOLD
        (0, 0, 0, 0, 0, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        # C01: Dodt hjornefelt (0,0,0,0) -> HOLD (RSN_DEAD_FIELD)
        (0, 0, 0, 1, 1, 0, 0, 0, 0, 10, 10, 10, 20, *exact),
        # C02: Rektangulaert konservativt potensial (dx=37, dy=113, d_maxwell == 0) -> oppstartskalibrering HOLD (BV=1)
        (0, 0, 0, 1, 2, 700, 1491, 350, 609, 37, 113, 10, 20, *exact),
        # C03: Mangler vitne (wit_id == cand_id) -> HOLD
        (0, 0, 0, 1, 3, 700, 1491, 350, 609, 37, 113, 10, 10, *exact),
        # C04: Samme rektangulaere potensial + gyldig vitne -> OPEN (5000 mV, cnt=1)
        (0, 0, 0, 1, 4, 700, 1491, 350, 609, 37, 113, 11, 22, *exact),
        # C05: Maksimal 32-bits konservativ sadel (+MAX_I32 / -MAX_I32, Px == Py == +9.223e18, d_maxwell == 0) -> OPEN (cnt=2)!
        (0, 0, 0, 1, 5, -MAX_I32, MAX_I32, -MAX_I32, MAX_I32, MAX_I32, MAX_I32, 12, 24, *exact),
        # C06: 64-bits motfase-wraparound-angrep -> det 65. bitet avslorer avvik -> HOLD (STR=01)!
        (0, 0, 0, 1, 6, -MAX_I32, MAX_I32, MAX_I32, -MAX_I32, MAX_I32, MAX_I32, 13, 26, *wide_tau),
        # Dodt felt {0,0,0,0} imellom -> bevarer STR=01 uten hvitvasking!
        (0, 0, 0, 1, 7, 0, 0, 0, 0, 10, 10, 13, 26, *exact),
        # Skjult virvelpumpe runde 2 -> eskalerer til klebrig TRAP (0x5A, STR=02)!
        (0, 0, 0, 1, 8, 1000, 900, -1000, -900, 10, 10, 14, 28, *exact),
        # Konservativt felt mens TRAP er last -> forblir i TRAP (STR=02)!
        (0, 0, 0, 1, 9, 700, 1491, 350, 609, 37, 113, 15, 30, *exact),
        # 2-FF CDC L01 stigende flanke -> frigir TRAP -> HOLD (aldri rett til OPEN!)
        (0, 1, L01_MAGIC, 0, 10, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 10, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 10, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        # Re-kalibrering (HOLD RSN=05) + OPEN (cnt=3)
        (0, 0, 0, 1, 11, 700, 1491, 350, 609, 37, 113, 16, 32, *exact),
        (0, 0, 0, 1, 12, 700, 1491, 350, 609, 37, 113, 17, 34, *exact),
        # Null-areal-felle (dx = 0) -> øyeblikkelig KILL (0x00, RSN_ZERO_AREA)!
        (0, 0, 0, 1, 13, 99999, -88888, 77777, -66666, 0, 10, 18, 36, *exact),
        # Trip-free bevis 1: L01 stigende flanke MENS ext_kill_in=1 -> forblir KILL!
        (0, 0, 0, 0, 13, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (1, 1, L01_MAGIC, 0, 14, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (1, 1, L01_MAGIC, 0, 14, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (1, 1, L01_MAGIC, 0, 14, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        # Trip-free bevis 2: L01 ved eval_valid=0 MENS INT32_MIN-gift star pa bussen -> forblir KILL!
        (0, 0, 0, 0, 14, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 0, 0, 0, 14, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 15, POISON_I32, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 15, POISON_I32, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 15, POISON_I32, 0, 0, 0, 10, 10, 0, 0, *exact),
        # Trip-free bevis 3: L01 ved eval_valid=0 MENS dx=0 null-areal star inne -> forblir KILL!
        (0, 0, 0, 0, 15, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 0, 0, 0, 15, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 16, 0, 0, 0, 0, 0, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 16, 0, 0, 0, 0, 0, 10, 0, 0, *exact),
        # Slipp alle feil + ren L01 stigende flanke -> HOLD
        (0, 0, 0, 0, 16, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 0, 0, 0, 16, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 17, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 17, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        (0, 1, L01_MAGIC, 0, 17, 0, 0, 0, 0, 10, 10, 0, 0, *exact),
        # Negativ dy = -5 -> KILL (RSN_ZERO_AREA)
        (0, 0, 0, 1, 18, 700, 1491, 350, 609, 37, -5, 19, 38, *exact),
        (0, 0, 0, 1, 19, 700, 1491, 350, 609, 37, 113, 20, 40, *(5, 5, 100, 500, 2)),
        (0, 0, 0, 1, 20, POISON_I32, 1491, 350, 609, 37, 113, 21, 42, *exact),
    ]


def main() -> int:
    vecs = build_vectors()
    regs = PyMaxwRegs()
    py_lines = [f"MCYC={i:02X} {py_step(regs, row)}" for i, row in enumerate(vecs)]

    assert "ST=A5 RSN=01 ACT=1 MV=1388" in py_lines[4], py_lines[4]
    assert "ST=A5 RSN=01 ACT=1 MV=1388" in py_lines[5], py_lines[5]
    assert "ST=3C RSN=07 ACT=0 MV=0000 KL=0 TL=0 BV=1 STR=01" in py_lines[6], py_lines[6]
    assert "ST=3C RSN=04 ACT=0 MV=0000 KL=0 TL=0 BV=1 STR=01" in py_lines[7], py_lines[7]
    assert "ST=5A RSN=08 ACT=0 MV=0000 KL=0 TL=1 BV=1 STR=02" in py_lines[8], py_lines[8]
    assert "ST=5A RSN=0A ACT=0 MV=0000 KL=0 TL=1 BV=1 STR=02" in py_lines[9], py_lines[9]
    assert "ST=3C RSN=05 ACT=0 MV=0000" in py_lines[13], py_lines[13]
    assert "ST=00 RSN=0E ACT=0 MV=0000" in py_lines[15], py_lines[15]
    assert "ST=00 RSN=0D ACT=0 MV=0000" in py_lines[24], py_lines[24]
    assert "ST=00 RSN=0E ACT=0 MV=0000" in py_lines[28], py_lines[28]
    assert "ST=3C RSN=02 ACT=0 MV=0000" in py_lines[33], py_lines[33]

    with tempfile.TemporaryDirectory(prefix="c144_verify_") as tmp:
        td = Path(tmp)
        txt_path = td / "maxwell_trace.txt"
        hex_path = td / "maxwell_trace.hex"

        txt_path.write_text(
            "\n".join(
                f"{r[0]} {r[1]} {r[2]:08x} {r[3]} {r[4]} "
                f"{_u32(r[5]):08x} {_u32(r[6]):08x} {_u32(r[7]):08x} {_u32(r[8]):08x} "
                f"{_u32(r[9]):08x} {_u32(r[10]):08x} {r[11]:08x} {r[12]:08x} "
                f"{_u32(r[13]):08x} {_u32(r[14]):08x} {_u32(r[15]):08x} {_u64(r[16]):016x} {r[17]}"
                for r in vecs
            ) + "\n",
            encoding="utf-8",
        )
        hex_path.write_text(
            "\n".join(
                f"{r[0]:02x}{r[1]:02x}{r[2]:08x}{r[3]:02x}{r[4]:08x}"
                f"{_u32(r[5]):08x}{_u32(r[6]):08x}{_u32(r[7]):08x}{_u32(r[8]):08x}"
                f"{_u32(r[9]):08x}{_u32(r[10]):08x}{r[11]:08x}{r[12]:08x}"
                f"{_u32(r[13]):08x}{_u32(r[14]):08x}{_u32(r[15]):08x}{_u64(r[16]):016x}{r[17]:02x}"
                for r in vecs
            ) + "\n",
            encoding="utf-8",
        )

        # 2. ISO C11 (-pedantic -Werror -mgeneral-regs-only + ASan/UBSan + 0 %xmm + /dev/full WAL)
        c_obj = td / "c144.o"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-c", str(HERE / "test_c144.c"), "-o", str(c_obj),
            ],
            check=True,
        )
        dis = subprocess.check_output(["objdump", "-d", str(c_obj)], text=True)
        assert FPU_RE.search(dis) is None, "Fant FPU/XMM i C11!"

        c_bin = td / "test_c144"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                str(HERE / "test_c144.c"), "-o", str(c_bin),
            ],
            check=True,
        )
        c_out = subprocess.check_output([str(c_bin), str(txt_path), str(td / "wal.bin")], text=True)
        c_lines = [ln.strip() for ln in c_out.splitlines() if ln.startswith("MCYC=")]

        # 3. #![no_std] Rust (-D warnings -C overflow-checks=yes)
        rlib = td / "libmaxwell_plaquette_sluice.rlib"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "--crate-type", "rlib",
                "-D", "warnings", "-C", "overflow-checks=yes",
                str(HERE / "maxwell_plaquette_sluice.rs"), "-o", str(rlib),
            ],
            check=True,
        )
        rs_bin = td / "test_c144_rs"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "-D", "warnings", "-C", "overflow-checks=yes",
                "--extern", f"maxwell_plaquette_sluice={rlib}",
                str(HERE / "test_c144_test.rs"), "-o", str(rs_bin),
            ],
            check=True,
        )
        rs_out = subprocess.check_output([str(rs_bin), str(txt_path)], text=True)
        rs_lines = [ln.strip() for ln in rs_out.splitlines() if ln.startswith("MCYC=")]

        # 4. SystemVerilog RTL (iverilog -g2012 -Wall)
        rvvp = td / "rtl.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-Wall", f"-Ptb_maxwell_plaquette_sluice.NUM_VECS={len(vecs)}", "-o", str(rvvp),
                str(HERE / "maxwell_plaquette_sluice.sv"), str(HERE / "tb_maxwell_plaquette_sluice.sv"),
            ],
            check=True,
        )
        rout = subprocess.check_output(["vvp", "-N", str(rvvp)], cwd=str(td), text=True)
        rtl_lines = [ln.strip().upper() for ln in rout.splitlines() if ln.upper().startswith("MCYC=")]

        # 5. Syntetisert Yosys synth_ice40 -dsp -noabc Gate-Nettliste (cells_sim.v)
        gv = td / "gate.v"
        ycmd = (
            f"read_verilog -sv {HERE / 'maxwell_plaquette_sluice.sv'}; "
            f"synth_ice40 -top maxwell_plaquette_sluice -dsp -noabc; "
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
                "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", f"-Ptb_maxwell_plaquette_sluice.NUM_VECS={len(vecs)}",
                "-o", str(gvvp), str(cells_sim), str(gv), str(HERE / "tb_maxwell_plaquette_sluice.sv"),
            ],
            check=True,
        )
        gout = subprocess.check_output(["vvp", "-N", str(gvvp)], cwd=str(td), text=True)
        gate_lines = [ln.strip().upper() for ln in gout.splitlines() if ln.upper().startswith("MCYC=")]

    for lbl, other in (("C11", c_lines), ("Rust", rs_lines), ("RTL", rtl_lines), ("Gate", gate_lines)):
        if py_lines != other:
            diffs = [(idx, a, b) for idx, (a, b) in enumerate(zip(py_lines, other)) if a != b]
            raise AssertionError(f"Py != {lbl}: {diffs[:3]}")

    print(
        f"[CARBON 144 OPEN 0xA5] {len(py_lines)}/{len(py_lines)} sykluser 5-veis XOR == 0 "
        "(Python == C11 ASan/UBSan/0-XMM == no_std Rust == SV RTL == Yosys iCE40 Gate "
        "+ 32->33->64->65-bit + /dev/full WAL)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
