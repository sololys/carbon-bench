#!/usr/bin/env python3
# -*- coding: utf-8 -*-
'''CARBON 154 v1.0 — 5-veis bit-eksakt paritets- og synteseverifikator (0 flyttall, 0 DSP, XOR == 0).'''
from __future__ import annotations

import ast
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

RES_MIRABILITE_COLD = 0x0001
RES_PRECIPITATION = 0x0002
RES_GIBBS_DUHEM = 0x0004
RES_MXENE_WINDOW = 0x0008
RES_DC_SHIELD_BLUFF = 0x0010
RES_N2_SALTED_OUT = 0x0020
RES_GDE_FLOOD_BLOW = 0x0040
RES_NH3_VOLATILE = 0x0080

S_Q10 = [1024, 941, 864, 794, 730, 670, 616, 566, 520, 478, 439, 403, 371, 340, 313, 287, 264, 243, 223, 205, 188, 173, 159, 146, 134, 123, 113, 104, 96, 88, 81, 74, 68, 63, 57, 53]

OutTuple = Tuple[int, int, int, int, int, int, int, int, int]


def salting_q10(m_deci: int) -> int:
    return S_Q10[m_deci] if 0 <= m_deci <= 35 else 53


def na2so4_msat_mmol(temp_mk: int) -> int:
    if temp_mk < 278_150:
        return 330
    if temp_mk < 283_150:
        return 450
    if temp_mk < 288_150:
        return 640
    if temp_mk < 293_150:
        return 925
    if temp_mk < 298_150:
        return 1370
    if temp_mk < 303_150:
        return 1970
    if temp_mk < 305_530:
        return 2870
    if temp_mk <= 313_150:
        return 3400
    return 3180


