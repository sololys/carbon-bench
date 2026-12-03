#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CARBON 151 v1.0 — 5-veis bit-eksakt paritets- og synteseverifikator (0 float, 0 DSP, XOR == 0)."""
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

PNP_DIR_NONE = 0x00
PNP_DIR_1_WAIT_PAIR = 0x01
PNP_DIR_2_SEAM_RESIDUAL_REJECT = 0x02
PNP_DIR_3_NP_SLOT_QUARANTINED = 0x03
PNP_DIR_4_P_CAUSAL_COLLAR = 0x04

NOM_TOF_PS = 133_425
HARD_TOF_PS = 266_850
ANCHOR_DEFAULT = 0x4A7F219C
STEP_DEFAULT = 0x00A50F33  # popcount16(0x0F33) == 8

# (por, ev, ek, l01, diode_leak, p_lock, np_val, p_val, np_direct, p_force, wal_ok,
#  slot, lim, min_pop, max_pop, lease,
#  w_pre, step_w, w_post, p_anchor, p_syn, p_stamp,
#  p_tof, p_max_tof, p_hard_tof, tick, cid, wid)
Vector = Tuple[
    int, int, int, int, int, int, int, int, int, int, int,
    int, int, int, int, int,
    int, int, int, int, int, int,
    int, int, int, int, int, int,
]
OutTuple = Tuple[int, int, int, int, int, int]


def rotl16(x: int, r: int) -> int:
    ux = x & 0xFFFF
    return ((ux << r) | (ux >> (16 - r))) & 0xFFFF


def chi16(x: int, key: int) -> int:
    r2 = rotl16(x, 2)
    r5 = rotl16(x, 5)
    r11 = rotl16(x, 11)
    return (r2 ^ (((~r5) & 0xFFFF) & r11) ^ (key & 0xFFFF)) & 0xFFFF


def step_chi32(w_pre: int, np_step: int) -> int:
    pre_lo = w_pre & 0xFFFF
    pre_hi = (w_pre >> 16) & 0xFFFF
    step_lo = np_step & 0xFFFF
    step_hi = (np_step >> 16) & 0xFFFF
    v0 = pre_hi ^ chi16(pre_lo ^ step_lo, 0x9E37)
    u0 = pre_lo ^ chi16(v0 ^ step_hi, 0xA55A)
    return ((v0 << 16) | u0) & 0xFFFFFFFF


def syndrome_chi32(w_post: int, np_step: int) -> int:
    post_lo = w_post & 0xFFFF
    post_hi = (w_post >> 16) & 0xFFFF
    step_lo = np_step & 0xFFFF
    step_hi = (np_step >> 16) & 0xFFFF
    syn_lo = chi16(post_lo ^ step_hi, 0xC3A5)
    syn_hi = chi16(post_hi ^ step_lo, 0x5A3C)
    return ((syn_hi << 16) | syn_lo) & 0xFFFFFFFF


def mirror_chi32(x: int) -> int:
    lo0 = x & 0xFFFF
    hi0 = (x >> 16) & 0xFFFF
    m_v = hi0 ^ chi16(lo0, 0x9E37)
    m_u = lo0 ^ chi16(m_v, 0xA55A)
    u_mid = m_u ^ 0x5A3C
    v_mid = m_v ^ 0xA5C3
    lo1 = u_mid ^ chi16(v_mid, 0xA55A)
    hi1 = v_mid ^ chi16(lo1, 0x9E37)
    return ((hi1 << 16) | lo1) & 0xFFFFFFFF


def popcount16(x: int) -> int:
    v = x & 0xFFFF
    c = 0
    for i in range(16):
        c += (v >> i) & 1
    return c


def compute_pi(
    w_pre: int,
    step_w: int,
    w_post: int,
    p_anchor: int,
    p_syn: int,
    p_stamp: int,
    tick: int,
    min_pop: int,
    max_pop: int,
) -> int:
    exp_post = step_chi32(w_pre, step_w)
    comp_syn = syndrome_chi32(w_post, step_w)
    unmirrored = mirror_chi32(p_stamp)
    pi_pre = (w_pre ^ p_anchor) & 0xFFFFFFFF
    pi_trans = (w_post ^ exp_post) & 0xFFFFFFFF
    pi_syn = (comp_syn ^ p_syn) & 0xFFFFFFFF
    pi_mirror = (unmirrored ^ ((w_post ^ tick) & 0xFFFFFFFF)) & 0xFFFFFFFF
    pop = popcount16(step_w & 0xFFFF)
    pop_ok = min_pop <= pop <= max_pop
    pi_pop = 0 if pop_ok else (0x80000000 | pop)
    return (pi_pre | pi_trans | pi_syn | pi_mirror | pi_pop) & 0xFFFFFFFF


