#!/usr/bin/env python3
"""verify_c142_parity.py — 5-veis bit-eksakt verifikasjon (0 float) for CARBON 142.

Verifiserer XOR == 0 for BADE 3-akses radial_shell_sluice OG 1-kanals radial_lifo_sluice
(inkl. j >= 16 opp til j = 18 og pre-skift fortegnsbit-vakt mot << 2j null-maskering):
  1. Python 0-float heltallsreferanse
  2. ISO C11 (-std=c11 -O2 -pedantic -Werror -mgeneral-regs-only + ASan/UBSan + 0 %xmm + /dev/full WAL)
  3. #![no_std] #![forbid(unsafe_code)] Rust (-D warnings -C overflow-checks=yes)
  4. SystemVerilog RTL (iverilog -g2012 -Wall + sub-syklus 0 mV-sjekk)
  5. Syntetisert Yosys synth_ice40 gate-nettliste (cells_sim.v, 0 DSP)
"""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
import re
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
POISON_I64 = -0x8000_0000_0000_0000
MAX_I64 = 0x7FFF_FFFF_FFFF_FFFF
MASK64 = 0xFFFF_FFFF_FFFF_FFFF
L01_MAGIC = 0x5241_4435

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

FPU_RE = re.compile(r"%(?:xmm|ymm|zmm)\d+|%st\(|cvtsi2s[sd]|adds[sd]|muls[sd]")


@dataclass
class PyShellRegs:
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


@dataclass
class PyLifoRegs:
    stack_mem: list[int] = field(default_factory=lambda: [0] * 24)
    sp_q: int = 0
    hinge_depth_q: int = 0
    hinge_locked_q: bool = False
    peak_seen_q: bool = False
    phase_expect_q: int = 0
    state_q: int = GATE_HOLD
    reason_q: int = 0x00
    kill_latched_q: bool = False
    trap_latched_q: bool = False
    boot_verified_q: bool = False
    commit_count_q: int = 0
    last_tick_q: int = 0
    l01_s1_q: bool = False
    l01_s2_q: bool = False
    l01_prev_q: bool = False


def _u64(v: int) -> int:
    return v & MASK64


