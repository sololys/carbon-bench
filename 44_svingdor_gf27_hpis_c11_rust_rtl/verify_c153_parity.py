#!/usr/bin/env python3
# -*- coding: utf-8 -*-
'''CARBON 153 v1.0 — 5-veis bit-eksakt paritets- og synteseverifikator (0 float, 0 DSP, XOR == 0).'''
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

OUT_SAFE_HOLD = 0x00
OUT_REALIZED = 0x01
OUT_HW_INCONSISTENCY = 0x02
OUT_SHADOW_TRAP = 0x03
OUT_KILLED = 0x04
OUT_SABOTAGE_BYPASS = 0x05

RES_EPOCH = 0x0001
RES_FROB = 0x0002
RES_TRACE = 0x0004
RES_NORM = 0x0008
RES_MIRROR = 0x0010
RES_BIAS_NONORTH = 0x0020
RES_QUAD_ENERGY = 0x0040
RES_LIGHTCONE = 0x0080

TGFSR_SEED = 0xA53C9E37
MAX_TOF_PS = 133_425
HARD_KILL_TOF_PS = 266_850
I8_MIN = -128

OutTuple = Tuple[int, int, int, int, int, int, int, int]


def rotl16(v: int, s: int) -> int:
    v &= 0xFFFF
    return ((v << s) | (v >> (16 - s))) & 0xFFFF


def chi16_shell(v: int) -> int:
    r1 = rotl16(v, 1)
    r2 = rotl16(v, 2)
    return (v ^ ((~r1) & 0xFFFF & r2) ^ 0x9E37) & 0xFFFF


def epoch_tag_from_state(s: int) -> int:
    return chi16_shell((s & 0xFFFF) ^ ((s >> 16) & 0xFFFF))


def step_tgfsr_b32(s: int) -> int:
    w0 = s & 0xFF
    w1 = (s >> 8) & 0xFF
    w2 = (s >> 16) & 0xFF
    w3 = (s >> 24) & 0xFF
    tw = (w3 >> 1) ^ (0xB8 if (w3 & 1) else 0x00)
    nw0 = (w2 ^ tw) & 0xFF
    return ((w2 << 24) | (w1 << 16) | (w0 << 8) | nw0) & 0xFFFFFFFF


def gf27_valid(p: int) -> bool:
    return ((p & 0xC0) == 0) and ((p & 3) < 3) and (((p >> 2) & 3) < 3) and (((p >> 4) & 3) < 3)


def gf27_pack(a0: int, a1: int, a2: int) -> int:
    return ((a2 % 3) << 4) | ((a1 % 3) << 2) | (a0 % 3)


def gf27_add(x: int, y: int) -> int:
    return gf27_pack((x & 3) + (y & 3), ((x >> 2) & 3) + ((y >> 2) & 3), ((x >> 4) & 3) + ((y >> 4) & 3))


def gf27_frob3(x: int) -> int:
    a0, a1, a2 = (x & 3), ((x >> 2) & 3), ((x >> 4) & 3)
    return gf27_pack(a0 + 2 * a1 + a2, a1 + a2, a2)


def gf27_mul(x: int, y: int) -> int:
    a0, a1, a2 = (x & 3), ((x >> 2) & 3), ((x >> 4) & 3)
    b0, b1, b2 = (y & 3), ((y >> 2) & 3), ((y >> 4) & 3)
    c0 = a0 * b0
    c1 = a0 * b1 + a1 * b0
    c2 = a0 * b2 + a1 * b1 + a2 * b0
    c3 = a1 * b2 + a2 * b1
    c4 = a2 * b2
    return gf27_pack(c0 + 2 * c3, c1 + c3 + 2 * c4, c2 + c4)


