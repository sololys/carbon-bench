#!/usr/bin/env python3
"""verify_c146_parity.py — 5-veis bit-eksakt verifikasjon (0 float, 0 DSP) for CARBON 146.

Verifiserer XOR == 0 for kpod_phase_mirror (2D R(p,e)=(p,-e), 5*|e_d| vs |e_q|, KGS-1..4):
  1. Python 0-float eksakt heltallsreferanse
  2. ISO C11 (-std=c11 -O2 -pedantic -Werror -mgeneral-regs-only + ASan/UBSan + 0 %xmm + /dev/full WAL)
  3. #![no_std] #![forbid(unsafe_code)] Rust (-D warnings -C overflow-checks=yes)
  4. SystemVerilog RTL (iverilog -g2012 -Wall + kombinatorisk KGS_NONE-tvangstomming)
  5. Syntetisert Yosys synth_ice40 -noabc gate-nettliste (cells_sim.v, 0 SB_MAC16 DSP!)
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
MASK32 = 0xFFFF_FFFF
MASK64 = 0xFFFF_FFFF_FFFF_FFFF
CAPSULE_MAGIC = 0x783D_988B
L01_MAGIC = 0x4B50_4F44

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

FPU_RE = re.compile(r"%(?:xmm|ymm|zmm)\d+|%st\(|cvtsi2s[sd]|adds[sd]|muls[sd]")


@dataclass
class PyKpodRegs:
    state_q: int = GATE_HOLD
    reason_q: int = 0x00
    kill_latched_q: bool = False
    trap_latched_q: bool = False
    boot_verified_q: bool = False
    mb_streak_q: int = 0
    commit_count_q: int = 0
    last_tick_q: int = 0
    l01_s1_q: bool = False
    l01_s2_q: bool = False
    l01_prev_q: bool = False


def _u32(v: int) -> int:
    return v & MASK32


def _u64(v: int) -> int:
    return v & MASK64


def py_mirror_2d(delta_um_s: int, deq_um_s: int) -> tuple[int, int, int, int, int, bool]:
    if delta_um_s == POISON_I32 or deq_um_s == POISON_I32:
        return 0, 0, 0, 0, 0, True
    p_d = min(480, max(420, delta_um_s))
    p_q = min(2250, max(1950, deq_um_s))
    e_d = delta_um_s - p_d
    e_q = deq_um_s - p_q
    r_d = -e_d
    r_q = -e_q
    abs_ed, abs_eq = abs(e_d), abs(e_q)
    if abs_ed == 0 and abs_eq == 0:
        return p_d, r_d, p_q, r_q, 0, False
    if 5 * abs_ed >= abs_eq:
        kgs = 1 if r_d < -70 else (2 if r_d < 0 else (3 if r_d <= 20 else 4))
    else:
        kgs = 1 if r_q < -350 else (3 if r_q < 0 else (2 if r_q <= 100 else 4))
    return p_d, r_d, p_q, r_q, kgs, False


def py_step(r: PyKpodRegs, row: tuple) -> str:
    (
        ext_k, l01_k, l01_tok, ev, tick, cap_anc,
        o2, h2o, d_um, q_um, hpis, wsync, cid, wid, trap_lim,
    ) = row

    l01_rise = r.l01_s2_q and (not r.l01_prev_q)
    ns1, ns2, nprev = bool(l01_k), r.l01_s1_q, r.l01_s2_q

    p_d, r_d, p_q, r_q, mir_kgs, m_poison = py_mirror_2d(d_um, q_um)
    poison = m_poison or (o2 == POISON_I32) or (h2o == POISON_I32)
    corrupt = trap_lim == 0
    cap_bad = cap_anc != CAPSULE_MAGIC
    o2_bad = (not poison) and (o2 < 0 or o2 > 1000 or h2o < 0 or h2o > 1000)

    imm = bool(ext_k) or corrupt or poison or cap_bad or o2_bad
    tick_ok = tick > r.last_tick_q
    l01_auth = l01_rise and (l01_tok == L01_MAGIC) and tick_ok and (not imm)

    kgs_cand = 0
    expose = False
    if imm:
        r.kill_latched_q, r.state_q = True, GATE_KILL
        r.reason_q = 0x0C if (ext_k or corrupt or (cap_bad and not poison)) else (0x0D if poison else 0x0E)
    elif r.kill_latched_q or r.trap_latched_q:
        wk = r.kill_latched_q
        if l01_auth and not ev:
            r.kill_latched_q = r.trap_latched_q = r.boot_verified_q = False
            r.mb_streak_q, r.last_tick_q = 0, tick
            r.state_q, r.reason_q = GATE_HOLD, 0x02
        else:
            r.state_q = GATE_KILL if wk else GATE_TRAP
            r.reason_q = 0x0B if wk else 0x0A
            if not wk and ev:
                kgs_cand = mir_kgs
                expose = True
    elif not ev:
        r.state_q, r.reason_q = GATE_HOLD, 0x03
    elif not tick_ok:
        r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x09
    elif mir_kgs != 0:
        kgs_cand = mir_kgs
        expose = True
        r.mb_streak_q = min(255, r.mb_streak_q + 1)
        r.last_tick_q = tick
        if r.mb_streak_q >= trap_lim:
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        else:
            r.state_q, r.reason_q = GATE_HOLD, 0x07
    else:
        expose = True
        r.mb_streak_q, r.last_tick_q = 0, tick
        if not r.boot_verified_q:
            r.boot_verified_q, r.state_q, r.reason_q = True, GATE_HOLD, 0x05
        elif not hpis or not wsync or wid == 0 or cid == 0 or wid == cid:
            r.state_q, r.reason_q = GATE_HOLD, 0x06
        else:
            r.state_q, r.reason_q = GATE_OPEN, 0x01
            r.commit_count_q = min(0xFFFF, r.commit_count_q + 1)

    r.l01_s1_q, r.l01_s2_q, r.l01_prev_q = ns1, ns2, nprev
    is_kill_comb = imm or r.kill_latched_q or (r.state_q == GATE_KILL)
    live_ok = (r.state_q == GATE_OPEN) and (not is_kill_comb)
    bus_ok = bool(expose) and (not is_kill_comb)
    ko = 0 if is_kill_comb else kgs_cand
    pdo = p_d if bus_ok else 0
    rdo = r_d if bus_ok else 0
    pqo = p_q if bus_ok else 0
    rqo = r_q if bus_ok else 0
    return (
        f"ST={r.state_q:02X} RSN={r.reason_q:02X} KGS={ko:02X} ACT={int(live_ok)} "
        f"MV={5000 if live_ok else 0:04X} PD={_u32(pdo):08X} RD={_u64(rdo):016X} "
        f"PQ={_u32(pqo):08X} RQ={_u64(rqo):016X} KL={int(r.kill_latched_q)} "
        f"TL={int(r.trap_latched_q)} CNT={r.commit_count_q:04X}"
    )


def build_vectors() -> list[tuple]:
    c = CAPSULE_MAGIC
    return [
        # C00: Stille buss etter POR -> HOLD
        (0, 0, 0, 0, 0, c, 100, 100, 450, 2100, 0, 0, 0, 0, 2),
        # C01: Gyldig Mossbauer (450, 2100) -> oppstartskalibrering HOLD (BV=1, KGS=00)
        (0, 0, 0, 1, 1, c, 100, 100, 450, 2100, 1, 1, 10, 20, 2),
        # C02: Mangler HPIS / WAL (wal_synced=0) -> HOLD (Candidate != Consequence!)
        (0, 0, 0, 1, 2, c, 100, 100, 450, 2100, 1, 0, 10, 20, 2),
        # C03: Alt grønt (205B + O2<1ppm + MB + HPIS + WAL + W_ext) -> OPEN (5000 mV, cnt=1)
        (0, 0, 0, 1, 3, c, 100, 100, 450, 2100, 1, 1, 11, 22, 2),
        # C04: Gjennomskytings-bevis (delta=600 -> p_delta=480, r_delta=-120, skyter IKKE til 360!) -> HOLD + KGS=01
        (0, 0, 0, 1, 4, c, 100, 100, 600, 2100, 1, 1, 12, 24, 2),
        # C05: Blindflekk-sveis! delta=450 (midt i vinduet!), men deq=2400 (>2250, r_q=-150) -> KGS=03 + TRAP!
        (0, 0, 0, 1, 5, c, 100, 100, 450, 2400, 1, 1, 13, 26, 2),
        # C06: 2D prioritetskonflikt i TRAP: delta=490 (5*|e_d|=50) vs deq=1800 (|e_q|=150 > 50!) -> dEq vinner -> KGS=04!
        (0, 0, 0, 1, 6, c, 100, 100, 490, 1800, 1, 1, 14, 28, 2),
        # C07: Omvendt 2D konflikt: delta=520 (5*|e_d|=200) vs deq=2400 (|e_q|=150 <= 200!) -> delta vinner -> KGS=02!
        (0, 0, 0, 1, 7, c, 100, 100, 520, 2400, 1, 1, 15, 30, 2),
        # C08..C10: 2-FF CDC L01 stigende flanke -> frigir TRAP -> HOLD
        (0, 1, L01_MAGIC, 0, 8, c, 100, 100, 450, 2100, 0, 0, 0, 0, 2),
        (0, 1, L01_MAGIC, 0, 8, c, 100, 100, 450, 2100, 0, 0, 0, 0, 2),
        (0, 1, L01_MAGIC, 0, 8, c, 100, 100, 450, 2100, 0, 0, 0, 0, 2),
        # C11: 34-bits ekstremt negativt delta (-MAX_I32) uten 32-bits underflyt -> HOLD + KGS=04
        (0, 0, 0, 1, 9, c, 100, 100, -MAX_I32, 2100, 1, 1, 16, 32, 3),
        # C12..C13: Re-kalibrering + eksakt grense o2_ppb = 1000 (1.000 ppm == femos_engine.py!) -> OPEN (cnt=2)!
        (0, 0, 0, 1, 10, c, 100, 100, 450, 2100, 1, 1, 17, 34, 3),
        (0, 0, 0, 1, 11, c, 1000, 1000, 450, 2100, 1, 1, 18, 36, 3),
        # C14: O2-gjennombrudd (o2_ppb=1001 > 1.000 ppm) SAMTIDIG med delta=600 -> KILL + tvangstomt KGS=00!
        (0, 0, 0, 1, 12, c, 1001, 100, 600, 2400, 1, 1, 19, 38, 3),
        # C15..C17: L01-reset MENS O2 fortsatt er 1200 ppb -> NEKTER reset, forblir KILL!
        (0, 1, L01_MAGIC, 0, 13, c, 1200, 100, 450, 2100, 0, 0, 0, 0, 3),
        (0, 1, L01_MAGIC, 0, 13, c, 1200, 100, 450, 2100, 0, 0, 0, 0, 3),
        (0, 1, L01_MAGIC, 0, 13, c, 1200, 100, 450, 2100, 0, 0, 0, 0, 3),
        # C18..C22: Inert-spyling o2=50 ppb + ny L01 stigende flanke -> gjenoppretter HOLD!
        (0, 0, 0, 0, 13, c, 50, 50, 450, 2100, 0, 0, 0, 0, 3),
        (0, 0, 0, 0, 13, c, 50, 50, 450, 2100, 0, 0, 0, 0, 3),
        (0, 1, L01_MAGIC, 0, 14, c, 50, 50, 450, 2100, 0, 0, 0, 0, 3),
        (0, 1, L01_MAGIC, 0, 14, c, 50, 50, 450, 2100, 0, 0, 0, 0, 3),
        (0, 1, L01_MAGIC, 0, 14, c, 50, 50, 450, 2100, 0, 0, 0, 0, 3),
        # C23: Tidligere XOR!=0-felle: eval_valid=0 + o2_ppb=INT32_MIN + delta=450 -> KILL + PD=00000000 i ALLE 5 lag!
        (0, 0, 0, 0, 14, c, POISON_I32, 50, 450, 2100, 0, 0, 0, 0, 3),
        # C24..C26: L01-reset MENS 205B-kapselanker er korrupt (0xDEADBEEF) ved eval_valid=0 -> forblir KILL!
        (0, 1, L01_MAGIC, 0, 15, 0xDEAD_BEEF, 50, 50, 450, 2100, 0, 0, 0, 0, 3),
        (0, 1, L01_MAGIC, 0, 15, 0xDEAD_BEEF, 50, 50, 450, 2100, 0, 0, 0, 0, 3),
        (0, 1, L01_MAGIC, 0, 15, 0xDEAD_BEEF, 50, 50, 450, 2100, 0, 0, 0, 0, 3),
        # C27: Ekstrem motfase (MAX_I32, -MAX_I32) -> forblir KILL med KGS=00, PD=0
        (0, 0, 0, 1, 16, c, 50, 50, MAX_I32, -MAX_I32, 1, 1, 21, 42, 3),
    ]


def main() -> int:
    vecs = build_vectors()
    regs = PyKpodRegs()
    py_lines = [f"KCYC={i:02X} {py_step(regs, row)}" for i, row in enumerate(vecs)]

    assert "ST=A5 RSN=01 KGS=00 ACT=1 MV=1388" in py_lines[3], py_lines[3]   # Full OPEN
    assert "ST=3C RSN=07 KGS=01 ACT=0 MV=0000 PD=000001E0 RD=FFFFFFFFFFFFFF88" in py_lines[4], py_lines[4]  # 600 -> p=480, r=-120!
    assert "ST=5A RSN=08 KGS=03 ACT=0 MV=0000" in py_lines[5], py_lines[5]   # Ren dEq=2400 -> KGS=03!
    assert "KGS=04" in py_lines[6], py_lines[6]                              # |e_q|=150 > 5*|e_d|=50 -> KGS=04!
    assert "KGS=02" in py_lines[7], py_lines[7]                              # 5*|e_d|=200 >= |e_q|=150 -> KGS=02!
    assert "ST=A5 RSN=01 KGS=00 ACT=1 MV=1388" in py_lines[13], py_lines[13]
    assert "ST=00 RSN=0E KGS=00 ACT=0 MV=0000 PD=00000000" in py_lines[14], py_lines[14]
    assert "ST=00 RSN=0E KGS=00" in py_lines[17], py_lines[17]
    assert "ST=3C RSN=02 KGS=00" in py_lines[22], py_lines[22]
    assert "ST=00 RSN=0D KGS=00 ACT=0 MV=0000 PD=00000000" in py_lines[23], py_lines[23]
    assert "ST=00 RSN=0C KGS=00" in py_lines[26], py_lines[26]

    with tempfile.TemporaryDirectory(prefix="c146_verify_") as tmp:
        td = Path(tmp)
        txt_path = td / "kpod_trace.txt"
        hex_path = td / "kpod_trace.hex"

        txt_path.write_text(
            "\n".join(
                f"{r[0]} {r[1]} {r[2]:08x} {r[3]} {r[4]} {r[5]:08x} "
                f"{_u32(r[6]):08x} {_u32(r[7]):08x} {_u32(r[8]):08x} {_u32(r[9]):08x} "
                f"{r[10]} {r[11]} {r[12]:08x} {r[13]:08x} {r[14]}"
                for r in vecs
            ) + "\n",
            encoding="utf-8",
        )
        hex_path.write_text(
            "\n".join(
                f"{r[0]:02x}{r[1]:02x}{r[2]:08x}{r[3]:02x}{r[4]:08x}{r[5]:08x}"
                f"{_u32(r[6]):08x}{_u32(r[7]):08x}{_u32(r[8]):08x}{_u32(r[9]):08x}"
                f"{r[10]:02x}{r[11]:02x}{r[12]:08x}{r[13]:08x}{r[14]:02x}"
                for r in vecs
            ) + "\n",
            encoding="utf-8",
        )

        # 2. ISO C11 (-pedantic -Werror -mgeneral-regs-only + ASan/UBSan + 0 %xmm + /dev/full WAL)
        c_obj = td / "c146.o"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-c", str(HERE / "test_c146.c"), "-o", str(c_obj),
            ],
            check=True,
        )
        dis = subprocess.check_output(["objdump", "-d", str(c_obj)], text=True)
        assert FPU_RE.search(dis) is None, "Fant FPU/XMM i C11!"

        c_bin = td / "test_c146"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                str(HERE / "test_c146.c"), "-o", str(c_bin),
            ],
            check=True,
        )
        c_out = subprocess.check_output([str(c_bin), str(txt_path), str(td / "wal.bin")], text=True)
        c_lines = [ln.strip() for ln in c_out.splitlines() if ln.startswith("KCYC=")]

        # 3. #![no_std] Rust (-D warnings -C overflow-checks=yes)
        rlib = td / "libkpod_phase_mirror.rlib"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "--crate-type", "rlib",
                "-D", "warnings", "-C", "overflow-checks=yes",
                str(HERE / "kpod_phase_mirror.rs"), "-o", str(rlib),
            ],
            check=True,
        )
        rs_bin = td / "test_c146_rs"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "-D", "warnings", "-C", "overflow-checks=yes",
                "--extern", f"kpod_phase_mirror={rlib}",
                str(HERE / "test_c146_test.rs"), "-o", str(rs_bin),
            ],
            check=True,
        )
        rs_out = subprocess.check_output([str(rs_bin), str(txt_path)], text=True)
        rs_lines = [ln.strip() for ln in rs_out.splitlines() if ln.startswith("KCYC=")]

        # 4. SystemVerilog RTL (iverilog -g2012 -Wall)
        rvvp = td / "rtl.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-Wall", f"-Ptb_kpod_phase_mirror.NUM_VECS={len(vecs)}", "-o", str(rvvp),
                str(HERE / "kpod_phase_mirror.sv"), str(HERE / "tb_kpod_phase_mirror.sv"),
            ],
            check=True,
        )
        rout = subprocess.check_output(["vvp", "-N", str(rvvp)], cwd=str(td), text=True)
        rtl_lines = [ln.strip().upper() for ln in rout.splitlines() if ln.upper().startswith("KCYC=")]

        # 5. Syntetisert Yosys synth_ice40 -noabc Gate-Nettliste (verifiser 0 SB_MAC16 DSP!)
        gv = td / "gate.v"
        ycmd = (
            f"read_verilog -sv {HERE / 'kpod_phase_mirror.sv'}; "
            f"synth_ice40 -top kpod_phase_mirror -noabc; "
            f"write_verilog -noattr {gv}"
        )
        subprocess.run(["yosys", "-q", "-p", ycmd], check=True)
        assert "SB_MAC16" not in gv.read_text(encoding="utf-8"), "Brukte SB_MAC16 DSP!"

        cells_candidates = [
            Path("/usr/share/yosys/ice40/cells_sim.v"),
            Path("/usr/local/share/yosys/ice40/cells_sim.v"),
        ]
        cells_sim = next((p for p in cells_candidates if p.is_file()), cells_candidates[0])
        gvvp = td / "gate.vvp"
        subprocess.run(
            [
                "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", f"-Ptb_kpod_phase_mirror.NUM_VECS={len(vecs)}",
                "-o", str(gvvp), str(cells_sim), str(gv), str(HERE / "tb_kpod_phase_mirror.sv"),
            ],
            check=True,
        )
        gout = subprocess.check_output(["vvp", "-N", str(gvvp)], cwd=str(td), text=True)
        gate_lines = [ln.strip().upper() for ln in gout.splitlines() if ln.upper().startswith("KCYC=")]

    for lbl, other in (("C11", c_lines), ("Rust", rs_lines), ("RTL", rtl_lines), ("Gate", gate_lines)):
        if py_lines != other:
            diffs = [(idx, a, b) for idx, (a, b) in enumerate(zip(py_lines, other)) if a != b]
            raise AssertionError(f"Py != {lbl}: {diffs[:3]}")

    print(
        f"[CARBON 146 OPEN 0xA5] {len(py_lines)}/{len(py_lines)} sykluser 5-veis XOR == 0 "
        "(Python == C11 ASan/UBSan/0-XMM == no_std Rust == SV RTL == Yosys iCE40 Gate, 0 SB_MAC16 DSP "
        "+ 2D R(p,e)=(p,-e) + 5:1 dEq-vekt + kombinatorisk KGS_NONE ved KILL + /dev/full WAL)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
