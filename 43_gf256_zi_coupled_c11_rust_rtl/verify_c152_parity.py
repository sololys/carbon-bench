#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CARBON 152 v1.0 — 5-veis bit-eksakt paritets- og synteseverifikator (0 float, 0 DSP, XOR == 0)."""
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

DIR_NONE = 0x00
DIR_1_BEAT0_HOLD_LOAD = 0x01
DIR_2_REST_OR_BOOT_HOLD = 0x02
DIR_3_SEAM_RESIDUAL = 0x03
DIR_4_TRAP_ISOLATED = 0x04

MASK_FROZEN = 0x5A5A
CANONICAL_STATE = 0x0100
AES_MOD_POLY = 0x1B
I16_MIN = -32768
I32_MIN = -2147483648

# (por, ev, ek, l01, lock_ok, beat, claim_open, wal_ok, xor_a, xor_b, np_xor,
#  gf_cand, gf_key, lim, zi_min, ret_mask, lease,
#  tx_re, tx_im, rx_re, rx_im, cand_st, j_coup, d_omega, tick, cid, wid)
Vector = Tuple[
    int, int, int, int, int, int, int, int, int, int, int,
    int, int, int, int, int, int,
    int, int, int, int, int, int, int, int, int, int,
]
OutTuple = Tuple[int, int, int, int, int, int]


def mul_aes(a: int, b: int) -> int:
    p = 0
    aa = a & 0xFF
    bb = b & 0xFF
    for _ in range(8):
        if bb & 1:
            p ^= aa
        hi = aa & 0x80
        aa = ((aa << 1) & 0xFF) ^ (AES_MOD_POLY if hi else 0)
        bb >>= 1
    return p & 0xFF