class PyAntiparallelPnpCtx:
    def __init__(self) -> None:
        self.reset()

    def reset(self) -> None:
        self.kill_latched = False
        self.p_trap_latched = False
        self.boot_verified = False
        self.tick_seeded = False
        self.l01_s0 = False
        self.l01_s1 = False
        self.l01_prev = False
        self.last_tick = 0
        self.lease_rem = 0
        self.np_scar_mask = 0
        self.np_fail_streak = 0
        self.p_collar_streak = 0
        self.state = GATE_HOLD
        self.pnp_dir = PNP_DIR_NONE
        self.pi_residual = 0
        self.voltage_mv = 0

    def step(self, v: Vector) -> OutTuple:
        (
            por, ev, ek, l01, diode_leak, p_lock, np_val, p_val, np_direct, p_force, wal_ok,
            slot, lim, min_pop, max_pop, lease,
            w_pre, step_w, w_post, p_anchor, p_syn, p_stamp,
            p_tof, p_max_tof, p_hard_tof, tick, cid, wid,
        ) = v

        cfg_bad = (
            p_max_tof == 0
            or p_hard_tof <= p_max_tof
            or lease == 0
            or lim == 0
            or min_pop > max_pop
            or max_pop > 16
        )
        p_tof_kill = (p_tof == 0) or (p_tof > p_hard_tof)
        pi_comb = compute_pi(w_pre, step_w, w_post, p_anchor, p_syn, p_stamp, tick, min_pop, max_pop)

        slot_bad = slot >= 16
        slot_bit = 0 if slot_bad else (1 << (slot & 0x0F))

        if por == 0:
            self.reset()
            slot_scarred_por = False
            internal_bypass_por = (p_force != 0) and (
                (np_val == 0)
                or (p_val == 0)
                or (wal_ok == 0)
                or slot_bad
                or slot_scarred_por
                or (np_direct != 0)
                or (pi_comb != 0)
            )
            imm_por = (
                (ek != 0)
                or (diode_leak != 0)
                or (p_lock == 0)
                or cfg_bad
                or (ev != 0 and p_val != 0 and p_tof_kill)
                or (ev != 0 and internal_bypass_por)
            )
            st = GATE_KILL if imm_por else self.state
            return (st, 0, 0, self.np_scar_mask, 0, 0)

        slot_scarred = (not slot_bad) and ((self.np_scar_mask & slot_bit) != 0)
        internal_bypass = (p_force != 0) and (
            (np_val == 0)
            or (p_val == 0)
            or (wal_ok == 0)
            or slot_bad
            or slot_scarred
            or (np_direct != 0)
            or (pi_comb != 0)
        )
        immediate_fault = (
            (ek != 0)
            or (diode_leak != 0)
            or (p_lock == 0)
            or cfg_bad
            or (ev != 0 and p_val != 0 and p_tof_kill)
            or (ev != 0 and internal_bypass)
        )

        l01_rising = self.l01_s1 and (not self.l01_prev)
        self.l01_prev = self.l01_s1
        self.l01_s1 = self.l01_s0
        self.l01_s0 = l01 != 0

        if immediate_fault:
            self.kill_latched = True
            self.lease_rem = 0
            self.state = GATE_KILL
            self.pnp_dir = PNP_DIR_NONE
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, self.np_scar_mask, 0, 0)

        if l01_rising:
            self.kill_latched = False
            self.p_trap_latched = False
            self.boot_verified = False
            self.lease_rem = 0
            self.np_fail_streak = 0
            self.p_collar_streak = 0
            self.state = GATE_HOLD
            self.pnp_dir = PNP_DIR_NONE
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_HOLD, 0, 0, self.np_scar_mask, 0, 0)

        if self.kill_latched:
            self.lease_rem = 0
            self.state = GATE_KILL
            self.pnp_dir = PNP_DIR_NONE
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, self.np_scar_mask, 0, 0)

        if ev == 0:
            if self.p_trap_latched:
                self.lease_rem = 0
                self.state = GATE_TRAP
                self.pnp_dir = PNP_DIR_4_P_CAUSAL_COLLAR
                self.pi_residual = 0
                self.voltage_mv = 0
            elif self.state == GATE_OPEN:
                if self.lease_rem <= 1:
                    self.lease_rem = 0
                    self.state = GATE_HOLD
                    self.pnp_dir = PNP_DIR_1_WAIT_PAIR
                    self.pi_residual = 0
                    self.voltage_mv = 0
                else:
                    self.lease_rem -= 1
                    self.voltage_mv = 5000
            else:
                self.lease_rem = 0
                self.voltage_mv = 0
            act = 1 if self.voltage_mv == 5000 else 0
            return (self.state, self.pnp_dir, self.pi_residual, self.np_scar_mask, act, self.voltage_mv)

        p_replay = (p_val != 0) and self.tick_seeded and (tick <= self.last_tick)
        if self.p_trap_latched or p_replay:
            self.p_trap_latched = True
            self.lease_rem = 0
            self.state = GATE_TRAP
            self.pnp_dir = PNP_DIR_4_P_CAUSAL_COLLAR
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_TRAP, self.pnp_dir, 0, self.np_scar_mask, 0, 0)

        if p_val != 0:
            self.last_tick = tick
            self.tick_seeded = True

        if (p_val != 0) and (p_tof > p_max_tof):
            if self.p_collar_streak < 255:
                self.p_collar_streak += 1
            if self.p_collar_streak >= lim:
                self.p_trap_latched = True
                self.state = GATE_TRAP
            else:
                self.state = GATE_HOLD
            self.lease_rem = 0
            self.pnp_dir = PNP_DIR_4_P_CAUSAL_COLLAR
            self.pi_residual = 0
            self.voltage_mv = 0
            return (self.state, self.pnp_dir, 0, self.np_scar_mask, 0, 0)

        if p_val != 0:
            self.p_collar_streak = 0

        if (np_val != 0) and (slot_bad or slot_scarred or (np_direct != 0)):
            if (not slot_bad) and (np_direct != 0):
                self.np_scar_mask |= slot_bit
            self.lease_rem = 0
            self.state = GATE_TRAP
            self.pnp_dir = PNP_DIR_3_NP_SLOT_QUARANTINED
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            return (GATE_TRAP, self.pnp_dir, pi_comb, self.np_scar_mask, 0, 0)

        if (np_val == 0) or (p_val == 0):
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.pnp_dir = PNP_DIR_1_WAIT_PAIR
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_HOLD, self.pnp_dir, 0, self.np_scar_mask, 0, 0)

        if pi_comb != 0:
            if self.np_fail_streak < 255:
                self.np_fail_streak += 1
            if self.np_fail_streak >= lim:
                self.np_scar_mask |= slot_bit
                self.np_fail_streak = 0
                self.state = GATE_TRAP
                self.pnp_dir = PNP_DIR_3_NP_SLOT_QUARANTINED
            else:
                self.state = GATE_HOLD
                self.pnp_dir = PNP_DIR_2_SEAM_RESIDUAL_REJECT
            self.lease_rem = 0
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            return (self.state, self.pnp_dir, pi_comb, self.np_scar_mask, 0, 0)

        self.np_fail_streak = 0
        self.pi_residual = 0

        if not self.boot_verified:
            self.boot_verified = True
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.pnp_dir = PNP_DIR_1_WAIT_PAIR
            self.voltage_mv = 0
            return (GATE_HOLD, self.pnp_dir, 0, self.np_scar_mask, 0, 0)

        wit_ok = (wal_ok != 0) and (cid != 0) and (wid != 0) and (wid != cid)
        if not wit_ok:
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.pnp_dir = PNP_DIR_1_WAIT_PAIR
            self.voltage_mv = 0
            return (GATE_HOLD, self.pnp_dir, 0, self.np_scar_mask, 0, 0)

        self.lease_rem = lease
        self.state = GATE_OPEN
        self.pnp_dir = PNP_DIR_NONE
        self.voltage_mv = 5000
        return (GATE_OPEN, PNP_DIR_NONE, 0, self.np_scar_mask, 1, 5000)