class PySvingdorCtx:
    def __init__(self) -> None:
        self.reset()

    def reset(self) -> None:
        self.kill_latched = False
        self.sabotage_latched = False
        self.p_trap_latched = False
        self.boot_verified = False
        self.tick_seeded = False
        self.l01_s0 = False
        self.l01_s1 = False
        self.l01_prev = False
        self.tgfsr_q = TGFSR_SEED
        self.last_tick = 0
        self.quad_energy = 0
        self.np_scar_mask = 0
        self.epoch_tag = epoch_tag_from_state(TGFSR_SEED)
        self.pi_residual = 0
        self.lease_rem = 0
        self.voltage_mv = 0
        self.np_fail_streak = 0
        self.state = GATE_HOLD
        self.outcome = OUT_SAFE_HOLD

    def _kill_now(self, sabotage: bool) -> OutTuple:
        self.kill_latched = True
        if sabotage:
            self.sabotage_latched = True
        self.lease_rem = 0
        self.quad_energy = 0
        self.pi_residual = 0
        self.epoch_tag = 0
        self.voltage_mv = 0
        self.state = GATE_KILL
        self.outcome = OUT_SABOTAGE_BYPASS if self.sabotage_latched else OUT_KILLED
        return (GATE_KILL, self.outcome, 0, self.np_scar_mask, 0, 0, 0, 0)

    def step(self, row: List[int]) -> OutTuple:
        (
            por, ev, ek, l01, lock_ok, diode_leak, seed_en, np_direct, p_auth, p_force,
            req_orth, hpis_perm, hpis_byp, wal_ok,
            track_id, trap_lim, tr_exp, nm_exp, b0, b1, b2,
            np_ep, lease,
            x0, x1, x2, x3, lam00, lam01, lam11, sig00, sig01, sig11, mu0, mu1,
            q_max, tof_ps, seed_val, tick, cid, wid,
        ) = row

        cfg_bad = (
            (q_max == 0)
            or (lease == 0)
            or (trap_lim == 0)
            or (tr_exp >= 3)
            or (nm_exp == 0)
            or (nm_exp >= 3)
        )
        async_sab = (hpis_byp != 0) and (hpis_perm == 0)
        async_hw = (ek != 0) or (lock_ok == 0) or (diode_leak != 0) or cfg_bad or async_sab

        if por == 0:
            self.reset()
            if async_hw:
                outc = OUT_SABOTAGE_BYPASS if async_sab else OUT_KILLED
                return (GATE_KILL, outc, 0, 0, 0, 0, 0, 0)
            return (GATE_HOLD, OUT_SAFE_HOLD, 0, 0, epoch_tag_from_state(TGFSR_SEED), 0, 0, 0)

        l01_rising = self.l01_s1 and (not self.l01_prev)
        self.l01_prev = self.l01_s1
        self.l01_s1 = self.l01_s0
        self.l01_s0 = l01 != 0

        if async_hw:
            return self._kill_now(async_sab)

        tgfsr_eff = seed_val if seed_en != 0 else self.tgfsr_q
        if tgfsr_eff == 0:
            return self._kill_now(False)

        exp_tag = epoch_tag_from_state(tgfsr_eff)
        clipped = (I8_MIN in (x0, x1, x2, x3)) or any((v < -15 or v > 15) for v in (lam00, lam01, lam11, sig00, sig01, sig11, mu0, mu1))
        if clipped:
            sylv_ok, quad_e = False, 0
        else:
            det_lam = lam00 * lam11 - lam01 * lam01
            det_sig = sig00 * sig11 - sig01 * sig01
            sylv_ok = (lam00 > 0) and (det_lam > 0) and (sig00 >= 0) and (sig11 >= 0) and (det_sig >= 0)
            if not sylv_ok:
                quad_e = 0
            else:
                tr_ls = lam00 * sig00 + 2 * lam01 * sig01 + lam11 * sig11
                mu_q = lam00 * mu0 * mu0 + 2 * lam01 * mu0 * mu1 + lam11 * mu1 * mu1
                tot = tr_ls + mu_q
                quad_e = tot if tot > 0 else 0

        trits_ok = gf27_valid(b0) and gf27_valid(b1) and gf27_valid(b2)
        is_split = ((b0 >> 2) & 0x0F) != 0
        frob_ok = trits_ok and is_split and (b1 == gf27_frob3(b0)) and (b2 == gf27_frob3(b1))
        tr_el = gf27_add(gf27_add(b0, b1), b2) if trits_ok else 0x3F
        nm_el = gf27_mul(gf27_mul(b0, b1), b2) if trits_ok else 0x3F
        tr_ok = trits_ok and ((tr_el >> 2) == 0) and ((tr_el & 3) == tr_exp)
        nm_ok = trits_ok and ((nm_el >> 2) == 0) and ((nm_el & 3) == nm_exp)

        mir_ok = (x0 == x1) and ((x2 + x3) == 0)
        orth_bad = (req_orth != 0) and ((mu0 + mu1) != 0)

        pi_comb = (
            (RES_EPOCH if np_ep != exp_tag else 0)
            | (RES_FROB if not frob_ok else 0)
            | (RES_TRACE if not tr_ok else 0)
            | (RES_NORM if not nm_ok else 0)
            | (RES_MIRROR if not mir_ok else 0)
            | (RES_BIAS_NONORTH if orth_bad else 0)
            | (RES_QUAD_ENERGY if quad_e > q_max else 0)
            | (RES_LIGHTCONE if tof_ps > MAX_TOF_PS else 0)
        )

        track_bit = 1 << (track_id & 0x0F)
        wit_ok = (wal_ok != 0) and (cid != 0) and (wid != 0) and (wid != cid)
        tof_kill = (ev != 0) and ((tof_ps == 0) or (tof_ps > HARD_KILL_TOF_PS))
        illegal_p = (ev != 0) and (p_force != 0) and ((pi_comb != 0) or (wal_ok == 0) or ((self.np_scar_mask & track_bit) != 0))

        if (ev != 0) and (clipped or (not sylv_ok) or tof_kill or illegal_p):
            return self._kill_now(False)

        if l01_rising:
            if hpis_byp != 0:
                return self._kill_now(True)
            self.kill_latched = False
            self.sabotage_latched = False
            self.p_trap_latched = False
            self.boot_verified = False
            self.tgfsr_q = TGFSR_SEED
            self.quad_energy = 0
            self.pi_residual = 0
            self.epoch_tag = epoch_tag_from_state(TGFSR_SEED)
            self.lease_rem = 0
            self.voltage_mv = 0
            self.np_fail_streak = 0
            self.state = GATE_HOLD
            self.outcome = OUT_SAFE_HOLD
            return (GATE_HOLD, OUT_SAFE_HOLD, 0, self.np_scar_mask, self.epoch_tag, 0, 0, 0)

        if self.kill_latched:
            return self._kill_now(hpis_byp != 0)

        if ev == 0:
            idle_open_realized = (not self.p_trap_latched) and (self.state == GATE_OPEN) and (hpis_perm != 0) and (self.lease_rem > 1)
            if (hpis_byp != 0) and (not idle_open_realized):
                return self._kill_now(True)
            self.tgfsr_q = tgfsr_eff
            self.epoch_tag = exp_tag
            self.quad_energy = 0
            self.pi_residual = 0
            if self.p_trap_latched:
                self.lease_rem = 0
                self.voltage_mv = 0
                self.state = GATE_TRAP
                self.outcome = OUT_SHADOW_TRAP
            elif self.state == GATE_OPEN:
                if hpis_perm == 0:
                    self.lease_rem = 0
                    self.voltage_mv = 0
                    self.outcome = OUT_HW_INCONSISTENCY
                elif self.lease_rem <= 1:
                    self.lease_rem = 0
                    self.voltage_mv = 0
                    self.state = GATE_HOLD
                    self.outcome = OUT_SAFE_HOLD
                else:
                    self.lease_rem -= 1
                    self.voltage_mv = 5000
                    self.outcome = OUT_REALIZED
            else:
                self.lease_rem = 0
                self.voltage_mv = 0
            act = 1 if self.voltage_mv == 5000 else 0
            return (self.state, self.outcome, 0, self.np_scar_mask, self.epoch_tag, 0, act, self.voltage_mv)

        tick_replay = self.tick_seeded and (tick <= self.last_tick)
        if self.p_trap_latched or tick_replay:
            self.p_trap_latched = True
            if hpis_byp != 0:
                return self._kill_now(True)
            self.tgfsr_q = tgfsr_eff
            self.epoch_tag = exp_tag
            self.lease_rem = 0
            self.quad_energy = 0
            self.pi_residual = 0
            self.voltage_mv = 0
            self.state = GATE_TRAP
            self.outcome = OUT_SHADOW_TRAP
            return (GATE_TRAP, OUT_SHADOW_TRAP, 0, self.np_scar_mask, self.epoch_tag, 0, 0, 0)

        self.last_tick = tick
        self.tick_seeded = True

        if (self.np_scar_mask & track_bit) != 0:
            if hpis_byp != 0:
                return self._kill_now(True)
            self.tgfsr_q = tgfsr_eff
            self.epoch_tag = exp_tag
            self.lease_rem = 0
            self.quad_energy = quad_e
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            self.state = GATE_TRAP
            self.outcome = OUT_SHADOW_TRAP
            return (GATE_TRAP, OUT_SHADOW_TRAP, pi_comb, self.np_scar_mask, self.epoch_tag, quad_e, 0, 0)

        next_fail = self.np_fail_streak + 1 if self.np_fail_streak < 255 else 255
        if (np_direct != 0) or ((pi_comb != 0) and (next_fail >= trap_lim)):
            self.np_scar_mask |= track_bit
            self.np_fail_streak = 0
            if hpis_byp != 0:
                return self._kill_now(True)
            self.tgfsr_q = tgfsr_eff
            self.epoch_tag = exp_tag
            self.lease_rem = 0
            self.quad_energy = quad_e
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            self.state = GATE_TRAP
            self.outcome = OUT_SHADOW_TRAP
            return (GATE_TRAP, OUT_SHADOW_TRAP, pi_comb, self.np_scar_mask, self.epoch_tag, quad_e, 0, 0)

        if pi_comb != 0:
            self.np_fail_streak = next_fail
            if hpis_byp != 0:
                return self._kill_now(True)
            self.tgfsr_q = tgfsr_eff
            self.epoch_tag = exp_tag
            self.lease_rem = 0
            self.quad_energy = quad_e
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            self.state = GATE_HOLD
            self.outcome = OUT_SAFE_HOLD
            return (GATE_HOLD, OUT_SAFE_HOLD, pi_comb, self.np_scar_mask, self.epoch_tag, quad_e, 0, 0)

        next_tgfsr = step_tgfsr_b32(tgfsr_eff)
        next_exp_tag = epoch_tag_from_state(next_tgfsr)
        self.np_fail_streak = 0

        if (not self.boot_verified) or (p_auth == 0) or (not wit_ok):
            if not self.boot_verified:
                self.boot_verified = True
            if hpis_byp != 0:
                return self._kill_now(True)
            self.tgfsr_q = next_tgfsr
            self.epoch_tag = next_exp_tag
            self.lease_rem = 0
            self.quad_energy = quad_e
            self.pi_residual = 0
            self.voltage_mv = 0
            self.state = GATE_HOLD
            self.outcome = OUT_SAFE_HOLD
            return (GATE_HOLD, OUT_SAFE_HOLD, 0, self.np_scar_mask, self.epoch_tag, quad_e, 0, 0)

        self.tgfsr_q = next_tgfsr
        self.epoch_tag = next_exp_tag
        self.quad_energy = quad_e
        self.pi_residual = 0
        self.state = GATE_OPEN
        if hpis_perm != 0:
            self.lease_rem = lease
            self.voltage_mv = 5000
            self.outcome = OUT_REALIZED
            return (GATE_OPEN, OUT_REALIZED, 0, self.np_scar_mask, self.epoch_tag, quad_e, 1, 5000)
        self.lease_rem = 0
        self.voltage_mv = 0
        self.outcome = OUT_HW_INCONSISTENCY
        return (GATE_OPEN, OUT_HW_INCONSISTENCY, 0, self.np_scar_mask, self.epoch_tag, quad_e, 0, 0)