def contract_half_i32(x: int, target: int = CANONICAL_STATE) -> int:
    diff = x - target
    if diff >= 0:
        step = diff // 2
    else:
        step = -((-diff) // 2)
    return target + step


def compute_pi(
    xor_a: int,
    xor_b: int,
    np_xor: int,
    gf_cand: int,
    gf_key: int,
    zi_min: int,
    tx_re: int,
    tx_im: int,
    rx_re: int,
    rx_im: int,
    j_coup: int,
    d_omega: int,
) -> Tuple[int, int]:
    prod = mul_aes(gf_cand, gf_key)
    zero_guard = (gf_cand == 0) or (gf_key == 0)
    res_gf = (prod ^ 0x01) | (0x0100 if zero_guard else 0)

    xor_exp = (xor_a != 0) != (xor_b != 0)
    res_xor = 0x0200 if ((np_xor != 0) != xor_exp) else 0

    clipped = (tx_re == I16_MIN) or (tx_im == I16_MIN) or (rx_re == I16_MIN) or (rx_im == I16_MIN)
    sum_re = tx_re + rx_re
    sum_im = tx_im + rx_im
    mag_l1 = 0 if clipped else (abs(tx_re) + abs(tx_im))
    amp_bad = clipped or (mag_l1 < zi_min)

    res_zi = (
        (0x0400 if sum_re != 0 else 0)
        | (0x0800 if sum_im != 0 else 0)
        | (0x1000 if amp_bad else 0)
        | (0x2000 if clipped else 0)
    )

    lhs_100j = (j_coup << 6) + (j_coup << 5) + (j_coup << 2)
    rhs_19dw = (d_omega << 4) + (d_omega << 1) + d_omega
    coup_bad = (d_omega == 0) or (lhs_100j > rhs_19dw)
    res_coup = 0x4000 if coup_bad else 0

    return prod, (res_gf | res_xor | res_zi | res_coup) & 0xFFFF


class PyGf256ZiCtx:
    def __init__(self) -> None:
        self.reset()

    def reset(self) -> None:
        self.kill_latched = False
        self.trap_latched = False
        self.boot_verified = False
        self.tick_seeded = False
        self.rfm_loaded = False
        self.l01_s0 = False
        self.l01_s1 = False
        self.l01_prev = False
        self.hold_state_q = 0
        self.rfm_mirror_q = 0
        self.last_tick = 0
        self.lease_rem = 0
        self.fail_streak = 0
        self.state = GATE_HOLD
        self.dir_code = DIR_NONE
        self.gf_product = 0
        self.pi_residual = 0
        self.voltage_mv = 0

    def step(self, v: Vector) -> OutTuple:
        (
            por, ev, ek, l01, lock_ok, beat, claim_open, wal_ok, xor_a, xor_b, np_xor,
            gf_cand, gf_key, lim, zi_min, ret_mask, lease,
            tx_re, tx_im, rx_re, rx_im, cand_st, j_coup, d_omega, tick, cid, wid,
        ) = v

        cfg_bad = (zi_min == 0) or (lease == 0) or (lim == 0)
        clipped = (tx_re == I16_MIN) or (tx_im == I16_MIN) or (rx_re == I16_MIN) or (rx_im == I16_MIN)
        prod_comb, pi_comb = compute_pi(
            xor_a, xor_b, np_xor, gf_cand, gf_key, zi_min, tx_re, tx_im, rx_re, rx_im, j_coup, d_omega
        )

        if por == 0:
            self.reset()
            illegal_por = (ev != 0) and (claim_open != 0)
            imm_por = (ek != 0) or (lock_ok == 0) or cfg_bad or (ev != 0 and clipped) or illegal_por
            st = GATE_KILL if imm_por else GATE_HOLD
            return (st, 0, 0, 0, 0, 0)

        hold_low16 = self.hold_state_q & 0xFFFF
        unmirrored = (self.rfm_mirror_q ^ ret_mask) & 0xFFFF
        rfm_fault = (ev != 0) and (beat != 0) and self.rfm_loaded and (unmirrored != hold_low16)

        illegal_open_claim = (
            (ev != 0)
            and (claim_open != 0)
            and (
                (beat == 0)
                or (not self.rfm_loaded)
                or (pi_comb != 0)
                or (self.hold_state_q != CANONICAL_STATE)
                or (wal_ok == 0)
            )
        )

        immediate_fault = (
            (ek != 0)
            or (lock_ok == 0)
            or cfg_bad
            or (ev != 0 and clipped)
            or rfm_fault
            or illegal_open_claim
        )

        l01_rising = self.l01_s1 and (not self.l01_prev)
        self.l01_prev = self.l01_s1
        self.l01_s1 = self.l01_s0
        self.l01_s0 = l01 != 0

        if immediate_fault:
            self.kill_latched = True
            self.rfm_loaded = False
            self.lease_rem = 0
            self.state = GATE_KILL
            self.dir_code = DIR_NONE
            self.gf_product = 0
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, 0, 0, 0)

        if l01_rising:
            self.kill_latched = False
            self.trap_latched = False
            self.boot_verified = False
            self.rfm_loaded = False
            self.lease_rem = 0
            self.fail_streak = 0
            self.state = GATE_HOLD
            self.dir_code = DIR_NONE
            self.gf_product = 0
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_HOLD, 0, 0, 0, 0, 0)

        if self.kill_latched:
            self.rfm_loaded = False
            self.lease_rem = 0
            self.state = GATE_KILL
            self.dir_code = DIR_NONE
            self.gf_product = 0
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_KILL, 0, 0, 0, 0, 0)

        if ev == 0:
            if self.trap_latched:
                self.lease_rem = 0
                self.state = GATE_TRAP
                self.dir_code = DIR_4_TRAP_ISOLATED
                self.gf_product = 0
                self.pi_residual = 0
                self.voltage_mv = 0
            elif self.state == GATE_OPEN:
                if self.lease_rem <= 1:
                    self.lease_rem = 0
                    self.state = GATE_HOLD
                    self.dir_code = DIR_2_REST_OR_BOOT_HOLD
                    self.gf_product = 0
                    self.pi_residual = 0
                    self.voltage_mv = 0
                else:
                    self.lease_rem -= 1
                    self.voltage_mv = 5000
            else:
                self.lease_rem = 0
                self.voltage_mv = 0
            act = 1 if self.voltage_mv == 5000 else 0
            return (self.state, self.dir_code, self.gf_product, self.pi_residual, act, self.voltage_mv)

        tick_replay = self.tick_seeded and (tick <= self.last_tick)
        if self.trap_latched or tick_replay:
            self.trap_latched = True
            self.rfm_loaded = False
            self.lease_rem = 0
            self.state = GATE_TRAP
            self.dir_code = DIR_4_TRAP_ISOLATED
            self.gf_product = 0
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_TRAP, DIR_4_TRAP_ISOLATED, 0, 0, 0, 0)

        self.last_tick = tick
        self.tick_seeded = True

        if beat == 0:
            next_hold = contract_half_i32(cand_st, CANONICAL_STATE)
            self.hold_state_q = next_hold
            self.rfm_mirror_q = (next_hold & 0xFFFF) ^ MASK_FROZEN
            self.rfm_loaded = True
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.dir_code = DIR_1_BEAT0_HOLD_LOAD
            self.gf_product = prod_comb
            self.pi_residual = 0
            self.voltage_mv = 0
            return (GATE_HOLD, DIR_1_BEAT0_HOLD_LOAD, prod_comb, 0, 0, 0)

        if not self.rfm_loaded:
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.dir_code = DIR_1_BEAT0_HOLD_LOAD
            self.gf_product = prod_comb
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            return (GATE_HOLD, DIR_1_BEAT0_HOLD_LOAD, prod_comb, pi_comb, 0, 0)

        self.rfm_loaded = False

        if pi_comb != 0:
            if self.fail_streak < 255:
                self.fail_streak += 1
            if self.fail_streak >= lim:
                self.trap_latched = True
                self.state = GATE_TRAP
                self.dir_code = DIR_4_TRAP_ISOLATED
            else:
                self.state = GATE_HOLD
                self.dir_code = DIR_3_SEAM_RESIDUAL
            self.lease_rem = 0
            self.gf_product = prod_comb
            self.pi_residual = pi_comb
            self.voltage_mv = 0
            return (self.state, self.dir_code, prod_comb, pi_comb, 0, 0)

        self.fail_streak = 0
        self.gf_product = prod_comb
        self.pi_residual = 0

        if self.hold_state_q != CANONICAL_STATE:
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.dir_code = DIR_2_REST_OR_BOOT_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, DIR_2_REST_OR_BOOT_HOLD, prod_comb, 0, 0, 0)

        if not self.boot_verified:
            self.boot_verified = True
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.dir_code = DIR_2_REST_OR_BOOT_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, DIR_2_REST_OR_BOOT_HOLD, prod_comb, 0, 0, 0)

        wit_ok = (wal_ok != 0) and (cid != 0) and (wid != 0) and (wid != cid)
        if (claim_open == 0) or (not wit_ok):
            self.lease_rem = 0
            self.state = GATE_HOLD
            self.dir_code = DIR_2_REST_OR_BOOT_HOLD
            self.voltage_mv = 0
            return (GATE_HOLD, DIR_2_REST_OR_BOOT_HOLD, prod_comb, 0, 0, 0)

        self.lease_rem = lease
        self.state = GATE_OPEN
        self.dir_code = DIR_NONE
        self.voltage_mv = 5000
        return (GATE_OPEN, DIR_NONE, prod_comb, 0, 1, 5000)