def nom(tick: int, slot: int = 0, **kw: int) -> Vector:
    anchor = kw.pop("p_anchor", ANCHOR_DEFAULT)
    w_pre = kw.pop("w_pre", anchor)
    step_w = kw.pop("step_w", STEP_DEFAULT)
    w_post = kw.pop("w_post", step_chi32(anchor, step_w))
    p_syn = kw.pop("p_syn", syndrome_chi32(w_post, step_w))
    p_stamp = kw.pop("p_stamp", mirror_chi32((w_post ^ tick) & 0xFFFFFFFF))

    d = {
        "por": 1, "ev": 1, "ek": 0, "l01": 0,
        "diode_leak": 0, "p_lock": 1, "np_val": 1, "p_val": 1,
        "np_direct": 0, "p_force": 0, "wal_ok": 1,
        "slot": slot, "lim": 2, "min_pop": 2, "max_pop": 12, "lease": 2,
        "w_pre": w_pre, "step_w": step_w, "w_post": w_post,
        "p_anchor": anchor, "p_syn": p_syn, "p_stamp": p_stamp,
        "p_tof": 65_000, "p_max_tof": NOM_TOF_PS, "p_hard_tof": HARD_TOF_PS,
        "tick": tick, "cid": 11, "wid": 707,
    }
    d.update(kw)
    return (
        d["por"], d["ev"], d["ek"], d["l01"],
        d["diode_leak"], d["p_lock"], d["np_val"], d["p_val"],
        d["np_direct"], d["p_force"], d["wal_ok"],
        d["slot"], d["lim"], d["min_pop"], d["max_pop"], d["lease"],
        d["w_pre"], d["step_w"], d["w_post"],
        d["p_anchor"], d["p_syn"], d["p_stamp"],
        d["p_tof"], d["p_max_tof"], d["p_hard_tof"],
        d["tick"], d["cid"], d["wid"],
    )