class PyDdbGdMxeneCtx:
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
        self.gd_residual = 0
        self.n2_scaled_lhs = 0
        self.m_sat_mmol = 0
        self.chem_scar_mask = 0
        self.pi_residual = 0
        self.lease_rem = 0
        self.voltage_mv = 0
        self.fail_streak = 0
        self.state = GATE_HOLD
        self.outcome = OUT_SAFE_HOLD

    def _kill_now(self) -> OutTuple:
        self.kill_latched = True
        self.lease_rem = 0
        self.gd_residual = 0
        self.n2_scaled_lhs = 0
        self.m_sat_mmol = 0
        self.pi_residual = 0
        self.voltage_mv = 0
        self.state = GATE_KILL
        self.outcome = OUT_KILLED
        return (GATE_KILL, OUT_KILLED, 0, self.chem_scar_mask, 0, 0, 0, 0, 0)

    def step(self, row: List[int]) -> OutTuple:
        (
            por, ev, ek, l01, anaer, gde_ok, scrub_ok, dc_claim, zfc_ok,
            direct_open, auth_open, force_open, hpis_perm, wal_ok,
            chan_id, trap_lim, ma, mb, msalt, f_ppm, gde_dp,
            na2so4_mm, phia, phib, gd_tol, p_n2, c_n2_min, ph_c, lease,
            lga, lgb, mx_mv, temp_mk, tick, cid, wid,
        ) = row

        salt_lo = ((msalt << 6) + (msalt << 5) + (msalt << 2))
        salt_hi = salt_lo + 100
        cfg_bad = (
            (trap_lim == 0)
            or (lease == 0)
            or (gd_tol == 0)
            or (c_n2_min == 0)
            or (na2so4_mm == 0)
            or (na2so4_mm > 5000)
            or (ma == 0) or (ma > 35)
            or (mb == 0) or (mb > 35)
            or (ma >= mb)
            or (msalt > 35)
            or (na2so4_mm < salt_lo)
            or (na2so4_mm >= salt_hi)
        )
        env_hard_kill = (
            (temp_mk <= 272_150)
            or (temp_mk > 333_150)
            or (p_n2 == 0) or (p_n2 > 300)
            or (ph_c < 200) or (ph_c > 1200)
            or (f_ppm > 5)
            or (mx_mv < -1100) or (mx_mv > 450)
            or (phia < 400) or (phia > 1500)
            or (phib < 400) or (phib > 1500)
            or (lga < -3000) or (lga > 500)
            or (lgb < -3000) or (lgb > 500)
        )
        async_hw = (ek != 0) or (anaer == 0) or cfg_bad or env_hard_kill

        if por == 0:
            self.reset()
            if async_hw:
                return (GATE_KILL, OUT_KILLED, 0, 0, 0, 0, 0, 0, 0)
            return (GATE_HOLD, OUT_SAFE_HOLD, 0, 0, 0, 0, 0, 0, 0)

        l01_rising = self.l01_s1 and (not self.l01_prev)
        self.l01_prev = self.l01_s1
        self.l01_s1 = self.l01_s0
        self.l01_s0 = l01 != 0

        if async_hw:
            return self._kill_now()

        m_sat = na2so4_msat_mmol(temp_mk)
        sq10 = salting_q10(msalt)
        gd_lhs = 2 * (mb * (phib - 1000) - ma * (phia - 1000))
        gd_rhs = (ma + mb) * (lgb - lga)
        gd_abs = abs(gd_lhs - gd_rhs)

        n2_lhs = (p_n2 * sq10) << 5
        n2_rhs = (c_n2_min << 12) + (c_n2_min << 10)
        gde_p_ok = 5 <= gde_dp <= 25
        gde_rescue = (gde_ok != 0) and gde_p_ok and (p_n2 >= 100)
        n2_starved = (n2_lhs < n2_rhs) and (not gde_rescue)

        pi_comb = (
            (RES_MIRABILITE_COLD if temp_mk < 278_150 else 0)
            | (RES_PRECIPITATION if na2so4_mm > m_sat else 0)
            | (RES_GIBBS_DUHEM if gd_abs > gd_tol else 0)
            | (RES_MXENE_WINDOW if (mx_mv < -900 or mx_mv > 200) else 0)
            | (RES_DC_SHIELD_BLUFF if (dc_claim != 0 and zfc_ok == 0) else 0)
            | (RES_N2_SALTED_OUT if n2_starved else 0)
            | (RES_GDE_FLOOD_BLOW if (gde_ok != 0 and not gde_p_ok) else 0)
            | (RES_NH3_VOLATILE if (scrub_ok == 0 or ph_c > 900 or ph_c < 550) else 0)
        )

        chan_bit = 1 << (chan_id & 0x0F)
        wit_ok = (wal_ok != 0) and (cid != 0) and (wid != 0) and (wid != cid)
        illegal_open = (ev != 0) and (force_open != 0) and (
            (pi_comb != 0) or (wal_ok == 0) or ((self.chem_scar_mask & chan_bit) != 0)
        )
        if illegal_open:
            return self._kill_now()

        if l01_rising:
            self.kill_latched = False
            self.p_trap_latched = False
            self.boot_verified = False
            self.gd_residual = 0
            self.n2_scaled_lhs = 0
            self.m_sat_mmol = 0
            self.pi_residual = 0
            self.lease_rem = 0
            self.voltage_mv = 0
            self.fail_streak = 0
            self.state = GATE_HOLD
            self.outcome = OUT_SAFE_HOLD
            return (GATE_HOLD, OUT_SAFE_HOLD, 0, self.chem_scar_mask, 0, 0, 0, 0, 0)

        if self.kill_latched:
            return self._kill_now()

        if ev == 0:
            self.gd_residual = 0
            self.n2_scaled_lhs = 0
            self.m_sat_mmol = 0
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
            return (self.state, self.outcome, 0, self.chem_scar_mask, 0, 0, 0, act, self.voltage_mv)

        tick_replay = self.tick_seeded and (tick <= self.last_tick)
        if self.p_trap_latched or tick_replay:
            self.p_trap_latched = True
            self.lease_rem = 0
            self.gd_residual = 0
            self.n2_scaled_lhs = 0
            self.m_sat_mmol = 0
            self.pi_residual = 0
            self.voltage_mv = 0
            self.state = GATE_TRAP
            self.outcome = OUT_SHADOW_TRAP
            return (GATE_TRAP, OUT_SHADOW_TRAP, 0, self.chem_scar_mask, 0, 0, 0, 0, 0)

        self.last_tick = tick
        self.tick_seeded = True

        if (self.chem_scar_mask & chan_bit) != 0:
            self.lease_rem = 0
            self.gd_residual = gd_abs
            self.n2_scaled_lhs = n2_lhs
            self.m_sat_mmol = m_sat
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            self.state = GATE_TRAP
            self.outcome = OUT_SHADOW_TRAP
            return (GATE_TRAP, OUT_SHADOW_TRAP, pi_comb, self.chem_scar_mask, m_sat, gd_abs, n2_lhs, 0, 0)

        next_fail = self.fail_streak + 1 if self.fail_streak < 255 else 255
        if (direct_open != 0) or ((pi_comb != 0) and (next_fail >= trap_lim)):
            self.chem_scar_mask |= chan_bit
            self.fail_streak = 0
            self.lease_rem = 0
            self.gd_residual = gd_abs
            self.n2_scaled_lhs = n2_lhs
            self.m_sat_mmol = m_sat
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            self.state = GATE_TRAP
            self.outcome = OUT_SHADOW_TRAP
            return (GATE_TRAP, OUT_SHADOW_TRAP, pi_comb, self.chem_scar_mask, m_sat, gd_abs, n2_lhs, 0, 0)

        if pi_comb != 0:
            self.fail_streak = next_fail
            self.lease_rem = 0
            self.gd_residual = gd_abs
            self.n2_scaled_lhs = n2_lhs
            self.m_sat_mmol = m_sat
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            self.state = GATE_HOLD
            self.outcome = OUT_SAFE_HOLD
            return (GATE_HOLD, OUT_SAFE_HOLD, pi_comb, self.chem_scar_mask, m_sat, gd_abs, n2_lhs, 0, 0)

        self.fail_streak = 0
        if (not self.boot_verified) or (auth_open == 0) or (not wit_ok):
            self.boot_verified = True
            self.lease_rem = 0
            self.gd_residual = gd_abs
            self.n2_scaled_lhs = n2_lhs
            self.m_sat_mmol = m_sat
            self.pi_residual = 0
            self.voltage_mv = 0
            self.state = GATE_HOLD
            self.outcome = OUT_SAFE_HOLD
            return (GATE_HOLD, OUT_SAFE_HOLD, 0, self.chem_scar_mask, m_sat, gd_abs, n2_lhs, 0, 0)

        self.gd_residual = gd_abs
        self.n2_scaled_lhs = n2_lhs
        self.m_sat_mmol = m_sat
        self.pi_residual = 0
        self.state = GATE_OPEN
        if hpis_perm != 0:
            self.lease_rem = lease
            self.voltage_mv = 5000
            self.outcome = OUT_REALIZED
            return (GATE_OPEN, OUT_REALIZED, 0, self.chem_scar_mask, m_sat, gd_abs, n2_lhs, 1, 5000)
        self.lease_rem = 0
        self.voltage_mv = 0
        self.outcome = OUT_HW_INCONSISTENCY
        return (GATE_OPEN, OUT_HW_INCONSISTENCY, 0, self.chem_scar_mask, m_sat, gd_abs, n2_lhs, 0, 0)