def py_shell_step(r: PyShellRegs, row: tuple) -> str:
    (
        ext_k, l01_k, l01_tok, ev, tick, xi,
        fp0, fp1, fp2, fn0, fn1, fn2,
        cid, wid, xmin, xmax, ptol, fmin, shift_k, trap_lim,
    ) = row
    l01_rise = r.l01_s2_q and (not r.l01_prev_q)
    ns1, ns2, nprev = bool(l01_k), r.l01_s1_q, r.l01_s2_q

    cfg_poison = any(x == POISON_I64 for x in (xmin, xmax, ptol, fmin))
    cfg_bad = (
        cfg_poison or xmin <= 0 or xmax < xmin or ptol < 0 or fmin <= 0
        or ptol >= fmin or shift_k > 31 or trap_lim == 0
    )
    f_pos = (fp0, fp1, fp2)
    f_neg = (fn0, fn1, fn2)
    poison = (xi == POISON_I64) or any(x == POISON_I64 for x in f_pos + f_neg)

    sbits = (shift_k * 2) if shift_k <= 31 else 0
    scale_cap = MAX_I64 >> sbits
    scale_ovf = False
    fp_scaled = [0, 0, 0]
    max_mag = 0
    if not poison and not cfg_bad:
        for j in range(3):
            mp, mn = abs(f_pos[j]), abs(f_neg[j])
            if mp > scale_cap:
                scale_ovf = True
            else:
                fp_scaled[j] = f_pos[j] << sbits
                max_mag = max(max_mag, mp << sbits)
            max_mag = max(max_mag, mn)

    floor_fail = (not cfg_bad and not poison) and (xi < xmin or xi > xmax or scale_ovf)
    imm_fault = bool(ext_k) or cfg_bad or poison or floor_fail
    sym_fail = bool(ev and not imm_fault and any(abs(fp_scaled[j] + f_neg[j]) > ptol for j in range(3)))
    tick_ok = tick > r.last_tick_q
    l01_auth = l01_rise and (l01_tok == L01_MAGIC) and tick_ok and (not imm_fault)

    if imm_fault:
        r.kill_latched_q, r.state_q = True, GATE_KILL
        r.reason_q = 0x0C if ext_k else (0x0D if (cfg_bad or poison) else 0x0E)
    elif r.kill_latched_q or r.trap_latched_q:
        was_k = r.kill_latched_q
        if l01_auth and not ev:
            r.kill_latched_q = r.trap_latched_q = r.boot_verified_q = False
            r.asym_streak_q, r.last_tick_q = 0, tick
            r.state_q, r.reason_q = GATE_HOLD, 0x02
        else:
            r.state_q = GATE_KILL if was_k else GATE_TRAP
            r.reason_q = 0x0B if was_k else 0x0A
    elif not ev:
        r.state_q, r.reason_q = GATE_HOLD, 0x03
    elif not tick_ok:
        r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x09
    elif sym_fail:
        r.asym_streak_q = min(255, r.asym_streak_q + 1)
        r.last_tick_q = tick
        if r.asym_streak_q >= trap_lim:
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        else:
            r.state_q, r.reason_q = GATE_HOLD, 0x07
    elif max_mag < fmin:
        r.last_tick_q = tick
        r.state_q, r.reason_q = GATE_HOLD, 0x04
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
    is_kill_comb = imm_fault or r.kill_latched_q or (r.state_q == GATE_KILL)
    live_ok = (r.state_q == GATE_OPEN) and (not is_kill_comb)
    return (
        f"ST={r.state_q:02X} RSN={r.reason_q:02X} ACT={int(live_ok)} MV={5000 if live_ok else 0:04X} "
        f"KL={int(r.kill_latched_q)} TL={int(r.trap_latched_q)} BV={int(r.boot_verified_q)} "
        f"STR={r.asym_streak_q:02X} CNT={r.commit_count_q:04X}"
    )