def build_vectors() -> List[Vector]:
    v: List[Vector] = []
    # 0..1: Kald POR i HOLD, og POR under aktiv ext_kill_in -> KILL, så ren POR -> HOLD
    v.append(nom(1, por=0))
    v.append(nom(1, por=0, ek=1))
    v.append(nom(1, por=0))

    # 3..4: Obligatorisk oppstarts-HOLD (ramme 1) -> OPEN 5000 mV (ramme 2, lease=2)
    v.append(nom(1, 0))
    v.append(nom(2, 0))

    # 5..7: Leietidsutløp ved stillhet (ev=0): 2 -> 1 (OPEN) -> 0 (HOLD 0 mV) -> blir i HOLD
    v.append(nom(2, 0, ev=0))
    v.append(nom(2, 0, ev=0))
    v.append(nom(2, 0, ev=0))

    # 8..11: Manglende wal_ok, cid=0, wid=0, og selv-vitne wid==cid -> alle i HOLD
    v.append(nom(3, 0, wal_ok=0))
    v.append(nom(4, 0, cid=0))
    v.append(nom(5, 0, wid=0))
    v.append(nom(6, 0, wid=11))

    # 12: Gyldig igjen -> OPEN
    v.append(nom(7, 0))

    # 13..17: Hver enkelt komponent av pi_residual + XOR-kanselleringsforsøk (fanget av bitvis OR!)
    v.append(nom(8, 1, w_pre=ANCHOR_DEFAULT ^ 0x1, lim=6))
    v.append(nom(9, 1, w_post=0xDEADBEEF, lim=6))
    v.append(nom(10, 1, p_syn=0x12345678, lim=6))
    # Forsøk på rå ukryptert (w_post ^ tick) som p_stamp -> fanges av fikspunktfri involusjon!
    raw_post = step_chi32(ANCHOR_DEFAULT, STEP_DEFAULT)
    v.append(nom(11, 1, p_stamp=(raw_post ^ 11) & 0xFFFFFFFF, lim=6))
    # Popcount-brudd: step_w med popcount16 == 1 (< min_pop=2)
    v.append(nom(12, 1, step_w=0x00010001, lim=6))

    # 18: Nullstill np_fail_streak med gyldig ramme på spor #1 -> OPEN
    v.append(nom(13, 1, lim=2))

    # 19..24: Suverenitetsskott (dA_P / dC_NP == 0):
    #   - Bom #1 på spor #2 -> HOLD
    #   - Halvtom ramme (np_val=0) hvitvasker IKKE np_fail_streak!
    #   - Bom #2 på spor #2 -> svir np_scar_mask[2] i TRAP (0x5A)
    #   - Fiendtlig np_direct=1 på spor #7 -> svir umiddelbart np_scar_mask[7] i TRAP
    #   - Ugyldig spor #16 -> TRAP
    #   - Ærlig spor #5 åpner umiddelbart OPEN 5000 mV uten reset!
    v.append(nom(14, 2, w_post=0xBAD00001, lim=2))
    v.append(nom(15, 2, np_val=0, lim=2))
    v.append(nom(16, 2, w_post=0xBAD00002, lim=2))
    v.append(nom(17, 7, np_direct=1, lim=2))
    v.append(nom(18, 16, lim=2))
    v.append(nom(19, 5, lim=2))

    # 25: Svidd spor #2 avvises i TRAP selv med matematisk gyldig nyttelast!
    v.append(nom(20, 2, lim=2))

    # 26..27: P-kanal ToF-krage (150 000 ps > 133 425 ps): bom #1 HOLD -> bom #2 global P-TRAP
    v.append(nom(21, 5, p_tof=150_000, lim=2))
    v.append(nom(22, 5, p_tof=160_000, lim=2))

    # 28..32: L01 2-FF synkronisert stigende flanke: nullstiller P-TRAP til HOLD,
    #         MEN bevarer np_scar_mask (0x0084) og last_tick (22)!
    v.append(nom(22, 5, ev=0, l01=1))
    v.append(nom(22, 5, ev=0, l01=1))
    v.append(nom(22, 5, ev=0, l01=1))
    v.append(nom(22, 5, ev=0, l01=0))
    v.append(nom(22, 5, ev=0, l01=0))

    # 33: Replay etter L01-reset (tick=22 <= last_tick=22) -> låser umiddelbart P-TRAP!
    v.append(nom(22, 5))

    # 34..38: Ny L01-reset tilbake til kald HOLD
    v.append(nom(22, 5, ev=0, l01=1))
    v.append(nom(22, 5, ev=0, l01=1))
    v.append(nom(22, 5, ev=0, l01=1))
    v.append(nom(22, 5, ev=0, l01=0))
    v.append(nom(22, 5, ev=0, l01=0))

    # 39: Innside-forsøk på å tvinge OPEN ved pi != 0 (p_force=1) -> umiddelbar KILL (0x00)!
    v.append(nom(23, 5, w_post=0xCAFEBABE, p_force=1))

    # 40..42: Trip-free L01-reset mens diode_leak=1 -> forblir låst i KILL!
    v.append(nom(23, 5, ev=0, l01=1, diode_leak=1))
    v.append(nom(23, 5, ev=0, l01=1, diode_leak=1))
    v.append(nom(23, 5, ev=0, l01=1, diode_leak=1))
    v.append(nom(23, 5, ev=0, l01=0, diode_leak=0))
    v.append(nom(23, 5, ev=0, l01=0, diode_leak=0))

    # 45..49: Ren L01-puls etter at diode_leak er borte -> HOLD -> oppstarts-HOLD -> OPEN på spor #9!
    v.append(nom(23, 9, ev=0, l01=1))
    v.append(nom(23, 9, ev=0, l01=1))
    v.append(nom(23, 9, ev=0, l01=1))
    v.append(nom(23, 9, ev=0, l01=0))
    v.append(nom(23, 9, ev=0, l01=0))
    v.append(nom(24, 9))
    v.append(nom(25, 9))

    # 52: Romlig relé-angrep på P-kanalen (p_tof = 300 000 ps > 266 850 ps) -> umiddelbar KILL!
    v.append(nom(26, 9, p_tof=300_000))

    return v