def build_vectors() -> List[List[int]]:
    vecs: List[List[int]] = []

    def nom(tick: int, auth_open: int = 0, **kw: int) -> List[int]:
        d = {
            "por": 1, "ev": 1, "ek": 0, "l01": 0, "anaer": 1, "gde_ok": 0, "scrub_ok": 1,
            "dc_claim": 0, "zfc_ok": 0, "direct_open": 0, "auth_open": auth_open, "force_open": 0,
            "hpis_perm": 1, "wal_ok": 1,
            "chan_id": 2, "trap_lim": 2, "ma": 1, "mb": 2, "msalt": 1, "f_ppm": 0, "gde_dp": 15,
            "na2so4_mm": 150, "phia": 793, "phib": 753, "gd_tol": 80, "p_n2": 200, "c_n2_min": 800,
            "ph_c": 700, "lease": 3,
            "lga": -807, "lgb": -981, "mx_mv": -300,
            "temp_mk": 298_150, "tick": tick, "cid": 31, "wid": 909,
        }
        d.update(kw)
        return [
            d["por"], d["ev"], d["ek"], d["l01"], d["anaer"], d["gde_ok"], d["scrub_ok"],
            d["dc_claim"], d["zfc_ok"], d["direct_open"], d["auth_open"], d["force_open"],
            d["hpis_perm"], d["wal_ok"],
            d["chan_id"], d["trap_lim"], d["ma"], d["mb"], d["msalt"], d["f_ppm"], d["gde_dp"],
            d["na2so4_mm"], d["phia"], d["phib"], d["gd_tol"], d["p_n2"], d["c_n2_min"],
            d["ph_c"], d["lease"],
            d["lga"], d["lgb"], d["mx_mv"],
            d["temp_mk"], d["tick"], d["cid"], d["wid"],
        ]

    # 0..2: Kald POR hviler i HOLD, KILL under ek=1
    vecs.append(nom(1, por=0))
    vecs.append(nom(1, por=0, ek=1))
    vecs.append(nom(1, por=0))

    # 3: Oppstartskalibrering i HOLD (GD=52, m_sat=1970)
    vecs.append(nom(1, 0))
    # 4: Enveis-lov: alt grønt men auth_open=0 -> forblir i HOLD (0 mV)
    vecs.append(nom(2, 0))
    # 5: Alle 5 kjemiske/termofysiske låser grønne + auth_open=1 + hpis=1 -> REALIZED OPEN (5000 mV)!
    vecs.append(nom(3, 1))

    # 6..7: Idle lease nedtelling + hpis_perm=0 kutter momentant til 0 mV (HW_INCONSISTENCY)
    vecs.append(nom(3, 0, ev=0))
    vecs.append(nom(3, 0, ev=0, hpis_perm=0))

    # 8..11: Andre gyldige Pitzer-par (0.5 -> 0.6 m: phi 690->676, ln_gam -1278->-1346, GD=40) + GDE-redning ved 1.0 m Na2SO4!
    vecs.append(nom(4, 1, hpis_perm=0, ma=5, mb=6, msalt=10, na2so4_mm=1020, phia=690, phib=676, lga=-1278, lgb=-1346, gde_ok=1))
    vecs.append(nom(5, 1, lease=2, ma=5, mb=6, msalt=10, na2so4_mm=1020, phia=690, phib=676, lga=-1278, lgb=-1346, gde_ok=1))
    vecs.append(nom(5, 0, ev=0))
    vecs.append(nom(5, 0, ev=0))

    # 12..20: Individuelle DDB / MXene / N2 / NH3 søm-rester (trap_lim=9 -> HOLD):
    #   12: Glaubersalt kaldt forvarsel (+3,000 C = 276 150 mK) -> RES_MIRABILITE_COLD (0x0001)
    vecs.append(nom(6, 0, trap_lim=9, temp_mk=276_150))
    #   13: Peritektisk topp ved +33,000 C (306 150 mK, 3350 <= 3400 mmol/kg) + GDE -> OPEN!
    vecs.append(nom(7, 1, trap_lim=9, temp_mk=306_150, na2so4_mm=3350, msalt=33, gde_ok=1))
    #   14: Retrograd thenarditt-felling ved +50,000 C (323 150 mK, 3350 > 3180 mmol/kg) -> RES_PRECIPITATION (0x0002)!
    vecs.append(nom(8, 0, trap_lim=9, temp_mk=323_150, na2so4_mm=3350, msalt=33, gde_ok=1))
    #   15: Forfalsket Gibbs-Duhem par (phi_b=950 ved uendret ln_gam_b=-981 -> GD=736 > 80) -> RES_GIBBS_DUHEM (0x0004)!
    vecs.append(nom(9, 0, trap_lim=9, phib=950))
    #   16: MXene nær anodisk TiO2-terskel (+300 mV > +200 mV) -> RES_MXENE_WINDOW (0x0008)!
    vecs.append(nom(10, 0, trap_lim=9, mx_mv=300))
    #   17: Falskt krav om 0 Hz DC magnetisk skjerming kun med MXene-film (zfc_ok=0) -> RES_DC_SHIELD_BLUFF (0x0010)!
    vecs.append(nom(11, 0, trap_lim=9, dc_claim=1, zfc_ok=0))
    #   18: Ekte mu-metall / ZFC indre foring (dc_claim=1, zfc_ok=1) -> OPEN!
    vecs.append(nom(12, 1, trap_lim=9, dc_claim=1, zfc_ok=1))
    #   19: Weisenberger-Schumpe N2-utsalting ved 1.0 m Na2SO4 uten GDE-menisk -> RES_N2_SALTED_OUT (0x0020)!
    vecs.append(nom(13, 0, trap_lim=9, msalt=10, na2so4_mm=1020, gde_ok=0))
    #   20: GDE-oversvømmelse (gde_dp = 2 kPa < 5 kPa) -> RES_GDE_FLOOD_BLOW (0x0040)!
    vecs.append(nom(14, 0, trap_lim=9, gde_ok=1, gde_dp=2))
    #   21: Alkalisk NH3-gassflukt over P-POD-taket (pH 9.40 > 9.00) -> RES_NH3_VOLATILE (0x0080)!
    vecs.append(nom(15, 0, trap_lim=9, ph_c=940))

    # 22..25: Monotont chem_scar_mask på kanal 5 (aldri TRAP -> HOLD nedgradering), mens kanal 6 åpner REALIZED!
    vecs.append(nom(16, 0, chan_id=5, direct_open=1))
    vecs.append(nom(17, 0, chan_id=5, phib=950))
    vecs.append(nom(18, 0, chan_id=5))
    vecs.append(nom(19, 1, chan_id=6))

    # 26..27: Gjentatte pi != 0 på kanal 7 (>= trap_lim=2) -> HOLD så TRAP
    vecs.append(nom(20, 0, chan_id=7, trap_lim=2, phib=950))
    vecs.append(nom(21, 0, chan_id=7, trap_lim=2, phib=950))

    # 28..29: Sekvensteller-replay (tick=21 <= 21) -> global p_trap_latched (TRAP)
    vecs.append(nom(21, 0, chan_id=6))
    vecs.append(nom(21, 0, ev=0))

    # 30..34: L01 2-FF stigende flanke renser p_trap_latched til kald HOLD, men bevarer chem_scar_mask (kanal 5 og 7)!
    vecs.append(nom(21, 0, ev=0, l01=1))
    vecs.append(nom(21, 0, ev=0, l01=1))
    vecs.append(nom(21, 0, ev=0, l01=1))
    vecs.append(nom(21, 0, ev=0, l01=0))
    vecs.append(nom(21, 0, ev=0, l01=0))

    # 35: Bekreft at brent kanal 5 fortsatt er i TRAP etter L01-reset!
    vecs.append(nom(22, 0, chan_id=5))

    # 36: MXene anodisk TiO2-kollaps (+480 mV > +450 mV) -> umiddelbar KILL (0x00)!
    vecs.append(nom(23, 0, chan_id=6, mx_mv=480))
    # 37: Klebrig KILL selv når mx_mv er tilbake i [-300 mV]!
    vecs.append(nom(24, 0, chan_id=6))

    # 38..42: Trip-free L01 mens anaer=0 (O2-lekkasje!) -> forblir i KILL!
    vecs.append(nom(24, 0, ev=0, l01=1, anaer=0))
    vecs.append(nom(24, 0, ev=0, l01=1, anaer=0))
    vecs.append(nom(24, 0, ev=0, l01=1, anaer=0))
    vecs.append(nom(24, 0, ev=0, l01=0, anaer=1))
    vecs.append(nom(24, 0, ev=0, l01=0, anaer=1))

    # 43..47: Ren L01-puls -> tilbake i kald HOLD (boot_verified=0)
    vecs.append(nom(24, 0, ev=0, l01=1))
    vecs.append(nom(24, 0, ev=0, l01=1))
    vecs.append(nom(24, 0, ev=0, l01=1))
    vecs.append(nom(24, 0, ev=0, l01=0))
    vecs.append(nom(24, 0, ev=0, l01=0))

    # 48..49: Kalibrering i HOLD -> deretter REALIZED OPEN på kanal 6!
    vecs.append(nom(25, 0, chan_id=6))
    vecs.append(nom(26, 1, chan_id=6))

    # 50: Eutektisk frysekutt (temp_mk = 271 950 mK = -1,200 C) -> umiddelbar KILL!
    vecs.append(nom(27, 0, chan_id=6, temp_mk=271_950))

    # 51..56: L01-reset -> Sub-3-bar reaktorbrudd (p_n2 = 305 kPa > 300 kPa) -> umiddelbar KILL!
    vecs.append(nom(27, 0, ev=0, l01=1))
    vecs.append(nom(27, 0, ev=0, l01=1))
    vecs.append(nom(27, 0, ev=0, l01=1))
    vecs.append(nom(27, 0, ev=0, l01=0))
    vecs.append(nom(27, 0, ev=0, l01=0))
    vecs.append(nom(28, 0, chan_id=6, p_n2=305))

    # 57..63: L01-reset -> HF / HSO4- syrebrudd (ph_c = 185 < 200) og forfalsket m_salt_deci -> KILL!
    vecs.append(nom(28, 0, ev=0, l01=1))
    vecs.append(nom(28, 0, ev=0, l01=1))
    vecs.append(nom(28, 0, ev=0, l01=1))
    vecs.append(nom(28, 0, ev=0, l01=0))
    vecs.append(nom(28, 0, ev=0, l01=0))
    vecs.append(nom(29, 0, chan_id=6, ph_c=185))
    vecs.append(nom(30, 0, chan_id=6, msalt=0, na2so4_mm=1020))

    return vecs