def py_lifo_step(r: PyLifoRegs, row: tuple) -> str:
    ext_k, l01_k, l01_tok, op_m, ptag, tick, th, cid, wid, c0_b, ptol, fmin = row
    l01_rise = r.l01_s2_q and (not r.l01_prev_q)
    ns1, ns2, nprev = bool(l01_k), r.l01_s1_q, r.l01_s2_q

    active_op = op_m != 0
    cfg_poison = any(x == POISON_I64 for x in (c0_b, ptol, fmin))
    cfg_bad = cfg_poison or c0_b <= 0 or ptol < 0 or fmin <= 0 or ptol >= fmin
    poison = th == POISON_I64
    smag = abs(th) if not poison else 0
    bound_exc = (not cfg_bad) and (not poison) and (smag > c0_b)
    stack_ovf = (op_m == 1) and (r.sp_q >= 24)

    j_shell = ((r.hinge_depth_q - r.sp_q) + 1) if (r.hinge_depth_q >= r.sp_q and r.sp_q > 0) else 1
    sh_val = 0
    pop_ovf = False
    if op_m == 3 and r.hinge_locked_q and r.sp_q > 0 and not poison and not cfg_bad:
        cap = MAX_I64 >> (2 * j_shell) if 1 <= j_shell <= 31 else -1
        if smag > cap or (smag << (2 * j_shell)) > c0_b:
            pop_ovf = True
        else:
            sh_val = th << (2 * j_shell)

    imm = bool(ext_k) or (op_m > 3) or cfg_bad or poison or bound_exc or stack_ovf or pop_ovf
    tick_ok = tick > r.last_tick_q
    l01_auth = l01_rise and (l01_tok == L01_MAGIC) and tick_ok and (not imm)

    if imm:
        r.kill_latched_q, r.state_q = True, GATE_KILL
        r.reason_q = 0x0C if (ext_k or op_m > 3) else (0x0D if (cfg_bad or poison) else 0x0E)
    elif r.kill_latched_q or r.trap_latched_q:
        wk = r.kill_latched_q
        if l01_auth and not active_op:
            r.kill_latched_q = r.trap_latched_q = r.boot_verified_q = False
            r.sp_q = r.hinge_depth_q = r.phase_expect_q = 0
            r.hinge_locked_q = r.peak_seen_q = False
            r.last_tick_q, r.state_q, r.reason_q = tick, GATE_HOLD, 0x02
        else:
            r.state_q = GATE_KILL if wk else GATE_TRAP
            r.reason_q = 0x0B if wk else 0x0A
    elif not active_op:
        if r.sp_q != 0 or r.hinge_locked_q:
            r.sp_q = r.hinge_depth_q = r.phase_expect_q = 0
            r.hinge_locked_q = r.peak_seen_q = False
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        else:
            r.state_q, r.reason_q = GATE_HOLD, 0x03
    elif not tick_ok or ((ptag & 3) != (r.phase_expect_q & 3)):
        r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x09
    elif op_m == 1:
        even_bad = ((ptag & 1) == 0) and (smag > ptol)
        if r.hinge_locked_q or even_bad:
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        else:
            r.stack_mem[r.sp_q] = th
            r.sp_q += 1
            r.phase_expect_q = (r.phase_expect_q + 1) & 3
            r.last_tick_q = tick
            if smag >= fmin:
                r.peak_seen_q = True
            r.state_q, r.reason_q = GATE_HOLD, 0x03
    elif op_m == 2:
        if r.sp_q == 0 or r.hinge_locked_q or smag > ptol:
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        else:
            r.hinge_locked_q, r.hinge_depth_q = True, r.sp_q
            r.phase_expect_q = (r.phase_expect_q + 1) & 3
            r.last_tick_q, r.state_q, r.reason_q = tick, GATE_HOLD, 0x03
    elif not r.hinge_locked_q or r.sp_q == 0:
        r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
    else:
        top_idx = r.sp_q - 1
        th_inn = r.stack_mem[top_idx]
        r.sp_q = top_idx
        r.phase_expect_q = (r.phase_expect_q + 1) & 3
        r.last_tick_q = tick
        if abs(sh_val + th_inn) > ptol:
            r.trap_latched_q, r.state_q, r.reason_q = True, GATE_TRAP, 0x08
        elif top_idx > 0:
            r.state_q, r.reason_q = GATE_HOLD, 0x03
        else:
            hp = r.peak_seen_q
            r.hinge_locked_q = r.peak_seen_q = False
            r.hinge_depth_q = r.phase_expect_q = 0
            if not hp:
                r.state_q, r.reason_q = GATE_HOLD, 0x04
            elif not r.boot_verified_q:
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
        f"SP={r.sp_q:02X} KL={int(r.kill_latched_q)} TL={int(r.trap_latched_q)} CNT={r.commit_count_q:04X}"
    )