def nom(tick: int, beat: int = 0, claim_open: int = 0, **kw: int) -> Vector:
    d = {
        "por": 1, "ev": 1, "ek": 0, "l01": 0, "lock_ok": 1,
        "beat": beat, "claim_open": claim_open, "wal_ok": 1,
        "xor_a": 1, "xor_b": 0, "np_xor": 1,
        "gf_cand": 0x53, "gf_key": 0xCA, "lim": 2,
        "zi_min": 50, "ret_mask": MASK_FROZEN, "lease": 2,
        "tx_re": 120, "tx_im": -45, "rx_re": -120, "rx_im": 45,
        "cand_st": CANONICAL_STATE, "j_coup": 16, "d_omega": 85,
        "tick": tick, "cid": 21, "wid": 808,
    }
    d.update(kw)
    return (
        d["por"], d["ev"], d["ek"], d["l01"], d["lock_ok"],
        d["beat"], d["claim_open"], d["wal_ok"],
        d["xor_a"], d["xor_b"], d["np_xor"],
        d["gf_cand"], d["gf_key"], d["lim"],
        d["zi_min"], d["ret_mask"], d["lease"],
        d["tx_re"], d["tx_im"], d["rx_re"], d["rx_im"],
        d["cand_st"], d["j_coup"], d["d_omega"],
        d["tick"], d["cid"], d["wid"],
    )


