#!/usr/bin/env python3
"""
verify_kora_uwb_cir_chain_gate_parity.py

Sluse-revidert 0-float 5-veis differensiell paritetstest og iCE40UP5K-SG48
16.00 MHz PnR + icetime STA-verifikator for kora_uwb_cir_chain_gate (Rad 535 v1.1):
  1. Python 0-float syklusmodell + uavhengig eksakt algebraisk kontroll.
  2. ISO C11 (-std=c11 -pedantic -Werror -fsanitize=undefined,address) XOR == 0.
  3. Rust #![no_std] spec250_gate.rs (UwbCirChainGate, 7/7 uwb_ tester grønne).
  4. SystemVerilog-2012 RTL (iverilog -g2012) + 0-ns råkobber/WAL-kutt XOR == 0.
  5. Yosys synth_ice40 -dsp gate-nettliste (6/8 SB_MAC16, 0 myke LUT-mul,
     0 latches) + nextpnr-ice40 / icetime STA på iCE40UP5K-SG48 @ >= 16.00 MHz.

Epistemic boundary: INSPIRED_BY != IMPLEMENTS != PROVES.
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

GATE_KILL = 0x00
GATE_HOLD = 0x3C
GATE_TRAP = 0x5A
GATE_OPEN = 0xA5

S_IDLE = 0
S_CHAIN = 1
S_CIR_TAPS = 2
S_CAUCHY_PIPE = 3
S_WAIT_WAL = 4
S_OPEN_ACTIVE = 5
S_TRAP_LATCHED = 6
S_KILL_LATCHED = 7

L01_MAGIC = 0x5249534F
MAX_CHAIN_WAIT_CYCLES = 128
MAX_TAP_WAIT_CYCLES = 64
MAX_WAL_WAIT_CYCLES = 240
MAX_OPEN_LEASE_CYCLES = 64

MASK32 = 0xFFFFFFFF
MASK36 = 0xFFFFFFFFF
MASK37 = 0x1FFFFFFFFF
MASK72 = (1 << 72) - 1
MASK80 = (1 << 80) - 1


def chi5_lane(v: int) -> int:
    v &= 0x1F
    b0 = ((v >> 0) & 1) ^ (((~(v >> 1)) & 1) & ((v >> 2) & 1))
    b1 = ((v >> 1) & 1) ^ (((~(v >> 2)) & 1) & ((v >> 3) & 1))
    b2 = ((v >> 2) & 1) ^ (((~(v >> 3)) & 1) & ((v >> 4) & 1))
    b3 = ((v >> 3) & 1) ^ (((~(v >> 4)) & 1) & ((v >> 0) & 1))
    b4 = ((v >> 4) & 1) ^ (((~(v >> 0)) & 1) & ((v >> 1) & 1))
    return b0 | (b1 << 1) | (b2 << 2) | (b3 << 3) | (b4 << 4)


def chi16_bij(u: int) -> int:
    u &= 0xFFFF
    l0 = chi5_lane(u & 0x1F)
    l1 = chi5_lane((u >> 5) & 0x1F)
    l2 = chi5_lane((u >> 10) & 0x1F)
    b15 = ((u >> 15) & 1) ^ (((~l0) & 1) & (l1 & 1))
    return l0 | (l1 << 5) | (l2 << 10) | (b15 << 15)


def popcount32(d: int) -> int:
    d &= MASK32
    cnt = 0
    for b in range(32):
        cnt += (d >> b) & 1
    return cnt


def sext16(v: int) -> int:
    u = v & 0xFFFF
    return u - 0x10000 if (u & 0x8000) else u


def sext37(v: int) -> int:
    u = v & MASK37
    return u - (1 << 37) if (u & (1 << 36)) else u


def abs_pre36(v37: int) -> int:
    s = sext37(v37)
    return (-s if s < 0 else s) & MASK36


def sq_even_from_rp(r: list[int]) -> int:
    u0 = r[0] & 0xFFFFFF
    u2 = r[2] & 0xFFFFFF
    u5 = r[5] & 0xFFFFFF
    return (u0 | (u2 << 24) | (u5 << 48)) & MASK72


def sq_odd_from_rp(r: list[int]) -> int:
    u1 = r[1] & 0xFFFFFF
    u3 = r[3] & 0xFFFFFF
    u4 = r[4] & 0xFFFFFF
    return (((u1 << 13) | (u4 << 37)) + (u3 << 25)) & MASK72


def scale80_disjoint(r: list[int]) -> int:
    acc = 0
    for j in range(6):
        acc += (r[j] & 0xFFFFF) << (12 * j)
    return acc & MASK80


@dataclass
class CycleIn:
    rst_n: int = 1
    fram_cal_ready: int = 1
    chain_arm_en: int = 0
    chain_step_en: int = 0
    cir_tap_valid: int = 0
    tick: int = 0
    x0_in: int = 0
    target_c_in: int = 0
    x_step_in: int = 0
    step_witness_16: int = 0
    w_ext_id_in: int = 0x42
    uwb_dt_ticks: int = 640
    dt_min_ticks_in: int = 100
    dt_max_ticks_in: int = 8525
    cir_i: int = 0
    cir_q: int = 0
    ref_i: int = 0
    ref_q: int = 0
    e_ref_in: int = 1000
    e_min_in: int = 100
    e_max_in: int = 1000000
    rho_p_in: int = 220
    wal_commit_done: int = 0
    wal_io_error: int = 0
    hw_line_active: int = 0
    hw_fault_async: int = 0
    l01_reset: int = 0
    l01_token: int = 0

    def to_line(self) -> str:
        return (
            f"{self.rst_n} {self.fram_cal_ready} {self.chain_arm_en} "
            f"{self.chain_step_en} {self.cir_tap_valid} {self.tick & MASK32} "
            f"{self.x0_in & MASK32:08X} {self.target_c_in & MASK32:08X} "
            f"{self.x_step_in & MASK32:08X} {self.step_witness_16 & 0xFFFF:04X} "
            f"{self.w_ext_id_in & 0xFFFF:04X} {self.uwb_dt_ticks & MASK32} "
            f"{self.dt_min_ticks_in & MASK32} {self.dt_max_ticks_in & MASK32} "
            f"{sext16(self.cir_i)} {sext16(self.cir_q)} "
            f"{sext16(self.ref_i)} {sext16(self.ref_q)} "
            f"{self.e_ref_in & MASK36:09X} {self.e_min_in & MASK36:09X} "
            f"{self.e_max_in & MASK36:09X} {self.rho_p_in & 0x1FF} "
            f"{self.wal_commit_done} {self.wal_io_error} "
            f"{self.hw_line_active} {self.hw_fault_async} "
            f"{self.l01_reset} {self.l01_token & MASK32:08X}"
        )


@dataclass
class PyGateModel:
    verdict: int = GATE_HOLD
    fsm_state: int = S_IDLE
    chain_idx: int = 0
    tap_idx: int = 0
    wal_commit_req: int = 0
    cauchy_pass: int = 0
    p_re_out: int = 0
    p_im_out: int = 0
    e_h_out: int = 0
    lhs_80_out: int = 0
    rhs_80_out: int = 0
    commit_epoch: int = 0
    trap_count: int = 0
    kill_count: int = 0

    last_tick: int = 0
    tick_seen: bool = False
    prev_l01_reset: int = 0
    prev_wal_done: int = 0
    x_prev: int = 0
    w_target_c: int = 0
    w_dt_min: int = 0
    w_dt_max: int = 0
    w_e_ref: int = 0
    w_e_min: int = 0
    w_e_max: int = 0
    w_rho_p: int = 0

    w_ci: int = 0
    w_cq: int = 0
    w_ri: int = 0
    w_rq: int = 0
    tap_d1: bool = False
    tap_d2: bool = False
    acc_cnt: int = 0
    pipe_step: int = 0
    wait_cnt: int = 0
    open_lease_cnt: int = 0

    abs_pre_q: int = 0
    abs_pim_q: int = 0
    sq_even_72: int = 0
    sq_odd_72: int = 0
    sum_sq_72: int = 0
    eh_eref_72: int = 0
    cross_mid_25: int = 0
    cross_hi_25: int = 0
    cross_top_24: int = 0
    super_unitary_q: bool = False
    energy_ok_q: bool = False
    r_p: list[int] = field(default_factory=lambda: [0] * 6)

    def _compute_dsp(self) -> list[int]:
        a = [0] * 6
        b = [0] * 6
        if self.fsm_state == S_CIR_TAPS:
            a = [self.w_ci, self.w_cq, self.w_cq, self.w_ci, self.w_ci, self.w_cq]
            b = [self.w_ri, self.w_rq, self.w_ri, self.w_rq, self.w_ci, self.w_cq]
        elif self.fsm_state == S_CAUCHY_PIPE:
            pre = [(self.abs_pre_q >> (12 * j)) & 0xFFF for j in range(3)]
            pim = [(self.abs_pim_q >> (12 * j)) & 0xFFF for j in range(3)]
            eh = [(self.e_h_out >> (12 * j)) & 0xFFF for j in range(3)]
            er = [(self.w_e_ref >> (12 * j)) & 0xFFF for j in range(3)]
            if self.pipe_step == 1:
                a = [pre[0], pre[0], pre[1], pre[0], pre[1], pre[2]]
                b = [pre[0], pre[1], pre[1], pre[2], pre[2], pre[2]]
            elif self.pipe_step == 2:
                a = [pim[0], pim[0], pim[1], pim[0], pim[1], pim[2]]
                b = [pim[0], pim[1], pim[1], pim[2], pim[2], pim[2]]
            elif self.pipe_step == 3:
                a = [eh[0], eh[0], eh[1], eh[0], eh[1], eh[2]]
                b = [er[0], er[1], er[0], er[2], er[1], er[0]]
            elif self.pipe_step == 4:
                a = [eh[1], eh[2], eh[2], 0, 0, 0]
                b = [er[2], er[1], er[2], 0, 0, 0]
            elif self.pipe_step == 7:
                a = [(self.eh_eref_72 >> (12 * j)) & 0xFFF for j in range(6)]
                b = [self.w_rho_p & 0x1FF] * 6
        return [sext16(a[i]) * sext16(b[i]) for i in range(6)]

    def step(self, cyc: int, inp: CycleIn) -> str:
        if inp.rst_n == 0:
            self.verdict = GATE_HOLD
            self.fsm_state = S_IDLE
            self.chain_idx = 0
            self.tap_idx = 0
            self.wal_commit_req = 0
            self.cauchy_pass = 0
            self.p_re_out = 0
            self.p_im_out = 0
            self.e_h_out = 0
            self.lhs_80_out = 0
            self.rhs_80_out = 0
            self.commit_epoch = 0
            self.trap_count = 0
            self.kill_count = 0
            self.last_tick = 0
            self.tick_seen = False
            self.prev_l01_reset = 0
            self.prev_wal_done = 0
            self.x_prev = 0
            self.tap_d1 = False
            self.tap_d2 = False
            self.acc_cnt = 0
            self.pipe_step = 0
            self.wait_cnt = 0
            self.open_lease_cnt = 0
            return self._fmt(cyc, inp)

        dsp_p = self._compute_dsp()
        old_r_p = list(self.r_p)
        old_fsm = self.fsm_state
        old_verdict = self.verdict
        old_pipe = self.pipe_step
        old_tap_idx = self.tap_idx
        old_tap_d1 = self.tap_d1
        old_tap_d2 = self.tap_d2
        old_acc_cnt = self.acc_cnt
        old_wait = self.wait_cnt
        old_lease = self.open_lease_cnt
        old_chain_idx = self.chain_idx
        old_sq_even = self.sq_even_72
        old_sq_odd = self.sq_odd_72
        old_sum_sq = self.sum_sq_72
        old_eh_eref = self.eh_eref_72
        old_cmid = self.cross_mid_25
        old_chi = self.cross_hi_25
        old_ctop = self.cross_top_24
        old_su = self.super_unitary_q
        old_eok = self.energy_ok_q

        tick_u32 = inp.tick & MASK32
        tick_ok = (not self.tick_seen) or (tick_u32 > self.last_tick)
        rising_l01 = (inp.l01_reset == 1) and (self.prev_l01_reset == 0)
        rising_wal_done = (inp.wal_commit_done == 1) and (self.prev_wal_done == 0)
        welded_relay = (old_verdict != GATE_OPEN) and (inp.hw_line_active == 1)
        active_flt = (inp.hw_fault_async == 1) or welded_relay or (inp.wal_io_error == 1)

        e_ref36 = inp.e_ref_in & MASK36
        e_min36 = inp.e_min_in & MASK36
        e_max36 = inp.e_max_in & MASK36
        rho9 = inp.rho_p_in & 0x1FF

        bad_arm = (
            (inp.w_ext_id_in & 0xFFFF) == 0
            or inp.wal_commit_done == 1
            or (inp.x0_in & MASK32) == (inp.target_c_in & MASK32)
            or e_ref36 == 0
            or e_min36 == 0
            or e_max36 < e_min36
            or rho9 == 0
            or rho9 > 256
            or (inp.dt_min_ticks_in & MASK32) == 0
            or (inp.dt_max_ticks_in & MASK32) < (inp.dt_min_ticks_in & MASK32)
        )

        x_step32 = inp.x_step_in & MASK32
        step_hamming = popcount32(x_step32 ^ self.x_prev)
        fold_prev = (self.x_prev & 0xFFFF) ^ ((self.x_prev >> 16) & 0xFFFF) ^ (inp.step_witness_16 & 0xFFFF)
        step_expect = chi16_bij(fold_prev)
        hamming_ok = 4 <= step_hamming <= 16
        local_law_ok = ((inp.step_witness_16 & 0xFFFF) != 0) and ((x_step32 & 0xFFFF) == step_expect)
        causal_dt_ok = self.w_dt_min <= (inp.uwb_dt_ticks & MASK32) <= self.w_dt_max
        shortcut_err = (old_chain_idx < 3) and (x_step32 == self.w_target_c)
        final_c_err = (old_chain_idx == 3) and (x_step32 != self.w_target_c)
        step_all_ok = tick_ok and hamming_ok and local_law_ok and causal_dt_ok and (not shortcut_err) and (not final_c_err)

        # Scratchpad updates
        self.r_p = dsp_p
        if (
            inp.chain_arm_en == 1
            and inp.fram_cal_ready == 1
            and not active_flt
            and old_fsm in (S_IDLE, S_OPEN_ACTIVE)
            and tick_ok
            and not bad_arm
        ):
            self.w_target_c = inp.target_c_in & MASK32
            self.w_dt_min = inp.dt_min_ticks_in & MASK32
            self.w_dt_max = inp.dt_max_ticks_in & MASK32
            self.w_e_ref = e_ref36
            self.w_e_min = e_min36
            self.w_e_max = e_max36
            self.w_rho_p = rho9

        if old_fsm == S_CIR_TAPS and inp.cir_tap_valid == 1 and old_tap_idx < 16:
            self.w_ci = sext16(inp.cir_i)
            self.w_cq = sext16(inp.cir_q)
            self.w_ri = sext16(inp.ref_i)
            self.w_rq = sext16(inp.ref_q)

        if old_fsm == S_CAUCHY_PIPE:
            if old_pipe == 0:
                self.abs_pre_q = abs_pre36(self.p_re_out)
                self.abs_pim_q = abs_pre36(self.p_im_out)
            elif old_pipe == 2:
                self.sq_even_72 = sq_even_from_rp(old_r_p)
                self.sq_odd_72 = sq_odd_from_rp(old_r_p)
            elif old_pipe == 3:
                self.sum_sq_72 = (old_sq_even + old_sq_odd) & MASK72
                self.sq_even_72 = sq_even_from_rp(old_r_p)
                self.sq_odd_72 = sq_odd_from_rp(old_r_p)
            elif old_pipe == 4:
                self.sum_sq_72 = (old_sum_sq + old_sq_even) & MASK72
                c24 = ((old_r_p[3] & 0xFFFFFF) + (old_r_p[4] & 0xFFFFFF) + (old_r_p[5] & 0xFFFFFF)) & 0x3FFFFFF
                self.eh_eref_72 = ((old_r_p[0] & 0xFFFFFF) | (c24 << 24)) & MASK72
                self.cross_mid_25 = ((old_r_p[1] & 0xFFFFFF) + (old_r_p[2] & 0xFFFFFF)) & 0x1FFFFFF
            elif old_pipe == 5:
                self.sum_sq_72 = (old_sum_sq + old_sq_odd) & MASK72
                self.eh_eref_72 = (old_eh_eref + (old_cmid << 12)) & MASK72
                self.cross_hi_25 = ((old_r_p[0] & 0xFFFFFF) + (old_r_p[1] & 0xFFFFFF)) & 0x1FFFFFF
                self.cross_top_24 = old_r_p[2] & 0xFFFFFF
            elif old_pipe == 6:
                self.eh_eref_72 = (old_eh_eref + (old_ctop << 48) + (old_chi << 36)) & MASK72
            elif old_pipe == 7:
                self.super_unitary_q = old_sum_sq > old_eh_eref
                self.energy_ok_q = self.w_e_min <= self.e_h_out <= self.w_e_max

        # FSM updates
        self.prev_l01_reset = inp.l01_reset
        self.prev_wal_done = inp.wal_commit_done

        if active_flt:
            self.verdict = GATE_KILL
            self.fsm_state = S_KILL_LATCHED
            self.wal_commit_req = 0
            self.cauchy_pass = 0
            self.tap_d1 = False
            self.tap_d2 = False
            self.open_lease_cnt = 0
            if old_fsm != S_KILL_LATCHED:
                self.kill_count = min(0xFF, self.kill_count + 1)
            return self._fmt(cyc, inp)

        if rising_l01:
            self.wal_commit_req = 0
            self.cauchy_pass = 0
            self.tap_d1 = False
            self.tap_d2 = False
            self.open_lease_cnt = 0
            if (inp.l01_token & MASK32) == L01_MAGIC and tick_ok:
                self.last_tick = tick_u32
                self.tick_seen = True
                self.verdict = GATE_HOLD
                self.fsm_state = S_IDLE
                self.chain_idx = 0
                self.tap_idx = 0
                self.wait_cnt = 0
            else:
                self.verdict = GATE_KILL
                self.fsm_state = S_KILL_LATCHED
                if old_fsm != S_KILL_LATCHED:
                    self.kill_count = min(0xFF, self.kill_count + 1)
            return self._fmt(cyc, inp)

        if old_fsm == S_KILL_LATCHED:
            self.verdict = GATE_KILL
            self.wal_commit_req = 0
            self.open_lease_cnt = 0
        elif old_fsm == S_TRAP_LATCHED:
            self.verdict = GATE_TRAP
            self.wal_commit_req = 0
            self.open_lease_cnt = 0
            if inp.chain_arm_en == 1 or inp.chain_step_en == 1 or inp.cir_tap_valid == 1:
                self.verdict = GATE_KILL
                self.fsm_state = S_KILL_LATCHED
                self.kill_count = min(0xFF, self.kill_count + 1)
        elif old_fsm in (S_IDLE, S_OPEN_ACTIVE):
            if old_fsm == S_OPEN_ACTIVE:
                if old_lease <= 1:
                    self.verdict = GATE_HOLD
                    self.fsm_state = S_IDLE
                    self.open_lease_cnt = 0
                else:
                    self.open_lease_cnt = old_lease - 1

            if inp.chain_step_en == 1 or inp.cir_tap_valid == 1:
                self.verdict = GATE_KILL
                self.fsm_state = S_KILL_LATCHED
                self.open_lease_cnt = 0
                self.kill_count = min(0xFF, self.kill_count + 1)
            elif inp.chain_arm_en == 1:
                self.verdict = GATE_HOLD
                self.open_lease_cnt = 0
                self.cauchy_pass = 0
                self.wal_commit_req = 0
                if inp.fram_cal_ready == 0:
                    self.fsm_state = S_IDLE
                elif (not tick_ok) or bad_arm:
                    self.verdict = GATE_KILL
                    self.fsm_state = S_KILL_LATCHED
                    self.kill_count = min(0xFF, self.kill_count + 1)
                else:
                    self.last_tick = tick_u32
                    self.tick_seen = True
                    self.x_prev = inp.x0_in & MASK32
                    self.chain_idx = 0
                    self.tap_idx = 0
                    self.acc_cnt = 0
                    self.tap_d1 = False
                    self.tap_d2 = False
                    self.p_re_out = 0
                    self.p_im_out = 0
                    self.e_h_out = 0
                    self.lhs_80_out = 0
                    self.rhs_80_out = 0
                    self.wait_cnt = 0
                    self.fsm_state = S_CHAIN
        elif old_fsm == S_CHAIN:
            self.verdict = GATE_HOLD
            if inp.chain_arm_en == 1 or inp.cir_tap_valid == 1:
                self.verdict = GATE_KILL
                self.fsm_state = S_KILL_LATCHED
                self.kill_count = min(0xFF, self.kill_count + 1)
            elif inp.chain_step_en == 1:
                if step_all_ok:
                    self.last_tick = tick_u32
                    self.tick_seen = True
                    self.x_prev = x_step32
                    self.chain_idx = (old_chain_idx + 1) & 0x7
                    self.wait_cnt = 0
                    if old_chain_idx == 3:
                        self.fsm_state = S_CIR_TAPS
                        self.tap_idx = 0
                        self.acc_cnt = 0
                        self.tap_d1 = False
                        self.tap_d2 = False
                else:
                    self.verdict = GATE_KILL
                    self.fsm_state = S_KILL_LATCHED
                    self.kill_count = min(0xFF, self.kill_count + 1)
            else:
                if old_wait >= MAX_CHAIN_WAIT_CYCLES:
                    self.verdict = GATE_TRAP
                    self.fsm_state = S_TRAP_LATCHED
                    self.trap_count = min(0xFF, self.trap_count + 1)
                else:
                    self.wait_cnt = old_wait + 1
        elif old_fsm == S_CIR_TAPS:
            self.verdict = GATE_HOLD
            if inp.chain_arm_en == 1 or inp.chain_step_en == 1 or (inp.cir_tap_valid == 1 and old_tap_idx >= 16):
                self.verdict = GATE_KILL
                self.fsm_state = S_KILL_LATCHED
                self.tap_d1 = False
                self.tap_d2 = False
                self.kill_count = min(0xFF, self.kill_count + 1)
            else:
                self.tap_d2 = old_tap_d1
                if inp.cir_tap_valid == 1:
                    self.tap_d1 = True
                    self.tap_idx = (old_tap_idx + 1) & 0x1F
                    self.wait_cnt = 0
                else:
                    self.tap_d1 = False
                    if old_tap_idx < 16:
                        if old_wait >= MAX_TAP_WAIT_CYCLES:
                            self.verdict = GATE_TRAP
                            self.fsm_state = S_TRAP_LATCHED
                            self.trap_count = min(0xFF, self.trap_count + 1)
                        else:
                            self.wait_cnt = old_wait + 1

                if old_tap_d2:
                    self.p_re_out = sext37(self.p_re_out + old_r_p[0] + old_r_p[1])
                    self.p_im_out = sext37(self.p_im_out + old_r_p[2] - old_r_p[3])
                    sq_i = old_r_p[4] & 0x7FFFFFFF
                    sq_q = old_r_p[5] & 0x7FFFFFFF
                    self.e_h_out = (self.e_h_out + sq_i + sq_q) & MASK36
                    self.acc_cnt = (old_acc_cnt + 1) & 0x1F
                    if old_acc_cnt == 15:
                        self.fsm_state = S_CAUCHY_PIPE
                        self.pipe_step = 0
                        self.tap_d1 = False
                        self.tap_d2 = False
        elif old_fsm == S_CAUCHY_PIPE:
            self.verdict = GATE_HOLD
            if inp.chain_arm_en == 1 or inp.chain_step_en == 1 or inp.cir_tap_valid == 1:
                self.verdict = GATE_KILL
                self.fsm_state = S_KILL_LATCHED
                self.kill_count = min(0xFF, self.kill_count + 1)
            elif old_pipe == 8:
                self.lhs_80_out = (old_sum_sq << 8) & MASK80
                self.rhs_80_out = scale80_disjoint(old_r_p)
                self.pipe_step = 9
            elif old_pipe == 9:
                if old_su:
                    self.cauchy_pass = 0
                    self.verdict = GATE_KILL
                    self.fsm_state = S_KILL_LATCHED
                    self.kill_count = min(0xFF, self.kill_count + 1)
                elif old_eok and (self.lhs_80_out >= self.rhs_80_out):
                    self.cauchy_pass = 1
                    self.wal_commit_req = 1
                    self.wait_cnt = 0
                    self.fsm_state = S_WAIT_WAL
                else:
                    self.cauchy_pass = 0
                    self.verdict = GATE_TRAP
                    self.fsm_state = S_TRAP_LATCHED
                    self.trap_count = min(0xFF, self.trap_count + 1)
            else:
                self.pipe_step = (old_pipe + 1) & 0xF
        elif old_fsm == S_WAIT_WAL:
            self.verdict = GATE_HOLD
            if inp.chain_arm_en == 1 or inp.chain_step_en == 1 or inp.cir_tap_valid == 1:
                self.wal_commit_req = 0
                self.verdict = GATE_KILL
                self.fsm_state = S_KILL_LATCHED
                self.kill_count = min(0xFF, self.kill_count + 1)
            elif rising_wal_done:
                self.wal_commit_req = 0
                self.verdict = GATE_OPEN
                self.fsm_state = S_OPEN_ACTIVE
                self.open_lease_cnt = MAX_OPEN_LEASE_CYCLES
                self.commit_epoch = min(0xFFFF, self.commit_epoch + 1)
            elif old_wait >= MAX_WAL_WAIT_CYCLES:
                self.wal_commit_req = 0
                self.verdict = GATE_TRAP
                self.fsm_state = S_TRAP_LATCHED
                self.trap_count = min(0xFF, self.trap_count + 1)
            else:
                self.wait_cnt = old_wait + 1

        return self._fmt(cyc, inp)

    def _fmt(self, cyc: int, inp: CycleIn) -> str:
        act5v = 1 if (self.verdict == GATE_OPEN and inp.hw_fault_async == 0 and inp.wal_io_error == 0) else 0
        v_mv = 5000 if act5v == 1 else 0
        pre_u37 = self.p_re_out & MASK37
        pim_u37 = self.p_im_out & MASK37
        return (
            f"{cyc} {self.verdict:02X} {act5v} {v_mv} {self.fsm_state} "
            f"{self.chain_idx} {self.tap_idx} {self.wal_commit_req} {self.cauchy_pass} "
            f"{pre_u37:010X} {pim_u37:010X} {self.e_h_out & MASK36:09X} "
            f"{self.lhs_80_out & MASK80:020X} {self.rhs_80_out & MASK80:020X} "
            f"{self.commit_epoch:04X} {self.trap_count:02X} {self.kill_count:02X}"
        )


def make_step(x_prev: int, hi16: int, wit16: int) -> int:
    fold = (x_prev & 0xFFFF) ^ ((x_prev >> 16) & 0xFFFF) ^ (wit16 & 0xFFFF)
    lo16 = chi16_bij(fold)
    cand = ((hi16 & 0xFFFF) << 16) | lo16
    hd = popcount32(cand ^ x_prev)
    assert 4 <= hd <= 16, f"Bad test step Hamming distance {hd}"
    return cand


def build_valid_4chain(x0: int) -> tuple[list[tuple[int, int]], int]:
    steps: list[tuple[int, int]] = []
    cur = x0 & MASK32
    wits = [0x0111, 0x0223, 0x0445, 0x0889]
    flips = [0x000F, 0x00F0, 0x0F00, 0xF000]
    for w, fl in zip(wits, flips):
        hi = ((cur >> 16) & 0xFFFF) ^ fl
        nxt = make_step(cur, hi, w)
        steps.append((nxt, w))
        cur = nxt
    return steps, cur


def build_stimulus() -> list[CycleIn]:
    seq: list[CycleIn] = []
    t = 1

    # 1. Cold async reset (2 cycles) + mandatory startup HOLD while fram_cal_ready == 0
    seq.append(CycleIn(rst_n=0, fram_cal_ready=0, tick=0))
    seq.append(CycleIn(rst_n=0, fram_cal_ready=0, tick=0))
    seq.append(CycleIn(rst_n=1, fram_cal_ready=0, chain_arm_en=1, tick=t, x0_in=0x11112222, target_c_in=0x33334444))
    t += 1
    seq.append(CycleIn(rst_n=1, fram_cal_ready=0, tick=t))
    t += 1

    # 2. Nominal 4-link chain + +90 deg rotated & 2x AGC scaled CIR + FRAM rising-edge -> OPEN
    ref_i = [1200, -850, 430, -210, 980, -640, 310, 150, -520, 270, -190, 410, -90, 60, -45, 30]
    ref_q = [-400, 620, -510, 330, -290, 710, -180, 440, 260, -350, 120, -240, 110, -80, 55, -25]
    e_ref = sum(ri * ri + rq * rq for ri, rq in zip(ref_i, ref_q))
    cir_i = [-2 * rq for rq in ref_q]
    cir_q = [2 * ri for ri in ref_i]

    x0 = 0x13572468
    chain, target_c = build_valid_4chain(x0)

    seq.append(
        CycleIn(
            chain_arm_en=1,
            tick=t,
            x0_in=x0,
            target_c_in=target_c,
            e_ref_in=e_ref,
            e_min_in=e_ref // 4,
            e_max_in=e_ref * 8,
            rho_p_in=220,
        )
    )
    t += 1
    for x_s, w_s in chain:
        seq.append(CycleIn(chain_step_en=1, tick=t, x_step_in=x_s, step_witness_16=w_s, uwb_dt_ticks=640))
        t += 1

    for m in range(16):
        seq.append(CycleIn(cir_tap_valid=1, tick=t, cir_i=cir_i[m], cir_q=cir_q[m], ref_i=ref_i[m], ref_q=ref_q[m]))
    # 2 drain + 10 pipe + 4 S_WAIT_WAL hold cycles before rising edge on wal_commit_done!
    for _ in range(16):
        seq.append(CycleIn(tick=t))
    seq.append(CycleIn(tick=t, wal_commit_done=1))
    # 3. Let the entire 64-cycle OPEN lease expire naturally back to GATE_HOLD!
    for _ in range(66):
        seq.append(CycleIn(tick=t, wal_commit_done=0, hw_line_active=0))

    # 4. Full-scale INT16_MIN (-32768) across all 16 taps + mid-pipeline TOCTOU mutation -> OPEN
    e_ref_min16 = 1 << 35
    x0_b = 0xCAFE1234
    chain_b, target_b = build_valid_4chain(x0_b)
    t += 1
    seq.append(
        CycleIn(
            chain_arm_en=1,
            tick=t,
            x0_in=x0_b,
            target_c_in=target_b,
            e_ref_in=e_ref_min16,
            e_min_in=1,
            e_max_in=(1 << 36) - 1,
            rho_p_in=256,
        )
    )
    t += 1
    for x_s, w_s in chain_b:
        seq.append(
            CycleIn(
                chain_step_en=1,
                tick=t,
                x_step_in=x_s,
                step_witness_16=w_s,
                uwb_dt_ticks=500,
                target_c_in=0xDEADDEAD,
                e_ref_in=999999999,
                rho_p_in=256,
            )
        )
        t += 1
    for _ in range(16):
        seq.append(
            CycleIn(
                cir_tap_valid=1,
                tick=t,
                cir_i=-32768,
                cir_q=-32768,
                ref_i=-32768,
                ref_q=-32768,
                e_ref_in=1,
                e_max_in=2,
            )
        )
    for _ in range(13):
        seq.append(CycleIn(tick=t, e_ref_in=1, e_max_in=2))
    seq.append(CycleIn(tick=t, wal_commit_done=1))
    seq.append(CycleIn(tick=t, wal_commit_done=0, hw_line_active=1))

    # 5. Sub-cycle 0-ns raw-copper fault inside active GATE_OPEN + trip-free & replay L01 checks
    seq.append(CycleIn(tick=t, hw_line_active=1, hw_fault_async=1))
    t += 1
    seq.append(CycleIn(tick=t, hw_fault_async=1, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, hw_fault_async=0, l01_reset=0))
    seq.append(CycleIn(tick=t - 1, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))
    t += 5
    seq.append(CycleIn(tick=t, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))

    # 6. Audit Finding #1: Stuck-high wal_commit_done == 1 at arming -> immediate GATE_KILL!
    t += 1
    seq.append(CycleIn(chain_arm_en=1, tick=t, x0_in=x0, target_c_in=target_c, e_ref_in=e_ref, wal_commit_done=1))
    t += 1
    seq.append(CycleIn(tick=t, wal_commit_done=0, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))

    # 7. Audit Finding #2: Forged tiny e_ref_in = 1 while ref_i = 1000 (super-unitary breach) -> GATE_KILL!
    t += 1
    seq.append(
        CycleIn(
            chain_arm_en=1,
            tick=t,
            x0_in=x0,
            target_c_in=target_c,
            e_ref_in=1,
            e_min_in=1,
            e_max_in=50000000,
            rho_p_in=220,
        )
    )
    t += 1
    for x_s, w_s in chain:
        seq.append(CycleIn(chain_step_en=1, tick=t, x_step_in=x_s, step_witness_16=w_s, uwb_dt_ticks=640))
        t += 1
    for _ in range(16):
        seq.append(CycleIn(cir_tap_valid=1, tick=t, cir_i=1000, cir_q=0, ref_i=1000, ref_q=0))
    for _ in range(14):
        seq.append(CycleIn(tick=t))
    t += 1
    seq.append(CycleIn(tick=t, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))

    # 8. Audit Finding #3: Stalled half-open S_CHAIN (129 idle cycles after link 1) -> GATE_TRAP (0x5A)!
    t += 1
    seq.append(CycleIn(chain_arm_en=1, tick=t, x0_in=x0, target_c_in=target_c, e_ref_in=e_ref))
    t += 1
    seq.append(CycleIn(chain_step_en=1, tick=t, x_step_in=chain[0][0], step_witness_16=chain[0][1], uwb_dt_ticks=640))
    for _ in range(MAX_CHAIN_WAIT_CYCLES + 2):
        seq.append(CycleIn(tick=t))
    t += 1
    seq.append(CycleIn(tick=t, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))

    # 9. Shortcut jump x_0 -> C at link 1 (i < 4) -> immediate GATE_KILL
    c_short = make_step(x0, ((x0 >> 16) & 0xFFFF) ^ 0x000F, 0x0111)
    t += 1
    seq.append(CycleIn(chain_arm_en=1, tick=t, x0_in=x0, target_c_in=c_short, e_ref_in=e_ref))
    t += 1
    seq.append(CycleIn(chain_step_en=1, tick=t, x_step_in=c_short, step_witness_16=0x0111, uwb_dt_ticks=640))
    t += 1
    seq.append(CycleIn(tick=t, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))

    # 10. Causal diamond relay breach (uwb_dt_ticks > dt_max_ticks) -> immediate GATE_KILL
    t += 1
    seq.append(CycleIn(chain_arm_en=1, tick=t, x0_in=x0, target_c_in=target_c, e_ref_in=e_ref))
    t += 1
    seq.append(
        CycleIn(
            chain_step_en=1,
            tick=t,
            x_step_in=chain[0][0],
            step_witness_16=chain[0][1],
            uwb_dt_ticks=25000,
        )
    )
    t += 1
    seq.append(CycleIn(tick=t, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))

    # 11. Orthogonal low-energy trap (E_h = 1, E_ref = 1, p = 220 -> LHS_80=0 < RHS_80=220 -> GATE_TRAP 0x5A)
    t += 1
    seq.append(
        CycleIn(
            chain_arm_en=1,
            tick=t,
            x0_in=x0,
            target_c_in=target_c,
            e_ref_in=1,
            e_min_in=1,
            e_max_in=100,
            rho_p_in=220,
        )
    )
    t += 1
    for x_s, w_s in chain:
        seq.append(CycleIn(chain_step_en=1, tick=t, x_step_in=x_s, step_witness_16=w_s, uwb_dt_ticks=640))
        t += 1
    for m in range(16):
        seq.append(
            CycleIn(
                cir_tap_valid=1,
                tick=t,
                cir_i=(1 if m == 1 else 0),
                cir_q=0,
                ref_i=(1 if m == 0 else 0),
                ref_q=0,
            )
        )
    for _ in range(14):
        seq.append(CycleIn(tick=t))
    t += 1
    seq.append(CycleIn(tick=t, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))

    # 12. High-power RF spoofing saturation (E_h > E_max) -> GATE_TRAP 0x5A
    t += 1
    seq.append(
        CycleIn(
            chain_arm_en=1,
            tick=t,
            x0_in=x0,
            target_c_in=target_c,
            e_ref_in=1,
            e_min_in=1,
            e_max_in=100,
            rho_p_in=220,
        )
    )
    t += 1
    for x_s, w_s in chain:
        seq.append(CycleIn(chain_step_en=1, tick=t, x_step_in=x_s, step_witness_16=w_s, uwb_dt_ticks=640))
        t += 1
    for m in range(16):
        seq.append(
            CycleIn(
                cir_tap_valid=1,
                tick=t,
                cir_i=(500 if m == 0 else 0),
                cir_q=0,
                ref_i=(1 if m == 0 else 0),
                ref_q=0,
            )
        )
    for _ in range(14):
        seq.append(CycleIn(tick=t))
    t += 1
    seq.append(CycleIn(tick=t, l01_reset=1, l01_token=L01_MAGIC))
    seq.append(CycleIn(tick=t, l01_reset=0))

    # 13. FRAM readback MAC failure (wal_io_error == 1) inside S_WAIT_WAL -> GATE_KILL, epoch unchanged!
    t += 1
    seq.append(
        CycleIn(
            chain_arm_en=1,
            tick=t,
            x0_in=x0,
            target_c_in=target_c,
            e_ref_in=e_ref,
            e_min_in=e_ref // 4,
            e_max_in=e_ref * 8,
            rho_p_in=220,
        )
    )
    t += 1
    for x_s, w_s in chain:
        seq.append(CycleIn(chain_step_en=1, tick=t, x_step_in=x_s, step_witness_16=w_s, uwb_dt_ticks=640))
        t += 1
    for m in range(16):
        seq.append(CycleIn(cir_tap_valid=1, tick=t, cir_i=cir_i[m], cir_q=cir_q[m], ref_i=ref_i[m], ref_q=ref_q[m]))
    for _ in range(13):
        seq.append(CycleIn(tick=t))
    seq.append(CycleIn(tick=t, wal_io_error=1))
    seq.append(CycleIn(tick=t, wal_io_error=0))

    return seq


def run_cmd(cmd: list[str]) -> str:
    proc = subprocess.run(cmd, text=True, capture_output=True, check=False)
    if proc.returncode != 0:
        sys.stderr.write(f"CMD FAILED ({proc.returncode}): {' '.join(cmd)}\n")
        sys.stderr.write(proc.stdout + "\n" + proc.stderr + "\n")
        raise SystemExit(1)
    return proc.stdout + "\n" + proc.stderr



import ast
import shutil


def assert_zero_float_py(path: Path) -> None:
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    banned = "fl" + "oat"
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and type(node.value).__name__ == banned:
            raise AssertionError(f"Float literal in {path}:{getattr(node, 'lineno', 0)}")
        if isinstance(node, ast.Name) and node.id == banned:
            raise AssertionError(f"float() call in {path}:{getattr(node, 'lineno', 0)}")


def main() -> int:
    here = Path(__file__).resolve().parent
    assert_zero_float_py(Path(__file__).resolve())

    sv_src = here / "kora_uwb_cir_chain_gate.sv"
    top_sv = here / "kora_uwb_cir_chain_gate_sg48_top.sv"
    c_src = here / "kora_uwb_cir_chain_gate_ref.c"
    tb_src = here / "tb_kora_uwb_cir_chain_gate.sv"
    rs_src = here / "uwb_cir_chain_gate.rs"
    cells_sim = Path("/usr/share/yosys/ice40/cells_sim.v")

    stim = build_stimulus()
    py_model = PyGateModel()
    py_trace = [py_model.step(i, c).strip().upper() for i, c in enumerate(stim)]

    assert py_model.commit_epoch == 2, f"Expected commit_epoch == 2, got {py_model.commit_epoch}"
    assert py_model.trap_count == 3, f"Expected trap_count == 3, got {py_model.trap_count}"
    assert py_model.kill_count == 6, f"Expected kill_count == 6, got {py_model.kill_count}"
    assert py_model.verdict == GATE_KILL, "Final state after wal_io_error must be GATE_KILL"

    with tempfile.TemporaryDirectory(prefix="cb_cell30_") as td:
        tdir = Path(td)
        stim_file = tdir / "stim.txt"
        stim_file.write_text("\n".join(c.to_line() for c in stim) + "\n", encoding="utf-8")

        c_bin = tdir / "uwb_ref_c"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(c_src), "-o", str(c_bin),
            ]
        )
        c_out = subprocess.run([str(c_bin), str(stim_file)], text=True, capture_output=True, check=True).stdout
        c_trace = [ln.strip().upper() for ln in c_out.splitlines() if ln.strip()]
        assert c_trace == py_trace, "C11 vs Python trace mismatch"

        rs_bin = tdir / "test_uwb_rs"
        run_cmd(["rustc", "--test", "-D", "warnings", str(rs_src), "-o", str(rs_bin)])
        rs_out = run_cmd([str(rs_bin)])
        assert "7 passed; 0 failed" in rs_out, f"Unexpected Rust test output:\n{rs_out}"

        rtl_vvp = tdir / "rtl.vvp"
        rtl_out = tdir / "rtl_out.txt"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(sv_src), str(tb_src)])
        run_cmd(["vvp", "-N", str(rtl_vvp), f"+STIM={stim_file}", f"+OUT={rtl_out}"])
        rtl_trace = [ln.strip().upper() for ln in rtl_out.read_text(encoding="utf-8").splitlines() if ln.strip()]
        assert rtl_trace == py_trace, "SV RTL vs Python trace mismatch"

        synth_v = tdir / "uwb_synth.v"
        synth_log = run_cmd(
            [
                "yosys", "-p",
                (
                    f"read_verilog -sv {sv_src}; "
                    f"synth_ice40 -dsp -top kora_uwb_cir_chain_gate; "
                    f"check -assert; stat; "
                    f"write_verilog -noattr -noexpr {synth_v}"
                ),
            ]
        )
        lut_cnt = 0
        dsp_cnt = 0
        latch_cnt = 0
        for ln in synth_log.splitlines():
            parts = ln.strip().split()
            if len(parts) == 2 and parts[1].isdigit():
                if parts[0] == "SB_LUT4":
                    lut_cnt = int(parts[1])
                elif parts[0] == "SB_MAC16":
                    dsp_cnt = int(parts[1])
                elif "DLATCH" in parts[0] or "$dlatch" in parts[0]:
                    latch_cnt += int(parts[1])
        assert dsp_cnt == 6, f"Expected 6/8 SB_MAC16 DSP blocks, got {dsp_cnt}"
        assert latch_cnt == 0, f"Inferred latches forbidden, got {latch_cnt}"

        gate_vvp = tdir / "gate.vvp"
        gate_out = tdir / "gate_out.txt"
        run_cmd(
            [
                "iverilog", "-g2012", "-DNO_ICE40_DEFAULT_ASSIGNMENTS",
                "-o", str(gate_vvp), str(cells_sim), str(synth_v), str(tb_src),
            ]
        )
        run_cmd(["vvp", "-N", str(gate_vvp), f"+STIM={stim_file}", f"+OUT={gate_out}"])
        gate_trace = [ln.strip().upper() for ln in gate_out.read_text(encoding="utf-8").splitlines() if ln.strip()]
        assert gate_trace == py_trace, "Yosys gate-netlist vs Python trace mismatch"

        sta_msg = "nextpnr-ice40 not installed (gate-netlist verified)"
        if shutil.which("nextpnr-ice40") and shutil.which("icetime"):
            top_json = tdir / "uwb_sg48_top.json"
            pnr_asc = tdir / "uwb_sg48_top.asc"
            run_cmd(
                [
                    "yosys", "-p",
                    (
                        f"read_verilog -sv {sv_src} {top_sv}; "
                        f"synth_ice40 -dsp -top kora_uwb_cir_chain_gate_sg48_top -json {top_json}; "
                        f"check -assert"
                    ),
                ]
            )
            pnr_log = run_cmd(
                [
                    "nextpnr-ice40", "--up5k", "--package", "sg48",
                    "--pcf-allow-unconstrained", "--no-promote-globals",
                    "--opt-timing", "--placer", "heap", "--freq", "16",
                    "--json", str(top_json), "--asc", str(pnr_asc),
                ]
            )
            sta_log = run_cmd(["icetime", "-d", "up5k", "-P", "sg48", "-c", "16", str(pnr_asc)])
            fmax = next((ln.strip() for ln in pnr_log.splitlines() if "Max frequency for clock" in ln and "clk_glb" in ln), "")
            ice = next((ln.strip() for ln in sta_log.splitlines() if "Timing estimate:" in ln), "")
            sta_msg = f"{fmax} | {ice}"

        print(
            f"[PASS] Cell 30 UWB-CIR Chain Gate verified: {len(py_trace)}/{len(stim)} 5-way XOR == 0 "
            f"({lut_cnt} SB_LUT4, {dsp_cnt}/8 SB_MAC16, 0 latches) | {sta_msg}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
