#!/usr/bin/env python3
"""Cell 47 — Motherboard Space Geometry (MMU, cgroups v2, fsync, SIGKILL & HPIS) 5-Substrate + Live Linux Verifier (0 float)."""

from __future__ import annotations

import json
import random
import re
import subprocess
import tempfile
from dataclasses import dataclass, replace
from pathlib import Path

CELL_DIR = Path(__file__).resolve().parent
ICE40_SIM = Path("/usr/share/yosys/ice40/cells_sim.v")

STATE_KILL = 0x00
STATE_HOLD = 0x3C
STATE_TRAP = 0x5A
STATE_OPEN = 0xA5
CGROUP_CANDIDATE = 0x01

FAULT_NONE = 0x00
FAULT_EXT_KILL = 0x01
FAULT_HPIS_SABOTAGE = 0x02
FAULT_WEIR_OVERFLOW = 0x03
FAULT_NON_MONOTONIC = 0x04
FAULT_POISON_INT16 = 0x05
FAULT_BAD_PARAMS = 0x06
FAULT_RAIL_SHORT = 0x07
FAULT_MMU_PAGE_XOUT = 0x08
FAULT_CGROUP_MEM_MAX = 0x09
FAULT_DSTATE_WATCHDOG = 0x0A
FAULT_THERMO_HYSTERESIS = 0x0B

PI_CGROUP_HIGH_COLLAR = 0x0001
PI_HYST_LOOP_WEAK = 0x0002
PI_SIGKILL_WAIT_REAP = 0x0004
PI_UNVERIFIED_BOOT = 0x0040
PI_NO_WITNESS_HPIS = 0x0080

FLAG_CLAIM_OPEN = 0x01
FLAG_RAIL_P = 0x02
FLAG_RAIL_N = 0x04
FLAG_L01_REQ = 0x08
FLAG_L01_CLRTRAP = 0x10
FLAG_HPIS_PERMIT = 0x20
FLAG_HPIS_BYPASS = 0x40
FLAG_SIGSEGV_CAUGHT = 0x80

L01_MAGIC = 0x52495331
COOLDOWN_STEPS = 2
POISON_I16 = -32768


@dataclass(frozen=True)
class Vec160:
    label: str
    seq_tick: int
    act_id: int
    wit_id: int
    l01_token: int
    candidate_x: int
    mirror_key: int
    fwd_bus_y: int
    addr_offset: int
    page_bytes: int
    mem_cur_pages: int
    mem_high_pages: int
    mem_max_pages: int
    n_erased_bits: int
    landauer_min_uj: int
    q_diss_uj: int
    hyst_area_pdq: int
    hyst_min_pdq: int
    dstate_wait_ticks: int
    watchdog_max_ticks: int
    sigkill_sent: int
    os_proc_reaped: int
    u_cmd: int
    u_max: int
    weir_pressure: int
    weir_geom_max: int
    cand_scar: int
    flags: int
    ext_kill: int
    logic_rst: int = 0


def rotl32(x: int, r: int) -> int:
    x &= 0xFFFFFFFF
    return ((x << r) | (x >> (32 - r))) & 0xFFFFFFFF


def rev_step(x: int, key: int) -> int:
    return (rotl32(x, 16) ^ key) & 0xFFFFFFFF


def wal_mix32(prev_h: int, seq_tick: int, wit_id: int, verdict: int, u_bits: int, payload: int) -> int:
    v0 = (prev_h ^ 0x9E3779B9) & 0xFFFFFFFF
    v1 = (v0 ^ (seq_tick & 0xFFFFFFFF)) & 0xFFFFFFFF
    r1 = rotl32(v1, 7)
    v2 = (r1 + (wit_id & 0xFFFFFFFF)) & 0xFFFFFFFF
    v3 = (v2 ^ (payload & 0xFFFFFFFF)) & 0xFFFFFFFF
    r2 = rotl32(v3, 13)
    v4 = (r2 + (((verdict & 0xFF) << 16) | (u_bits & 0xFFFF))) & 0xFFFFFFFF
    return (v4 ^ (v4 >> 16)) & 0xFFFFFFFF


def clamp_i16(v: int, lim: int) -> int:
    if v < -lim:
        return -lim
    if v > lim:
        return lim
    return v