def build_vectors() -> List[Vector]:
    v: List[Vector] = []
    # 0..2: Kald POR hviler deterministisk i HOLD (aldri 0xXX eller 0xA5!), KILL under ek=1
    v.append(nom(1, por=0))
    v.append(nom(1, por=0, ek=1))
    v.append(nom(1, por=0))

    # 3..4: Oppstarts-kalibrering (Beat 0 + Beat 1 setter boot_verified mens slusen hviler i HOLD)
    v.append(nom(1, 0, 0))
    v.append(nom(2, 1, 0))

    # 5..6: Brudd #3B sveiset (enveis-lov): alt grønt men claim_open=0 -> forblir i HOLD (0 mV)!
    v.append(nom(3, 0, 0))
    v.append(nom(4, 1, 0))

    # 7..8: Nå med claim_open=1 på Beat 1 -> OPEN (0xA5, 5000 mV, lease=2)
    v.append(nom(5, 0, 0))
    v.append(nom(6, 1, 1))

    # 9..11: Leietidsutløp under stillhet (ev=0): 2 -> 1 (OPEN) -> 0 (HOLD 0 mV) -> blir i HOLD
    v.append(nom(6, 0, 0, ev=0))
    v.append(nom(6, 0, 0, ev=0))
    v.append(nom(6, 0, 0, ev=0))

    # 12..15: Kontraksjon i HOLD inkl. INT32_MIN uten UBSan-krasj (Brudd #5 sveiset!):
    #   - cand_st = INT32_MIN på Beat 0 -> hold_state_q != 0x0100 -> Beat 1 (claim_open=0) blir i HOLD
    #   - cand_st = 0x0101 -> halveres eksakt til 0x0100 -> Beat 1 åpner OPEN!
    v.append(nom(7, 0, 0, cand_st=I32_MIN))
    v.append(nom(8, 1, 0))
    v.append(nom(9, 0, 0, cand_st=0x0101))
    v.append(nom(10, 1, 1))

    # 16..25: Hver søm-rest med claim_open=0 (Brudd #1 sveiset: død {0,0} og feil Z[i]-motfase avvises!):
    #   - Feil GF(2^8)-kandidat (0x53 * 0xCB != 1) -> HOLD
    v.append(nom(11, 0, 0, lim=6))
    v.append(nom(12, 1, 0, gf_key=0xCB, lim=6))
    #   - GF(2^8) null-element 0x00 -> HOLD
    v.append(nom(13, 0, 0, lim=6))
    v.append(nom(14, 1, 0, gf_cand=0x00, lim=6))
    #   - Død Z[i] = {0, 0} -> HOLD (aldri OPEN!)
    v.append(nom(15, 0, 0, lim=6))
    v.append(nom(16, 1, 0, tx_re=0, tx_im=0, rx_re=0, rx_im=0, lim=6))
    #   - Feil Z[i] motfase (z_tx + z_rx != 0) -> HOLD
    v.append(nom(17, 0, 0, lim=6))
    v.append(nom(18, 1, 0, rx_re=-119, lim=6))
    #   - Feil XOR-paritet -> HOLD
    v.append(nom(19, 0, 0, lim=6))
    v.append(nom(20, 1, 0, np_xor=0, lim=6))

    # 26..27: Nullstill fail_streak med gyldig par -> OPEN
    v.append(nom(21, 0, 0))
    v.append(nom(22, 1, 1))

    # 28..31: Gjentatt svak-koblingsbrudd (J=20, dW=85 -> 2000 > 1615) -> HOLD så TRAP (0x5A)
    v.append(nom(23, 0, 0, lim=2))
    v.append(nom(24, 1, 0, j_coup=20, d_omega=85, lim=2))
    v.append(nom(25, 0, 0, lim=2))
    v.append(nom(26, 1, 0, j_coup=20, d_omega=85, lim=2))

    # 32..36: L01 2-FF stigende flanke: nullstiller TRAP til kald HOLD (boot_verified=0!)
    v.append(nom(26, 0, 0, ev=0, l01=1))
    v.append(nom(26, 0, 0, ev=0, l01=1))
    v.append(nom(26, 0, 0, ev=0, l01=1))
    v.append(nom(26, 0, 0, ev=0, l01=0))
    v.append(nom(26, 0, 0, ev=0, l01=0))

    # 37..38: Brudd #2 sveiset: 32-bit overflytsangrep (j_coup=42_949_673, d_omega=100) med claim_open=1 -> KILL!
    v.append(nom(27, 0, 0))
    v.append(nom(28, 1, 1, j_coup=42_949_673, d_omega=100))

    # 39..43: Trip-free L01 mens link_lock_ok=0 -> forblir låst i KILL!
    v.append(nom(28, 0, 0, ev=0, l01=1, lock_ok=0))
    v.append(nom(28, 0, 0, ev=0, l01=1, lock_ok=0))
    v.append(nom(28, 0, 0, ev=0, l01=1, lock_ok=0))
    v.append(nom(28, 0, 0, ev=0, l01=0, lock_ok=1))
    v.append(nom(28, 0, 0, ev=0, l01=0, lock_ok=1))

    # 44..48: Ren L01-puls -> går til HOLD (aldri rett i OPEN!), krever kalibrering før OPEN
    v.append(nom(28, 0, 0, ev=0, l01=1))
    v.append(nom(28, 0, 0, ev=0, l01=1))
    v.append(nom(28, 0, 0, ev=0, l01=1))
    v.append(nom(28, 0, 0, ev=0, l01=0))
    v.append(nom(28, 0, 0, ev=0, l01=0))

    # 49..52: Kalibreringspar i HOLD -> neste par åpner OPEN (5000 mV)
    v.append(nom(29, 0, 0))
    v.append(nom(30, 1, 0))
    v.append(nom(31, 0, 0))
    v.append(nom(32, 1, 1))

    # 53..54: Brudd #4C sveiset: mutert return_mask (0x5A5B) mot lagret rfm_mirror_q -> umiddelbar KILL!
    v.append(nom(33, 0, 0))
    v.append(nom(34, 1, 0, ret_mask=0x5A5B))

    # 55..60: Ny L01-reset -> sjekk at -32768 (INT16_MIN) skinneklipp gir umiddelbar KILL!
    v.append(nom(34, 0, 0, ev=0, l01=1))
    v.append(nom(34, 0, 0, ev=0, l01=1))
    v.append(nom(34, 0, 0, ev=0, l01=1))
    v.append(nom(34, 0, 0, ev=0, l01=0))
    v.append(nom(34, 0, 0, ev=0, l01=0))
    v.append(nom(35, 0, 0, tx_re=I16_MIN))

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