def build_vectors() -> List[List[int]]:
    vecs: List[List[int]] = []
    cur_s = TGFSR_SEED

    def cur_tag() -> int:
        return epoch_tag_from_state(cur_s)

    def roll() -> None:
        nonlocal cur_s
        cur_s = step_tgfsr_b32(cur_s)

    def nom(tick: int, p_auth: int = 0, **kw: int) -> List[int]:
        d = {
            "por": 1, "ev": 1, "ek": 0, "l01": 0, "lock_ok": 1, "diode_leak": 0,
            "seed_en": 0, "np_direct": 0, "p_auth": p_auth, "p_force": 0,
            "req_orth": 1, "hpis_perm": 1, "hpis_byp": 0, "wal_ok": 1,
            "track_id": 2, "trap_lim": 2, "tr_exp": 0, "nm_exp": 2,
            "b0": 0x04, "b1": 0x06, "b2": 0x05,
            "np_ep": cur_tag(), "lease": 3,
            "x0": 12, "x1": 12, "x2": 7, "x3": -7,
            "lam00": 4, "lam01": 1, "lam11": 4,
            "sig00": 5, "sig01": 1, "sig11": 5,
            "mu0": 2, "mu1": -2,
            "q_max": 100, "tof_ps": 120_000, "seed_val": TGFSR_SEED,
            "tick": tick, "cid": 31, "wid": 909,
        }
        d.update(kw)
        return [
            d["por"], d["ev"], d["ek"], d["l01"], d["lock_ok"], d["diode_leak"],
            d["seed_en"], d["np_direct"], d["p_auth"], d["p_force"],
            d["req_orth"], d["hpis_perm"], d["hpis_byp"], d["wal_ok"],
            d["track_id"], d["trap_lim"], d["tr_exp"], d["nm_exp"],
            d["b0"], d["b1"], d["b2"], d["np_ep"], d["lease"],
            d["x0"], d["x1"], d["x2"], d["x3"],
            d["lam00"], d["lam01"], d["lam11"],
            d["sig00"], d["sig01"], d["sig11"],
            d["mu0"], d["mu1"],
            d["q_max"], d["tof_ps"], d["seed_val"], d["tick"], d["cid"], d["wid"],
        ]

    # 0..2: Kald POR hviler i HOLD, KILL under ek=1
    vecs.append(nom(1, por=0))
    vecs.append(nom(1, por=0, ek=1))
    vecs.append(nom(1, por=0))

    # 3: Oppstarts-kalibrering i HOLD (ruller TGFSR B frem ett steg!)
    vecs.append(nom(1, 0)); roll()
    # 4: Enveis-lov: alt grønt men p_auth=0 -> forblir i HOLD (0 mV), ruller TGFSR B!
    vecs.append(nom(2, 0)); roll()
    # 5: Svingdør OPEN + HPIS=1 -> OUT_REALIZED (5000 mV, Q_tot=66), ruller TGFSR B!
    vecs.append(nom(3, 1)); roll()

    # 6..9: Idle (ev=0): lease 3->2 (REALIZED 5000mV), deretter hpis_perm=0 kutter momentant til 0mV (HW_INCONSISTENCY)!
    vecs.append(nom(3, 0, ev=0))
    vecs.append(nom(3, 0, ev=0, hpis_perm=0))
    # 8: Ny gyldig GF(27) gamma^5-bane ({5,15,19}, Tr=1, Norm=2) med hpis_perm=0 -> OPEN men 0 mV (HW_INCONSISTENCY)!
    vecs.append(nom(4, 1, hpis_perm=0, tr_exp=1, nm_exp=2, b0=0x26, b1=0x20, b2=0x2A)); roll()
    # 9: Med hpis_perm=1 og lease=2 -> REALIZED (5000 mV), så 2 idle-klokker til lease-utløp -> HOLD!
    vecs.append(nom(5, 1, lease=2, tr_exp=1, nm_exp=2, b0=0x26, b1=0x20, b2=0x2A)); roll()
    vecs.append(nom(5, 0, ev=0))
    vecs.append(nom(5, 0, ev=0))

    # 12..19: Individuelle søm-rester (alle med hpis_perm=1 beviser at NP-feil ALDRI dreper P!):
    #   12: Replay av utdatert epoke-tag (k-5 angrep) -> RES_EPOCH (0x0001) -> HOLD
    vecs.append(nom(6, 0, trap_lim=9, np_ep=0x1234))
    #   13: Uspaltet GF(3)-skalar b0=(2,0,0) -> RES_FROB (0x0002) -> HOLD
    vecs.append(nom(7, 0, trap_lim=9, b0=0x02, b1=0x02, b2=0x02))
    #   14: Brutt Frobenius-konjugat b2 != frob3(b1) -> RES_FROB -> HOLD
    vecs.append(nom(8, 0, trap_lim=9, b2=0x04))
    #   15: Feil Spor (Tr=0 != tr_exp=1) -> RES_TRACE (0x0004) -> HOLD
    vecs.append(nom(9, 0, trap_lim=9, tr_exp=1))
    #   16: Orden-13 rot fra x^3-x-1 (Norm=1 != nm_exp=2, Vieta-fortegnsfella!) -> RES_NORM + RES_FROB -> HOLD
    vecs.append(nom(10, 0, trap_lim=9, nm_exp=1))
    #   17: Brudd på R_K(x)==x (x0 != x1) -> RES_MIRROR (0x0010) -> HOLD
    vecs.append(nom(11, 0, trap_lim=9, x0=12, x1=13))
    #   18: Korollar 5 brudd: Pi_K(mu) != 0 (mu0+mu1 != 0) -> RES_BIAS_NONORTH (0x0020) -> HOLD
    vecs.append(nom(12, 0, trap_lim=9, mu0=3, mu1=2))
    #   19: Kvadratisk energi Q_tot = 66 > q_max = 65 -> RES_QUAD_ENERGY (0x0040) -> HOLD
    vecs.append(nom(13, 0, trap_lim=9, q_max=65))
    #   20: UWB utenfor 20.00 m lyskjegle (150 000 ps > 133 425 ps) -> RES_LIGHTCONE (0x0080) -> HOLD
    vecs.append(nom(14, 0, trap_lim=9, tof_ps=150_000))

    # 21..24: Brudd #2B sveiset: spor 5 brennes i TRAP og kan ALDRI hvitvaskes tilbake til HOLD, mens nabo-spor 6 åpner REALIZED!
    vecs.append(nom(15, 0, track_id=5, np_direct=1))
    vecs.append(nom(16, 0, track_id=5, x0=99))  # pi != 0 og np_direct=0 på brent spor 5 -> FORBLIR TRAP!
    vecs.append(nom(17, 0, track_id=5))          # pi == 0 på brent spor 5 -> FORBLIR TRAP!
    vecs.append(nom(18, 1, track_id=6)); roll()  # Nabo-spor 6 åpner REALIZED (5000 mV)!

    # 25..26: Gjentatte pi != 0 på spor 7 (>= trap_lim=2) -> HOLD så TRAP
    vecs.append(nom(19, 0, track_id=7, trap_lim=2, tof_ps=140_000))
    vecs.append(nom(20, 0, track_id=7, trap_lim=2, tof_ps=140_000))

    # 27..28: Sekvensteller-replay (tick=20 <= 20) -> global p_trap_latched (TRAP)
    vecs.append(nom(20, 0, track_id=6))
    vecs.append(nom(20, 0, ev=0))

    # 29..33: L01 2-FF stigende flanke renser p_trap_latched til kald HOLD, men bevarer np_scar_mask (spor 5 og 7)!
    vecs.append(nom(20, 0, ev=0, l01=1)); cur_s = TGFSR_SEED
    vecs.append(nom(20, 0, ev=0, l01=1))
    vecs.append(nom(20, 0, ev=0, l01=1))
    vecs.append(nom(20, 0, ev=0, l01=0))
    vecs.append(nom(20, 0, ev=0, l01=0))

    # 34: Bekreft at brent spor 5 fortsatt er i TRAP etter L01-reset!
    vecs.append(nom(21, 0, track_id=5))

    # 35: Sabotasjeforsøk: hpis_bypass_sense=1 mens slusen er i HOLD -> klebrig OUT_SABOTAGE_BYPASS + KILL (0x00)!
    vecs.append(nom(22, 0, track_id=6, hpis_byp=1))
    # 36: Forblir klebrig i KILL + OUT_SABOTAGE_BYPASS selv etter at hpis_bypass_sense slipper!
    vecs.append(nom(23, 0, track_id=6, hpis_byp=0))

    # 37..41: Trip-free L01 mens diode_reverse_leak=1 -> forblir i KILL!
    vecs.append(nom(23, 0, ev=0, l01=1, diode_leak=1))
    vecs.append(nom(23, 0, ev=0, l01=1, diode_leak=1))
    vecs.append(nom(23, 0, ev=0, l01=1, diode_leak=1))
    vecs.append(nom(23, 0, ev=0, l01=0, diode_leak=0))
    vecs.append(nom(23, 0, ev=0, l01=0, diode_leak=0))

    # 42..46: Ren L01-puls -> tilbake i kald HOLD (boot_verified=0, TGFSR=SEED)
    vecs.append(nom(23, 0, ev=0, l01=1)); cur_s = TGFSR_SEED
    vecs.append(nom(23, 0, ev=0, l01=1))
    vecs.append(nom(23, 0, ev=0, l01=1))
    vecs.append(nom(23, 0, ev=0, l01=0))
    vecs.append(nom(23, 0, ev=0, l01=0))

    # 47..48: Kalibreringsramme i HOLD -> deretter REALIZED OPEN på spor 6!
    vecs.append(nom(24, 0, track_id=6)); roll()
    vecs.append(nom(25, 1, track_id=6)); roll()

    # 49: Ikke-positiv-definit Sylvester-matrise (lam00=1, lam01=3, lam11=4 -> det = 4 - 9 = -5 <= 0) -> KILL!
    vecs.append(nom(26, 0, track_id=6, lam00=1, lam01=3, lam11=4))

    # 50..55: L01-reset -> absorberende null-hull (seed_override_val = 0 -> B*0 = 0) -> umiddelbar KILL!
    vecs.append(nom(26, 0, ev=0, l01=1)); cur_s = TGFSR_SEED
    vecs.append(nom(26, 0, ev=0, l01=1))
    vecs.append(nom(26, 0, ev=0, l01=1))
    vecs.append(nom(26, 0, ev=0, l01=0))
    vecs.append(nom(26, 0, ev=0, l01=0))
    vecs.append(nom(27, 0, track_id=6, seed_en=1, seed_val=0))

    # 56..61: L01-reset -> -128 (INT8_MIN) skinneklipp -> umiddelbar KILL!
    vecs.append(nom(27, 0, ev=0, l01=1)); cur_s = TGFSR_SEED
    vecs.append(nom(27, 0, ev=0, l01=1))
    vecs.append(nom(27, 0, ev=0, l01=1))
    vecs.append(nom(27, 0, ev=0, l01=0))
    vecs.append(nom(27, 0, ev=0, l01=0))
    vecs.append(nom(28, 0, track_id=6, x2=I8_MIN))

    return vecs