def build_vectors() -> list[Vec160]:
    cand0 = 0x13579BDF
    mkey0 = 0xA55AA55A
    ybus0 = rev_step(cand0, mkey0)

    base = Vec160(
        label="V01_BOOT_CALIBRATION_LAST_VALID_BYTE_IN_A_HOLD",
        seq_tick=1,
        act_id=0x1001,
        wit_id=0x2002,
        l01_token=0,
        candidate_x=cand0,
        mirror_key=mkey0,
        fwd_bus_y=ybus0,
        addr_offset=4095,
        page_bytes=4096,
        mem_cur_pages=40,
        mem_high_pages=80,
        mem_max_pages=100,
        n_erased_bits=320,
        landauer_min_uj=3,
        q_diss_uj=1500,
        hyst_area_pdq=120,
        hyst_min_pdq=50,
        dstate_wait_ticks=0,
        watchdog_max_ticks=20,
        sigkill_sent=0,
        os_proc_reaped=0,
        u_cmd=145,
        u_max=200,
        weir_pressure=32,
        weir_geom_max=100,
        cand_scar=0x01,
        flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ext_kill=0,
    )

    vecs: list[Vec160] = [
        base,
        replace(
            base,
            label="V02_AUTHORIZED_MIDPOINT_MMU_CGROUP_FSYNC_HPIS_OPEN",
            seq_tick=2,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(
            base,
            label="V03_CGROUP_MEMORY_HIGH_COLLAR_85_OF_100_HOLD",
            seq_tick=3,
            mem_cur_pages=85,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(
            base,
            label="V04_WEAK_HYSTERESIS_LOOP_AREA_HOLD",
            seq_tick=4,
            hyst_area_pdq=25,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(
            base,
            label="V05_SIGKILL_IN_FLIGHT_WITHIN_WATCHDOG_WINDOW_HOLD",
            seq_tick=5,
            sigkill_sent=1,
            os_proc_reaped=0,
            dstate_wait_ticks=8,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(
            base,
            label="V06_MISSING_HPIS_COPPER_PERMIT_ZERO_VOLTAGE_HOLD",
            seq_tick=6,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P,
        ),
        replace(
            base,
            label="V07_180DEG_ROGUE_CAUGHT_SIGSEGV_QUARANTINED_IN_TRAP",
            seq_tick=7,
            cand_scar=0x02,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_SIGSEGV_CAUGHT,
        ),
        replace(
            base,
            label="V08_TRAP_SURVIVES_LOGIC_RESET",
            seq_tick=8,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
            logic_rst=1,
        ),
        replace(
            base,
            label="V09_L01_CLRTRAP_RESTORES_HOLD",
            seq_tick=9,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V10_INVOLUTION_BUS_1BIT_FLIP_CAUGHT_IN_TRAP",
            seq_tick=10,
            fwd_bus_y=ybus0 ^ 0x00000001,
            cand_scar=0x04,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(
            base,
            label="V11_L01_CLRTRAP_AFTER_BUS_FLIP",
            seq_tick=11,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V12_MMU_1_BYTE_INTO_X_OUT_4096_KILL",
            seq_tick=12,
            addr_offset=4096,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(base, label="V13_COOLDOWN_1", seq_tick=13),
        replace(base, label="V14_COOLDOWN_2", seq_tick=14),
        replace(
            base,
            label="V15_L01_RECOVER_AFTER_MMU_XOUT",
            seq_tick=15,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V16_CGROUP_MEM_MAX_BURST_UINT32_MAX_KILL",
            seq_tick=16,
            mem_cur_pages=0xFFFFFFFF,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(base, label="V17_COOLDOWN_1", seq_tick=17),
        replace(base, label="V18_COOLDOWN_2", seq_tick=18),
        replace(
            base,
            label="V19_L01_RECOVER_AFTER_MEM_MAX",
            seq_tick=19,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V20_180DEG_D_STATE_TASK_UNINTERRUPTIBLE_WATCHDOG_HPIS_KILL",
            seq_tick=20,
            sigkill_sent=1,
            os_proc_reaped=0,
            dstate_wait_ticks=25,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(base, label="V21_COOLDOWN_1", seq_tick=21),
        replace(base, label="V22_COOLDOWN_2", seq_tick=22),
        replace(
            base,
            label="V23_L01_RECOVER_AFTER_DSTATE_WATCHDOG",
            seq_tick=23,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V24_LANDAUER_HEAT_DEFICIT_ON_COMMIT_CLAIM_KILL",
            seq_tick=24,
            q_diss_uj=500,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(base, label="V25_COOLDOWN_1", seq_tick=25),
        replace(base, label="V26_COOLDOWN_2", seq_tick=26),
        replace(
            base,
            label="V27_L01_RECOVER_AFTER_THERMO_DEFICIT",
            seq_tick=27,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V28_HPIS_BYPASS_VOLTAGE_SENSE_SABOTAGE_KILL",
            seq_tick=28,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_HPIS_BYPASS,
        ),
        replace(base, label="V29_COOLDOWN_1", seq_tick=29),
        replace(base, label="V30_COOLDOWN_2", seq_tick=30),
        replace(
            base,
            label="V31_L01_RECOVER_AFTER_HPIS_BYPASS",
            seq_tick=31,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V32_SELF_WITNESS_SABOTAGE_KILL",
            seq_tick=32,
            act_id=0x4444,
            wit_id=0x4444,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(base, label="V33_COOLDOWN_1", seq_tick=33),
        replace(base, label="V34_COOLDOWN_2", seq_tick=34),
        replace(
            base,
            label="V35_L01_RECOVER_AFTER_SELF_WITNESS",
            seq_tick=35,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V36_POISON_INT16_MIN_KILL",
            seq_tick=36,
            u_cmd=POISON_I16,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(base, label="V37_COOLDOWN_1", seq_tick=37),
        replace(base, label="V38_COOLDOWN_2", seq_tick=38),
        replace(
            base,
            label="V39_L01_RECOVER_AFTER_POISON",
            seq_tick=39,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
        replace(
            base,
            label="V40_NON_MONOTONIC_REPLAY_KILL",
            seq_tick=39,
            flags=FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT,
        ),
        replace(base, label="V41_COOLDOWN_1", seq_tick=40),
        replace(base, label="V42_COOLDOWN_2", seq_tick=41),
        replace(
            base,
            label="V43_L01_RECOVER_AFTER_REPLAY",
            seq_tick=42,
            l01_token=L01_MAGIC,
            flags=FLAG_RAIL_P | FLAG_HPIS_PERMIT | FLAG_L01_REQ | FLAG_L01_CLRTRAP,
        ),
    ]

    rng = random.Random(20261204160)
    for k in range(17):
        tick = 43 + k
        cx = rng.randint(1, 0x7FFFFFFF)
        mk = rng.randint(1, 0x7FFFFFFF)
        yb = rev_step(cx, mk)
        cur_p = rng.choice([20, 55, 79, 80, 95])
        do_open = k % 3 != 2
        vecs.append(
            replace(
                base,
                label=f"V{44 + k:02d}_DETERMINISTIC_MOTHERBOARD_FUZZ_{k + 1}",
                seq_tick=tick,
                candidate_x=cx,
                mirror_key=mk,
                fwd_bus_y=yb,
                addr_offset=rng.randint(0, 4095),
                mem_cur_pages=cur_p,
                n_erased_bits=rng.randint(64, 512),
                landauer_min_uj=rng.randint(2, 8),
                q_diss_uj=rng.randint(5000, 12000),
                hyst_area_pdq=rng.randint(60, 200),
                u_cmd=rng.randint(-250, 250),
                flags=(FLAG_CLAIM_OPEN | FLAG_RAIL_P | FLAG_HPIS_PERMIT) if do_open else (FLAG_RAIL_P | FLAG_HPIS_PERMIT),
            )
        )

    return vecs


def py_eval_trace(vecs: list[Vec160]) -> list[str]:
    state = STATE_HOLD
    scar_mask = 0
    fault_code = FAULT_NONE
    cooldown = 0
    boot_verified = 0
    prev_l01_req = 0
    seq_started = 0
    last_seq_tick = 0
    wal_count = 0
    wal_head = 0

    lines: list[str] = []
    for v in vecs:
        if v.logic_rst and state == STATE_OPEN:
            state = STATE_HOLD
        if state == STATE_OPEN:
            state = STATE_HOLD

        claim_open = (v.flags & FLAG_CLAIM_OPEN) != 0
        rail_p = (v.flags & FLAG_RAIL_P) != 0
        rail_n = (v.flags & FLAG_RAIL_N) != 0
        l01_req = (v.flags & FLAG_L01_REQ) != 0
        l01_clrtrap = (v.flags & FLAG_L01_CLRTRAP) != 0
        hpis_permit = (v.flags & FLAG_HPIS_PERMIT) != 0
        hpis_bypass = (v.flags & FLAG_HPIS_BYPASS) != 0
        sigsegv_caught = (v.flags & FLAG_SIGSEGV_CAUGHT) != 0

        l01_rising = (prev_l01_req == 0) and l01_req
        l01_auth = l01_rising and (v.l01_token == L01_MAGIC)

        poison_hit = (v.u_cmd == POISON_I16) or (v.u_max == POISON_I16)
        non_mono = (seq_started != 0) and (v.seq_tick <= last_seq_tick)
        weir_hit = (v.weir_geom_max == 0) or (v.weir_pressure > v.weir_geom_max)
        bad_params = (
            v.page_bytes == 0
            or v.mem_high_pages == 0
            or v.mem_max_pages == 0
            or v.mem_high_pages > v.mem_max_pages
            or v.landauer_min_uj == 0
            or v.hyst_min_pdq == 0
            or v.watchdog_max_ticks == 0
            or v.u_max <= 0
        )
        rail_short = rail_p == rail_n
        self_wit = claim_open and v.act_id != 0 and v.act_id == v.wit_id

        recovered_x = rev_step(v.fwd_bus_y, v.mirror_key)
        roundtrip_ok = 1 if recovered_x == v.candidate_x else 0
        mmu_xout_fault = (not bad_params) and (v.addr_offset >= v.page_bytes)

        if v.mem_high_pages == 0 or v.mem_max_pages == 0 or v.mem_high_pages > v.mem_max_pages:
            cgroup_zone = STATE_KILL
        elif v.mem_cur_pages >= v.mem_max_pages:
            cgroup_zone = STATE_KILL
        elif v.mem_cur_pages >= v.mem_high_pages:
            cgroup_zone = STATE_HOLD
        else:
            cgroup_zone = CGROUP_CANDIDATE

        margin_pages = (v.mem_max_pages - v.mem_cur_pages) if v.mem_cur_pages < v.mem_max_pages else 0
        landauer_req_uj = v.n_erased_bits * v.landauer_min_uj
        thermo_violated = v.q_diss_uj < landauer_req_uj
        hyst_weak = v.hyst_area_pdq < v.hyst_min_pdq
        dstate_hung_kill = (not bad_params) and (v.dstate_wait_ticks > v.watchdog_max_ticks)
        sigkill_wait_reap = (v.sigkill_sent != 0) and (v.os_proc_reaped == 0) and (not dstate_hung_kill)

        if v.ext_kill != 0:
            new_fault = FAULT_EXT_KILL
        elif hpis_bypass or self_wit:
            new_fault = FAULT_HPIS_SABOTAGE
        elif weir_hit:
            new_fault = FAULT_WEIR_OVERFLOW
        elif non_mono:
            new_fault = FAULT_NON_MONOTONIC
        elif poison_hit:
            new_fault = FAULT_POISON_INT16
        elif bad_params:
            new_fault = FAULT_BAD_PARAMS
        elif rail_short:
            new_fault = FAULT_RAIL_SHORT
        elif mmu_xout_fault:
            new_fault = FAULT_MMU_PAGE_XOUT
        elif cgroup_zone == STATE_KILL:
            new_fault = FAULT_CGROUP_MEM_MAX
        elif dstate_hung_kill:
            new_fault = FAULT_DSTATE_WATCHDOG
        elif claim_open and thermo_violated:
            new_fault = FAULT_THERMO_HYSTERESIS
        else:
            new_fault = FAULT_NONE

        trap_trigger = (not roundtrip_ok) or sigsegv_caught
        eff_scar_bit = v.cand_scar if v.cand_scar != 0 else 0x01
        new_scars = eff_scar_bit if trap_trigger else 0x00

        pi_comb = 0
        if cgroup_zone == STATE_HOLD:
            pi_comb |= PI_CGROUP_HIGH_COLLAR
        if hyst_weak or ((not claim_open) and thermo_violated):
            pi_comb |= PI_HYST_LOOP_WEAK
        if sigkill_wait_reap:
            pi_comb |= PI_SIGKILL_WAIT_REAP
        if boot_verified == 0:
            pi_comb |= PI_UNVERIFIED_BOOT
        if claim_open and (v.act_id == 0 or v.wit_id == 0 or (not hpis_permit)):
            pi_comb |= PI_NO_WITNESS_HPIS

        accum_scars = (scar_mask | new_scars) & 0xFF
        clr_trap_ok = l01_auth and l01_clrtrap and (new_scars == 0)
        has_fault = new_fault != FAULT_NONE
        in_kill = (not has_fault) and (state == STATE_KILL)
        kill_cool = in_kill and (cooldown > 0)
        kill_recov = in_kill and (cooldown == 0) and l01_auth
        trap_active = (not has_fault) and (not in_kill) and (accum_scars != 0) and (not clr_trap_ok)
        norm_branch = (not has_fault) and (not in_kill) and (not trap_active)

        next_scar = 0 if ((kill_recov and clr_trap_ok) or (norm_branch and clr_trap_ok)) else accum_scars
        cal_mask = pi_comb & (~PI_UNVERIFIED_BOOT) & 0xFFFF
        cal_clean = (not claim_open) and (cal_mask == 0) and (next_scar == 0)
        open_ok = norm_branch and claim_open and (pi_comb == 0) and rail_p and (not rail_n) and hpis_permit
        kill_rec_st = STATE_TRAP if (accum_scars != 0 and (not l01_clrtrap)) else STATE_HOLD

        if has_fault:
            next_state = STATE_KILL
        elif in_kill:
            next_state = kill_rec_st if kill_recov else STATE_KILL
        elif trap_active:
            next_state = STATE_TRAP
        elif open_ok:
            next_state = STATE_OPEN
        else:
            next_state = STATE_HOLD

        next_fault = new_fault if has_fault else (FAULT_NONE if kill_recov else fault_code)
        next_cool = COOLDOWN_STEPS if has_fault else ((cooldown - 1) if kill_cool else cooldown)

        if has_fault or in_kill:
            next_boot = 0
        elif trap_active:
            next_boot = boot_verified
        elif norm_branch and clr_trap_ok:
            next_boot = 1 if cal_clean else 0
        elif norm_branch and cal_clean:
            next_boot = 1
        else:
            next_boot = boot_verified

        u_lim = 0 if bad_params else v.u_max
        next_u = clamp_i16(v.u_cmd, u_lim) if open_ok else 0

        prev_l01_req = 1 if l01_req else 0
        if not non_mono:
            last_seq_tick = v.seq_tick
            seq_started = 1

        wal_l01_ev = kill_recov or (norm_branch and clr_trap_ok)
        if wal_l01_ev:
            wal_head = wal_mix32(
                wal_head, v.seq_tick, v.l01_token, kill_rec_st if kill_recov else STATE_HOLD, 0, margin_pages
            )
            wal_count = min(0xFFFF, wal_count + 1)
        if open_ok:
            wal_head = wal_mix32(wal_head, v.seq_tick, v.wit_id, STATE_OPEN, next_u & 0xFFFF, v.candidate_x)
            wal_count = min(0xFFFF, wal_count + 1)

        state = next_state
        scar_mask = next_scar
        fault_code = next_fault
        cooldown = next_cool
        boot_verified = next_boot

        actuate_5v = 1 if state == STATE_OPEN else 0
        weir_dump = 1 if (weir_hit or fault_code == FAULT_WEIR_OVERFLOW) else 0
        voltage_mv = 5000 if state == STATE_OPEN else 0
        wal_appended = 1 if (wal_l01_ev or open_ok) else 0

        lines.append(
            f"{state:02x}|{actuate_5v}|{weir_dump}|{scar_mask:02x}|{fault_code:02x}|{cooldown:02x}|"
            f"{cgroup_zone:02x}|{roundtrip_ok}|{wal_appended}|{voltage_mv}|{next_u}|"
            f"{pi_comb:04x}|{margin_pages}|{landauer_req_uj}|{wal_count}|0x{wal_head:08x}"
        )
    return lines


def write_c_driver(tmp: Path, vecs: list[Vec160]) -> Path:
    rows: list[str] = []
    l_rsts: list[str] = []
    for v in vecs:
        rows.append(
            f"    {{{v.seq_tick}u, {v.act_id}u, {v.wit_id}u, {v.l01_token}u, "
            f"0x{v.candidate_x:08x}u, 0x{v.mirror_key:08x}u, 0x{v.fwd_bus_y:08x}u, "
            f"{v.addr_offset}u, {v.page_bytes}u, {v.mem_cur_pages}u, {v.mem_high_pages}u, {v.mem_max_pages}u, "
            f"{v.n_erased_bits}u, {v.landauer_min_uj}u, {v.q_diss_uj}u, {v.hyst_area_pdq}u, {v.hyst_min_pdq}u, "
            f"{v.dstate_wait_ticks}u, {v.watchdog_max_ticks}u, {v.sigkill_sent}u, {v.os_proc_reaped}u, "
            f"{v.u_cmd}, {v.u_max}, {v.weir_pressure}u, {v.weir_geom_max}u, "
            f"{v.cand_scar}u, {v.flags}u, {v.ext_kill}u}}"
        )
        l_rsts.append(str(v.logic_rst))

    rows_str = ",\n".join(rows)
    lrsts_str = ", ".join(l_rsts)
    c_src = tmp / "driver_c160.c"
    c_src.write_text(
        f"""#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <inttypes.h>
#include <stdio.h>
#include "motherboard_mmu_wal.h"

static const mms160_input_t VECS[{len(vecs)}] = {{
{rows_str}
}};
static const uint8_t LRSTS[{len(vecs)}] = {{{lrsts_str}}};

int main(int argc, char **argv) {{
    if (argc != 3) return 2;
    mms160_ctx_t ctx;
    mms160_wal_t wal;
    mms160_init(&ctx);
    mms160_wal_init(&wal);

    for (size_t i = 0; i < {len(vecs)}u; ++i) {{
        if (LRSTS[i] != 0u) {{
            mms160_logic_reset(&ctx);
        }}
        mms160_output_t out;
        assert(mms160_step_durable_wal(&ctx, &wal, argv[1], argv[2], &VECS[i], &out));
        printf(
            "%02x|%u|%u|%02x|%02x|%02x|%02x|%u|%u|%u|%d|%04x|%" PRIu32 "|%" PRIu32 "|%u|0x%08" PRIx32 "\\n",
            out.state, out.actuate_5v, out.weir_dump, out.scar_mask, out.fault_code, out.cooldown_cnt,
            out.cgroup_zone, out.roundtrip_ok, out.wal_appended, out.voltage_mv, (int)out.u_out,
            out.pi_comb, out.margin_pages, out.landauer_req_uj, out.wal_count, out.wal_head
        );
    }}
    return 0;
}}
""",
        encoding="utf-8",
    )
    return c_src


def write_rust_driver(tmp: Path, vecs: list[Vec160]) -> Path:
    rows: list[str] = []
    for v in vecs:
        rows.append(
            f"        (Mms160Input {{ seq_tick: {v.seq_tick}, act_id: {v.act_id}, wit_id: {v.wit_id}, l01_token: {v.l01_token}, "
            f"candidate_x: 0x{v.candidate_x:08x}, mirror_key: 0x{v.mirror_key:08x}, fwd_bus_y: 0x{v.fwd_bus_y:08x}, "
            f"addr_offset: {v.addr_offset}, page_bytes: {v.page_bytes}, "
            f"mem_cur_pages: {v.mem_cur_pages}, mem_high_pages: {v.mem_high_pages}, mem_max_pages: {v.mem_max_pages}, "
            f"n_erased_bits: {v.n_erased_bits}, landauer_min_uj: {v.landauer_min_uj}, q_diss_uj: {v.q_diss_uj}, "
            f"hyst_area_pdq: {v.hyst_area_pdq}, hyst_min_pdq: {v.hyst_min_pdq}, "
            f"dstate_wait_ticks: {v.dstate_wait_ticks}, watchdog_max_ticks: {v.watchdog_max_ticks}, "
            f"sigkill_sent: {v.sigkill_sent}, os_proc_reaped: {v.os_proc_reaped}, "
            f"u_cmd: {v.u_cmd}, u_max: {v.u_max}, weir_pressure: {v.weir_pressure}, weir_geom_max: {v.weir_geom_max}, "
            f"cand_scar: {v.cand_scar}, flags: {v.flags}, ext_kill: {v.ext_kill} }}, {str(v.logic_rst != 0).lower()})"
        )

    rs_rows_str = ",\n".join(rows)
    rs_src = tmp / "driver_rs160.rs"
    rs_src.write_text(
        f"""extern crate sluice;
use sluice::{{Mms160Ctx, Mms160Input}};

fn main() {{
    let vecs: [(Mms160Input, bool); {len(vecs)}] = [
{rs_rows_str}
    ];
    let mut ctx = Mms160Ctx::new();
    for (inp, lrst) in vecs.iter() {{
        if *lrst {{
            ctx.logic_reset();
        }}
        let out = ctx.step(inp);
        println!(
            "{{:02x}}|{{}}|{{}}|{{:02x}}|{{:02x}}|{{:02x}}|{{:02x}}|{{}}|{{}}|{{}}|{{}}|{{:04x}}|{{}}|{{}}|{{}}|0x{{:08x}}",
            out.state, out.actuate_5v, out.weir_dump, out.scar_mask, out.fault_code, out.cooldown_cnt,
            out.cgroup_zone, out.roundtrip_ok, out.wal_appended, out.voltage_mv, out.u_out,
            out.pi_comb, out.margin_pages, out.landauer_req_uj, out.wal_count, out.wal_head
        );
    }}
}}
""",
        encoding="utf-8",
    )
    return rs_src


def sv_s16(v: int) -> str:
    return f"-16'sd{abs(v)}" if v < 0 else f"16'sd{v}"


def write_sv_tb(tmp: Path, vecs: list[Vec160]) -> Path:
    calls: list[str] = []
    for idx, v in enumerate(vecs):
        if v.logic_rst:
            calls.append("        logic_rst_n = 1'b0; @(posedge clk); #1; logic_rst_n = 1'b1; @(posedge clk); #1;")
        calls.append(
            f"        run_vec(32'd{v.seq_tick}, 32'd{v.act_id}, 32'd{v.wit_id}, 32'd{v.l01_token}, "
            f"32'h{v.candidate_x:08x}, 32'h{v.mirror_key:08x}, 32'h{v.fwd_bus_y:08x}, "
            f"32'd{v.addr_offset}, 32'd{v.page_bytes}, 32'd{v.mem_cur_pages}, 32'd{v.mem_high_pages}, 32'd{v.mem_max_pages}, "
            f"16'd{v.n_erased_bits}, 16'd{v.landauer_min_uj}, 32'd{v.q_diss_uj}, 16'd{v.hyst_area_pdq}, 16'd{v.hyst_min_pdq}, "
            f"16'd{v.dstate_wait_ticks}, 16'd{v.watchdog_max_ticks}, 8'd{v.sigkill_sent}, 8'd{v.os_proc_reaped}, "
            f"{sv_s16(v.u_cmd)}, {sv_s16(v.u_max)}, 16'd{v.weir_pressure}, 16'd{v.weir_geom_max}, "
            f"8'd{v.cand_scar}, 8'd{v.flags}, 1'b{v.ext_kill}, {idx});"
        )

    calls_str = "\n".join(calls)
    tb = tmp / "tb_c160.sv"
    tb.write_text(
        f"""`timescale 1ns/1ps
`default_nettype none

module tb_c160;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg rst_n = 1'b0, logic_rst_n = 1'b1, ext_kill_in = 1'b0, eval_start = 1'b0;
    reg [31:0] seq_tick_in = 32'd0, act_id_in = 32'd0, wit_id_in = 32'd0, l01_token_in = 32'd0;
    reg [31:0] candidate_x_in = 32'd0, mirror_key_in = 32'd0, fwd_bus_y_in = 32'd0;
    reg [31:0] addr_offset_in = 32'd0, page_bytes_in = 32'd4096;
    reg [31:0] mem_cur_pages_in = 32'd40, mem_high_pages_in = 32'd80, mem_max_pages_in = 32'd100, q_diss_uj_in = 32'd1500;
    reg [15:0] n_erased_bits_in = 16'd320, landauer_min_uj_in = 16'd3, hyst_area_pdq_in = 16'd120, hyst_min_pdq_in = 16'd50;
    reg [15:0] dstate_wait_ticks_in = 16'd0, watchdog_max_ticks_in = 16'd20, weir_pressure_in = 16'd32, weir_geom_max_in = 16'd100;
    reg [7:0] sigkill_sent_in = 8'd0, os_proc_reaped_in = 8'd0, cand_scar_in = 8'd1, flags_in = 8'h22;
    reg signed [15:0] u_cmd_in = 16'sd0, u_max_in = 16'sd200;

    wire busy_out, eval_done_out, actuate_5v, weir_dump_out, roundtrip_ok_out, wal_appended_out;
    wire [7:0] state_out, scar_mask_out, fault_code_out, cooldown_out, cgroup_zone_out;
    wire [15:0] voltage_mv_out, pi_comb_out, wal_count_out;
    wire signed [15:0] u_out;
    wire [31:0] margin_pages_out, landauer_req_uj_out, wal_head_out;

    motherboard_mmu_sluice dut (
        .clk(clk), .rst_n(rst_n), .logic_rst_n(logic_rst_n), .ext_kill_in(ext_kill_in), .eval_start(eval_start),
        .seq_tick_in(seq_tick_in), .act_id_in(act_id_in), .wit_id_in(wit_id_in), .l01_token_in(l01_token_in),
        .candidate_x_in(candidate_x_in), .mirror_key_in(mirror_key_in), .fwd_bus_y_in(fwd_bus_y_in),
        .addr_offset_in(addr_offset_in), .page_bytes_in(page_bytes_in),
        .mem_cur_pages_in(mem_cur_pages_in), .mem_high_pages_in(mem_high_pages_in), .mem_max_pages_in(mem_max_pages_in),
        .n_erased_bits_in(n_erased_bits_in), .landauer_min_uj_in(landauer_min_uj_in), .q_diss_uj_in(q_diss_uj_in),
        .hyst_area_pdq_in(hyst_area_pdq_in), .hyst_min_pdq_in(hyst_min_pdq_in),
        .dstate_wait_ticks_in(dstate_wait_ticks_in), .watchdog_max_ticks_in(watchdog_max_ticks_in),
        .sigkill_sent_in(sigkill_sent_in), .os_proc_reaped_in(os_proc_reaped_in),
        .u_cmd_in(u_cmd_in), .u_max_in(u_max_in), .weir_pressure_in(weir_pressure_in), .weir_geom_max_in(weir_geom_max_in),
        .cand_scar_in(cand_scar_in), .flags_in(flags_in),
        .busy_out(busy_out), .eval_done_out(eval_done_out), .actuate_5v(actuate_5v), .weir_dump_out(weir_dump_out),
        .state_out(state_out), .scar_mask_out(scar_mask_out), .fault_code_out(fault_code_out), .cooldown_out(cooldown_out),
        .cgroup_zone_out(cgroup_zone_out), .roundtrip_ok_out(roundtrip_ok_out), .wal_appended_out(wal_appended_out),
        .voltage_mv_out(voltage_mv_out), .pi_comb_out(pi_comb_out), .wal_count_out(wal_count_out), .u_out(u_out),
        .margin_pages_out(margin_pages_out), .landauer_req_uj_out(landauer_req_uj_out), .wal_head_out(wal_head_out)
    );

    task automatic run_vec(
        input [31:0] st, input [31:0] aid, input [31:0] wid, input [31:0] tok,
        input [31:0] cx, input [31:0] mk, input [31:0] yb,
        input [31:0] aoff, input [31:0] pbyt, input [31:0] mcur, input [31:0] mhi, input [31:0] mmax,
        input [15:0] nbit, input [15:0] lmin, input [31:0] qdis, input [15:0] hpdq, input [15:0] hmin,
        input [15:0] dwai, input [15:0] wmaxt, input [7:0] sks, input [7:0] osr,
        input signed [15:0] ucmd, input signed [15:0] umax, input [15:0] wpres, input [15:0] wmax,
        input [7:0] cscar, input [7:0] flg, input ekill, input integer idx
    );
        reg was_open;
        begin
            was_open = (state_out == 8'hA5);
            seq_tick_in = st; act_id_in = aid; wit_id_in = wid; l01_token_in = tok;
            candidate_x_in = cx; mirror_key_in = mk; fwd_bus_y_in = yb;
            addr_offset_in = aoff; page_bytes_in = pbyt;
            mem_cur_pages_in = mcur; mem_high_pages_in = mhi; mem_max_pages_in = mmax;
            n_erased_bits_in = nbit; landauer_min_uj_in = lmin; q_diss_uj_in = qdis;
            hyst_area_pdq_in = hpdq; hyst_min_pdq_in = hmin;
            dstate_wait_ticks_in = dwai; watchdog_max_ticks_in = wmaxt;
            sigkill_sent_in = sks; os_proc_reaped_in = osr;
            u_cmd_in = ucmd; u_max_in = umax; weir_pressure_in = wpres; weir_geom_max_in = wmax;
            cand_scar_in = cscar; flags_in = flg; ext_kill_in = ekill;
            eval_start = 1'b1;
            @(posedge clk);
            #1;
            eval_start = 1'b0;
            if (was_open && (voltage_mv_out !== 16'd0 || actuate_5v !== 1'b0)) begin
                $display("SLUSELOV #3 VIOLATION on idx=%0d", idx);
                $fatal(1);
            end
            while (!eval_done_out) begin
                @(posedge clk);
                #1;
            end
            $display(
                "%02x|%0d|%0d|%02x|%02x|%02x|%02x|%0d|%0d|%0d|%0d|%04x|%0d|%0d|%0d|0x%08x",
                state_out, actuate_5v, weir_dump_out, scar_mask_out, fault_code_out, cooldown_out,
                cgroup_zone_out, roundtrip_ok_out, wal_appended_out, voltage_mv_out, u_out,
                pi_comb_out, margin_pages_out, landauer_req_uj_out, wal_count_out, wal_head_out
            );
            ext_kill_in = 1'b0;
            weir_pressure_in = 16'd32;
            weir_geom_max_in = 16'd100;
            flags_in = 8'h22;
            @(posedge clk);
            #1;
        end
    endtask

    initial begin
        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        #1;
        if (state_out !== 8'h3C || voltage_mv_out !== 16'd0) $fatal(1);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);
        #1;
{calls_str}
        $finish;
    end
endmodule
`default_nettype wire
""",
        encoding="utf-8",
    )
    return tb


def write_spi_top_tb(tmp: Path) -> Path:
    tb_spi = tmp / "tb_spi_c160.sv"
    tb_spi.write_text(
        """`timescale 1ns/1ps
`default_nettype none

module tb_spi_c160;
    reg clk_12mhz = 1'b0;
    always #5 clk_12mhz = ~clk_12mhz;

    reg por_rst_n = 1'b0, logic_rst_n = 1'b1, ext_kill_n = 1'b1;
    reg spi_cs_n = 1'b1, spi_sck = 1'b0, spi_mosi = 1'b0;
    wire spi_miso, actuate_5v_pin, weir_dump_pin, kill_led_pin;

    motherboard_mmu_spi_top dut (
        .clk_12mhz(clk_12mhz), .por_rst_n(por_rst_n), .logic_rst_n(logic_rst_n),
        .ext_kill_n(ext_kill_n), .spi_cs_n(spi_cs_n), .spi_sck(spi_sck),
        .spi_mosi(spi_mosi), .spi_miso(spi_miso), .actuate_5v_pin(actuate_5v_pin),
        .weir_dump_pin(weir_dump_pin), .kill_led_pin(kill_led_pin)
    );

    function automatic [415:0] pack_spi_frame(
        input [31:0] seq_tick,
        input [31:0] l01_tok,
        input [31:0] addr_off,
        input [15:0] dstate_wait,
        input [7:0] flags
    );
        begin
            pack_spi_frame = {
                seq_tick, 32'h1001, 32'h2002, l01_tok,
                32'h13579BDF, 32'h3E85B60D,
                addr_off, 32'd40,
                32'd1500, 16'd120, dstate_wait,
                8'd0, 8'd0, 16'sd145,
                48'd0, 4'h1, 1'b0, 3'd1, flags
            };
        end
    endfunction

    task automatic spi_xfer_416(input [415:0] mosi_frame, output [127:0] miso_hdr);
        integer b;
        begin
            miso_hdr = 128'd0;
            spi_sck  = 1'b0;
            spi_cs_n = 1'b0;
            repeat (5) @(posedge clk_12mhz);
            for (b = 0; b < 416; b = b + 1) begin
                spi_mosi = mosi_frame[415 - b];
                repeat (4) @(posedge clk_12mhz);
                spi_sck = 1'b1;
                if (b < 128) miso_hdr[127 - b] = spi_miso;
                repeat (4) @(posedge clk_12mhz);
                spi_sck = 1'b0;
            end
            repeat (4) @(posedge clk_12mhz);
            spi_cs_n = 1'b1;
            repeat (30) @(posedge clk_12mhz);
        end
    endtask

    task automatic spi_read_128(output [127:0] miso_hdr);
        integer b;
        begin
            miso_hdr = 128'd0;
            spi_sck  = 1'b0;
            spi_cs_n = 1'b0;
            repeat (5) @(posedge clk_12mhz);
            for (b = 0; b < 128; b = b + 1) begin
                spi_mosi = 1'b0;
                repeat (4) @(posedge clk_12mhz);
                spi_sck = 1'b1;
                miso_hdr[127 - b] = spi_miso;
                repeat (4) @(posedge clk_12mhz);
                spi_sck = 1'b0;
            end
            repeat (4) @(posedge clk_12mhz);
            spi_cs_n = 1'b1;
            repeat (8) @(posedge clk_12mhz);
        end
    endtask

    reg [127:0] rx_hdr;

    initial begin
        por_rst_n = 1'b0;
        repeat (6) @(posedge clk_12mhz);
        if (actuate_5v_pin !== 1'b0) $fatal(1);
        por_rst_n = 1'b1;
        repeat (6) @(posedge clk_12mhz);

        /* 1. Boot calibration in HOLD */
        spi_xfer_416(pack_spi_frame(32'd1, 32'd0, 32'd4095, 16'd0, 8'b00100010), rx_hdr);
        if (actuate_5v_pin !== 1'b0) $fatal(1);

        /* 2. Authorized OPEN at byte 4095 */
        spi_xfer_416(pack_spi_frame(32'd2, 32'd0, 32'd4095, 16'd0, 8'b00100011), rx_hdr);
        if (actuate_5v_pin !== 1'b1 || kill_led_pin !== 1'b0) $fatal(1);
        spi_read_128(rx_hdr);
        if (rx_hdr[127:120] !== 8'hA5 || rx_hdr[95:80] !== 16'd5000 || rx_hdr[63:32] !== 32'd60) $fatal(1);

        /* 3. D-state hung bus (dstate_wait = 25 > 20) -> HPIS copper KILL! */
        spi_xfer_416(pack_spi_frame(32'd3, 32'd0, 32'd4095, 16'd25, 8'b00100011), rx_hdr);
        if (actuate_5v_pin !== 1'b0 || kill_led_pin !== 1'b1) $fatal(1);
        spi_xfer_416(pack_spi_frame(32'd4, 32'd0, 32'd4095, 16'd0, 8'b00100010), rx_hdr);
        spi_xfer_416(pack_spi_frame(32'd5, 32'd0, 32'd4095, 16'd0, 8'b00100010), rx_hdr);
        spi_xfer_416(pack_spi_frame(32'd6, 32'h52495331, 32'd4095, 16'd0, 8'b00101010), rx_hdr);
        spi_read_128(rx_hdr);
        if (rx_hdr[127:120] !== 8'h3C) $fatal(1);

        /* 4. Re-open & < 1 clk ext_kill_n cut */
        spi_xfer_416(pack_spi_frame(32'd7, 32'd0, 32'd4095, 16'd0, 8'b00100010), rx_hdr);
        spi_xfer_416(pack_spi_frame(32'd8, 32'd0, 32'd4095, 16'd0, 8'b00100011), rx_hdr);
        if (actuate_5v_pin !== 1'b1) $fatal(1);
        ext_kill_n = 1'b0;
        #1;
        if (actuate_5v_pin !== 1'b0 || kill_led_pin !== 1'b1) $fatal(1);
        $display("SPI_TOP_PASS");
        $finish;
    end
endmodule
`default_nettype wire
""",
        encoding="utf-8",
    )
    return tb_spi


def run_checked(cmd: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    res = subprocess.run(cmd, cwd=str(cwd) if cwd else None, text=True, capture_output=True)
    if res.returncode != 0:
        raise RuntimeError(
            f"Command failed ({res.returncode}): {' '.join(cmd)}\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}"
        )
    return res


def main() -> int:
    vecs = build_vectors()
    py_lines = py_eval_trace(vecs)

    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        wal_dir = tmp / "wal_dir"
        wal_dir.mkdir()
        wal_file = wal_dir / "mms160.wal"
        live_wal = wal_dir / "live_bench_40b.wal"

        # 1. Compile & run live Linux MMU + caught-SIGSEGV + SIGKILL + /dev/full + D-state benchmark!
        live_asm = tmp / "live_bench.s"
        live_bin = tmp / "live_bench"
        run_checked(
            [
                "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-I", str(CELL_DIR), "-S", str(CELL_DIR / "mmu_cgroups_fsync_live_bench.c"), "-o", str(live_asm),
            ]
        )
        assert "%xmm" not in live_asm.read_text(encoding="utf-8"), "%xmm leaked in live_bench!"
        run_checked(
            [
                "gcc", "-std=c11", "-O2",
                "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                "-I", str(CELL_DIR), str(CELL_DIR / "mmu_cgroups_fsync_live_bench.c"), "-o", str(live_bin),
            ]
        )
        live_out = run_checked([str(live_bin), str(wal_dir), str(live_wal)]).stdout.strip()
        assert live_out.startswith("LIVE_BENCH_PASS|"), f"Live Linux bench failed: {live_out}"

        # 2. 5-Substrate Parity Ladder
        c_src = write_c_driver(tmp, vecs)
        c_asm = tmp / "driver_c160.s"
        c_bin = tmp / "driver_c160"
        run_checked(
            [
                "gcc", "-std=c11", "-O2", "-mgeneral-regs-only",
                "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-I", str(CELL_DIR), "-S", str(c_src), "-o", str(c_asm),
            ]
        )
        assert "%xmm" not in c_asm.read_text(encoding="utf-8"), "%xmm leaked in driver_c160!"
        run_checked(
            [
                "gcc", "-std=c11", "-O2",
                "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-Wconversion", "-Wsign-conversion",
                "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                "-I", str(CELL_DIR), str(c_src), "-o", str(c_bin),
            ]
        )
        c_lines = run_checked([str(c_bin), str(wal_dir), str(wal_file)]).stdout.strip().splitlines()
        assert wal_file.exists() and (wal_file.stat().st_mode & 0o777) == 0o600

        rs_rlib = tmp / "libsluice.rlib"
        run_checked(
            [
                "rustc", "--edition=2021", "--crate-type", "rlib",
                "-D", "warnings", "-C", "overflow-checks=yes",
                str(CELL_DIR / "motherboard_mmu_sluice.rs"), "-o", str(rs_rlib),
            ]
        )
        rs_src = write_rust_driver(tmp, vecs)
        rs_bin = tmp / "driver_rs160"
        run_checked(
            [
                "rustc", "--edition=2021", "-D", "warnings", "-C", "overflow-checks=yes",
                "--extern", f"sluice={rs_rlib}", str(rs_src), "-o", str(rs_bin),
            ]
        )
        rs_lines = run_checked([str(rs_bin)]).stdout.strip().splitlines()

        tb_path = write_sv_tb(tmp, vecs)
        rtl_vvp = tmp / "mms160_rtl.vvp"
        run_checked(
            ["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(CELL_DIR / "motherboard_mmu_sluice.sv"), str(tb_path)]
        )
        rtl_lines = run_checked(["vvp", "-N", str(rtl_vvp)]).stdout.strip().splitlines()

        synth_v = tmp / "mms160_core_synth.v"
        top_json = tmp / "mms160_top.json"
        yosys_core = run_checked(
            [
                "yosys",
                "-p",
                f"read_verilog -sv {CELL_DIR / 'motherboard_mmu_sluice.sv'}; "
                f"synth_ice40 -top motherboard_mmu_sluice; "
                f"write_verilog -noattr -noexpr {synth_v}",
            ]
        )
        assert re.search(r"^\s*SB_MAC16\s+\d+", yosys_core.stdout, re.M) is None, "SB_MAC16 DSP inferred!"

        gate_vvp = tmp / "mms160_gate.vvp"
        run_checked(
            [
                "iverilog", "-g2012", "-D", "NO_ICE40_DEFAULT_ASSIGNMENTS",
                "-o", str(gate_vvp), str(ICE40_SIM), str(synth_v), str(tb_path),
            ]
        )
        gate_lines = run_checked(["vvp", "-N", str(gate_vvp)]).stdout.strip().splitlines()

        assert len(py_lines) == len(vecs)
        for idx, v in enumerate(vecs):
            p, c, r, s, g = py_lines[idx], c_lines[idx], rs_lines[idx], rtl_lines[idx], gate_lines[idx]
            if not (p == c == r == s == g):
                raise AssertionError(
                    f"PARITY MISMATCH on [{idx + 1:02d}] {v.label}:\n"
                    f"  PY  : {p}\n  C11 : {c}\n  RUST: {r}\n  RTL : {s}\n  GATE: {g}"
                )

        tb_spi = write_spi_top_tb(tmp)
        spi_vvp = tmp / "mms160_spi_top.vvp"
        run_checked(
            [
                "iverilog", "-g2012", "-Wall", "-o", str(spi_vvp),
                str(CELL_DIR / "motherboard_mmu_sluice.sv"),
                str(CELL_DIR / "motherboard_mmu_spi_top.sv"),
                str(tb_spi),
            ]
        )
        spi_sim_out = run_checked(["vvp", "-N", str(spi_vvp)]).stdout.strip()
        assert "SPI_TOP_PASS" in spi_sim_out, f"SPI top simulation failed: {spi_sim_out}"

        yosys_top = run_checked(
            [
                "yosys",
                "-p",
                f"read_verilog -sv {CELL_DIR / 'motherboard_mmu_sluice.sv'} "
                f"{CELL_DIR / 'motherboard_mmu_spi_top.sv'}; "
                f"synth_ice40 -top motherboard_mmu_spi_top -json {top_json}",
            ]
        )
        assert re.search(r"^\s*SB_MAC16\s+\d+", yosys_top.stdout, re.M) is None, "SB_MAC16 DSP in SPI top!"
        m_lut = re.search(r"^\s*SB_LUT4\s+(\d+)", yosys_top.stdout, re.M)
        lut4_cnt = int(m_lut.group(1)) if m_lut else 0

        asc_path = tmp / "mms160_top.asc"
        pnr = subprocess.run(
            [
                "nextpnr-ice40", "--up5k", "--package", "sg48",
                "--pcf", str(CELL_DIR / "upduino_mms160_v3_1.pcf"),
                "--json", str(top_json), "--asc", str(asc_path),
                "--freq", "12", "--seed", "1",
            ],
            text=True,
            capture_output=True,
        )
        pnr_log = pnr.stdout + "\n" + pnr.stderr
        if pnr.returncode != 0:
            raise RuntimeError(f"nextpnr-ice40 failed:\n{pnr_log}")
        m_lc = re.search(r"ICESTORM_LC:\s+(\d+)/\s*5280", pnr_log)
        lc_cnt = int(m_lc.group(1)) if m_lc else 0
        m_pnr_f = re.search(r"Max frequency for clock[^:]*:\s*([0-9]+\.[0-9]+)\s*MHz", pnr_log)
        pnr_mhz = m_pnr_f.group(1) if m_pnr_f else "?"

        sta = run_checked(["icetime", "-d", "up5k", "-P", "sg48", "-c", "12", str(asc_path)])
        m_sta_f = re.search(r"\(([0-9]+\.[0-9]+)\s*MHz\)", sta.stdout)
        sta_mhz = m_sta_f.group(1) if m_sta_f else "?"

        receipt = {
            "cell": "CELL_47_MMU_CGROUPS_FSYNC_MOTHERBOARD_SLUICE",
            "live_linux_bench": live_out,
            "vectors_verified": len(vecs),
            "substrates": [
                "Python_int",
                "ISO_C11_UBSan_ASan_no_xmm_live_mmap_fork_sigkill",
                "Rust_no_std_forbid_unsafe",
                "SV2012_RTL",
                "Yosys_iCE40_cells_sim",
            ],
            "spi_top_verified": True,
            "xor_diff": 0,
            "wal_mode": "40_byte_WalFrame40_plus_SHA256_0600_O_NOFOLLOW_POSIX_fsync_dir_fsync_dev_full_verified",
            "sb_lut4": lut4_cnt,
            "icestorm_lc": lc_cnt,
            "sb_mac16_dsp": 0,
            "nextpnr_fmax_mhz": pnr_mhz,
            "icetime_fmax_mhz": sta_mhz,
            "final_wal_head": py_lines[-1].split("|")[-1],
        }
        (tmp / "c160_receipt.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(receipt, indent=2))
        print(
            f"[PASS] Cell 47: {len(vecs)}/{len(vecs)} 5-way XOR==0 + LIVE_BENCH_PASS, 0 float, 0 DSP, "
            f"{lut4_cnt} SB_LUT4, {lc_cnt}/5280 LC, nextpnr={pnr_mhz} MHz, icetime={sta_mhz} MHz."
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