def encode_u64(row: List[int]) -> List[int]:
    out = list(row)
    for idx in (29, 30, 31):
        out[idx] = out[idx] & 0xFFFF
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
        s = line.strip()
        if not s.startswith("STEP "):
            continue
        p = s.split()
        out.append((int(p[2]), int(p[3]), int(p[4]), int(p[5]), int(p[6]), int(p[7]), int(p[8]), int(p[9]), int(p[10])))
    return out


def main() -> int:
    # AST 0-flyttallssjekk på selve verifikatoren
    tree = ast.parse(Path(__file__).read_text(encoding="utf-8"))
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant):
            assert not isinstance(node.value, complex)
            assert type(node.value).__name__ in ("int", "str", "bool", "NoneType")

    vectors = build_vectors()
    assert len(vectors) == 64
    py_ctx = PyDdbGdMxeneCtx()
    py_out = [py_ctx.step(v) for v in vectors]

    assert py_out[0][0] == GATE_HOLD and py_out[1][0] == GATE_KILL
    assert py_out[5][0] == GATE_OPEN and py_out[5][1] == OUT_REALIZED and py_out[5][5] == 52 and py_out[5][8] == 5000
    assert py_out[7][0] == GATE_OPEN and py_out[7][1] == OUT_HW_INCONSISTENCY and py_out[7][8] == 0
    assert py_out[13][0] == GATE_OPEN and py_out[14][0] == GATE_HOLD
    assert py_out[15][5] == 736
    assert py_out[23][0] == GATE_TRAP and py_out[25][0] == GATE_OPEN
    assert py_out[35][0] == GATE_TRAP
    assert py_out[36][0] == GATE_KILL and py_out[49][0] == GATE_OPEN
    assert py_out[50][0] == GATE_KILL and py_out[56][0] == GATE_KILL and py_out[62][0] == GATE_KILL

    encoded_rows = [encode_u64(v) for v in vectors]

    with tempfile.TemporaryDirectory(prefix="c154_par_") as tmp:
        td = Path(tmp)

        c_unit_bin = td / "test_c154"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only", "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(HERE / "test_c154.c"), "-o", str(c_unit_bin),
            ],
            cwd=HERE,
        )
        run_cmd([str(c_unit_bin)], cwd=HERE)

        c_nosan_bin = td / "test_c154_nosan"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only", str(HERE / "test_c154.c"), "-o", str(c_nosan_bin),
            ],
            cwd=HERE,
        )
        disasm = run_cmd(["objdump", "-d", str(c_nosan_bin)], cwd=HERE)
        for reg_tok in ("%xmm", "%ymm", "%zmm", "%st("):
            assert reg_tok not in disasm, f"SSE/FPU token funnet: {reg_tok}"

        rs_unit_bin = td / "test_c154_rs"
        run_cmd(["rustc", "--edition=2021", "--test", "-D", "warnings", str(HERE / "test_c154_test.rs"), "-o", str(rs_unit_bin)], cwd=HERE)
        run_cmd([str(rs_unit_bin)], cwd=HERE)

        tb_unit_vvp = td / "tb_unit.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-Wall", "-o", str(tb_unit_vvp),
                str(HERE / "ddb_gibbs_duhem_mxene_sluice.sv"),
                str(HERE / "ddb_gibbs_duhem_mxene_spi_top.sv"),
                str(HERE / "tb_ddb_gibbs_duhem_mxene_sluice.sv"),
            ],
            cwd=HERE,
        )
        run_cmd(["vvp", str(tb_unit_vvp)], cwd=HERE)

        vec_c_rows = ",\n".join("    {" + ", ".join(f"{x}ULL" for x in r) + "}" for r in encoded_rows)
        c_drv = td / "c_parity.c"
        c_drv.write_text(
            f'''#include <stdio.h>
#include <stdint.h>
#include "{HERE / 'ddb_gibbs_duhem_mxene_sluice.h'}"

static int16_t u16_to_i16(uint16_t u) {{
    return (u >= 0x8000u) ? (int16_t)(-(int32_t)(0xFFFFu - u) - 1) : (int16_t)u;
}}

static const uint64_t ROWS[{len(encoded_rows)}][36] = {{
{vec_c_rows}
}};

int main(void) {{
    ddb_gd_mxene_ctx_t ctx;
    ddb_gd_mxene_init(&ctx);
    for (size_t i = 0; i < {len(encoded_rows)}u; ++i) {{
        const uint64_t *r = ROWS[i];
        ddb_gd_mxene_in_t s;
        s.eval_valid               = (r[1] != 0u);
        s.ext_kill_in              = (r[2] != 0u);
        s.l01_key_raw              = (r[3] != 0u);
        s.anaerobic_ok             = (r[4] != 0u);
        s.gde_meniscus_ok          = (r[5] != 0u);
        s.nh3_scrubber_ok          = (r[6] != 0u);
        s.claim_dc_mag_shield      = (r[7] != 0u);
        s.has_mumetal_or_zfc_liner = (r[8] != 0u);
        s.claim_direct_open        = (r[9] != 0u);
        s.authorize_open           = (r[10] != 0u);
        s.force_illegal_open       = (r[11] != 0u);
        s.hpis_permit              = (r[12] != 0u);
        s.wal_committed            = (r[13] != 0u);
        s.channel_id               = (uint8_t)r[14];
        s.trap_lim                 = (uint8_t)r[15];
        s.m_a_deci                 = (uint8_t)r[16];
        s.m_b_deci                 = (uint8_t)r[17];
        s.m_salt_deci              = (uint8_t)r[18];
        s.free_fluoride_ppm        = (uint8_t)r[19];
        s.gde_overpressure_kpa     = (uint8_t)r[20];
        s.na2so4_mmol_kg           = (uint16_t)r[21];
        s.phi_a_pm                 = (uint16_t)r[22];
        s.phi_b_pm                 = (uint16_t)r[23];
        s.gd_tol                   = (uint16_t)r[24];
        s.p_n2_kpa                 = (uint16_t)r[25];
        s.c_n2_min_umol            = (uint16_t)r[26];
        s.ph_centi                 = (uint16_t)r[27];
        s.lease_cycles             = (uint16_t)r[28];
        s.ln_gam_a_milli           = u16_to_i16((uint16_t)r[29]);
        s.ln_gam_b_milli           = u16_to_i16((uint16_t)r[30]);
        s.mxene_pot_mv_agcl        = u16_to_i16((uint16_t)r[31]);
        s.temp_mk                  = (uint32_t)r[32];
        s.seq_tick                 = (uint32_t)r[33];
        s.cand_id                  = (uint32_t)r[34];
        s.wit_id                   = (uint32_t)r[35];

        if (r[0] == 0u) {{
            ddb_gd_mxene_ctx_t tmp;
            ddb_gd_mxene_init(&tmp);
            uint8_t chk = ddb_gd_mxene_step(&tmp, &s);
            ddb_gd_mxene_init(&ctx);
            if (chk == DDB154_GATE_KILL) {{
                printf("STEP %zu %u %u 0 0 0 0 0 0 0\\n", i, (unsigned)DDB154_GATE_KILL, (unsigned)DDB154_OUT_KILLED);
            }} else {{
                printf("STEP %zu %u %u 0 0 0 0 0 0 0\\n", i, (unsigned)DDB154_GATE_HOLD, (unsigned)DDB154_OUT_SAFE_HOLD);
            }}
            continue;
        }}
        uint8_t st = ddb_gd_mxene_step(&ctx, &s);
        unsigned act = (ctx.voltage_mv == 5000u) ? 1u : 0u;
        printf("STEP %zu %u %u %u %u %u %u %u %u %u\\n",
               i, (unsigned)st, (unsigned)ctx.outcome, (unsigned)ctx.pi_residual,
               (unsigned)ctx.chem_scar_mask, (unsigned)ctx.m_sat_mmol,
               (unsigned)ctx.gd_residual, (unsigned)ctx.n2_scaled_lhs,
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

        rs_rlib = td / "libddb.rlib"
        run_cmd(
            [
                "rustc", "--edition=2021", "--crate-type=rlib", "-O", "-D", "warnings",
                str(HERE / "ddb_gibbs_duhem_mxene_sluice.rs"), "-o", str(rs_rlib),
            ],
            cwd=HERE,
        )

        vec_rs_rows = ",\n".join("    [" + ", ".join(str(x) for x in r) + "]" for r in encoded_rows)
        rs_drv = td / "rs_parity.rs"
        rs_drv.write_text(
            f'''#![forbid(unsafe_code)]
extern crate ddb;
use ddb::*;

const ROWS: &[[u64; 36]] = &[
{vec_rs_rows}
];

fn main() {{
    let mut ctx = DdbGdMxeneCtx::new();
    for (i, r) in ROWS.iter().enumerate() {{
        let s = DdbGdMxeneIn {{
            eval_valid: r[1] != 0, ext_kill_in: r[2] != 0, l01_key_raw: r[3] != 0,
            anaerobic_ok: r[4] != 0, gde_meniscus_ok: r[5] != 0, nh3_scrubber_ok: r[6] != 0,
            claim_dc_mag_shield: r[7] != 0, has_mumetal_or_zfc_liner: r[8] != 0,
            claim_direct_open: r[9] != 0, authorize_open: r[10] != 0, force_illegal_open: r[11] != 0,
            hpis_permit: r[12] != 0, wal_committed: r[13] != 0,
            channel_id: r[14] as u8, trap_lim: r[15] as u8, m_a_deci: r[16] as u8,
            m_b_deci: r[17] as u8, m_salt_deci: r[18] as u8, free_fluoride_ppm: r[19] as u8,
            gde_overpressure_kpa: r[20] as u8,
            na2so4_mmol_kg: r[21] as u16, phi_a_pm: r[22] as u16, phi_b_pm: r[23] as u16,
            gd_tol: r[24] as u16, p_n2_kpa: r[25] as u16, c_n2_min_umol: r[26] as u16,
            ph_centi: r[27] as u16, lease_cycles: r[28] as u16,
            ln_gam_a_milli: (r[29] as u16) as i16,
            ln_gam_b_milli: (r[30] as u16) as i16,
            mxene_pot_mv_agcl: (r[31] as u16) as i16,
            temp_mk: r[32] as u32, seq_tick: r[33] as u32, cand_id: r[34] as u32, wit_id: r[35] as u32,
        }};
        if r[0] == 0 {{
            let mut tmp = DdbGdMxeneCtx::new();
            let chk = tmp.step(&s);
            ctx = DdbGdMxeneCtx::new();
            if chk == GATE_KILL {{
                println!("STEP {{}} {{}} {{}} 0 0 0 0 0 0 0", i, GATE_KILL, OUT_KILLED);
            }} else {{
                println!("STEP {{}} {{}} {{}} 0 0 0 0 0 0 0", i, GATE_HOLD, OUT_SAFE_HOLD);
            }}
            continue;
        }}
        let st = ctx.step(&s);
        let act: u8 = if ctx.voltage_mv == 5000 {{ 1 }} else {{ 0 }};
        println!("STEP {{}} {{}} {{}} {{}} {{}} {{}} {{}} {{}} {{}} {{}}",
                 i, st, ctx.outcome, ctx.pi_residual, ctx.chem_scar_mask,
                 ctx.m_sat_mmol, ctx.gd_residual, ctx.n2_scaled_lhs, act, ctx.voltage_mv);
    }}
}}
''',
            encoding="utf-8",
        )
        rs_par_bin = td / "rs_parity"
        run_cmd(
            [
                "rustc", "--edition=2021", "-O", "-D", "warnings",
                "--extern", f"ddb={rs_rlib}", str(rs_drv), "-o", str(rs_par_bin),
            ],
            cwd=HERE,
        )
        rs_out = parse_lines(run_cmd([str(rs_par_bin)], cwd=HERE))

        sv_steps: List[str] = []
        for idx, r in enumerate(encoded_rows):
            sv_steps.append(
                f"        por_rst_n=1'b{r[0]}; eval_valid=1'b{r[1]}; ext_kill_in=1'b{r[2]}; l01_key_raw=1'b{r[3]};\n"
                f"        anaerobic_ok=1'b{r[4]}; gde_meniscus_ok=1'b{r[5]}; nh3_scrubber_ok=1'b{r[6]};\n"
                f"        claim_dc_mag_shield=1'b{r[7]}; has_mumetal_or_zfc_liner=1'b{r[8]};\n"
                f"        claim_direct_open=1'b{r[9]}; authorize_open=1'b{r[10]}; force_illegal_open=1'b{r[11]};\n"
                f"        hpis_permit=1'b{r[12]}; wal_committed=1'b{r[13]};\n"
                f"        channel_id=8'd{r[14]}; trap_lim=8'd{r[15]}; m_a_deci=8'd{r[16]}; m_b_deci=8'd{r[17]};\n"
                f"        m_salt_deci=8'd{r[18]}; free_fluoride_ppm=8'd{r[19]}; gde_overpressure_kpa=8'd{r[20]};\n"
                f"        na2so4_mmol_kg=16'd{r[21]}; phi_a_pm=16'd{r[22]}; phi_b_pm=16'd{r[23]};\n"
                f"        gd_tol=16'd{r[24]}; p_n2_kpa=16'd{r[25]}; c_n2_min_umol=16'd{r[26]};\n"
                f"        ph_centi=16'd{r[27]}; lease_cycles=16'd{r[28]};\n"
                f"        ln_gam_a_milli=$signed(16'd{r[29]}); ln_gam_b_milli=$signed(16'd{r[30]}); mxene_pot_mv_agcl=$signed(16'd{r[31]});\n"
                f"        temp_mk=32'd{r[32]}; seq_tick=32'd{r[33]}; cand_id=32'd{r[34]}; wit_id=32'd{r[35]};\n"
                f"        #5; clk=1'b1; #5; clk=1'b0; #1;\n"
                f'        $display("STEP {idx} %0d %0d %0d %0d %0d %0d %0d %0d %0d", state_out, outcome_out, pi_residual_out, chem_scar_mask_out, m_sat_mmol_out, gd_residual_out, n2_scaled_lhs_out, actuate_5v, voltage_mv_out);'
            )

        tb_par = td / "tb_parity.sv"
        tb_par.write_text(
            "`timescale 1ns/1ps\nmodule tb_parity;\n"
            "    reg clk=1'b0, por_rst_n=1'b1, eval_valid=1'b0, ext_kill_in=1'b0, l01_key_raw=1'b0;\n"
            "    reg anaerobic_ok, gde_meniscus_ok, nh3_scrubber_ok, claim_dc_mag_shield, has_mumetal_or_zfc_liner;\n"
            "    reg claim_direct_open, authorize_open, force_illegal_open, hpis_permit, wal_committed;\n"
            "    reg [7:0] channel_id, trap_lim, m_a_deci, m_b_deci, m_salt_deci, free_fluoride_ppm, gde_overpressure_kpa;\n"
            "    reg [15:0] na2so4_mmol_kg, phi_a_pm, phi_b_pm, gd_tol, p_n2_kpa, c_n2_min_umol, ph_centi, lease_cycles;\n"
            "    reg signed [15:0] ln_gam_a_milli, ln_gam_b_milli, mxene_pot_mv_agcl;\n"
            "    reg [31:0] temp_mk, seq_tick, cand_id, wit_id;\n"
            "    wire [7:0] state_out, outcome_out;\n"
            "    wire [15:0] pi_residual_out, chem_scar_mask_out, m_sat_mmol_out, voltage_mv_out;\n"
            "    wire [31:0] gd_residual_out, n2_scaled_lhs_out;\n"
            "    wire actuate_5v;\n"
            "    ddb_gibbs_duhem_mxene_sluice dut (\n"
            "        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid), .ext_kill_in(ext_kill_in),\n"
            "        .l01_key_raw(l01_key_raw), .anaerobic_ok(anaerobic_ok), .gde_meniscus_ok(gde_meniscus_ok),\n"
            "        .nh3_scrubber_ok(nh3_scrubber_ok), .claim_dc_mag_shield(claim_dc_mag_shield),\n"
            "        .has_mumetal_or_zfc_liner(has_mumetal_or_zfc_liner), .claim_direct_open(claim_direct_open),\n"
            "        .authorize_open(authorize_open), .force_illegal_open(force_illegal_open),\n"
            "        .hpis_permit(hpis_permit), .wal_committed(wal_committed),\n"
            "        .channel_id(channel_id), .trap_lim(trap_lim), .m_a_deci(m_a_deci), .m_b_deci(m_b_deci),\n"
            "        .m_salt_deci(m_salt_deci), .free_fluoride_ppm(free_fluoride_ppm), .gde_overpressure_kpa(gde_overpressure_kpa),\n"
            "        .na2so4_mmol_kg(na2so4_mmol_kg), .phi_a_pm(phi_a_pm), .phi_b_pm(phi_b_pm),\n"
            "        .gd_tol(gd_tol), .p_n2_kpa(p_n2_kpa), .c_n2_min_umol(c_n2_min_umol),\n"
            "        .ph_centi(ph_centi), .lease_cycles(lease_cycles),\n"
            "        .ln_gam_a_milli(ln_gam_a_milli), .ln_gam_b_milli(ln_gam_b_milli), .mxene_pot_mv_agcl(mxene_pot_mv_agcl),\n"
            "        .temp_mk(temp_mk), .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),\n"
            "        .state_out(state_out), .outcome_out(outcome_out), .pi_residual_out(pi_residual_out),\n"
            "        .chem_scar_mask_out(chem_scar_mask_out), .m_sat_mmol_out(m_sat_mmol_out),\n"
            "        .gd_residual_out(gd_residual_out), .n2_scaled_lhs_out(n2_scaled_lhs_out),\n"
            "        .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)\n"
            "    );\n"
            "    initial begin\n"
            + "\n".join(sv_steps)
            + "\n        $finish;\n    end\nendmodule\n",
            encoding="utf-8",
        )
        rtl_vvp = td / "rtl_par.vvp"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(HERE / "ddb_gibbs_duhem_mxene_sluice.sv"), str(tb_par)], cwd=HERE)
        rtl_out = parse_lines(run_cmd(["vvp", str(rtl_vvp)], cwd=HERE))

        # Yosys synth_ice40 -abc9 på kjerne -> GateNet 5-veis XOR == 0 + 0 DSP sjekk
        gate_v = td / "gate_core.v"
        core_stat = td / "core_stat.txt"
        run_cmd(
            [
                "yosys", "-q", "-p",
                f"read_verilog -sv {HERE / 'ddb_gibbs_duhem_mxene_sluice.sv'}; "
                f"synth_ice40 -top ddb_gibbs_duhem_mxene_sluice -abc9; tee -o {core_stat} stat; write_verilog -noattr -noexpr {gate_v}",
            ],
            cwd=HERE,
        )
        yosys_core = core_stat.read_text(encoding="utf-8")
        assert "SB_MAC16" not in yosys_core, f"DSP funnet i syntese:\n{yosys_core}"
        lut_hits = re.findall(r"SB_LUT4\s+(\d+)", yosys_core)
        core_luts = int(lut_hits[-1]) if lut_hits else -1

        gate_vvp = td / "gate_par.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-D", "NO_ICE40_DEFAULT_ASSIGNMENTS",
                "-o", str(gate_vvp), str(CELLS_SIM), str(gate_v), str(tb_par),
            ],
            cwd=HERE,
        )
        gate_out = parse_lines(run_cmd(["vvp", str(gate_vvp)], cwd=HERE))

        assert py_out == c_out, "Python != C11"
        assert py_out == rs_out, "Python != Rust"
        assert py_out == rtl_out, "Python != SV RTL"
        assert py_out == gate_out, "Python != Yosys GateNet"

        # Full iCE40UP5K-SG48 PnR + STA på 344-bits SPI-topp
        top_json = td / "top.json"
        top_asc = td / "top.asc"
        top_rpt = td / "top_sta.rpt"
        top_stat = td / "top_stat.txt"
        run_cmd(
            [
                "yosys", "-q", "-p",
                f"read_verilog -sv {HERE / 'ddb_gibbs_duhem_mxene_sluice.sv'} {HERE / 'ddb_gibbs_duhem_mxene_spi_top.sv'}; "
                f"synth_ice40 -top ddb_gibbs_duhem_mxene_spi_top -abc9 -json {top_json}; tee -o {top_stat} stat",
            ],
            cwd=HERE,
        )
        yosys_top = top_stat.read_text(encoding="utf-8")
        assert "SB_MAC16" not in yosys_top, f"DSP funnet i SPI-topp:\n{yosys_top}"

        pnr_proc = subprocess.run(
            [
                "nextpnr-ice40", "--up5k", "--package", "sg48", "--seed", "7",
                "--json", str(top_json),
                "--pcf", str(HERE / "ice40up5k_sg48.pcf"),
                "--asc", str(top_asc),
                "--freq", "12",
            ],
            cwd=str(HERE),
            text=True,
            capture_output=True,
        )
        pnr_log = pnr_proc.stdout + "\n" + pnr_proc.stderr
        if pnr_proc.returncode != 0:
            sys.stderr.write(f"nextpnr-ice40 feilet:\n{pnr_log}\n")
            raise SystemExit(pnr_proc.returncode)

        m_lc = re.search(r"ICESTORM_LC:\s*(\d+)/\s*(\d+)", pnr_log)
        used_lc = int(m_lc.group(1)) if m_lc else -1
        total_lc = int(m_lc.group(2)) if m_lc else 5280
        fmax_clk24 = re.findall(r"Max frequency for clock 'clk_24mhz[^']*':\s*([0-9]+\.[0-9]+)\s*MHz", pnr_log)
        pnr_mhz = fmax_clk24[-1] if fmax_clk24 else "N/A"

        sta_out = run_cmd(["icetime", "-d", "up5k", "-P", "sg48", "-mtr", str(top_rpt), str(top_asc)], cwd=HERE)
        m_sta = re.search(r"\(([0-9]+\.[0-9]+)\s*MHz\)", sta_out)
        sta_mhz = m_sta.group(1) if m_sta else "N/A"

        print(
            f"[PASS] CARBON 154 5-WAY PARITY ({len(vectors)}/{len(vectors)} XOR == 0) | "
            f"Core={core_luts} SB_LUT4 (0 DSP) | SPI_Top={used_lc}/{total_lc} LC | "
            f"nextpnr={pnr_mhz} MHz | icetime_STA={sta_mhz} MHz"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