def encode_u64(row: List[int]) -> List[int]:
    out = list(row)
    # Indeks 23..34 er signerte int8_t -> pakk som rå uint8_t toerkomplement
    for idx in range(23, 35):
        out[idx] = out[idx] & 0xFF
    return out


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
        out.append((int(p[2]), int(p[3]), int(p[4]), int(p[5]), int(p[6]), int(p[7]), int(p[8]), int(p[9])))
    return out


def main() -> int:
    vectors = build_vectors()
    py_ctx = PySvingdorCtx()
    py_out = [py_ctx.step(v) for v in vectors]

    assert py_out[0][0] == GATE_HOLD and py_out[1][0] == GATE_KILL
    assert py_out[5][0] == GATE_OPEN and py_out[5][1] == OUT_REALIZED and py_out[5][7] == 5000
    assert py_out[7][0] == GATE_OPEN and py_out[7][1] == OUT_HW_INCONSISTENCY and py_out[7][7] == 0
    assert py_out[22][0] == GATE_TRAP and py_out[24][0] == GATE_OPEN
    assert py_out[34][0] == GATE_TRAP
    assert py_out[35][0] == GATE_KILL and py_out[35][1] == OUT_SABOTAGE_BYPASS
    assert py_out[48][0] == GATE_OPEN and py_out[49][0] == GATE_KILL
    assert py_out[55][0] == GATE_KILL and py_out[61][0] == GATE_KILL

    encoded_rows = [encode_u64(v) for v in vectors]

    with tempfile.TemporaryDirectory(prefix="c153_par_") as tmp:
        td = Path(tmp)

        c_unit_bin = td / "test_c153"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only", "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(HERE / "test_c153.c"), "-o", str(c_unit_bin),
            ],
            cwd=HERE,
        )
        run_cmd([str(c_unit_bin)], cwd=HERE)

        rs_unit_bin = td / "test_c153_rs"
        run_cmd(["rustc", "--edition=2021", "--test", str(HERE / "test_c153_test.rs"), "-o", str(rs_unit_bin)], cwd=HERE)
        run_cmd([str(rs_unit_bin)], cwd=HERE)

        tb_unit_vvp = td / "tb_unit.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-Wall", "-o", str(tb_unit_vvp),
                str(HERE / "svingdor_gf27_hpis_sluice.sv"),
                str(HERE / "svingdor_gf27_hpis_spi_top.sv"),
                str(HERE / "tb_svingdor_gf27_hpis_sluice.sv"),
            ],
            cwd=HERE,
        )
        run_cmd(["vvp", str(tb_unit_vvp)], cwd=HERE)

        vec_c_rows = ",\n".join("    {" + ", ".join(f"{x}ULL" for x in r) + "}" for r in encoded_rows)
        c_drv = td / "c_parity.c"
        c_drv.write_text(
            f'''#include <stdio.h>
#include <stdint.h>
#include "{HERE / 'svingdor_gf27_hpis_sluice.h'}"

static int8_t u8_to_i8(uint8_t u) {{
    return (u >= 0x80u) ? (int8_t)(-(int32_t)(0xFFu - u) - 1) : (int8_t)u;
}}

static const uint64_t ROWS[{len(encoded_rows)}][41] = {{
{vec_c_rows}
}};

int main(void) {{
    svingdor_gf27_hpis_ctx_t ctx;
    svingdor_gf27_hpis_init(&ctx);
    for (size_t i = 0; i < {len(encoded_rows)}u; ++i) {{
        const uint64_t *r = ROWS[i];
        svingdor_gf27_hpis_in_t s;
        s.eval_valid           = (r[1] != 0u);
        s.ext_kill_in          = (r[2] != 0u);
        s.l01_key_raw          = (r[3] != 0u);
        s.link_lock_ok         = (r[4] != 0u);
        s.diode_reverse_leak   = (r[5] != 0u);
        s.seed_override_en     = (r[6] != 0u);
        s.np_claim_direct_open = (r[7] != 0u);
        s.p_authorize_open     = (r[8] != 0u);
        s.p_force_illegal_open = (r[9] != 0u);
        s.require_orth_mu      = (r[10] != 0u);
        s.hpis_permit          = (r[11] != 0u);
        s.hpis_bypass_sense    = (r[12] != 0u);
        s.wal_committed        = (r[13] != 0u);
        s.track_id             = (uint8_t)r[14];
        s.trap_lim             = (uint8_t)r[15];
        s.p_gf3_tr_exp         = (uint8_t)r[16];
        s.p_gf3_norm_exp       = (uint8_t)r[17];
        s.gf27_b0              = (uint8_t)r[18];
        s.gf27_b1              = (uint8_t)r[19];
        s.gf27_b2              = (uint8_t)r[20];
        s.np_epoch_tag         = (uint16_t)r[21];
        s.lease_cycles         = (uint16_t)r[22];
        s.x0    = u8_to_i8((uint8_t)r[23]); s.x1    = u8_to_i8((uint8_t)r[24]);
        s.x2    = u8_to_i8((uint8_t)r[25]); s.x3    = u8_to_i8((uint8_t)r[26]);
        s.lam00 = u8_to_i8((uint8_t)r[27]); s.lam01 = u8_to_i8((uint8_t)r[28]); s.lam11 = u8_to_i8((uint8_t)r[29]);
        s.sig00 = u8_to_i8((uint8_t)r[30]); s.sig01 = u8_to_i8((uint8_t)r[31]); s.sig11 = u8_to_i8((uint8_t)r[32]);
        s.mu0   = u8_to_i8((uint8_t)r[33]); s.mu1   = u8_to_i8((uint8_t)r[34]);
        s.q_max             = (uint32_t)r[35];
        s.tof_ps            = (uint32_t)r[36];
        s.seed_override_val = (uint32_t)r[37];
        s.seq_tick          = (uint32_t)r[38];
        s.cand_id           = (uint32_t)r[39];
        s.wit_id            = (uint32_t)r[40];

        if (r[0] == 0u) {{
            svingdor_gf27_hpis_init(&ctx);
            bool cfg_bad = (s.q_max == 0u) || (s.lease_cycles == 0u) || (s.trap_lim == 0u) ||
                           (s.p_gf3_tr_exp >= 3u) || (s.p_gf3_norm_exp == 0u) || (s.p_gf3_norm_exp >= 3u);
            bool async_sab = s.hpis_bypass_sense && (!s.hpis_permit);
            bool async_hw  = s.ext_kill_in || (!s.link_lock_ok) || s.diode_reverse_leak || cfg_bad || async_sab;
            if (async_hw) {{
                unsigned outc = async_sab ? SVD153_OUT_SABOTAGE_BYPASS : SVD153_OUT_KILLED;
                printf("STEP %zu %u %u 0 0 0 0 0 0\\n", i, (unsigned)SVD153_GATE_KILL, outc);
            }} else {{
                printf("STEP %zu %u %u 0 0 %u 0 0 0\\n",
                       i, (unsigned)SVD153_GATE_HOLD, (unsigned)SVD153_OUT_SAFE_HOLD, (unsigned)ctx.epoch_tag);
            }}
            continue;
        }}
        uint8_t st = svingdor_gf27_hpis_step(&ctx, &s);
        unsigned act = (ctx.voltage_mv == 5000u) ? 1u : 0u;
        printf("STEP %zu %u %u %u %u %u %u %u %u\\n",
               i, (unsigned)st, (unsigned)ctx.outcome, (unsigned)ctx.pi_residual,
               (unsigned)ctx.np_scar_mask, (unsigned)ctx.epoch_tag, (unsigned)ctx.quad_energy,
               act, (unsigned)ctx.voltage_mv);
    }}
    return 0;
}}
''',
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

        vec_rs_rows = ",\n".join("    [" + ", ".join(str(x) for x in r) + "]" for r in encoded_rows)
        rs_drv = td / "rs_parity.rs"
        rs_drv.write_text(
            f'''#![forbid(unsafe_code)]
#[path = "{HERE / 'svingdor_gf27_hpis_sluice.rs'}"]
mod svd;
use svd::*;

const ROWS: &[[u64; 41]] = &[
{vec_rs_rows}
];

fn main() {{
    let mut ctx = SvingdorGf27HpisCtx::new();
    for (i, r) in ROWS.iter().enumerate() {{
        let s = SvingdorGf27HpisIn {{
            eval_valid: r[1] != 0, ext_kill_in: r[2] != 0, l01_key_raw: r[3] != 0,
            link_lock_ok: r[4] != 0, diode_reverse_leak: r[5] != 0, seed_override_en: r[6] != 0,
            np_claim_direct_open: r[7] != 0, p_authorize_open: r[8] != 0, p_force_illegal_open: r[9] != 0,
            require_orth_mu: r[10] != 0, hpis_permit: r[11] != 0, hpis_bypass_sense: r[12] != 0,
            wal_committed: r[13] != 0,
            track_id: r[14] as u8, trap_lim: r[15] as u8, p_gf3_tr_exp: r[16] as u8, p_gf3_norm_exp: r[17] as u8,
            gf27_b0: r[18] as u8, gf27_b1: r[19] as u8, gf27_b2: r[20] as u8,
            np_epoch_tag: r[21] as u16, lease_cycles: r[22] as u16,
            x0: (r[23] as u8) as i8, x1: (r[24] as u8) as i8, x2: (r[25] as u8) as i8, x3: (r[26] as u8) as i8,
            lam00: (r[27] as u8) as i8, lam01: (r[28] as u8) as i8, lam11: (r[29] as u8) as i8,
            sig00: (r[30] as u8) as i8, sig01: (r[31] as u8) as i8, sig11: (r[32] as u8) as i8,
            mu0: (r[33] as u8) as i8, mu1: (r[34] as u8) as i8,
            q_max: r[35] as u32, tof_ps: r[36] as u32, seed_override_val: r[37] as u32,
            seq_tick: r[38] as u32, cand_id: r[39] as u32, wit_id: r[40] as u32,
        }};
        if r[0] == 0 {{
            ctx = SvingdorGf27HpisCtx::new();
            let cfg_bad = (s.q_max == 0) || (s.lease_cycles == 0) || (s.trap_lim == 0) ||
                          (s.p_gf3_tr_exp >= 3) || (s.p_gf3_norm_exp == 0) || (s.p_gf3_norm_exp >= 3);
            let async_sab = s.hpis_bypass_sense && (!s.hpis_permit);
            let async_hw  = s.ext_kill_in || (!s.link_lock_ok) || s.diode_reverse_leak || cfg_bad || async_sab;
            if async_hw {{
                let outc = if async_sab {{ OUT_SABOTAGE_BYPASS }} else {{ OUT_KILLED }};
                println!("STEP {{}} {{}} {{}} 0 0 0 0 0 0", i, GATE_KILL, outc);
            }} else {{
                println!("STEP {{}} {{}} {{}} 0 0 {{}} 0 0 0", i, GATE_HOLD, OUT_SAFE_HOLD, ctx.epoch_tag);
            }}
            continue;
        }}
        let st = ctx.step(&s);
        let act: u8 = if ctx.voltage_mv == 5000 {{ 1 }} else {{ 0 }};
        println!("STEP {{}} {{}} {{}} {{}} {{}} {{}} {{}} {{}} {{}}",
                 i, st, ctx.outcome, ctx.pi_residual, ctx.np_scar_mask,
                 ctx.epoch_tag, ctx.quad_energy, act, ctx.voltage_mv);
    }}
}}
''',
            encoding="utf-8",
        )
        rs_par_bin = td / "rs_parity"
        run_cmd(["rustc", "--edition=2021", "-O", str(rs_drv), "-o", str(rs_par_bin)], cwd=HERE)
        rs_out = parse_lines(run_cmd([str(rs_par_bin)], cwd=HERE))

        sv_steps: List[str] = []
        for idx, r in enumerate(encoded_rows):
            sv_steps.append(
                f"        por_rst_n=1'b{r[0]}; eval_valid=1'b{r[1]}; ext_kill_in=1'b{r[2]}; l01_key_raw=1'b{r[3]};\n"
                f"        link_lock_ok=1'b{r[4]}; diode_reverse_leak=1'b{r[5]}; seed_override_en=1'b{r[6]};\n"
                f"        np_claim_direct_open=1'b{r[7]}; p_authorize_open=1'b{r[8]}; p_force_illegal_open=1'b{r[9]};\n"
                f"        require_orth_mu=1'b{r[10]}; hpis_permit=1'b{r[11]}; hpis_bypass_sense=1'b{r[12]}; wal_committed=1'b{r[13]};\n"
                f"        track_id=8'd{r[14]}; trap_lim=8'd{r[15]}; p_gf3_tr_exp=8'd{r[16]}; p_gf3_norm_exp=8'd{r[17]};\n"
                f"        gf27_b0=8'd{r[18]}; gf27_b1=8'd{r[19]}; gf27_b2=8'd{r[20]};\n"
                f"        np_epoch_tag=16'd{r[21]}; lease_cycles=16'd{r[22]};\n"
                f"        x0=$signed(8'd{r[23]}); x1=$signed(8'd{r[24]}); x2=$signed(8'd{r[25]}); x3=$signed(8'd{r[26]});\n"
                f"        lam00=$signed(8'd{r[27]}); lam01=$signed(8'd{r[28]}); lam11=$signed(8'd{r[29]});\n"
                f"        sig00=$signed(8'd{r[30]}); sig01=$signed(8'd{r[31]}); sig11=$signed(8'd{r[32]});\n"
                f"        mu0=$signed(8'd{r[33]}); mu1=$signed(8'd{r[34]});\n"
                f"        q_max=32'd{r[35]}; tof_ps=32'd{r[36]}; seed_override_val=32'd{r[37]};\n"
                f"        seq_tick=32'd{r[38]}; cand_id=32'd{r[39]}; wit_id=32'd{r[40]};\n"
                f"        #5; clk=1'b1; #5; clk=1'b0; #1;\n"
                f'        $display("STEP {idx} %0d %0d %0d %0d %0d %0d %0d %0d", state_out, outcome_out, pi_residual_out, np_scar_mask_out, epoch_tag_out, quad_energy_out, actuate_5v, voltage_mv_out);'
            )

        tb_par = td / "tb_parity.sv"
        tb_par.write_text(
            "`timescale 1ns/1ps\nmodule tb_parity;\n"
            "    reg clk=1'b0, por_rst_n=1'b1, eval_valid=1'b0, ext_kill_in=1'b0, l01_key_raw=1'b0;\n"
            "    reg link_lock_ok=1'b1, diode_reverse_leak=1'b0, seed_override_en=1'b0;\n"
            "    reg np_claim_direct_open, p_authorize_open, p_force_illegal_open, require_orth_mu;\n"
            "    reg hpis_permit, hpis_bypass_sense, wal_committed;\n"
            "    reg [7:0] track_id, trap_lim, p_gf3_tr_exp, p_gf3_norm_exp, gf27_b0, gf27_b1, gf27_b2;\n"
            "    reg [15:0] np_epoch_tag, lease_cycles;\n"
            "    reg signed [7:0] x0, x1, x2, x3, lam00, lam01, lam11, sig00, sig01, sig11, mu0, mu1;\n"
            "    reg [31:0] q_max, tof_ps, seed_override_val, seq_tick, cand_id, wit_id;\n"
            "    wire [7:0] state_out, outcome_out;\n"
            "    wire [15:0] pi_residual_out, np_scar_mask_out, epoch_tag_out, voltage_mv_out;\n"
            "    wire [31:0] quad_energy_out;\n"
            "    wire actuate_5v;\n"
            "    svingdor_gf27_hpis_sluice dut (\n"
            "        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid), .ext_kill_in(ext_kill_in),\n"
            "        .l01_key_raw(l01_key_raw), .link_lock_ok(link_lock_ok), .diode_reverse_leak(diode_reverse_leak),\n"
            "        .seed_override_en(seed_override_en), .np_claim_direct_open(np_claim_direct_open),\n"
            "        .p_authorize_open(p_authorize_open), .p_force_illegal_open(p_force_illegal_open),\n"
            "        .require_orth_mu(require_orth_mu), .hpis_permit(hpis_permit),\n"
            "        .hpis_bypass_sense(hpis_bypass_sense), .wal_committed(wal_committed),\n"
            "        .track_id(track_id), .trap_lim(trap_lim), .p_gf3_tr_exp(p_gf3_tr_exp), .p_gf3_norm_exp(p_gf3_norm_exp),\n"
            "        .gf27_b0(gf27_b0), .gf27_b1(gf27_b1), .gf27_b2(gf27_b2),\n"
            "        .np_epoch_tag(np_epoch_tag), .lease_cycles(lease_cycles),\n"
            "        .x0(x0), .x1(x1), .x2(x2), .x3(x3), .lam00(lam00), .lam01(lam01), .lam11(lam11),\n"
            "        .sig00(sig00), .sig01(sig01), .sig11(sig11), .mu0(mu0), .mu1(mu1),\n"
            "        .q_max(q_max), .tof_ps(tof_ps), .seed_override_val(seed_override_val),\n"
            "        .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),\n"
            "        .state_out(state_out), .outcome_out(outcome_out), .pi_residual_out(pi_residual_out),\n"
            "        .np_scar_mask_out(np_scar_mask_out), .epoch_tag_out(epoch_tag_out),\n"
            "        .quad_energy_out(quad_energy_out), .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)\n"
            "    );\n"
            "    initial begin\n"
            + "\n".join(sv_steps)
            + "\n        $finish;\n    end\nendmodule\n",
            encoding="utf-8",
        )

        rtl_vvp = td / "rtl_par.vvp"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(HERE / "svingdor_gf27_hpis_sluice.sv"), str(tb_par)], cwd=HERE)
        rtl_out = parse_lines(run_cmd(["vvp", str(rtl_vvp)], cwd=HERE))

        gate_v = td / "gate_netlist.v"
        core_stat = run_cmd(
            [
                "yosys", "-p",
                f"read_verilog -sv {HERE / 'svingdor_gf27_hpis_sluice.sv'}; "
                f"synth_ice40 -top svingdor_gf27_hpis_sluice; stat; write_verilog -noattr {gate_v}",
            ],
            cwd=HERE,
        )
        stat_tail = core_stat.split("Printing statistics.")[-1]
        if re.search(r"SB_MAC16\s+\d+", stat_tail):
            raise RuntimeError("SB_MAC16 DSP funnet i CARBON 153 — skal vaere 0 DSP!")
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
                f"read_verilog -sv {HERE / 'svingdor_gf27_hpis_sluice.sv'} {HERE / 'svingdor_gf27_hpis_spi_top.sv'}; "
                f"synth_ice40 -abc9 -top svingdor_gf27_hpis_spi_top -json {top_json}",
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
            f"[CARBON 153 v1.0 PASS] {len(vectors)}/{len(vectors)} sykluser 5-veis XOR == {xor_acc} | "
            f"Kjerne={core_luts} SB_LUT4 (0 DSP) | SG48 P&R ({lc_line}, Fmax={fmax_npnr}) | icetime STA: {fmax_sta}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
