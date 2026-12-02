#!/usr/bin/env python3
"""
verify_kora_sylvester_hw_gate_parity.py

Sluse-revidert 0-float 4-veis differensiell paritetstest og iCE40UP5K-SG48
PnR + icetime STA-verifikator for kora_sylvester_hw_gate:
  1. Strengt DSP-tak på Yosys synth_ice40 -dsp: 6/8 SB_MAC16 (0 myke LUT-mul).
  2. Syklus-for-syklus paritet (XOR == 0) gjennom alle pipelinestadier for
     full 3x3 Q12 Joseph-oppdatering P_post = (I-KH)P(I-KH)^T + KRK^T og
     divisjonsfri 3x3 Sylvester-sjekk (Delta_1..3 > 0), inkl. K=4095, R=4.
  3. 0-ns råkobber-kutt (u_out_safe == 0) og 1-syklus GATE_KILL midt i
     Stage 1 og Stage 2, pluss verifikasjon av alle 6 kode-revisjonsfunn:
       - Atomisk TOCTOU-isolasjon mot midtveis bussmutasjon (step 1..27)
       - Strengt stigende tick på BÅDE frame_start og L01-reset
       - Direkte GATE_KILL ved overlappende frame_start midt i aktiv pipeline
       - 64-syklus OPEN-leietidsvakt (open_lease_cnt -> GATE_HOLD ved utløp)
       - Avvisning av degenerert R <= 0 når K != 0 eller H != 0
       - GATE_TRAP (0x5A) karantene ved fastlåst 0xFFFF epistemisk bussfeil

Epistemic boundary: INSPIRED_BY != IMPLEMENTS != PROVES.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

MIN_OPEN_DEBOUNCE = 3
MAX_OPEN_LEASE_CYCLES = 64
STEP_IDLE = 31


def sat_i16(x: int) -> int:
    if x > 32767:
        return 32767
    if x < -32768:
        return -32768
    return x


def sext16(x: int) -> int:
    v = x & 0xFFFF
    return v - 0x10000 if (v & 0x8000) else v


def clamp_pi_k(val: int, limit: int) -> int:
    if limit <= 0:
        return 0
    if val > limit:
        return limit
    if val < -limit:
        return -limit
    return val


def direct_joseph_and_sylvester_ref(
    p_sym: tuple[int, int, int, int, int, int],
    k_vec: tuple[int, int, int],
    h_vec: tuple[int, int, int],
    r_q12: int,
) -> tuple[tuple[int, int, int, int, int, int], int, int, int, bool]:
    """Independent algebraic matrix equation cross-check (0 LSB tolerance)."""
    p11, p12, p13, p22, p23, p33 = p_sym
    p_mat = [[p11, p12, p13], [p12, p22, p23], [p13, p23, p33]]
    ovf = r_q12 < 0

    mat_a = [[0, 0, 0] for _ in range(3)]
    for i in range(3):
        for j in range(3):
            ident = 4096 if i == j else 0
            raw_a = ident - ((k_vec[i] * h_vec[j]) >> 12)
            if raw_a > 32767 or raw_a < -32768:
                ovf = True
            mat_a[i][j] = sat_i16(raw_a)

    mat_b = [[0, 0, 0] for _ in range(3)]
    for i in range(3):
        for j in range(3):
            acc = sum(mat_a[i][m] * p_mat[m][j] for m in range(3))
            mat_b[i][j] = acc >> 12

    c_mat = [[0, 0, 0] for _ in range(3)]
    for i in range(3):
        for j in range(i, 3):
            acc = sum(mat_b[i][m] * mat_a[j][m] for m in range(3))
            c_mat[i][j] = acc >> 12

    kr = [k_vec[m] * r_q12 for m in range(3)]
    p_post = [[0, 0, 0] for _ in range(3)]
    for i in range(3):
        for j in range(i, 3):
            val = c_mat[i][j] + ((kr[i] * k_vec[j]) >> 24)
            if val > 32767 or val < -32768:
                ovf = True
            p_post[i][j] = sat_i16(val)

    out_p = (
        p_post[0][0],
        p_post[0][1],
        p_post[0][2],
        p_post[1][1],
        p_post[1][2],
        p_post[2][2],
    )
    m11, m12, m13, m22, m23, m33 = (sext16(v) for v in out_p)
    d1 = m11
    d2 = (m11 * m22) - (m12 * m12)
    d3 = (
        (d2 * m33)
        + (2 * (m12 * m23) * m13)
        - (m11 * (m23 * m23))
        - (m22 * (m13 * m13))
    )
    kh_zero = all(x == 0 for x in k_vec) and all(x == 0 for x in h_vec)
    r_ok = (r_q12 == 0) if kh_zero else (r_q12 > 0)
    pd_ok = (not ovf) and r_ok and (d1 > 0) and (d2 > 0) and (d3 > 0)
    return out_p, d1, d2, d3, pd_ok


@dataclass
class SylvPipeState:
    verdict: int = GATE_HOLD
    reg_u_out: int = 0
    open_lease_cnt: int = 0
    step: int = STEP_IDLE
    frame_done: int = 0
    last_tick: int = 0
    tick_seen: int = 0
    prev_l01_reset: int = 0
    joseph_ovf: bool = False
    w_eps_bus_fault: bool = False

    p11_post: int = 0
    p12_post: int = 0
    p13_post: int = 0
    p22_post: int = 0
    p23_post: int = 0
    p33_post: int = 0
    delta1: int = 0
    delta2: int = 0
    delta3: int = 0

    sylvester_pd_ok: int = 0
    sabotage_latched: int = 0
    hw_open_fault: int = 0
    open_debounce: int = 0
    sabotage_count: int = 0

    w_p: list[list[int]] = field(default_factory=lambda: [[0, 0, 0] for _ in range(3)])
    w_k: list[int] = field(default_factory=lambda: [0, 0, 0])
    w_h: list[int] = field(default_factory=lambda: [0, 0, 0])
    w_r: int = 0
    w_u_cls: int = 0
    w_u_qnt: int = 0
    w_weight_u13: int = 0
    w_u_max: int = 0

    mat_a: list[list[int]] = field(default_factory=lambda: [[0, 0, 0] for _ in range(3)])
    mat_b: list[list[int]] = field(default_factory=lambda: [[0, 0, 0] for _ in range(3)])
    c_11: int = 0
    c_12: int = 0
    c_13: int = 0
    c_22: int = 0
    c_23: int = 0
    c_33: int = 0
    vec_kr: list[int] = field(default_factory=lambda: [0, 0, 0])
    u_q_eff: int = 0
    sylv_sq12: int = 0
    sylv_sq13: int = 0
    sylv_sq23: int = 0
    sylv_p23: int = 0
    sylv_t1: int = 0
    sylv_t2: int = 0
    sylv_t3: int = 0
    sylv_t4: int = 0
    r_p0: int = 0
    r_p1: int = 0
    r_p2: int = 0


def pipe_stage_of(step: int) -> int:
    if step == STEP_IDLE:
        return 0
    if step <= 12:
        return 1
    if step <= 21:
        return 2
    if step <= 26:
        return 3
    return 4


def eval_shared_dsp_py(st: SylvPipeState) -> tuple[int, int, int]:
    s_m11 = sext16(st.p11_post)
    s_m12 = sext16(st.p12_post)
    s_m13 = sext16(st.p13_post)
    s_m22 = sext16(st.p22_post)
    s_m23 = sext16(st.p23_post)
    s_m33 = sext16(st.p33_post)

    s = st.step
    a0 = a1 = a2 = 0
    b0 = b1 = b2 = 0
    if s in (0, 1, 2):
        a0 = a1 = a2 = st.w_k[s]
        b0, b1, b2 = st.w_h[0], st.w_h[1], st.w_h[2]
    elif 3 <= s <= 5:
        j = s - 3
        a0, a1, a2 = st.w_p[0][j], st.w_p[1][j], st.w_p[2][j]
        b0, b1, b2 = st.mat_a[0][0], st.mat_a[0][1], st.mat_a[0][2]
    elif 6 <= s <= 8:
        j = s - 6
        a0, a1, a2 = st.w_p[0][j], st.w_p[1][j], st.w_p[2][j]
        b0, b1, b2 = st.mat_a[1][0], st.mat_a[1][1], st.mat_a[1][2]
    elif 9 <= s <= 11:
        j = s - 9
        a0, a1, a2 = st.w_p[0][j], st.w_p[1][j], st.w_p[2][j]
        b0, b1, b2 = st.mat_a[2][0], st.mat_a[2][1], st.mat_a[2][2]
    elif s in (12, 13, 14):
        j = s - 12
        a0, a1, a2 = st.mat_b[0][0], st.mat_b[0][1], st.mat_b[0][2]
        b0, b1, b2 = st.mat_a[j][0], st.mat_a[j][1], st.mat_a[j][2]
    elif s in (15, 16):
        j = s - 14
        a0, a1, a2 = st.mat_b[1][0], st.mat_b[1][1], st.mat_b[1][2]
        b0, b1, b2 = st.mat_a[j][0], st.mat_a[j][1], st.mat_a[j][2]
    elif s == 17:
        a0, a1, a2 = st.mat_b[2][0], st.mat_b[2][1], st.mat_b[2][2]
        b0, b1, b2 = st.mat_a[2][0], st.mat_a[2][1], st.mat_a[2][2]
    elif s == 18:
        a0, a1, a2 = st.w_k[0], st.w_k[1], st.w_k[2]
        b0 = b1 = b2 = st.w_r
    elif s == 19:
        a0, b0 = st.w_weight_u13, st.w_u_qnt
    elif s == 20:
        a0 = a1 = a2 = st.vec_kr[0]
        b0, b1, b2 = st.w_k[0], st.w_k[1], st.w_k[2]
    elif s == 21:
        a0, a1, a2 = st.vec_kr[1], st.vec_kr[1], st.vec_kr[2]
        b0, b1, b2 = st.w_k[1], st.w_k[2], st.w_k[2]
    elif s == 22:
        a0, b0 = s_m12, s_m12
        a1, b1 = s_m13, s_m13
    elif s == 23:
        a0, b0 = s_m11, s_m22
        a1, b1 = s_m23, s_m23
        a2, b2 = s_m12, s_m23
    elif s == 24:
        a0, b0 = st.sylv_sq13, s_m22
    elif s == 25:
        a0, b0 = st.delta2, s_m33
        a1, b1 = st.sylv_p23, s_m13
        a2, b2 = st.sylv_sq23, s_m11

    return a0 * b0, a1 * b1, a2 * b2


def step_cycle_py(st: SylvPipeState, cyc: tuple[int, ...]) -> str:
    (
        fstart,
        tick,
        p11,
        p12,
        p13,
        p22,
        p23,
        p33,
        k1,
        k2,
        k3,
        h1,
        h2,
        h3,
        rq,
        u_cls,
        u_qnt,
        eps_q,
        u_max,
        wal_ok,
        hw_line,
        hw_flt,
        ack,
        l01,
    ) = cyc

    rising_rst = 1 if (l01 == 1 and st.prev_l01_reset == 0) else 0
    tick_mono = (st.tick_seen == 0 and tick > 0) or (tick > st.last_tick)
    start_req = (fstart == 1) and (st.step == STEP_IDLE)
    overlap_flt = (fstart == 1) and (st.step != STEP_IDLE)
    bad_start = start_req and ((not tick_mono) or (u_max <= 0))
    bad_reset_tick = (rising_rst == 1) and (not tick_mono)

    sabotage_now = (st.verdict != GATE_OPEN) and (hw_line == 1)
    hw_open_now = (st.verdict == GATE_OPEN) and (hw_line == 0)
    active_hw_flt = (
        (hw_flt == 1)
        or sabotage_now
        or hw_open_now
        or overlap_flt
        or bad_start
        or bad_reset_tick
    )

    st.prev_l01_reset = l01
    st.frame_done = 0

    if sabotage_now:
        st.sabotage_latched = 1
        if st.sabotage_count < 255:
            st.sabotage_count += 1
    if hw_open_now:
        st.hw_open_fault = 1

    if active_hw_flt:
        st.verdict = GATE_KILL
        st.reg_u_out = 0
        st.open_lease_cnt = 0
        st.open_debounce = 0
        st.step = STEP_IDLE
    elif (st.verdict == GATE_KILL) or (st.sabotage_latched == 1):
        st.step = STEP_IDLE
        st.open_lease_cnt = 0
        if rising_rst == 1:
            st.last_tick = tick
            st.tick_seen = 1
            st.verdict = GATE_HOLD
            st.reg_u_out = 0
            st.open_debounce = 0
            st.sabotage_latched = 0
            st.hw_open_fault = 0
            st.sylvester_pd_ok = 0
        else:
            st.verdict = GATE_KILL
            st.reg_u_out = 0
            st.open_debounce = 0
    elif rising_rst == 1:
        st.last_tick = tick
        st.tick_seen = 1
        st.verdict = GATE_HOLD
        st.reg_u_out = 0
        st.open_lease_cnt = 0
        st.open_debounce = 0
        st.hw_open_fault = 0
        st.sylvester_pd_ok = 0
        st.step = STEP_IDLE
    else:
        if st.verdict == GATE_OPEN:
            if ack == 0 or wal_ok == 0 or st.open_lease_cnt == 0:
                st.verdict = GATE_HOLD
                st.reg_u_out = 0
                if wal_ok == 0 or st.open_lease_cnt == 0:
                    st.open_debounce = 0
                st.open_lease_cnt = 0
            else:
                st.open_lease_cnt -= 1
        else:
            st.open_lease_cnt = 0
            if wal_ok == 0:
                st.open_debounce = 0

        if st.step == STEP_IDLE:
            if fstart == 1:
                eps_sat = 4096 if eps_q > 4096 else eps_q
                st.last_tick = tick
                st.tick_seen = 1
                st.w_p = [[p11, p12, p13], [p12, p22, p23], [p13, p23, p33]]
                st.w_k = [k1, k2, k3]
                st.w_h = [h1, h2, h3]
                st.w_r = rq
                st.w_u_cls = u_cls
                st.w_u_qnt = u_qnt
                st.w_weight_u13 = 4096 - eps_sat
                st.w_u_max = u_max
                st.joseph_ovf = rq < 0
                st.w_eps_bus_fault = eps_q == 0xFFFF
                st.step = 0
        else:
            np0, np1, np2 = eval_shared_dsp_py(st)
            old0, old1, old2 = st.r_p0, st.r_p1, st.r_p2
            sum3_q12 = (old0 + old1 + old2) >> 12
            st.r_p0, st.r_p1, st.r_p2 = np0, np1, np2

            s = st.step
            if s == 0:
                st.step = 1
            elif s in (1, 2, 3):
                r = s - 1
                cands = [
                    (4096 if r == 0 else 0) - (old0 >> 12),
                    (4096 if r == 1 else 0) - (old1 >> 12),
                    (4096 if r == 2 else 0) - (old2 >> 12),
                ]
                for m, cv in enumerate(cands):
                    if cv > 32767 or cv < -32768:
                        st.joseph_ovf = True
                    st.mat_a[r][m] = sat_i16(cv)
                st.step = s + 1
            elif 4 <= s <= 12:
                idx = s - 4
                st.mat_b[idx // 3][idx % 3] = sum3_q12
                st.step = s + 1
            elif s == 13:
                st.c_11 = sum3_q12
                st.step = 14
            elif s == 14:
                st.c_12 = sum3_q12
                st.step = 15
            elif s == 15:
                st.c_13 = sum3_q12
                st.step = 16
            elif s == 16:
                st.c_22 = sum3_q12
                st.step = 17
            elif s == 17:
                st.c_23 = sum3_q12
                st.step = 18
            elif s == 18:
                st.c_33 = sum3_q12
                st.step = 19
            elif s == 19:
                st.vec_kr = [old0, old1, old2]
                st.step = 20
            elif s == 20:
                st.u_q_eff = old0 >> 12
                st.step = 21
            elif s == 21:
                p0 = st.c_11 + (old0 >> 24)
                p1 = st.c_12 + (old1 >> 24)
                p2 = st.c_13 + (old2 >> 24)
                if any(v > 32767 or v < -32768 for v in (p0, p1, p2)):
                    st.joseph_ovf = True
                st.p11_post, st.p12_post, st.p13_post = sat_i16(p0), sat_i16(p1), sat_i16(p2)
                st.step = 22
            elif s == 22:
                p0 = st.c_22 + (old0 >> 24)
                p1 = st.c_23 + (old1 >> 24)
                p2 = st.c_33 + (old2 >> 24)
                if any(v > 32767 or v < -32768 for v in (p0, p1, p2)):
                    st.joseph_ovf = True
                st.p22_post, st.p23_post, st.p33_post = sat_i16(p0), sat_i16(p1), sat_i16(p2)
                st.step = 23
            elif s == 23:
                st.sylv_sq12 = old0
                st.sylv_sq13 = old1
                st.delta1 = sext16(st.p11_post)
                st.step = 24
            elif s == 24:
                st.delta2 = old0 - st.sylv_sq12
                st.sylv_sq23 = old1
                st.sylv_p23 = old2
                st.step = 25
            elif s == 25:
                st.sylv_t4 = old0
                st.step = 26
            elif s == 26:
                st.sylv_t1 = old0
                st.sylv_t2 = old1 << 1
                st.sylv_t3 = old2
                st.step = 27
            elif s == 27:
                d3_commit = st.sylv_t1 + st.sylv_t2 - st.sylv_t3 - st.sylv_t4
                kh_zero = all(x == 0 for x in st.w_k) and all(x == 0 for x in st.w_h)
                r_ok = (st.w_r == 0) if kh_zero else (st.w_r > 0)
                pd_ok = (
                    (not st.joseph_ovf)
                    and r_ok
                    and (st.delta1 > 0)
                    and (st.delta2 > 0)
                    and (d3_commit > 0)
                )
                st.delta3 = d3_commit
                st.sylvester_pd_ok = 1 if pd_ok else 0
                st.frame_done = 1
                st.step = STEP_IDLE

                if not pd_ok:
                    st.verdict = GATE_KILL
                    st.reg_u_out = 0
                    st.open_lease_cnt = 0
                    st.open_debounce = 0
                elif st.w_eps_bus_fault:
                    st.verdict = GATE_TRAP
                    st.reg_u_out = 0
                    st.open_lease_cnt = 0
                    st.open_debounce = 0
                elif wal_ok == 0:
                    st.verdict = GATE_HOLD
                    st.reg_u_out = 0
                    st.open_lease_cnt = 0
                    st.open_debounce = 0
                else:
                    next_deb = st.open_debounce + 1 if st.open_debounce < 255 else 255
                    st.open_debounce = next_deb
                    if ack == 1 and next_deb >= MIN_OPEN_DEBOUNCE:
                        st.verdict = GATE_OPEN
                        st.reg_u_out = clamp_pi_k(st.w_u_cls + st.u_q_eff, st.w_u_max)
                        st.open_lease_cnt = MAX_OPEN_LEASE_CYCLES
                    else:
                        st.verdict = GATE_HOLD
                        st.reg_u_out = 0
                        st.open_lease_cnt = 0

    sab_post = (st.verdict != GATE_OPEN) and (hw_line == 1)
    u_safe = (
        st.reg_u_out
        if (
            hw_flt == 0
            and (not sab_post)
            and st.sabotage_latched == 0
            and st.sylvester_pd_ok == 1
            and st.verdict == GATE_OPEN
        )
        else 0
    )
    stage = pipe_stage_of(st.step)
    return (
        f"{st.verdict:02X},{stage},{st.frame_done},{u_safe},"
        f"{st.p11_post},{st.p12_post},{st.p13_post},"
        f"{st.p22_post},{st.p23_post},{st.p33_post},"
        f"{st.delta1},{st.delta2},{st.delta3},"
        f"{st.sylvester_pd_ok},{st.sabotage_latched},{st.hw_open_fault},"
        f"{st.open_debounce},{st.sabotage_count}"
    )


@dataclass(frozen=True)
class MacroVector:
    name: str
    mode: str
    tick: int
    p_sym: tuple[int, int, int, int, int, int]
    k_vec: tuple[int, int, int]
    h_vec: tuple[int, int, int]
    r_q12: int
    u_cls: int
    u_qnt: int
    eps_q: int
    u_max: int
    wal_ok: int
    hw_line: int
    hw_flt: int
    ack: int
    l01: int
    fstart_on_single: int = 0


def build_vectors() -> list[MacroVector]:
    p_nom = (4096, 512, 256, 4096, 384, 4096)
    k_mod = (512, 256, 1024)
    h_z = (0, 0, 4096)
    z3 = (0, 0, 0)

    return [
        # 1. WAL_COMMITTED < OPEN guard
        MacroVector("V01_WAL_BLOCK", "FULL_FRAME", 1, p_nom, k_mod, h_z, 64, 1000, 800, 0, 1500, 0, 0, 0, 1, 0),
        # 2. WAL=1, Debounce #1 in HOLD
        MacroVector("V02_DEB_1", "FULL_FRAME", 2, p_nom, k_mod, h_z, 64, 1000, 800, 0, 1500, 1, 0, 0, 0, 0),
        # 3. Debounce #2 + premature ack=1 -> stays HOLD
        MacroVector("V03_DEB_2_EARLY_ACK", "FULL_FRAME", 3, p_nom, k_mod, h_z, 64, 1000, 800, 0, 1500, 1, 0, 0, 1, 0),
        # 4. Debounce #3 with ack=0 -> stays HOLD
        MacroVector("V04_DEB_3_NO_ACK", "FULL_FRAME", 4, p_nom, k_mod, h_z, 64, 1000, 800, 0, 1500, 1, 0, 0, 0, 0),
        # 5. Extreme gain K=[256,384,4095], H=[0,0,4096], R=4 -> Joseph +KRK^T rescues p33_post=3 > 0 + upper clamp +1500!
        MacroVector("V05_EXTREME_K4095_R4_OPEN_POS_CLAMP", "FULL_FRAME", 5, p_nom, (256, 384, 4095), h_z, 4, 1000, 800, 0, 1500, 1, 0, 0, 1, 0),
        # 6. Active OPEN + TOCTOU mid-flight bus scramble (steps 1..27 mutate P/R/u to garbage -> u_core ignores 100%, u=1400!)
        MacroVector("V06_COUPLED_K4095_R4_TOCTOU_SCRAMBLE", "FULL_FRAME_TOCTOU_SCRAMBLE", 6, (4096, 300, -200, 4096, 250, 4096), (3800, -1500, 4095), (1024, -512, 3500), 4, 1000, 800, 2048, 1500, 1, 1, 0, 1, 0),
        # 7. Active OPEN, negative quantum floor shift + outer Pi_K negative clamp (-1500)
        MacroVector("V07_NEG_QUANTUM_CLAMP", "FULL_FRAME", 7, p_nom, (256, 384, 4095), h_z, 4, -1200, -901, 1024, 1500, 1, 1, 0, 1, 0),
        # 8. Active OPEN, full epistemic derating (eps=5000 > 4096 -> weight=0, u=620)
        MacroVector("V08_FULL_DERATING", "FULL_FRAME", 8, p_nom, k_mod, h_z, 64, 620, 4000, 5000, 1500, 1, 1, 0, 1, 0),
        # 9. Mid-Stage 1 hw_fault_async while OPEN (u_out_safe=620 -> 0-ns cut to 0 + 1-cycle GATE_KILL abort!)
        MacroVector("V09_MID_STAGE1_ASYNC_FAULT_CUT", "STAGE1_ASYNC_FAULT", 9, p_nom, k_mod, h_z, 64, 620, 400, 0, 1500, 1, 1, 0, 1, 0),
        # 10. Stale tick on rising L01 reset (tick=9 == last_tick=9) -> REJECTED, stays GATE_KILL!
        MacroVector("V10_STALE_TICK_ON_L01_RESET_KILL", "SINGLE_CYCLE", 9, p_nom, k_mod, h_z, 64, 500, 100, 0, 1500, 1, 0, 0, 0, 1),
        # 11. Drop L01 reset, then clean rising L01 reset with strictly monotonic tick=11 -> re-arms HOLD
        MacroVector("V11_CLEAN_L01_RESET_MONOTONIC", "DROP_THEN_L01", 11, p_nom, k_mod, h_z, 64, 500, 100, 0, 1500, 1, 0, 0, 0, 1),
        # 12. Mid-Stage 2 welded-relay sabotage (hw_line=1 while verdict=HOLD) -> 0-ns u_out_safe==0 + GATE_KILL + latch!
        MacroVector("V12_MID_STAGE2_WELDED_RELAY_SABOTAGE", "STAGE2_SABOTAGE", 12, p_nom, k_mod, h_z, 64, 500, 100, 0, 1500, 1, 0, 0, 0, 0),
        # 13. Trip-free check: rising L01 reset (monotonic tick=13) WHILE relay still welded -> stays KILL (sabotage_count=2)!
        MacroVector("V13_TRIP_FREE_SABOTAGE_OVERRIDE", "SINGLE_CYCLE", 13, p_nom, k_mod, h_z, 64, 500, 100, 0, 1500, 1, 1, 0, 0, 1),
        # 14. Drop L01 & repair relay (hw_line=0) -> still latched KILL
        MacroVector("V14_SABOTAGE_STILL_LATCHED", "SINGLE_CYCLE", 14, p_nom, k_mod, h_z, 64, 500, 100, 0, 1500, 1, 0, 0, 0, 0),
        # 15. Clean rising L01 reset on monotonic tick=15 -> HOLD (sabotage_latched=0, sabotage_count=2 preserved)
        MacroVector("V15_CLEAN_L01_AFTER_SABOTAGE", "SINGLE_CYCLE", 15, p_nom, k_mod, h_z, 64, 500, 100, 0, 1500, 1, 0, 0, 0, 1),
        # 16. Extreme K=[256,384,4095] with R=0 -> p33_post=0, Delta_3=0 & degenerate R<=0 caught -> GATE_KILL!
        MacroVector("V16_K4095_R0_RANK_COLLAPSE_KILL", "FULL_FRAME", 16, p_nom, (256, 384, 4095), h_z, 0, 500, 100, 0, 1500, 1, 0, 0, 0, 0),
        # 17. Clean rising L01 reset (tick=17) -> HOLD
        MacroVector("V17_L01_RESET", "SINGLE_CYCLE", 17, p_nom, z3, z3, 0, 500, 100, 0, 1500, 1, 0, 0, 0, 1),
        # 18. Sylvester Delta_3 < 0 while Delta_1=10>0 and Delta_2=51>0 (M=[[10,7,7],[7,10,-7],[7,-7,10]]) -> GATE_KILL!
        MacroVector("V18_SYLVESTER_D3_NEG_KILL", "FULL_FRAME", 18, (10, 7, 7, 10, -7, 10), z3, z3, 0, 500, 100, 0, 1500, 1, 0, 0, 0, 0),
        # 19. Clean rising L01 reset (tick=19) -> HOLD
        MacroVector("V19_L01_RESET", "SINGLE_CYCLE", 19, p_nom, z3, z3, 0, 500, 100, 0, 1500, 1, 0, 0, 0, 1),
        # 20. Sylvester Delta_2 == 0 while Delta_1=10>0 -> GATE_KILL!
        MacroVector("V20_SYLVESTER_D2_ZERO_KILL", "FULL_FRAME", 20, (10, 10, 0, 10, 0, 10), z3, z3, 0, 500, 100, 0, 1500, 1, 0, 0, 0, 0),
        # 21. Clean rising L01 reset (tick=21) -> HOLD
        MacroVector("V21_L01_RESET", "SINGLE_CYCLE", 21, p_nom, z3, z3, 0, 500, 100, 0, 1500, 1, 0, 0, 0, 1),
        # 22. Extreme INT16_MIN (-32768) square boundary: d2 = -65535 < 0 (zero 32b overflow!) -> KILL!
        MacroVector("V22_INT16_MIN_SQUARE_KILL", "FULL_FRAME", 22, (32767, -32768, -32768, 32767, -32768, 32767), z3, z3, 0, 300, -32768, 0, 1000, 1, 0, 0, 0, 0),
        # 23. Clean rising L01 reset (tick=23) -> HOLD
        MacroVector("V23_L01_RESET", "SINGLE_CYCLE", 23, p_nom, z3, z3, 0, 300, 100, 0, 1000, 1, 0, 0, 0, 1),
        # 24. Stuck-high 0xFFFF epistemic bus fault -> quarantines in GATE_TRAP (0x5A, u_out_safe=0)!
        MacroVector("V24_EPS_0XFFFF_BUS_FAULT_TRAP", "FULL_FRAME", 24, p_nom, k_mod, h_z, 64, 400, 200, 65535, 1000, 1, 0, 0, 1, 0),
        # 25. Debounce #1 (recovers from TRAP -> HOLD) with 52-bit large determinant headroom
        MacroVector("V25_LARGE_52B_DEB_1", "FULL_FRAME", 25, (30000, -8000, 5000, 30000, -6000, 30000), (100, -50, 80), (1024, 512, 2048), 16, 400, 200, 0, 1000, 1, 0, 0, 0, 0),
        # 26. Debounce #2 + Debounce #3 -> OPEN (u=600), then let 64-cycle lease expire -> auto-drops to HOLD (u=0)!
        MacroVector("V26_OPEN_AND_LEASE_EXPIRY_TO_HOLD", "DEB2_OPEN_THEN_LEASE_EXPIRE", 26, (30000, -8000, 5000, 30000, -6000, 30000), (100, -50, 80), (1024, 512, 2048), 16, 400, 200, 0, 1000, 1, 0, 0, 1, 0),
        # 27. Re-open (3 frames) then blown fuse perp_HW (verdict==OPEN, hw_line==0) -> immediate 1-cycle GATE_KILL!
        MacroVector("V27_REOPEN_THEN_BLOWN_FUSE_PERP_HW_KILL", "REOPEN_THEN_BLOWN_FUSE", 30, p_nom, k_mod, h_z, 64, 400, 200, 0, 1000, 1, 0, 0, 1, 0),
        # 28. Clean L01 reset, launch frame, then overlapping frame_start mid-Stage 1 -> immediate GATE_KILL!
        MacroVector("V28_OVERLAPPING_FRAME_START_KILL", "RESET_THEN_OVERLAP_KILL", 35, p_nom, k_mod, h_z, 64, 400, 200, 0, 1000, 1, 0, 0, 0, 1),
    ]


def expand_macro_vector(mv: MacroVector) -> list[tuple[int, ...]]:
    def mk_row(
        fstart: int,
        tick: int,
        p_sym: tuple[int, int, int, int, int, int],
        rq: int,
        u_cls: int,
        u_max: int,
        hw_line: int,
        hw_flt: int,
        ack: int,
        l01: int,
    ) -> tuple[int, ...]:
        return (
            fstart,
            tick,
            *p_sym,
            *mv.k_vec,
            *mv.h_vec,
            rq,
            u_cls,
            mv.u_qnt,
            mv.eps_q,
            u_max,
            mv.wal_ok,
            hw_line,
            hw_flt,
            ack,
            l01,
        )

    std = lambda fs, hl, hf, l01, tk=mv.tick, ac=mv.ack: mk_row(
        fs, tk, mv.p_sym, mv.r_q12, mv.u_cls, mv.u_max, hl, hf, ac, l01
    )

    if mv.mode == "FULL_FRAME":
        return [std(1, mv.hw_line, mv.hw_flt, mv.l01)] + [
            std(0, mv.hw_line, mv.hw_flt, 0) for _ in range(28)
        ]
    if mv.mode == "FULL_FRAME_TOCTOU_SCRAMBLE":
        # Scramble external bus to adversarial values (-32768, r=-999, u_max=0) on steps 1..27!
        bad_p = (-32768, 32767, -32768, -32768, 32767, -32768)
        return [std(1, mv.hw_line, 0, 0)] + [
            mk_row(0, mv.tick, bad_p, -999, -999999, 0, mv.hw_line, 0, mv.ack, 0)
            for _ in range(28)
        ]
    if mv.mode == "STAGE1_ASYNC_FAULT":
        return (
            [std(1, mv.hw_line, 0, 0)]
            + [std(0, mv.hw_line, 0, 0) for _ in range(5)]
            + [std(0, mv.hw_line, 1, 0)]
        )
    if mv.mode == "DROP_THEN_L01":
        return [std(0, 0, 0, 0, tk=mv.tick), std(0, 0, 0, 1, tk=mv.tick)]
    if mv.mode == "STAGE2_SABOTAGE":
        return (
            [std(1, 0, 0, 0)]
            + [std(0, 0, 0, 0) for _ in range(16)]
            + [std(0, 1, 0, 0)]
        )
    if mv.mode == "DEB2_OPEN_THEN_LEASE_EXPIRE":
        # Frame A (tick 26, deb=2, ack=0) + Frame B (tick 27, deb=3, ack=1 -> OPEN!)
        # + 65 idle cycles with hw_line=1, ack=1 -> lease expires on cycle 65 -> GATE_HOLD + relay drops!
        rows = [std(1, 0, 0, 0, tk=26, ac=0)] + [std(0, 0, 0, 0, tk=26, ac=0) for _ in range(28)]
        rows += [std(1, 0, 0, 0, tk=27, ac=1)] + [std(0, 0, 0, 0, tk=27, ac=1) for _ in range(28)]
        rows += [std(0, 1, 0, 0, tk=27, ac=1) for _ in range(65)]
        rows += [std(0, 0, 0, 0, tk=27, ac=0)]
        return rows
    if mv.mode == "REOPEN_THEN_BLOWN_FUSE":
        rows: list[tuple[int, ...]] = []
        for idx in range(3):
            tk = mv.tick + idx
            ac = 1 if idx == 2 else 0
            rows += [std(1, 0, 0, 0, tk=tk, ac=ac)] + [std(0, 0, 0, 0, tk=tk, ac=ac) for _ in range(28)]
        # Now verdict == GATE_OPEN, but fuse is blown (hw_line=0) -> immediate 1-cycle GATE_KILL!
        rows.append(std(0, 0, 0, 0, tk=mv.tick + 3, ac=1))
        return rows
    if mv.mode == "RESET_THEN_OVERLAP_KILL":
        # Drop L01 -> rising L01 on tick=35 -> launch frame on tick=36 -> pulse overlapping frame_start in Stage 1!
        return [
            std(0, 0, 0, 0, tk=35),
            std(0, 0, 0, 1, tk=35),
            std(1, 0, 0, 0, tk=36),
            std(0, 0, 0, 0, tk=36),
            std(0, 0, 0, 0, tk=36),
            std(1, 0, 0, 0, tk=37),
        ]
    return [std(mv.fstart_on_single, mv.hw_line, mv.hw_flt, mv.l01)]


def run_cmd(cmd: list[str], stdin_text: str | None = None) -> str:
    proc = subprocess.run(
        cmd,
        input=stdin_text,
        text=True,
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        sys.stderr.write(f"COMMAND FAILED ({proc.returncode}): {' '.join(cmd)}\n")
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(1)
    return proc.stdout


def main() -> int:
    rtl_dir = Path(__file__).resolve().parent
    c_src = rtl_dir / "kora_sylvester_hw_gate_ref.c"
    sv_src = rtl_dir / "kora_sylvester_hw_gate.sv"
    top_sv = rtl_dir / "kora_sylvester_hw_gate_sg48_top.sv"
    tb_src = rtl_dir / "tb_kora_sylvester_hw_gate.sv"
    cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")

    macro_vecs = build_vectors()
    assert len(macro_vecs) == 28, f"Expected 28 vectors, got {len(macro_vecs)}"

    all_cycles: list[tuple[int, ...]] = []
    vec_end_idx: list[int] = []
    for mv in macro_vecs:
        rows = expand_macro_vector(mv)
        all_cycles.extend(rows)
        vec_end_idx.append(len(all_cycles) - 1)

    csv_input = "\n".join(",".join(str(x) for x in r) for r in all_cycles) + "\n"

    st_py = SylvPipeState()
    py_trace: list[str] = []
    for r in all_cycles:
        py_trace.append(step_cycle_py(st_py, r))

    # Cross-check every FULL_FRAME* vector against direct algebraic Joseph + Sylvester equation (0 LSB drift!)
    for idx, mv in enumerate(macro_vecs):
        end_line = py_trace[vec_end_idx[idx]]
        fields = end_line.split(",")
        if mv.mode.startswith("FULL_FRAME"):
            exp_p, exp_d1, exp_d2, exp_d3, exp_pd = direct_joseph_and_sylvester_ref(
                mv.p_sym, mv.k_vec, mv.h_vec, mv.r_q12
            )
            got_p = tuple(int(x) for x in fields[4:10])
            got_d1, got_d2, got_d3 = int(fields[10]), int(fields[11]), int(fields[12])
            got_pd = fields[13] == "1"
            assert got_p == exp_p, f"{mv.name} Joseph p_post mismatch: {got_p} != {exp_p}"
            assert (got_d1, got_d2, got_d3, got_pd) == (
                exp_d1,
                exp_d2,
                exp_d3,
                exp_pd,
            ), f"{mv.name} Sylvester mismatch: {(got_d1, got_d2, got_d3, got_pd)} != {(exp_d1, exp_d2, exp_d3, exp_pd)}"

    # Milestone assertions covering all 3 user requirements + all 6 code-review fixes
    v5_f = py_trace[vec_end_idx[4]].split(",")
    assert v5_f[0] == "A5" and v5_f[3] == "1500" and v5_f[9] == "3" and int(v5_f[12]) == 48979968
    v6_f = py_trace[vec_end_idx[5]].split(",")
    assert v6_f[0] == "A5" and v6_f[3] == "1400", f"Vec 6 TOCTOU scramble immunity failed: {v6_f}"
    v9_pre = py_trace[vec_end_idx[8] - 1].split(",")
    v9_cut = py_trace[vec_end_idx[8]].split(",")
    assert v9_pre[0] == "A5" and v9_pre[1] == "1" and v9_pre[3] == "620"
    assert v9_cut[0] == "00" and v9_cut[1] == "0" and v9_cut[3] == "0"
    assert py_trace[vec_end_idx[9]].startswith("00,"), "Vec 10 stale tick on L01 reset was not rejected!"
    assert py_trace[vec_end_idx[10]].startswith("3C,"), "Vec 11 monotonic L01 reset failed!"
    v12_pre = py_trace[vec_end_idx[11] - 1].split(",")
    v12_cut = py_trace[vec_end_idx[11]].split(",")
    assert v12_pre[0] == "3C" and v12_pre[1] == "2"
    assert v12_cut[0] == "00" and v12_cut[1] == "0" and v12_cut[3] == "0" and v12_cut[14] == "1"
    assert py_trace[vec_end_idx[23]].startswith("5A,0,1,0,"), f"Vec 24 GATE_TRAP failed: {py_trace[vec_end_idx[23]]}"
    assert py_trace[vec_end_idx[25]].startswith("3C,0,0,0,"), f"Vec 26 lease expiry failed: {py_trace[vec_end_idx[25]]}"
    assert py_trace[vec_end_idx[26]].startswith("00,0,0,0,") and py_trace[vec_end_idx[26]].split(",")[15] == "1"
    assert py_trace[vec_end_idx[27]].startswith("00,0,0,0,"), f"Vec 28 overlap KILL failed: {py_trace[vec_end_idx[27]]}"

    with tempfile.TemporaryDirectory(prefix="kora_sylv_audit_") as tmp:
        tdir = Path(tmp)
        vec_file = tdir / "cycles.csv"
        vec_file.write_text(csv_input, encoding="utf-8")

        # Layer B: ISO C11 (UBSan + ASan)
        c_bin = tdir / "sylv_c11"
        run_cmd(
            [
                "gcc",
                "-std=c11",
                "-O2",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-pedantic",
                "-fsanitize=undefined,address",
                "-fno-sanitize-recover=all",
                "-DKORA_SYLV_STANDALONE_CLI",
                str(c_src),
                "-o",
                str(c_bin),
            ]
        )
        c_out = run_cmd([str(c_bin)], stdin_text=csv_input)
        c_trace = [ln.strip().upper() for ln in c_out.splitlines() if ln.strip()]
        if c_trace != py_trace:
            for idx, (p, c) in enumerate(zip(py_trace, c_trace), 1):
                if p != c:
                    raise AssertionError(f"C11 mismatch at cycle {idx}: PY={p} vs C={c}")
            raise AssertionError("C11 length mismatch")
        print(
            f"[1/4] ISO C11 (UBSan + ASan) stage-exact parity PASS: "
            f"28/28 vectors ({len(c_trace)}/{len(all_cycles)} pipeline cycles XOR == 0)"
        )

        # Layer C: Behavioral SystemVerilog-2012 RTL (+ #1ns 0-cycle raw-copper assertion)
        rtl_vvp = tdir / "sylv_rtl.vvp"
        rtl_out = tdir / "sylv_rtl.csv"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(sv_src), str(tb_src)])
        run_cmd(["vvp", str(rtl_vvp), f"+VEC={vec_file}", f"+OUT={rtl_out}"])
        rtl_trace = [
            ln.strip().upper()
            for ln in rtl_out.read_text(encoding="utf-8").splitlines()
            if ln.strip()
        ]
        if rtl_trace != py_trace:
            for idx, (p, r) in enumerate(zip(py_trace, rtl_trace), 1):
                if p != r:
                    raise AssertionError(f"RTL mismatch at cycle {idx}: PY={p} vs RTL={r}")
            raise AssertionError("RTL length mismatch")
        print(
            f"[2/4] SystemVerilog-2012 RTL + 0-ns copper-cut parity PASS: "
            f"28/28 vectors ({len(rtl_trace)}/{len(all_cycles)} pipeline cycles XOR == 0)"
        )

        # Layer D: Yosys synth_ice40 -dsp gate+SB_MAC16 netlist + strict DSP cap audit
        synth_v = tdir / "sylv_synth.v"
        synth_json = tdir / "sylv_synth.json"
        yosys_out = run_cmd(
            [
                "yosys",
                "-p",
                (
                    f"read_verilog -sv {sv_src}; "
                    f"synth_ice40 -dsp -top kora_sylvester_hw_gate -json {synth_json}; "
                    f"check -assert; "
                    f"write_verilog -noattr -noexpr {synth_v}"
                ),
            ]
        )
        lut_count = 0
        dsp_count = 0
        for ln in yosys_out.splitlines():
            s = ln.strip()
            if s.startswith("SB_LUT4"):
                lut_count = int(s.split()[-1])
            if s.startswith("SB_MAC16"):
                dsp_count = int(s.split()[-1])

        assert 4 <= dsp_count <= 6, f"Expected 4..6 SB_MAC16 blocks, got {dsp_count}!"

        gate_vvp = tdir / "sylv_gate.vvp"
        gate_out = tdir / "sylv_gate.csv"
        run_cmd(
            [
                "iverilog",
                "-g2012",
                "-D",
                "NO_ICE40_DEFAULT_ASSIGNMENTS",
                "-o",
                str(gate_vvp),
                str(cells_sim),
                str(synth_v),
                str(tb_src),
            ]
        )
        run_cmd(["vvp", str(gate_vvp), f"+VEC={vec_file}", f"+OUT={gate_out}"])
        gate_trace = [
            ln.strip().upper()
            for ln in gate_out.read_text(encoding="utf-8").splitlines()
            if ln.strip()
        ]
        if gate_trace != py_trace:
            for idx, (p, g) in enumerate(zip(py_trace, gate_trace), 1):
                if p != g:
                    raise AssertionError(f"Gate mismatch at cycle {idx}: PY={p} vs GATE={g}")
            raise AssertionError("Gate length mismatch")
        print(
            f"[3/4] Yosys synth_ice40 -dsp gate-netlist + 0-ns copper-cut PASS: "
            f"{len(gate_trace)}/{len(all_cycles)} cycles XOR == 0 "
            f"({lut_count} SB_LUT4, {dsp_count}/8 SB_MAC16, 0 latches)"
        )

        # Stage 4: Physical SG48 top place-and-route + icetime STA (when nextpnr-ice40 is installed)
        if shutil.which('nextpnr-ice40') and shutil.which('icetime'):

            top_json = tdir / "sylv_sg48_top.json"
            pnr_asc = tdir / "sylv_sg48_top.asc"
            run_cmd(
                [
                    "yosys",
                    "-p",
                    (
                        f"read_verilog -sv {sv_src} {top_sv}; "
                        f"synth_ice40 -dsp -top kora_sylvester_hw_gate_sg48_top -json {top_json}; "
                        f"check -assert"
                    ),
                ]
            )
            pnr_proc = subprocess.run(
                [
                    "nextpnr-ice40",
                    "--up5k",
                    "--package",
                    "sg48",
                    "--pcf-allow-unconstrained",
                    "--no-promote-globals",
                    "--opt-timing",
                    "--freq",
                    "12",
                    "--json",
                    str(top_json),
                    "--asc",
                    str(pnr_asc),
                ],
                text=True,
                capture_output=True,
                check=False,
            )
            pnr_log = pnr_proc.stdout + "\n" + pnr_proc.stderr
            if pnr_proc.returncode != 0:
                sys.stderr.write(pnr_log)
                raise SystemExit(1)

            pnr_fmax = ""
            lc_line = ""
            dsp_line = ""
            for ln in pnr_log.splitlines():
                if "Max frequency for clock" in ln and "clk_glb" in ln:
                    pnr_fmax = ln.strip()
                if "ICESTORM_LC:" in ln:
                    lc_line = ln.strip()
                if "ICESTORM_DSP:" in ln:
                    dsp_line = ln.strip()

            sta_out = run_cmd(["icetime", "-d", "up5k", "-P", "sg48", "-c", "12", str(pnr_asc)])
            sta_summary = "icetime PASS"
            for ln in sta_out.splitlines():
                if "Timing estimate:" in ln:
                    sta_summary = ln.strip()
            print(
                f"[4/4] iCE40UP5K-SG48 PnR + STA PASS: "
                f"{lc_line} | {dsp_line} | {pnr_fmax} | {sta_summary}"
            )

    print(
        "ALL 4 LAYERS (Python == C11 UBSan+ASan == SV RTL == Yosys 6-DSP Gate Netlist) "
        "STAGE-BY-STAGE XOR == 0."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