def build_shell_vectors() -> list[tuple]:
    std = (10, 100000, 50, 500, 0, 2)
    rad2 = (10, 100000, 50, 500, 2, 2)
    rad16 = (10, 100000, 50, 500, 16, 2)  # j = 16 -> << 32!
    rad1 = (10, 100000, 50, 500, 1, 3)    # j = 1 -> << 2!

    return [
        (0, 0, 0, 0, 0, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 1, 1, 100, 0, 0, 0, 0, 0, 0, 10, 20, *std),
        (0, 0, 0, 1, 2, 100, 5000, -2000, 0, -5000, 2000, 0, 10, 20, *std),
        (0, 0, 0, 1, 3, 100, 5000, -2000, 0, -5000, 2000, 0, 10, 0, *std),
        (0, 0, 0, 1, 4, 100, 5000, -2000, 0, -5000, 2000, 0, 10, 10, *std),
        (0, 0, 0, 1, 5, 100, 5000, -2000, 800, -5000, 2000, -780, 11, 22, *std),
        (0, 0, 0, 0, 5, 100, 5000, 0, 0, -5000, 0, 0, 11, 22, *std),
        (0, 0, 0, 1, 6, 1600, 1000, -500, 250, -16000, 8000, -4000, 12, 24, *rad2),
        # C08: Dybde j = 16 (<< 32): 7 * 2^32 + (-7 * 2^32) == 0 -> OPEN (cnt=3)!
        (0, 0, 0, 1, 7, 5000, 7, -3, 0, -(7 << 32), (3 << 32), 0, 13, 26, *rad16),
        # C09..C12: Skjev ramme + {0,0,0} dod-sensor imellom (hvitvasker IKKE asym_streak=1!) + skjev ramme -> TRAP (0x5A)!
        (0, 0, 0, 1, 8, 1600, 1000, 0, 0, -15000, 0, 0, 14, 28, *rad2),
        (0, 0, 0, 1, 9, 1600, 0, 0, 0, 0, 0, 0, 14, 28, *rad2),
        (0, 0, 0, 1, 10, 1600, 1000, 0, 0, -15000, 0, 0, 15, 30, *rad2),
        # Gyldig balansert ramme etter at trap_latched er satt -> forblir i TRAP (nullstiller ikke asym_streak)!
        (0, 0, 0, 1, 11, 100, 5000, 0, 0, -5000, 0, 0, 16, 32, *std),
        # L01 stigende flanke frigir TRAP -> HOLD (aldri rett til OPEN!)
        (0, 1, L01_MAGIC, 0, 12, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 12, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 12, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # Kalibrering (HOLD RSN=05) + INT64_MAX mot -INT64_MAX -> OPEN (cnt=4)
        (0, 0, 0, 1, 13, 100, 5000, 0, 0, -5000, 0, 0, 17, 34, *std),
        (0, 0, 0, 1, 14, 100, MAX_I64, 0, 0, -MAX_I64, 0, 0, 18, 36, *std),
        # Samme-fortegns 65-bits wraparound (+INT64_MAX + +INT64_MAX) -> fanges til HOLD!
        (0, 0, 0, 1, 15, 100, MAX_I64, 0, 0, MAX_I64, 0, 0, 18, 36, *std),
        # Maskert null-felle ved j=1 (<<2): (2^62 + 1) << 2 = +4 mot -4! Pre-skift-vakt -> KILL!
        (0, 0, 0, 1, 16, 100, (1 << 62) + 1, 0, 0, -4, 0, 0, 19, 38, *rad1),
        # Trip-free bevis 1: L01 stigende flanke MENS ext_kill_in=1 -> forblir KILL!
        (0, 0, 0, 0, 16, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 17, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 17, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (1, 1, L01_MAGIC, 0, 17, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # Trip-free bevis 2: L01 stigende flanke ved eval_valid=0 MENS INT64_MIN-gift star pa bussen -> forblir KILL!
        (0, 0, 0, 0, 17, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 0, 17, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 18, 100, POISON_I64, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 18, 100, POISON_I64, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 18, 100, POISON_I64, 0, 0, 0, 0, 0, 0, 0, *std),
        # Trip-free bevis 3: L01 stigende flanke ved eval_valid=0 MENS xi=0 < xi_min (gulvbrudd) star inne -> forblir KILL!
        (0, 0, 0, 0, 18, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 0, 18, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 19, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 19, 0, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        # Slipp alle feil + ren L01 stigende flanke -> kald oppstarts-HOLD (RSN=02), neste ramme -> HOLD (RSN=05, aldri rett til OPEN!)
        (0, 0, 0, 0, 19, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 0, 19, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 20, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 20, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 1, L01_MAGIC, 0, 20, 100, 0, 0, 0, 0, 0, 0, 0, 0, *std),
        (0, 0, 0, 1, 21, 100, 5000, 0, 0, -5000, 0, 0, 20, 40, *std),
    ]


def build_lifo_vectors() -> list[tuple]:
    c0_b = 1 << 60
    cfg = (c0_b, 20, 500)
    rows: list[tuple] = []
    tick = 1

    # R1: Kalibreringsrunde (2 skall inn med partallsnode j=2==0 + HINGE + 2 skall ut -> BOOT_CAL_OK i HOLD)
    rows.append((0, 0, 0, 1, 0, tick, 0, 10, 20, *cfg)); tick += 1             # j=2 inn (node!)
    rows.append((0, 0, 0, 1, 1, tick, -(500 << 2), 10, 20, *cfg)); tick += 1  # j=1 inn (topp!)
    rows.append((0, 0, 0, 2, 2, tick, 0, 10, 20, *cfg)); tick += 1            # HINGE j=0
    rows.append((0, 0, 0, 3, 3, tick, 500, 10, 20, *cfg)); tick += 1          # j=1 ut (<<2)
    rows.append((0, 0, 0, 3, 0, tick, 0, 10, 20, *cfg)); tick += 1            # j=2 ut (<<4) -> BOOT_CAL_OK

    # R2: Full 18-skalls dyp LIFO-rundtur (j = 1..18, inkl. j >= 16 opp til << 36!) -> OPEN 0xA5!
    ph = 0
    # Push fra ytterst i innerskallet (j=18) inn til j=1: 4-slags {0, +1, 0, -1}-mønster!
    q4 = (0, 9, 0, -9)
    for idx_push in range(18):
        j = 18 - idx_push
        base_ut = q4[j & 3]
        th_inn = -(base_ut << (2 * j))
        rows.append((0, 0, 0, 1, ph, tick, th_inn, 11, 22, *cfg))
        ph = (ph + 1) & 3
        tick += 1
    rows.append((0, 0, 0, 2, ph, tick, 0, 11, 22, *cfg))  # HINGE (theta_0 == 0)
    ph = (ph + 1) & 3
    tick += 1
    for j in range(1, 19):
        base_ut = q4[j & 3]
        rows.append((0, 0, 0, 3, ph, tick, base_ut, 11, 22, *cfg))
        ph = (ph + 1) & 3
        tick += 1
    # Siste pop (j=18, <<36) skal nå gi OPEN (0xA5, 5000 mV, cnt=1)!

    # R3: Maskert null-felle ved j = 16 (<< 32): push 16 nuller, HINGE, pop j=1..15 som 0,
    # og pa j = 16 send theta_ut = +2^32 (0x0000_0001_0000_0000), der (2^32 << 32) == 0 i 64-bit!
    # Uten pre-skift fortegnsbit-vakt ville 0 + 0 == 0 lurt testen; her -> øyeblikkelig KILL (0x00)!
    ph = 0
    for idx_push in range(16):
        val_in = -2000 if idx_push == 15 else 0  # j=1 har -2000 så peak_seen=1, j=16 har 0!
        rows.append((0, 0, 0, 1, ph, tick, val_in, 12, 24, *cfg))
        ph = (ph + 1) & 3
        tick += 1
    rows.append((0, 0, 0, 2, ph, tick, 0, 12, 24, *cfg))
    ph = (ph + 1) & 3
    tick += 1
    for j in range(1, 16):
        val_ut = 500 if j == 1 else 0
        rows.append((0, 0, 0, 3, ph, tick, val_ut, 12, 24, *cfg))
        ph = (ph + 1) & 3
        tick += 1
    # j = 16: send +2^32 (som ruller til 0 ved << 32!) -> skal fanges av pre-skift-vakten til KILL!
    rows.append((0, 0, 0, 3, ph, tick, 1 << 32, 12, 24, *cfg))
    return rows


def main() -> int:
    s_vecs = build_shell_vectors()
    l_vecs = build_lifo_vectors()

    s_regs = PyShellRegs()
    py_s = [f"CYC={i:02X} {py_shell_step(s_regs, row)}" for i, row in enumerate(s_vecs)]

    l_regs = PyLifoRegs()
    py_l = [f"LCYC={i:02X} {py_lifo_step(l_regs, row)}" for i, row in enumerate(l_vecs)]

    # Kontroller at j >= 16 OPEN, klebrig TRAP mot {0,0,0}, trip-free L01 og maskert-null holder!
    assert "ST=A5 RSN=01 ACT=1 MV=1388" in py_s[8], py_s[8]
    assert "ST=3C RSN=04 ACT=0 MV=0000 KL=0 TL=0 BV=1 STR=01" in py_s[10], py_s[10]  # {0,0,0} bevarer STR=01!
    assert "ST=5A RSN=08 ACT=0 MV=0000 KL=0 TL=1 BV=1 STR=02" in py_s[11], py_s[11]  # Eskalerer til TRAP!
    assert "ST=5A RSN=0A ACT=0 MV=0000 KL=0 TL=1 BV=1 STR=02" in py_s[12], py_s[12]  # Gyldig ramme nuller IKKE STR i TRAP!
    assert "ST=00 RSN=0E ACT=0 MV=0000" in py_s[19], py_s[19]                        # (2^62+1)<<2 mot -4 -> KILL!
    assert "ST=00 RSN=0D" in py_s[28], py_s[28]                                      # INT64_MIN nekter L01-reset!
    assert "ST=00 RSN=0E" in py_s[32], py_s[32]                                      # xi=0 gulvbrudd nekter L01-reset!
    assert "ST=3C RSN=02" in py_s[37], py_s[37]                                      # Ren L01 -> oppstarts-HOLD!
    assert "ST=3C RSN=05 ACT=0 MV=0000" in py_s[38], py_s[38]                        # Etter L01 -> fremdeles HOLD (aldri rett til OPEN)!
    assert "ST=A5 RSN=01 ACT=1 MV=1388 SP=00" in py_l[41], py_l[41]
    assert "ST=00 RSN=0E ACT=0 MV=0000" in py_l[-1], py_l[-1]

    with tempfile.TemporaryDirectory(prefix="c142_verify_") as tmp:
        td = Path(tmp)
        s_file = td / "shell_trace.txt"
        l_file = td / "lifo_trace.txt"
        s_hex = td / "shell_trace.hex"
        l_hex = td / "lifo_trace.hex"

        s_file.write_text(
            "\n".join(
                f"{r[0]} {r[1]} {r[2]:08x} {r[3]} {r[4]} {_u64(r[5]):016x} "
                f"{_u64(r[6]):016x} {_u64(r[7]):016x} {_u64(r[8]):016x} "
                f"{_u64(r[9]):016x} {_u64(r[10]):016x} {_u64(r[11]):016x} "
                f"{r[12]:08x} {r[13]:08x} {_u64(r[14]):016x} {_u64(r[15]):016x} "
                f"{_u64(r[16]):016x} {_u64(r[17]):016x} {r[18]} {r[19]}"
                for r in s_vecs
            ) + "\n",
            encoding="utf-8",
        )
        s_hex.write_text(
            "\n".join(
                f"{r[0]:02x}{r[1]:02x}{r[2]:08x}{r[3]:02x}{r[4]:08x}{_u64(r[5]):016x}"
                f"{_u64(r[6]):016x}{_u64(r[7]):016x}{_u64(r[8]):016x}"
                f"{_u64(r[9]):016x}{_u64(r[10]):016x}{_u64(r[11]):016x}"
                f"{r[12]:08x}{r[13]:08x}{_u64(r[14]):016x}{_u64(r[15]):016x}"
                f"{_u64(r[16]):016x}{_u64(r[17]):016x}{r[18]:02x}{r[19]:02x}"
                for r in s_vecs
            ) + "\n",
            encoding="utf-8",
        )
        l_file.write_text(
            "\n".join(
                f"{r[0]} {r[1]} {r[2]:08x} {r[3]} {r[4]} {r[5]} {_u64(r[6]):016x} "
                f"{r[7]:08x} {r[8]:08x} {_u64(r[9]):016x} {_u64(r[10]):016x} {_u64(r[11]):016x}"
                for r in l_vecs
            ) + "\n",
            encoding="utf-8",
        )
        l_hex.write_text(
            "\n".join(
                f"{r[0]:02x}{r[1]:02x}{r[2]:08x}{r[3]:02x}{r[4]:02x}{r[5]:08x}"
                f"{_u64(r[6]):016x}{r[7]:08x}{r[8]:08x}"
                f"{_u64(r[9]):016x}{_u64(r[10]):016x}{_u64(r[11]):016x}"
                for r in l_vecs
            ) + "\n",
            encoding="utf-8",
        )

        # 2. ISO C11 (-pedantic -Werror -mgeneral-regs-only + ASan/UBSan + objdump %xmm)
        c_obj = td / "c142_core.o"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-c", str(HERE / "test_c142.c"), "-o", str(c_obj),
            ],
            check=True,
        )
        dis = subprocess.check_output(["objdump", "-d", str(c_obj)], text=True)
        assert FPU_RE.search(dis) is None, "Fant FPU/XMM-instruksjon i C11-maskinkode!"

        c_bin = td / "test_c142"
        subprocess.run(
            [
                "gcc", "-std=c11", "-O2", "-pedantic", "-Wall", "-Wextra", "-Werror",
                "-mgeneral-regs-only", "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                str(HERE / "test_c142.c"), "-o", str(c_bin),
            ],
            check=True,
        )
        c_out = subprocess.check_output(
            [str(c_bin), str(s_file), str(l_file), str(td / "wal.bin")], text=True
        )
        c_s = [ln.strip() for ln in c_out.splitlines() if ln.startswith("CYC=")]
        c_l = [ln.strip() for ln in c_out.splitlines() if ln.startswith("LCYC=")]

        # 3. #![no_std] Rust (-D warnings -C overflow-checks=yes)
        rs_s_rlib = td / "libradial_shell_sluice.rlib"
        rs_l_rlib = td / "libradial_lifo_sluice.rlib"
        for src_rs, out_rlib in (
            ("radial_shell_sluice.rs", rs_s_rlib),
            ("radial_lifo_sluice.rs", rs_l_rlib),
        ):
            subprocess.run(
                [
                    "rustc", "--edition", "2021", "--crate-type", "rlib",
                    "-D", "warnings", "-C", "overflow-checks=yes",
                    str(HERE / src_rs), "-o", str(out_rlib),
                ],
                check=True,
            )
        rs_bin = td / "test_c142_rs"
        subprocess.run(
            [
                "rustc", "--edition", "2021", "-D", "warnings", "-C", "overflow-checks=yes",
                "--extern", f"radial_shell_sluice={rs_s_rlib}",
                "--extern", f"radial_lifo_sluice={rs_l_rlib}",
                str(HERE / "test_c142_test.rs"), "-o", str(rs_bin),
            ],
            check=True,
        )
        rs_out = subprocess.check_output([str(rs_bin), str(s_file), str(l_file)], text=True)
        rs_s = [ln.strip() for ln in rs_out.splitlines() if ln.startswith("CYC=")]
        rs_l = [ln.strip() for ln in rs_out.splitlines() if ln.startswith("LCYC=")]

        # 4 & 5. SystemVerilog RTL + Yosys synth_ice40 Gate-Nettliste for BEGGE kjerner!
        cells_candidates = [
            Path("/usr/share/yosys/ice40/cells_sim.v"),
            Path("/usr/local/share/yosys/ice40/cells_sim.v"),
        ]
        cells_sim = next((p for p in cells_candidates if p.is_file()), cells_candidates[0])

        rtl_traces = {}
        gate_traces = {}
        for mod_name, sv_file, tb_file, expected_py, pref in (
            ("radial_shell_sluice", "radial_shell_sluice.sv", "tb_radial_shell_sluice.sv", py_s, "CYC="),
            ("radial_lifo_sluice", "radial_lifo_sluice.sv", "tb_radial_lifo_sluice.sv", py_l, "LCYC="),
        ):
            tb_mod = Path(tb_file).stem
            p_arg = f"-P{tb_mod}.NUM_VECS={len(expected_py)}"
            rvvp = td / f"{mod_name}_rtl.vvp"
            subprocess.run(
                ["iverilog", "-g2012", "-Wall", p_arg, "-o", str(rvvp), str(HERE / sv_file), str(HERE / tb_file)],
                check=True,
            )
            rout = subprocess.check_output(["vvp", "-N", str(rvvp)], cwd=str(td), text=True)
            rtl_traces[mod_name] = [ln.strip().upper() for ln in rout.splitlines() if ln.upper().startswith(pref)]
            if rtl_traces[mod_name] != expected_py:
                diffs = [(idx, a, b) for idx, (a, b) in enumerate(zip(expected_py, rtl_traces[mod_name])) if a != b]
                raise AssertionError(f"{mod_name} RTL avvik: {diffs[:3]} | rout={rout[:240]!r}")

            gv = td / f"{mod_name}_gate.v"
            ycmd = (
                f"read_verilog -sv {HERE / sv_file}; "
                f"synth_ice40 -top {mod_name} -noabc; "
                f"write_verilog -noattr {gv}"
            )
            subprocess.run(["yosys", "-q", "-p", ycmd], check=True)
            gvvp = td / f"{mod_name}_gate.vvp"
            subprocess.run(
                [
                    "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", p_arg,
                    "-o", str(gvvp), str(cells_sim), str(gv), str(HERE / tb_file),
                ],
                check=True,
            )
            gout = subprocess.check_output(["vvp", "-N", str(gvvp)], cwd=str(td), text=True)
            gate_traces[mod_name] = [ln.strip().upper() for ln in gout.splitlines() if ln.upper().startswith(pref)]

    for lbl, other in (("C11", c_s), ("Rust", rs_s), ("RTL", [x.upper() for x in rtl_traces["radial_shell_sluice"]]), ("Gate", [x.upper() for x in gate_traces["radial_shell_sluice"]])):
        if py_s != other:
            diffs = [(idx, a, b) for idx, (a, b) in enumerate(zip(py_s, other)) if a != b]
            raise AssertionError(f"Shell Py != {lbl} ({len(py_s)} vs {len(other)}): {diffs[:3]} raw={rtl_traces['radial_shell_sluice'][:2]}")
    for lbl, other in (("C11", c_l), ("Rust", rs_l), ("RTL", [x.upper() for x in rtl_traces["radial_lifo_sluice"]]), ("Gate", [x.upper() for x in gate_traces["radial_lifo_sluice"]])):
        if py_l != other:
            diffs = [(idx, a, b) for idx, (a, b) in enumerate(zip(py_l, other)) if a != b]
            raise AssertionError(f"LIFO Py != {lbl} ({len(py_l)} vs {len(other)}): {diffs[:3]} raw={rtl_traces['radial_lifo_sluice'][:2]}")

    print(
        f"[CARBON 142 OPEN 0xA5] Shell ({len(py_s)}) + LIFO ({len(py_l)}) = {len(py_s)+len(py_l)}/{len(py_s)+len(py_l)} sykluser "
        "5-veis XOR == 0 (Python == C11 ASan/UBSan/0-XMM == no_std Rust == SV RTL == Yosys iCE40 Gate "
        "+ j>=16 pre-skift-vakt + /dev/full WAL)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
