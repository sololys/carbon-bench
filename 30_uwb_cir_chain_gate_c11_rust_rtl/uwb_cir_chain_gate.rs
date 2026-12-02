#![no_std]
// uwb_cir_chain_gate.rs
//
// Standalone #![no_std] zero-float Rust reference and unit-test suite for Cell 30:
//   - Aligned #[repr(C)] 68-byte DMA frame (SpacetimeCirFrame16, 0 padding bytes)
//   - Bijective 16-bit 3xKeccak-chi5 + Feistel step transition (verified 1-to-1 over 65,536 states)
//   - Phase- and AGC-invariant Cauchy-Schwarz UWB CIR room lock with Anti-Rosetta
//     super-unitary guard (|P_re|^2 + |P_im|^2 > E_h * E_ref => GATE_KILL 0x00)
//   - Rising-edge sequential FRAM commit lock (FRAM < RAM < OPEN) and 64-cycle lease.
//
// Evidence boundary: INSPIRED_BY != IMPLEMENTS != PROVES.

pub const DW3000_TICK_FEMTOSECONDS: u64 = 15_650;
pub const UWB_CIR_TAP_COUNT: usize = 16;

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SpacetimeCirFrame16 {
    pub uwb_dt_ticks: u32,
    pub cir_i: [i16; UWB_CIR_TAP_COUNT],
    pub cir_q: [i16; UWB_CIR_TAP_COUNT],
}

const _: [(); 68] = [(); core::mem::size_of::<SpacetimeCirFrame16>()];

// DEL 12: UWB CIR TIDSREVERSERT ROMLÅS + DISKRET TILSTANDSKJEDE (RAD 535)
// ============================================================================