def run_cmd(cmd: List[str], cwd: Path) -> str:
    proc = subprocess.run(cmd, cwd=str(cwd), text=True, capture_output=True)
    if proc.returncode != 0:
        sys.stderr.write(f"FEIL i kommando: {' '.join(cmd)}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}\n")
        raise SystemExit(proc.returncode)
    return proc.stdout


def parse_lines(raw: str) -> List[OutTuple]:
    out: List[OutTuple] = []
    for line in raw.splitlines():
        line = line.strip()
        if not line.startswith("STEP "):
            continue
        p = line.split()
        out.append((int(p[2]), int(p[3]), int(p[4]), int(p[5]), int(p[6]), int(p[7])))
    return out


def main() -> int:
    vectors = build_vectors()
    py_ctx = PyAntiparallelPnpCtx()
    py_out = [py_ctx.step(v) for v in vectors]

    # Sanity-ankre på referansesporet i Python før maskinvarekjøring:
    assert py_out[3][0] == GATE_HOLD and py_out[4] == (GATE_OPEN, PNP_DIR_NONE, 0, 0, 1, 5000)
    assert py_out[6][0] == GATE_HOLD and py_out[6][5] == 0
    assert py_out[21][0] == GATE_TRAP and py_out[24] == (GATE_OPEN, PNP_DIR_NONE, 0, 0x0084, 1, 5000)
    assert py_out[25][0] == GATE_TRAP and py_out[39][0] == GATE_KILL
    assert py_out[42][0] == GATE_KILL and py_out[51] == (GATE_OPEN, PNP_DIR_NONE, 0, 0x0084, 1, 5000)
    assert py_out[52][0] == GATE_KILL

    with tempfile.TemporaryDirectory(prefix="c151_par_") as tmp:
        td = Path(tmp)

        # 1. Kjør frittstående C11 enhetstest + Durable WAL (/dev/full + manipulasjon)
        c_unit_bin = td / "test_c151"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only", "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(HERE / "test_c151.c"), "-o", str(c_unit_bin),
            ],
            cwd=HERE,
        )
        run_cmd([str(c_unit_bin)], cwd=HERE)

        # 2. Kjør frittstående Rust #![forbid(unsafe_code)] enhetstest
        rs_unit_bin = td / "test_c151_rs"
        run_cmd(["rustc", "--edition=2021", "--test", str(HERE / "test_c151_test.rs"), "-o", str(rs_unit_bin)], cwd=HERE)
        run_cmd([str(rs_unit_bin)], cwd=HERE)

        # 3. Kjør frittstående SystemVerilog testbenk (408-bit SPI-topp + sub-syklus diode-kutt)
        tb_unit_vvp = td / "tb_unit.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-Wall", "-o", str(tb_unit_vvp),
                str(HERE / "antiparallel_p_np_sluice.sv"),
                str(HERE / "antiparallel_p_np_spi_top.sv"),
                str(HERE / "tb_antiparallel_p_np_sluice.sv"),
            ],
            cwd=HERE,
        )
        run_cmd(["vvp", str(tb_unit_vvp)], cwd=HERE)

        # 4. 5-veis syklus-for-syklus paritet (Python == C11 == no_std Rust == SV RTL == Yosys GateNet)
        vec_c_rows = ",\n".join("    {" + ", ".join(f"{x}ULL" for x in v) + "}" for v in vectors)
        c_drv = td / "c_parity.c"
        c_drv.write_text(
            f"""#include <stdio.h>
#include <stdint.h>
#include "{HERE / 'antiparallel_p_np_sluice.h'}"

static const uint64_t ROWS[{len(vectors)}][28] = {{
{vec_c_rows}
}};

int main(void) {{
    antiparallel_p_np_ctx_t ctx;
    antiparallel_p_np_init(&ctx);
    for (size_t i = 0; i < {len(vectors)}u; ++i) {{
        const uint64_t *r = ROWS[i];
        antiparallel_p_np_in_t s;
        s.eval_valid           = (r[1] != 0u);
        s.ext_kill_in          = (r[2] != 0u);
        s.l01_key_raw          = (r[3] != 0u);
        s.diode_reverse_leak   = (r[4] != 0u);
        s.p_link_lock_ok       = (r[5] != 0u);
        s.np_valid             = (r[6] != 0u);
        s.p_valid              = (r[7] != 0u);
        s.np_claim_direct_open = (r[8] != 0u);
        s.p_force_open_claim   = (r[9] != 0u);
        s.wal_committed        = (r[10] != 0u);
        s.np_slot_id           = (uint8_t)r[11];
        s.np_trap_lim          = (uint8_t)r[12];
        s.min_step_pop         = (uint8_t)r[13];
        s.max_step_pop         = (uint8_t)r[14];
        s.lease_cycles         = (uint16_t)r[15];
        s.np_w_pre             = (uint32_t)r[16];
        s.np_step              = (uint32_t)r[17];
        s.np_w_post            = (uint32_t)r[18];
        s.p_state_anchor       = (uint32_t)r[19];
        s.p_target_syndrome    = (uint32_t)r[20];
        s.p_mirror_stamp       = (uint32_t)r[21];
        s.p_tof_ps             = (uint32_t)r[22];
        s.p_max_tof_ps         = (uint32_t)r[23];
        s.p_hard_kill_tof_ps   = (uint32_t)r[24];
        s.seq_tick             = (uint32_t)r[25];
        s.cand_id              = (uint32_t)r[26];
        s.wit_id               = (uint32_t)r[27];

        if (r[0] == 0u) {{
            antiparallel_p_np_ctx_t tmp;
            antiparallel_p_np_init(&tmp);
            uint8_t chk = antiparallel_p_np_step(&tmp, &s);
            antiparallel_p_np_init(&ctx);
            uint8_t st = (chk == PNP151_GATE_KILL) ? PNP151_GATE_KILL : ctx.state;
            printf("STEP %zu %u 0 0 %u 0 0\\n", i, (unsigned)st, (unsigned)ctx.np_scar_mask);
            continue;
        }}
        uint8_t st = antiparallel_p_np_step(&ctx, &s);
        unsigned act = (ctx.voltage_mv == 5000u) ? 1u : 0u;
        printf("STEP %zu %u %u %u %u %u %u\\n",
               i, (unsigned)st, (unsigned)ctx.pnp_dir, (unsigned)ctx.pi_residual,
               (unsigned)ctx.np_scar_mask, act, (unsigned)ctx.voltage_mv);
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
                "-mgeneral-regs-only", "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(c_drv), "-o", str(c_par_bin),
            ],
            cwd=HERE,
        )
        c_out = parse_lines(run_cmd([str(c_par_bin)], cwd=HERE))

        vec_rs_rows = ",\n".join("    [" + ", ".join(str(x) for x in v) + "]" for v in vectors)
        rs_drv = td / "rs_parity.rs"
        rs_drv.write_text(
            f"""#![forbid(unsafe_code)]
#[path = "{HERE / 'antiparallel_p_np_sluice.rs'}"]
mod pnp;
use pnp::{{AntiparallelPnpCtx, AntiparallelPnpIn, GATE_KILL}};

const ROWS: &[[u64; 28]] = &[
{vec_rs_rows}
];

fn main() {{
    let mut ctx = AntiparallelPnpCtx::new();
    for (i, r) in ROWS.iter().enumerate() {{
        let s = AntiparallelPnpIn {{
            eval_valid: r[1] != 0, ext_kill_in: r[2] != 0, l01_key_raw: r[3] != 0,
            diode_reverse_leak: r[4] != 0, p_link_lock_ok: r[5] != 0,
            np_valid: r[6] != 0, p_valid: r[7] != 0,
            np_claim_direct_open: r[8] != 0, p_force_open_claim: r[9] != 0, wal_committed: r[10] != 0,
            np_slot_id: r[11] as u8, np_trap_lim: r[12] as u8,
            min_step_pop: r[13] as u8, max_step_pop: r[14] as u8, lease_cycles: r[15] as u16,
            np_w_pre: r[16] as u32, np_step: r[17] as u32, np_w_post: r[18] as u32,
            p_state_anchor: r[19] as u32, p_target_syndrome: r[20] as u32, p_mirror_stamp: r[21] as u32,
            p_tof_ps: r[22] as u32, p_max_tof_ps: r[23] as u32, p_hard_kill_tof_ps: r[24] as u32,
            seq_tick: r[25] as u32, cand_id: r[26] as u32, wit_id: r[27] as u32,
        }};
        if r[0] == 0 {{
            let mut tmp = AntiparallelPnpCtx::new();
            let chk = tmp.step(&s);
            ctx = AntiparallelPnpCtx::new();
            let st = if chk == GATE_KILL {{ GATE_KILL }} else {{ ctx.state }};
            println!("STEP {{}} {{}} 0 0 {{}} 0 0", i, st, ctx.np_scar_mask);
            continue;
        }}
        let st = ctx.step(&s);
        let act: u8 = if ctx.voltage_mv == 5000 {{ 1 }} else {{ 0 }};
        println!("STEP {{}} {{}} {{}} {{}} {{}} {{}} {{}}",
                 i, st, ctx.pnp_dir, ctx.pi_residual, ctx.np_scar_mask, act, ctx.voltage_mv);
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
                por, ev, ek, l01, diode_leak, p_lock, np_val, p_val, np_direct, p_force, wal_ok,
                slot, lim, min_pop, max_pop, lease,
                w_pre, step_w, w_post, p_anchor, p_syn, p_stamp,
                p_tof, p_max_tof, p_hard_tof, tick, cid, wid,
            ) = v
            sv_steps.append(
                f"        por_rst_n=1'b{por}; eval_valid=1'b{ev}; ext_kill_in=1'b{ek}; l01_key_raw=1'b{l01};\n"
                f"        diode_reverse_leak=1'b{diode_leak}; p_link_lock_ok=1'b{p_lock}; np_valid=1'b{np_val}; p_valid=1'b{p_val};\n"
                f"        np_claim_direct_open=1'b{np_direct}; p_force_open_claim=1'b{p_force}; wal_committed=1'b{wal_ok};\n"
                f"        np_slot_id=8'd{slot}; np_trap_lim=8'd{lim}; min_step_pop=8'd{min_pop}; max_step_pop=8'd{max_pop}; lease_cycles=16'd{lease};\n"
                f"        np_w_pre=32'd{w_pre}; np_step=32'd{step_w}; np_w_post=32'd{w_post};\n"
                f"        p_state_anchor=32'd{p_anchor}; p_target_syndrome=32'd{p_syn}; p_mirror_stamp=32'd{p_stamp};\n"
                f"        p_tof_ps=32'd{p_tof}; p_max_tof_ps=32'd{p_max_tof}; p_hard_kill_tof_ps=32'd{p_hard_tof};\n"
                f"        seq_tick=32'd{tick}; cand_id=32'd{cid}; wit_id=32'd{wid};\n"
                f"        #5; clk=1'b1; #5; clk=1'b0; #1;\n"
                f'        $display("STEP {idx} %0d %0d %0d %0d %0d %0d", state_out, pnp_dir_out, pi_residual_out, np_scar_mask_out, actuate_5v, voltage_mv_out);'
            )

        tb_par = td / "tb_parity.sv"
        tb_par.write_text(
            "`timescale 1ns/1ps\nmodule tb_parity;\n"
            "    reg clk=1'b0, por_rst_n=1'b1, eval_valid=1'b0, ext_kill_in=1'b0, l01_key_raw=1'b0;\n"
            "    reg diode_reverse_leak, p_link_lock_ok, np_valid, p_valid, np_claim_direct_open, p_force_open_claim, wal_committed;\n"
            "    reg [7:0] np_slot_id, np_trap_lim, min_step_pop, max_step_pop;\n"
            "    reg [15:0] lease_cycles;\n"
            "    reg [31:0] np_w_pre, np_step, np_w_post, p_state_anchor, p_target_syndrome, p_mirror_stamp;\n"
            "    reg [31:0] p_tof_ps, p_max_tof_ps, p_hard_kill_tof_ps, seq_tick, cand_id, wit_id;\n"
            "    wire [7:0] state_out, pnp_dir_out;\n"
            "    wire [31:0] pi_residual_out;\n"
            "    wire [15:0] np_scar_mask_out, voltage_mv_out;\n"
            "    wire actuate_5v;\n"
            "    antiparallel_p_np_sluice dut (\n"
            "        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid), .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw),\n"
            "        .diode_reverse_leak(diode_reverse_leak), .p_link_lock_ok(p_link_lock_ok), .np_valid(np_valid), .p_valid(p_valid),\n"
            "        .np_claim_direct_open(np_claim_direct_open), .p_force_open_claim(p_force_open_claim), .wal_committed(wal_committed),\n"
            "        .np_slot_id(np_slot_id), .np_trap_lim(np_trap_lim), .min_step_pop(min_step_pop), .max_step_pop(max_step_pop), .lease_cycles(lease_cycles),\n"
            "        .np_w_pre(np_w_pre), .np_step(np_step), .np_w_post(np_w_post),\n"
            "        .p_state_anchor(p_state_anchor), .p_target_syndrome(p_target_syndrome), .p_mirror_stamp(p_mirror_stamp),\n"
            "        .p_tof_ps(p_tof_ps), .p_max_tof_ps(p_max_tof_ps), .p_hard_kill_tof_ps(p_hard_kill_tof_ps),\n"
            "        .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),\n"
            "        .state_out(state_out), .pnp_dir_out(pnp_dir_out), .pi_residual_out(pi_residual_out),\n"
            "        .np_scar_mask_out(np_scar_mask_out), .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)\n"
            "    );\n"
            "    initial begin\n"
            + "\n".join(sv_steps)
            + "\n        $finish;\n    end\nendmodule\n",
            encoding="utf-8",
        )

        rtl_vvp = td / "rtl_par.vvp"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(HERE / "antiparallel_p_np_sluice.sv"), str(tb_par)], cwd=HERE)
        rtl_out = parse_lines(run_cmd(["vvp", str(rtl_vvp)], cwd=HERE))

        gate_v = td / "gate_netlist.v"
        core_stat = run_cmd(
            [
                "yosys", "-p",
                f"read_verilog -sv {HERE / 'antiparallel_p_np_sluice.sv'}; "
                f"synth_ice40 -top antiparallel_p_np_sluice; stat; write_verilog -noattr {gate_v}",
            ],
            cwd=HERE,
        )
        stat_tail = core_stat.split("Printing statistics.")[-1]
        if re.search(r"SB_MAC16\s+\d+", stat_tail):
            raise RuntimeError("SB_MAC16 DSP funnet i CARBON 151 — skal vaere 0 DSP!")
        m_lut = re.search(r"SB_LUT4\s+(\d+)", stat_tail)
        core_luts = int(m_lut.group(1)) if m_lut else -1

        gate_vvp = td / "gate_par.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS", "-DSYNTHESIS",
                "-o", str(gate_vvp), str(CELLS_SIM), str(gate_v), str(tb_par),
            ],
            cwd=HERE,
        )
        gate_out = parse_lines(run_cmd(["vvp", str(gate_vvp)], cwd=HERE))

        if not (len(py_out) == len(c_out) == len(rs_out) == len(rtl_out) == len(gate_out) == len(vectors)):
            raise RuntimeError("Ulik lengde pa utgangsvektorer!")

        xor_acc = 0
        for idx in range(len(vectors)):
            for a, b in (
                (py_out[idx], c_out[idx]),
                (py_out[idx], rs_out[idx]),
                (py_out[idx], rtl_out[idx]),
                (py_out[idx], gate_out[idx]),
            ):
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
                f"read_verilog -sv {HERE / 'antiparallel_p_np_sluice.sv'} {HERE / 'antiparallel_p_np_spi_top.sv'}; "
                f"synth_ice40 -top antiparallel_p_np_spi_top -json {top_json}",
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
            f"[CARBON 151 v1.0 PASS] {len(vectors)}/{len(vectors)} sykluser 5-veis XOR == {xor_acc} | "
            f"Kjerne={core_luts} SB_LUT4 (0 DSP) | SG48 P&R ({lc_line}, Fmax={fmax_npnr}) | icetime STA: {fmax_sta}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