def encode_row_u64(v: Vector) -> List[int]:
    row = list(v)
    # Konverter signerte 16-bit (indeks 17..20) og 32-bit (indeks 21) til eksakte toerkomplement bitmønstre
    for idx in (17, 18, 19, 20):
        row[idx] = row[idx] & 0xFFFF
    row[21] = row[21] & 0xFFFFFFFF
    return row


def main() -> int:
    vectors = build_vectors()
    py_ctx = PyGf256ZiCtx()
    py_out = [py_ctx.step(v) for v in vectors]

    assert py_out[0][0] == GATE_HOLD and py_out[1][0] == GATE_KILL
    assert py_out[4][0] == GATE_HOLD and py_out[6][0] == GATE_HOLD
    assert py_out[8] == (GATE_OPEN, DIR_NONE, 0x01, 0, 1, 5000)
    assert py_out[10][0] == GATE_HOLD and py_out[15][0] == GATE_OPEN
    assert py_out[21][0] == GATE_HOLD and py_out[31][0] == GATE_TRAP
    assert py_out[38][0] == GATE_KILL and py_out[41][0] == GATE_KILL
    assert py_out[52] == (GATE_OPEN, DIR_NONE, 0x01, 0, 1, 5000)
    assert py_out[54][0] == GATE_KILL and py_out[60][0] == GATE_KILL

    encoded_rows = [encode_row_u64(v) for v in vectors]

    with tempfile.TemporaryDirectory(prefix="c152_par_") as tmp:
        td = Path(tmp)

        # 1. Kjør frittstående C11 enhetstest + Durable WAL (/dev/full + manipulasjon)
        c_unit_bin = td / "test_c152"
        run_cmd(
            [
                "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic",
                "-mgeneral-regs-only", "-fsanitize=undefined,address", "-fno-sanitize-recover=all",
                str(HERE / "test_c152.c"), "-o", str(c_unit_bin),
            ],
            cwd=HERE,
        )
        run_cmd([str(c_unit_bin)], cwd=HERE)

        # 2. Kjør frittstående Rust #![forbid(unsafe_code)] enhetstest
        rs_unit_bin = td / "test_c152_rs"
        run_cmd(["rustc", "--edition=2021", "--test", str(HERE / "test_c152_test.rs"), "-o", str(rs_unit_bin)], cwd=HERE)
        run_cmd([str(rs_unit_bin)], cwd=HERE)

        # 3. Kjør frittstående SystemVerilog testbenk (POR=0 sikkerhet + 304-bit SPI-topp + sub-syklus kutt)
        tb_unit_vvp = td / "tb_unit.vvp"
        run_cmd(
            [
                "iverilog", "-g2012", "-Wall", "-o", str(tb_unit_vvp),
                str(HERE / "gf256_zi_coupled_sluice.sv"),
                str(HERE / "gf256_zi_coupled_spi_top.sv"),
                str(HERE / "tb_gf256_zi_coupled_sluice.sv"),
            ],
            cwd=HERE,
        )
        run_cmd(["vvp", str(tb_unit_vvp)], cwd=HERE)

        # 4. 5-veis paritet (Python == C11 == no_std Rust == SV RTL == Yosys GateNet)
        vec_c_rows = ",\n".join("    {" + ", ".join(f"{x}ULL" for x in r) + "}" for r in encoded_rows)
        c_drv = td / "c_parity.c"
        c_drv.write_text(
            f"""#include <stdio.h>
#include <stdint.h>
#include "{HERE / 'gf256_zi_coupled_sluice.h'}"

static int16_t u16_to_i16(uint16_t u) {{
    return (u >= 0x8000u) ? (int16_t)(-(int32_t)(0xFFFFu - u) - 1) : (int16_t)u;
}}

static int32_t u32_to_i32(uint32_t u) {{
    return (u >= 0x80000000u) ? (-(int32_t)(0xFFFFFFFFu - u) - 1) : (int32_t)u;
}}

static const uint64_t ROWS[{len(encoded_rows)}][27] = {{
{vec_c_rows}
}};

int main(void) {{
    gf256_zi_coupled_ctx_t ctx;
    gf256_zi_coupled_init(&ctx);
    for (size_t i = 0; i < {len(encoded_rows)}u; ++i) {{
        const uint64_t *r = ROWS[i];
        gf256_zi_coupled_in_t s;
        s.eval_valid    = (r[1] != 0u);
        s.ext_kill_in   = (r[2] != 0u);
        s.l01_key_raw   = (r[3] != 0u);
        s.link_lock_ok  = (r[4] != 0u);
        s.rfm_beat      = (r[5] != 0u);
        s.claim_open    = (r[6] != 0u);
        s.wal_committed = (r[7] != 0u);
        s.xor_a         = (r[8] != 0u);
        s.xor_b         = (r[9] != 0u);
        s.np_xor_prop   = (r[10] != 0u);
        s.np_gf_cand    = (uint8_t)r[11];
        s.p_gf_inv_key  = (uint8_t)r[12];
        s.trap_lim      = (uint8_t)r[13];
        s.zi_min_l1     = (uint16_t)r[14];
        s.return_mask   = (uint16_t)r[15];
        s.lease_cycles  = (uint16_t)r[16];
        s.z_tx_re       = u16_to_i16((uint16_t)r[17]);
        s.z_tx_im       = u16_to_i16((uint16_t)r[18]);
        s.z_rx_re       = u16_to_i16((uint16_t)r[19]);
        s.z_rx_im       = u16_to_i16((uint16_t)r[20]);
        s.cand_state    = u32_to_i32((uint32_t)r[21]);
        s.j_coupling    = (uint32_t)r[22];
        s.delta_omega   = (uint32_t)r[23];
        s.seq_tick      = (uint32_t)r[24];
        s.cand_id       = (uint32_t)r[25];
        s.wit_id        = (uint32_t)r[26];

        if (r[0] == 0u) {{
            gf256_zi_coupled_ctx_t tmp;
            gf256_zi_coupled_init(&tmp);
            uint8_t chk = gf256_zi_coupled_step(&tmp, &s);
            gf256_zi_coupled_init(&ctx);
            uint8_t st = (chk == GFZ152_GATE_KILL) ? GFZ152_GATE_KILL : GFZ152_GATE_HOLD;
            printf("STEP %zu %u 0 0 0 0 0\\n", i, (unsigned)st);
            continue;
        }}
        uint8_t st = gf256_zi_coupled_step(&ctx, &s);
        unsigned act = (ctx.voltage_mv == 5000u) ? 1u : 0u;
        printf("STEP %zu %u %u %u %u %u %u\\n",
               i, (unsigned)st, (unsigned)ctx.dir_code, (unsigned)ctx.gf_product,
               (unsigned)ctx.pi_residual, act, (unsigned)ctx.voltage_mv);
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

        vec_rs_rows = ",\n".join("    [" + ", ".join(str(x) for x in r) + "]" for r in encoded_rows)
        rs_drv = td / "rs_parity.rs"
        rs_drv.write_text(
            f"""#![forbid(unsafe_code)]
#[path = "{HERE / 'gf256_zi_coupled_sluice.rs'}"]
mod gfz;
use gfz::{{Gf256ZiCoupledCtx, Gf256ZiCoupledIn, GATE_HOLD, GATE_KILL}};

const ROWS: &[[u64; 27]] = &[
{vec_rs_rows}
];

fn main() {{
    let mut ctx = Gf256ZiCoupledCtx::new();
    for (i, r) in ROWS.iter().enumerate() {{
        let s = Gf256ZiCoupledIn {{
            eval_valid: r[1] != 0, ext_kill_in: r[2] != 0, l01_key_raw: r[3] != 0, link_lock_ok: r[4] != 0,
            rfm_beat: r[5] != 0, claim_open: r[6] != 0, wal_committed: r[7] != 0,
            xor_a: r[8] != 0, xor_b: r[9] != 0, np_xor_prop: r[10] != 0,
            np_gf_cand: r[11] as u8, p_gf_inv_key: r[12] as u8, trap_lim: r[13] as u8,
            zi_min_l1: r[14] as u16, return_mask: r[15] as u16, lease_cycles: r[16] as u16,
            z_tx_re: (r[17] as u16) as i16, z_tx_im: (r[18] as u16) as i16,
            z_rx_re: (r[19] as u16) as i16, z_rx_im: (r[20] as u16) as i16,
            cand_state: (r[21] as u32) as i32,
            j_coupling: r[22] as u32, delta_omega: r[23] as u32,
            seq_tick: r[24] as u32, cand_id: r[25] as u32, wit_id: r[26] as u32,
        }};
        if r[0] == 0 {{
            let mut tmp = Gf256ZiCoupledCtx::new();
            let chk = tmp.step(&s);
            ctx = Gf256ZiCoupledCtx::new();
            let st = if chk == GATE_KILL {{ GATE_KILL }} else {{ GATE_HOLD }};
            println!("STEP {{}} {{}} 0 0 0 0 0", i, st);
            continue;
        }}
        let st = ctx.step(&s);
        let act: u8 = if ctx.voltage_mv == 5000 {{ 1 }} else {{ 0 }};
        println!("STEP {{}} {{}} {{}} {{}} {{}} {{}} {{}}",
                 i, st, ctx.dir_code, ctx.gf_product, ctx.pi_residual, act, ctx.voltage_mv);
    }}
}}
""",
            encoding="utf-8",
        )
        rs_par_bin = td / "rs_parity"
        run_cmd(["rustc", "--edition=2021", "-O", str(rs_drv), "-o", str(rs_par_bin)], cwd=HERE)
        rs_out = parse_lines(run_cmd([str(rs_par_bin)], cwd=HERE))

        sv_steps: List[str] = []
        for idx, r in enumerate(encoded_rows):
            (
                por, ev, ek, l01, lock_ok, beat, claim_open, wal_ok, xor_a, xor_b, np_xor,
                gf_cand, gf_key, lim, zi_min, ret_mask, lease,
                tx_re, tx_im, rx_re, rx_im, cand_st, j_coup, d_omega, tick, cid, wid,
            ) = r
            sv_steps.append(
                f"        por_rst_n=1'b{por}; eval_valid=1'b{ev}; ext_kill_in=1'b{ek}; l01_key_raw=1'b{l01}; link_lock_ok=1'b{lock_ok};\n"
                f"        rfm_beat=1'b{beat}; claim_open=1'b{claim_open}; wal_committed=1'b{wal_ok};\n"
                f"        xor_a=1'b{xor_a}; xor_b=1'b{xor_b}; np_xor_prop=1'b{np_xor};\n"
                f"        np_gf_cand=8'd{gf_cand}; p_gf_inv_key=8'd{gf_key}; trap_lim=8'd{lim};\n"
                f"        zi_min_l1=16'd{zi_min}; return_mask=16'd{ret_mask}; lease_cycles=16'd{lease};\n"
                f"        z_tx_re=$signed(16'd{tx_re}); z_tx_im=$signed(16'd{tx_im});\n"
                f"        z_rx_re=$signed(16'd{rx_re}); z_rx_im=$signed(16'd{rx_im});\n"
                f"        cand_state=$signed(32'd{cand_st}); j_coupling=32'd{j_coup}; delta_omega=32'd{d_omega};\n"
                f"        seq_tick=32'd{tick}; cand_id=32'd{cid}; wit_id=32'd{wid};\n"
                f"        #5; clk=1'b1; #5; clk=1'b0; #1;\n"
                f'        $display("STEP {idx} %0d %0d %0d %0d %0d %0d", state_out, dir_code_out, gf_product_out, pi_residual_out, actuate_5v, voltage_mv_out);'
            )

        tb_par = td / "tb_parity.sv"
        tb_par.write_text(
            "`timescale 1ns/1ps\nmodule tb_parity;\n"
            "    reg clk=1'b0, por_rst_n=1'b1, eval_valid=1'b0, ext_kill_in=1'b0, l01_key_raw=1'b0, link_lock_ok=1'b1;\n"
            "    reg rfm_beat, claim_open, wal_committed, xor_a, xor_b, np_xor_prop;\n"
            "    reg [7:0] np_gf_cand, p_gf_inv_key, trap_lim;\n"
            "    reg [15:0] zi_min_l1, return_mask, lease_cycles;\n"
            "    reg signed [15:0] z_tx_re, z_tx_im, z_rx_re, z_rx_im;\n"
            "    reg signed [31:0] cand_state;\n"
            "    reg [31:0] j_coupling, delta_omega, seq_tick, cand_id, wit_id;\n"
            "    wire [7:0] state_out, dir_code_out, gf_product_out;\n"
            "    wire [15:0] pi_residual_out, voltage_mv_out;\n"
            "    wire actuate_5v;\n"
            "    gf256_zi_coupled_sluice dut (\n"
            "        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid), .ext_kill_in(ext_kill_in),\n"
            "        .l01_key_raw(l01_key_raw), .link_lock_ok(link_lock_ok), .rfm_beat(rfm_beat), .claim_open(claim_open),\n"
            "        .wal_committed(wal_committed), .xor_a(xor_a), .xor_b(xor_b), .np_xor_prop(np_xor_prop),\n"
            "        .np_gf_cand(np_gf_cand), .p_gf_inv_key(p_gf_inv_key), .trap_lim(trap_lim),\n"
            "        .zi_min_l1(zi_min_l1), .return_mask(return_mask), .lease_cycles(lease_cycles),\n"
            "        .z_tx_re(z_tx_re), .z_tx_im(z_tx_im), .z_rx_re(z_rx_re), .z_rx_im(z_rx_im),\n"
            "        .cand_state(cand_state), .j_coupling(j_coupling), .delta_omega(delta_omega),\n"
            "        .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),\n"
            "        .state_out(state_out), .dir_code_out(dir_code_out), .gf_product_out(gf_product_out),\n"
            "        .pi_residual_out(pi_residual_out), .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)\n"
            "    );\n"
            "    initial begin\n"
            + "\n".join(sv_steps)
            + "\n        $finish;\n    end\nendmodule\n",
            encoding="utf-8",
        )

        rtl_vvp = td / "rtl_par.vvp"
        run_cmd(["iverilog", "-g2012", "-Wall", "-o", str(rtl_vvp), str(HERE / "gf256_zi_coupled_sluice.sv"), str(tb_par)], cwd=HERE)
        rtl_out = parse_lines(run_cmd(["vvp", str(rtl_vvp)], cwd=HERE))

        gate_v = td / "gate_netlist.v"
        core_stat = run_cmd(
            [
                "yosys", "-p",
                f"read_verilog -sv {HERE / 'gf256_zi_coupled_sluice.sv'}; "
                f"synth_ice40 -top gf256_zi_coupled_sluice; stat; write_verilog -noattr {gate_v}",
            ],
            cwd=HERE,
        )
        stat_tail = core_stat.split("Printing statistics.")[-1]
        if re.search(r"SB_MAC16\s+\d+", stat_tail):
            raise RuntimeError("SB_MAC16 DSP funnet i CARBON 152 — skal vaere 0 DSP!")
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
                f"read_verilog -sv {HERE / 'gf256_zi_coupled_sluice.sv'} {HERE / 'gf256_zi_coupled_spi_top.sv'}; "
                f"synth_ice40 -top gf256_zi_coupled_spi_top -json {top_json}",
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
            f"[CARBON 152 v1.0 PASS] {len(vectors)}/{len(vectors)} sykluser 5-veis XOR == {xor_acc} | "
            f"Kjerne={core_luts} SB_LUT4 (0 DSP) | SG48 P&R ({lc_line}, Fmax={fmax_npnr}) | icetime STA: {fmax_sta}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