pub const UWB_CIR_TAPS_M: usize = 16;
pub const UWB_CHAIN_LINKS_K: usize = 4;
pub const UWB_L01_MAGIC_TOKEN: u32 = 0x5249_534F;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UwbCirChainVerdict {
    GateKill0x00(&'static str),
    GateHold0x3C(&'static str),
    GateTrap0x5A(&'static str),
    GateOpen0xA5 { committed_epoch: u16 },
}

impl UwbCirChainVerdict {
    #[must_use]
    pub const fn code_u8(&self) -> u8 {
        match self {
            Self::GateKill0x00(_) => 0x00,
            Self::GateHold0x3C(_) => 0x3C,
            Self::GateTrap0x5A(_) => 0x5A,
            Self::GateOpen0xA5 { .. } => 0xA5,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct UwbFramRoomTemplate {
    pub ref_i: [i16; UWB_CIR_TAPS_M],
    pub ref_q: [i16; UWB_CIR_TAPS_M],
    pub e_ref: u64,
    pub e_min: u64,
    pub e_max: u64,
    pub rho_p_q8: u16,
    pub dt_min_ticks: u32,
    pub dt_max_ticks: u32,
}

impl UwbFramRoomTemplate {
    /// Beregner forhåndslagret E_ref ved kalibrering i HOLD (0 float, sikker ved -32768).
    #[must_use]
    pub const fn compute_e_ref(ref_i: &[i16; UWB_CIR_TAPS_M], ref_q: &[i16; UWB_CIR_TAPS_M]) -> u64 {
        let mut acc: u64 = 0;
        let mut m: usize = 0;
        while m < UWB_CIR_TAPS_M {
            let ii = (ref_i[m] as i64) * (ref_i[m] as i64);
            let qq = (ref_q[m] as i64) * (ref_q[m] as i64);
            acc += (ii as u64) + (qq as u64);
            m += 1;
        }
        acc
    }
}

#[must_use]
pub const fn uwb_chi5_lane(v: u8) -> u8 {
    let b0 = ((v >> 0) & 1) ^ (((!(v >> 1)) & 1) & ((v >> 2) & 1));
    let b1 = ((v >> 1) & 1) ^ (((!(v >> 2)) & 1) & ((v >> 3) & 1));
    let b2 = ((v >> 2) & 1) ^ (((!(v >> 3)) & 1) & ((v >> 4) & 1));
    let b3 = ((v >> 3) & 1) ^ (((!(v >> 4)) & 1) & ((v >> 0) & 1));
    let b4 = ((v >> 4) & 1) ^ (((!(v >> 0)) & 1) & ((v >> 1) & 1));
    b0 | (b1 << 1) | (b2 << 2) | (b3 << 3) | (b4 << 4)
}

/// Bijektiv 16-bits lokal overgangsfunksjon (3x Keccak-chi5 + Feistel-bit 15).
#[must_use]
pub const fn uwb_chi16_bijection(u: u16) -> u16 {
    let l0 = uwb_chi5_lane((u & 0x1F) as u8);
    let l1 = uwb_chi5_lane(((u >> 5) & 0x1F) as u8);
    let l2 = uwb_chi5_lane(((u >> 10) & 0x1F) as u8);
    let b15 = ((u >> 15) & 1) ^ (((( !l0 ) & 1) as u16) & ((l1 & 1) as u16));
    (l0 as u16) | ((l1 as u16) << 5) | ((l2 as u16) << 10) | (b15 << 15)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct UwbCirEvaluationReport {
    pub p_re: i64,
    pub p_im: i64,
    pub e_h: u64,
    pub lhs_80: u128,
    pub rhs_80: u128,
    pub super_unitary_breach: bool,
    pub cauchy_pass: bool,
}

/// Eksakt 0-float Cauchy-Schwarz evaluator som matcher kora_uwb_cir_chain_gate.sv bit-for-bit:
///   ((|P_re|^2 + |P_im|^2) << 8) >= p * (E_h * E_ref)  &&  E_min <= E_h <= E_max
///   samt Anti-Rosetta vakt: |P_re|^2 + |P_im|^2 <= E_h * E_ref (forfalsket E_ref -> KILL).
#[must_use]
pub const fn evaluate_uwb_cir_cauchy_schwarz(
    cir_i: &[i16; UWB_CIR_TAPS_M],
    cir_q: &[i16; UWB_CIR_TAPS_M],
    tpl: &UwbFramRoomTemplate,
) -> UwbCirEvaluationReport {
    let mut p_re: i64 = 0;
    let mut p_im: i64 = 0;
    let mut e_h: u64 = 0;
    let mut m: usize = 0;
    while m < UWB_CIR_TAPS_M {
        let ci = cir_i[m] as i64;
        let cq = cir_q[m] as i64;
        let ri = tpl.ref_i[m] as i64;
        let rq = tpl.ref_q[m] as i64;
        p_re += ci * ri + cq * rq;
        p_im += cq * ri - ci * rq;
        e_h += ((ci * ci) as u64) + ((cq * cq) as u64);
        m += 1;
    }

    let abs_re = p_re.unsigned_abs() as u128;
    let abs_im = p_im.unsigned_abs() as u128;
    let sum_sq_72 = abs_re * abs_re + abs_im * abs_im;
    let eh_eref_72 = (e_h as u128) * (tpl.e_ref as u128);
    let super_unitary_breach = sum_sq_72 > eh_eref_72;
    let lhs_80 = sum_sq_72 << 8;
    let rhs_80 = (tpl.rho_p_q8 as u128) * eh_eref_72;
    let tpl_valid = (tpl.e_ref > 0)
        && (tpl.e_ref < (1u64 << 36))
        && (tpl.e_min > 0)
        && (tpl.e_max >= tpl.e_min)
        && (tpl.e_max < (1u64 << 36))
        && (tpl.rho_p_q8 > 0)
        && (tpl.rho_p_q8 <= 256);
    let cauchy_pass = tpl_valid
        && (!super_unitary_breach)
        && (e_h >= tpl.e_min)
        && (e_h <= tpl.e_max)
        && (lhs_80 >= rhs_80);

    UwbCirEvaluationReport {
        p_re,
        p_im,
        e_h,
        lhs_80,
        rhs_80,
        super_unitary_breach,
        cauchy_pass,
    }
}

pub const UWB_MAX_OPEN_LEASE_CYCLES: u8 = 64;

pub struct UwbCirChainGate {
    last_tick: u32,
    tick_seen: bool,
    prev_wal_done: bool,
    x_prev: u32,
    target_c: u32,
    chain_idx: u8,
    armed: bool,
    awaiting_wal: bool,
    open_lease_cnt: u8,
    trap_latched: bool,
    kill_latched: bool,
    commit_epoch: u16,
    tpl: UwbFramRoomTemplate,
}

impl UwbCirChainGate {
    #[must_use]
    pub const fn new(tpl: UwbFramRoomTemplate) -> Self {
        Self {
            last_tick: 0,
            tick_seen: false,
            prev_wal_done: false,
            x_prev: 0,
            target_c: 0,
            chain_idx: 0,
            armed: false,
            awaiting_wal: false,
            open_lease_cnt: 0,
            trap_latched: false,
            kill_latched: false,
            commit_epoch: 0,
            tpl,
        }
    }

    pub fn arm_challenge(
        &mut self,
        tick: u32,
        fram_cal_ready: bool,
        wal_commit_done: bool,
        x0: u32,
        target_c: u32,
        w_ext_id: u16,
    ) -> UwbCirChainVerdict {
        self.prev_wal_done = wal_commit_done;
        self.open_lease_cnt = 0;
        if self.kill_latched {
            return UwbCirChainVerdict::GateKill0x00("KILL_LATCHED");
        }
        if self.trap_latched {
            self.kill_latched = true;
            return UwbCirChainVerdict::GateKill0x00("TRAP_ESCALATED_TO_KILL");
        }
        if !fram_cal_ready {
            return UwbCirChainVerdict::GateHold0x3C("WAIT_FRAM_CAL_READY");
        }
        let tick_ok = (!self.tick_seen) || (tick > self.last_tick);
        let bad_cfg = (w_ext_id == 0)
            || wal_commit_done
            || (x0 == target_c)
            || (self.tpl.e_ref == 0)
            || (self.tpl.e_ref >= (1u64 << 36))
            || (self.tpl.e_min == 0)
            || (self.tpl.e_max < self.tpl.e_min)
            || (self.tpl.e_max >= (1u64 << 36))
            || (self.tpl.rho_p_q8 == 0)
            || (self.tpl.rho_p_q8 > 256)
            || (self.tpl.dt_min_ticks == 0)
            || (self.tpl.dt_max_ticks < self.tpl.dt_min_ticks);
        if (!tick_ok) || bad_cfg {
            self.kill_latched = true;
            self.armed = false;
            return UwbCirChainVerdict::GateKill0x00("BAD_ARM_STUCK_WAL_OR_STALE_TICK");
        }
        self.last_tick = tick;
        self.tick_seen = true;
        self.x_prev = x0;
        self.target_c = target_c;
        self.chain_idx = 0;
        self.armed = true;
        self.awaiting_wal = false;
        UwbCirChainVerdict::GateHold0x3C("CHAIN_ARMED_IN_HOLD")
    }

    pub fn verify_chain_link(
        &mut self,
        tick: u32,
        x_step: u32,
        step_witness_16: u16,
        uwb_dt_ticks: u32,
    ) -> UwbCirChainVerdict {
        if self.kill_latched || !self.armed || self.awaiting_wal || (self.chain_idx >= 4) {
            self.kill_latched = true;
            self.armed = false;
            return UwbCirChainVerdict::GateKill0x00("OUT_OF_ORDER_CHAIN_STEP");
        }
        let tick_ok = (!self.tick_seen) || (tick > self.last_tick);
        let hamming = (x_step ^ self.x_prev).count_ones();
        let fold_prev = ((self.x_prev & 0xFFFF) as u16)
            ^ (((self.x_prev >> 16) & 0xFFFF) as u16)
            ^ step_witness_16;
        let expect_lo = uwb_chi16_bijection(fold_prev);
        let local_ok = (step_witness_16 != 0) && (((x_step & 0xFFFF) as u16) == expect_lo);
        let hamming_ok = (hamming >= 4) && (hamming <= 16);
        let dt_ok = (uwb_dt_ticks >= self.tpl.dt_min_ticks) && (uwb_dt_ticks <= self.tpl.dt_max_ticks);
        let shortcut_err = (self.chain_idx < 3) && (x_step == self.target_c);
        let final_err = (self.chain_idx == 3) && (x_step != self.target_c);

        if (!tick_ok) || (!hamming_ok) || (!local_ok) || (!dt_ok) || shortcut_err || final_err {
            self.kill_latched = true;
            self.armed = false;
            return UwbCirChainVerdict::GateKill0x00("CHAIN_INVARIANT_OR_SHORTCUT_BREACH");
        }
        self.last_tick = tick;
        self.tick_seen = true;
        self.x_prev = x_step;
        self.chain_idx += 1;
        UwbCirChainVerdict::GateHold0x3C("LINK_VERIFIED_HOLD")
    }

    pub fn verify_cir_and_stage_fram_wal(
        &mut self,
        cir_i: &[i16; UWB_CIR_TAPS_M],
        cir_q: &[i16; UWB_CIR_TAPS_M],
    ) -> (UwbCirChainVerdict, UwbCirEvaluationReport) {
        let rep = evaluate_uwb_cir_cauchy_schwarz(cir_i, cir_q, &self.tpl);
        if self.kill_latched || !self.armed || (self.chain_idx != 4) {
            self.kill_latched = true;
            self.armed = false;
            return (UwbCirChainVerdict::GateKill0x00("CIR_BEFORE_FULL_CHAIN"), rep);
        }
        self.armed = false;
        if rep.super_unitary_breach {
            self.kill_latched = true;
            return (UwbCirChainVerdict::GateKill0x00("CORRUPTED_E_REF_SUPER_UNITARY_KILL"), rep);
        }
        if !rep.cauchy_pass {
            self.trap_latched = true;
            return (UwbCirChainVerdict::GateTrap0x5A("CIR_ECHO_OR_ENERGY_TRAP"), rep);
        }
        // Sekvensiell FRAM-scar FØR GATE_OPEN: hold 0x3C inntil stigende flanke på wal_commit_done
        self.awaiting_wal = true;
        (UwbCirChainVerdict::GateHold0x3C("WAIT_MB85RS64V_WAL_COMMIT"), rep)
    }

    pub fn confirm_fram_wal_commit(
        &mut self,
        wal_commit_done: bool,
        wal_io_error: bool,
    ) -> UwbCirChainVerdict {
        let rising_wal = wal_commit_done && (!self.prev_wal_done);
        self.prev_wal_done = wal_commit_done;
        if self.kill_latched || wal_io_error || !self.awaiting_wal {
            self.kill_latched = true;
            self.awaiting_wal = false;
            self.open_lease_cnt = 0;
            return UwbCirChainVerdict::GateKill0x00("WAL_IO_OR_SEQUENCE_BREACH");
        }
        if !rising_wal {
            return UwbCirChainVerdict::GateHold0x3C("STILL_WAITING_FRAM_COMMIT");
        }
        self.awaiting_wal = false;
        self.open_lease_cnt = UWB_MAX_OPEN_LEASE_CYCLES;
        self.commit_epoch = self.commit_epoch.saturating_add(1);
        UwbCirChainVerdict::GateOpen0xA5 {
            committed_epoch: self.commit_epoch,
        }
    }

    pub fn step_open_lease(&mut self) -> UwbCirChainVerdict {
        if self.kill_latched {
            self.open_lease_cnt = 0;
            return UwbCirChainVerdict::GateKill0x00("KILL_LATCHED");
        }
        if self.trap_latched {
            self.open_lease_cnt = 0;
            return UwbCirChainVerdict::GateTrap0x5A("TRAP_LATCHED");
        }
        if self.open_lease_cnt <= 1 {
            self.open_lease_cnt = 0;
            return UwbCirChainVerdict::GateHold0x3C("OPEN_LEASE_EXPIRED_TO_HOLD");
        }
        self.open_lease_cnt -= 1;
        UwbCirChainVerdict::GateOpen0xA5 {
            committed_epoch: self.commit_epoch,
        }
    }

    pub fn l01_recover(&mut self, tick: u32, token: u32, active_hw_fault: bool) -> UwbCirChainVerdict {
        self.open_lease_cnt = 0;
        if active_hw_fault {
            self.kill_latched = true;
            return UwbCirChainVerdict::GateKill0x00("TRIP_FREE_ACTIVE_FAULT");
        }
        let tick_ok = (!self.tick_seen) || (tick > self.last_tick);
        if (token != UWB_L01_MAGIC_TOKEN) || (!tick_ok) {
            self.kill_latched = true;
            return UwbCirChainVerdict::GateKill0x00("BAD_L01_TOKEN_OR_REPLAY_TICK");
        }
        self.last_tick = tick;
        self.tick_seen = true;
        self.kill_latched = false;
        self.trap_latched = false;
        self.armed = false;
        self.awaiting_wal = false;
        self.chain_idx = 0;
        UwbCirChainVerdict::GateHold0x3C("RECOVERED_TO_HOLD")
    }
}


#[cfg(test)]
mod tests {
    use super::*;

    fn build_valid_uwb_step(x_prev: u32, desired_hi16: u16, step_witness_16: u16) -> u32 {
        let fold = ((x_prev & 0xFFFF) as u16) ^ (((x_prev >> 16) & 0xFFFF) as u16) ^ step_witness_16;
        let lo = uwb_chi16_bijection(fold);
        ((desired_hi16 as u32) << 16) | (lo as u32)
    }

    #[test]
    fn test_72_uwb_chi16_bijection_is_one_to_one_over_all_65536_states() {
        let mut seen = [0u64; 1024];
        let mut u: u32 = 0;
        while u < 65_536 {
            let y = uwb_chi16_bijection(u as u16) as usize;
            let word = y >> 6;
            let bit = 1u64 << (y & 63);
            assert_eq!(seen[word] & bit, 0, "Collision at output {y}");
            seen[word] |= bit;
            u += 1;
        }
    }

    #[test]
    fn test_73_uwb_cir_cauchy_schwarz_90deg_phase_and_agc_invariance_and_fram_before_open() {
        let ref_i: [i16; 16] = [1200, -850, 430, -210, 980, -640, 310, 150, -520, 270, -190, 410, -90, 60, -45, 30];
        let ref_q: [i16; 16] = [-400, 620, -510, 330, -290, 710, -180, 440, 260, -350, 120, -240, 110, -80, 55, -25];
        let e_ref = UwbFramRoomTemplate::compute_e_ref(&ref_i, &ref_q);
        let tpl = UwbFramRoomTemplate {
            ref_i,
            ref_q,
            e_ref,
            e_min: e_ref / 4,
            e_max: e_ref * 8,
            rho_p_q8: 220, // cos^2(phi) >= 220/256 = 0.859375
            dt_min_ticks: 100,
            dt_max_ticks: 8_525,
        };

        // Roter bærebølgefase +90 grader og skaler AGC med 2x: (I_m, Q_m) = (-2*Q_ref, 2*I_ref)
        let mut cir_i = [0i16; 16];
        let mut cir_q = [0i16; 16];
        let mut m: usize = 0;
        while m < 16 {
            cir_i[m] = -2 * ref_q[m];
            cir_q[m] = 2 * ref_i[m];
            m += 1;
        }

        let x0: u32 = 0x1357_2468;
        let x1 = build_valid_uwb_step(x0, 0x135F, 0x0111);
        let x2 = build_valid_uwb_step(x1, 0x13FF, 0x0223);
        let x3 = build_valid_uwb_step(x2, 0x1FFF, 0x0445);
        let target_c = build_valid_uwb_step(x3, 0x3FFF, 0x0889);

        let mut gate = UwbCirChainGate::new(tpl);
        assert_eq!(gate.arm_challenge(10, true, false, x0, target_c, 0x42), UwbCirChainVerdict::GateHold0x3C("CHAIN_ARMED_IN_HOLD"));
        assert_eq!(gate.verify_chain_link(11, x1, 0x0111, 640), UwbCirChainVerdict::GateHold0x3C("LINK_VERIFIED_HOLD"));
        assert_eq!(gate.verify_chain_link(12, x2, 0x0223, 642), UwbCirChainVerdict::GateHold0x3C("LINK_VERIFIED_HOLD"));
        assert_eq!(gate.verify_chain_link(13, x3, 0x0445, 641), UwbCirChainVerdict::GateHold0x3C("LINK_VERIFIED_HOLD"));
        assert_eq!(gate.verify_chain_link(14, target_c, 0x0889, 640), UwbCirChainVerdict::GateHold0x3C("LINK_VERIFIED_HOLD"));

        let (v_stage, rep) = gate.verify_cir_and_stage_fram_wal(&cir_i, &cir_q);
        assert_eq!(rep.p_re, 0);
        assert_eq!(rep.p_im, 2 * (e_ref as i64));
        assert!(!rep.super_unitary_breach);
        assert!(rep.cauchy_pass);
        // Må holde 0x3C før FRAM er ferdig!
        assert_eq!(v_stage, UwbCirChainVerdict::GateHold0x3C("WAIT_MB85RS64V_WAL_COMMIT"));
        assert_eq!(gate.confirm_fram_wal_commit(false, false), UwbCirChainVerdict::GateHold0x3C("STILL_WAITING_FRAM_COMMIT"));
        assert_eq!(gate.confirm_fram_wal_commit(true, false), UwbCirChainVerdict::GateOpen0xA5 { committed_epoch: 1 });
    }

    #[test]
    fn test_74_uwb_cir_int16_min_neg32768_full_scale_exact_zero_overflow() {
        let min_arr = [i16::MIN; 16];
        let e_ref = UwbFramRoomTemplate::compute_e_ref(&min_arr, &min_arr);
        assert_eq!(e_ref, 1u64 << 35);
        let tpl = UwbFramRoomTemplate {
            ref_i: min_arr,
            ref_q: min_arr,
            e_ref,
            e_min: 1,
            e_max: (1u64 << 36) - 1,
            rho_p_q8: 256,
            dt_min_ticks: 10,
            dt_max_ticks: 1000,
        };
        let rep = evaluate_uwb_cir_cauchy_schwarz(&min_arr, &min_arr, &tpl);
        assert_eq!(rep.p_re, 1i64 << 35);
        assert_eq!(rep.p_im, 0);
        assert_eq!(rep.e_h, 1u64 << 35);
        assert_eq!(rep.lhs_80, 1u128 << 78);
        assert_eq!(rep.rhs_80, 1u128 << 78);
        assert!(rep.cauchy_pass);
    }

    #[test]
    fn test_75_uwb_chain_shortcut_x0_to_c_and_low_hamming_cut_to_kill() {
        let ref_i = [1000i16; 16];
        let ref_q = [0i16; 16];
        let e_ref = UwbFramRoomTemplate::compute_e_ref(&ref_i, &ref_q);
        let tpl = UwbFramRoomTemplate {
            ref_i,
            ref_q,
            e_ref,
            e_min: 100,
            e_max: e_ref * 4,
            rho_p_q8: 220,
            dt_min_ticks: 100,
            dt_max_ticks: 1000,
        };
        let x0: u32 = 0x0000_0001;
        // Lag et gyldig 1-stegs mål og prøv å presentere det allerede på ledd 1 (i < 4):
        let c_shortcut = build_valid_uwb_step(x0, 0x000F, 0x0123);
        let mut gate = UwbCirChainGate::new(tpl);
        let _ = gate.arm_challenge(1, true, false, x0, c_shortcut, 7);
        assert_eq!(
            gate.verify_chain_link(2, c_shortcut, 0x0123, 500).code_u8(),
            0x00
        );
    }

    #[test]
    fn test_76_uwb_cir_saturation_spoofing_and_orthogonal_small_energy_trap() {
        // Viser også hvorfor ((|P_re|^2 + |P_im|^2) << 8) >= p * E_h * E_ref er nødvendig:
        // Ved E_h = 1, E_ref = 1, p = 220 ville (p * E_h * E_ref) >> 8 blitt 0 og sluppet ortogonal støy gjennom!
        let mut ref_i = [0i16; 16];
        let ref_q = [0i16; 16];
        ref_i[0] = 1;
        let tpl = UwbFramRoomTemplate {
            ref_i,
            ref_q,
            e_ref: 1,
            e_min: 1,
            e_max: 100,
            rho_p_q8: 220,
            dt_min_ticks: 10,
            dt_max_ticks: 100,
        };
        // Ortogonal impuls på tap 1 (P_re = 0, P_im = 0, E_h = 1):
        let mut ortho_i = [0i16; 16];
        ortho_i[1] = 1;
        let rep_ortho = evaluate_uwb_cir_cauchy_schwarz(&ortho_i, &ref_q, &tpl);
        assert_eq!(rep_ortho.lhs_80, 0);
        assert_eq!(rep_ortho.rhs_80, 220);
        assert!(!rep_ortho.cauchy_pass);

        // Høyeffekts spoofing over E_max -> avvises (cauchy_pass == false -> GATE_TRAP 0x5A):
        let mut spoof_i = [0i16; 16];
        spoof_i[0] = 500; // E_h = 250_000 > E_max = 100
        let rep_spoof = evaluate_uwb_cir_cauchy_schwarz(&spoof_i, &ref_q, &tpl);
        assert!(!rep_spoof.cauchy_pass);
    }

    #[test]
    fn test_77_uwb_audit_forged_low_e_ref_super_unitary_breach_cuts_to_kill() {
        let ref_i = [1000i16; 16];
        let ref_q = [0i16; 16];
        // Korrupt/manipulert e_ref = 1 mens ref_i = 1000 (sann E_ref = 16_000_000)
        let tpl = UwbFramRoomTemplate {
            ref_i,
            ref_q,
            e_ref: 1,
            e_min: 1,
            e_max: 50_000_000,
            rho_p_q8: 220,
            dt_min_ticks: 100,
            dt_max_ticks: 1000,
        };
        let x0: u32 = 0x1357_2468;
        let x1 = build_valid_uwb_step(x0, 0x135F, 0x0111);
        let x2 = build_valid_uwb_step(x1, 0x13FF, 0x0223);
        let x3 = build_valid_uwb_step(x2, 0x1FFF, 0x0445);
        let target_c = build_valid_uwb_step(x3, 0x3FFF, 0x0889);

        let mut gate = UwbCirChainGate::new(tpl);
        let _ = gate.arm_challenge(10, true, false, x0, target_c, 0x42);
        let _ = gate.verify_chain_link(11, x1, 0x0111, 640);
        let _ = gate.verify_chain_link(12, x2, 0x0223, 640);
        let _ = gate.verify_chain_link(13, x3, 0x0445, 640);
        let _ = gate.verify_chain_link(14, target_c, 0x0889, 640);
        let (v, rep) = gate.verify_cir_and_stage_fram_wal(&ref_i, &ref_q);
        assert!(rep.super_unitary_breach);
        assert_eq!(v, UwbCirChainVerdict::GateKill0x00("CORRUPTED_E_REF_SUPER_UNITARY_KILL"));
    }

    #[test]
    fn test_78_uwb_audit_stuck_high_wal_done_rejected_and_64_cycle_lease_expires() {
        let ref_i = [500i16; 16];
        let ref_q = [0i16; 16];
        let e_ref = UwbFramRoomTemplate::compute_e_ref(&ref_i, &ref_q);
        let tpl = UwbFramRoomTemplate {
            ref_i,
            ref_q,
            e_ref,
            e_min: 100,
            e_max: e_ref * 4,
            rho_p_q8: 220,
            dt_min_ticks: 100,
            dt_max_ticks: 1000,
        };
        let x0: u32 = 0x1357_2468;
        let x1 = build_valid_uwb_step(x0, 0x135F, 0x0111);
        let x2 = build_valid_uwb_step(x1, 0x13FF, 0x0223);
        let x3 = build_valid_uwb_step(x2, 0x1FFF, 0x0445);
        let target_c = build_valid_uwb_step(x3, 0x3FFF, 0x0889);

        // 1. Fastlåst wal_commit_done == true ved arming skal gi umiddelbar GATE_KILL (0x00)
        let mut gate = UwbCirChainGate::new(tpl);
        assert_eq!(gate.arm_challenge(1, true, true, x0, target_c, 9).code_u8(), 0x00);

        // 2. L01-gjenoppretting + nominell åpning + utløp av 64-syklus leietid til HOLD
        assert_eq!(gate.l01_recover(5, UWB_L01_MAGIC_TOKEN, false).code_u8(), 0x3C);
        assert_eq!(gate.arm_challenge(6, true, false, x0, target_c, 9).code_u8(), 0x3C);
        let _ = gate.verify_chain_link(7, x1, 0x0111, 500);
        let _ = gate.verify_chain_link(8, x2, 0x0223, 500);
        let _ = gate.verify_chain_link(9, x3, 0x0445, 500);
        let _ = gate.verify_chain_link(10, target_c, 0x0889, 500);
        let _ = gate.verify_cir_and_stage_fram_wal(&ref_i, &ref_q);
        let _ = gate.confirm_fram_wal_commit(false, false);
        assert_eq!(gate.confirm_fram_wal_commit(true, false).code_u8(), 0xA5);

        let mut c: u8 = 0;
        while c < 63 {
            assert_eq!(gate.step_open_lease().code_u8(), 0xA5);
            c += 1;
        }
        assert_eq!(gate.step_open_lease().code_u8(), 0x3C);

        // 3. Overtallig 5. kjedesteg (chain_idx >= 4) skal kutte direkte til GATE_KILL (0x00)
        assert_eq!(gate.arm_challenge(20, true, false, x0, target_c, 9).code_u8(), 0x3C);
        let _ = gate.verify_chain_link(21, x1, 0x0111, 500);
        let _ = gate.verify_chain_link(22, x2, 0x0223, 500);
        let _ = gate.verify_chain_link(23, x3, 0x0445, 500);
        let _ = gate.verify_chain_link(24, target_c, 0x0889, 500);
        let x5 = build_valid_uwb_step(target_c, 0x7FFF, 0x0111);
        assert_eq!(gate.verify_chain_link(25, x5, 0x0111, 500).code_u8(), 0x00);

        // 4. Frittstående evaluate_uwb_cir_cauchy_schwarz avviser null-terskel rho_p_q8 == 0
        let mut zero_tpl = tpl;
        zero_tpl.rho_p_q8 = 0;
        assert!(!evaluate_uwb_cir_cauchy_schwarz(&ref_i, &ref_q, &zero_tpl).cauchy_pass);
    }
}
