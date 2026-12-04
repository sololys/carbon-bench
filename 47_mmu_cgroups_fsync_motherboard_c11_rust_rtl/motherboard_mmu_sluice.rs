#![no_std]
#![forbid(unsafe_code)]

//! Cell 47 — Motherboard Space Geometry: MMU Page Boundary, cgroups v2 Collar,
//! Durable fsync() Hysteresis & HPIS Copper Override Sluice (`0 float`).

pub const STATE_KILL: u8 = 0x00;
pub const STATE_HOLD: u8 = 0x3C;
pub const STATE_TRAP: u8 = 0x5A;
pub const STATE_OPEN: u8 = 0xA5;

pub const CGROUP_CANDIDATE: u8 = 0x01;

pub const FAULT_NONE: u8 = 0x00;
pub const FAULT_EXT_KILL: u8 = 0x01;
pub const FAULT_HPIS_SABOTAGE: u8 = 0x02;
pub const FAULT_WEIR_OVERFLOW: u8 = 0x03;
pub const FAULT_NON_MONOTONIC: u8 = 0x04;
pub const FAULT_POISON_INT16: u8 = 0x05;
pub const FAULT_BAD_PARAMS: u8 = 0x06;
pub const FAULT_RAIL_SHORT: u8 = 0x07;
pub const FAULT_MMU_PAGE_XOUT: u8 = 0x08;
pub const FAULT_CGROUP_MEM_MAX: u8 = 0x09;
pub const FAULT_DSTATE_WATCHDOG: u8 = 0x0A;
pub const FAULT_THERMO_HYSTERESIS: u8 = 0x0B;

pub const PI_CGROUP_HIGH_COLLAR: u16 = 0x0001;
pub const PI_HYST_LOOP_WEAK: u16 = 0x0002;
pub const PI_SIGKILL_WAIT_REAP: u16 = 0x0004;
pub const PI_UNVERIFIED_BOOT: u16 = 0x0040;
pub const PI_NO_WITNESS_HPIS: u16 = 0x0080;

pub const FLAG_CLAIM_OPEN: u8 = 0x01;
pub const FLAG_RAIL_P: u8 = 0x02;
pub const FLAG_RAIL_N: u8 = 0x04;
pub const FLAG_L01_REQ: u8 = 0x08;
pub const FLAG_L01_CLRTRAP: u8 = 0x10;
pub const FLAG_HPIS_PERMIT: u8 = 0x20;
pub const FLAG_HPIS_BYPASS: u8 = 0x40;
pub const FLAG_SIGSEGV_CAUGHT: u8 = 0x80;

pub const L01_MAGIC: u32 = 0x5249_5331;
pub const COOLDOWN_STEPS: u8 = 2;
pub const POISON_I16: i16 = i16::MIN;

#[derive(Clone, Copy, Debug)]
pub struct Mms160Input {
    pub seq_tick: u32,
    pub act_id: u32,
    pub wit_id: u32,
    pub l01_token: u32,
    pub candidate_x: u32,
    pub mirror_key: u32,
    pub fwd_bus_y: u32,
    pub addr_offset: u32,
    pub page_bytes: u32,
    pub mem_cur_pages: u32,
    pub mem_high_pages: u32,
    pub mem_max_pages: u32,
    pub n_erased_bits: u16,
    pub landauer_min_uj: u16,
    pub q_diss_uj: u32,
    pub hyst_area_pdq: u16,
    pub hyst_min_pdq: u16,
    pub dstate_wait_ticks: u16,
    pub watchdog_max_ticks: u16,
    pub sigkill_sent: u8,
    pub os_proc_reaped: u8,
    pub u_cmd: i16,
    pub u_max: i16,
    pub weir_pressure: u16,
    pub weir_geom_max: u16,
    pub cand_scar: u8,
    pub flags: u8,
    pub ext_kill: u8,
}

#[derive(Clone, Copy, Debug)]
pub struct Mms160Ctx {
    pub state: u8,
    pub scar_mask: u8,
    pub fault_code: u8,
    pub cooldown_cnt: u8,
    pub boot_verified: u8,
    pub prev_l01_req: u8,
    pub seq_started: u8,
    pub last_seq_tick: u32,
    pub u_out_reg: i16,
    pub pi_comb_reg: u16,
    pub margin_num_reg: u32,
    pub landauer_req_reg: u32,
    pub wal_count: u16,
    pub wal_head: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct Mms160Output {
    pub state: u8,
    pub actuate_5v: u8,
    pub weir_dump: u8,
    pub scar_mask: u8,
    pub fault_code: u8,
    pub cooldown_cnt: u8,
    pub cgroup_zone: u8,
    pub roundtrip_ok: u8,
    pub wal_appended: u8,
    pub voltage_mv: u16,
    pub u_out: i16,
    pub pi_comb: u16,
    pub margin_pages: u32,
    pub landauer_req_uj: u32,
    pub wal_count: u16,
    pub wal_head: u32,
}

#[inline]
pub fn reversible_step(x: u32, key: u32) -> u32 {
    x.rotate_left(16) ^ key
}

#[inline]
pub fn clamp_i16(v: i16, lim: i16) -> i16 {
    let nlim = 0i16.wrapping_sub(lim);
    if v < nlim {
        nlim
    } else if v > lim {
        lim
    } else {
        v
    }
}

#[inline]
pub fn mul_u16_shift_add(a: u16, b: u16) -> u32 {
    let mut mc = a as u32;
    let mut mp = b;
    let mut acc = 0u32;
    let mut i = 0u32;
    while i < 16 {
        if (mp & 1) != 0 {
            acc = acc.wrapping_add(mc);
        }
        mc <<= 1;
        mp >>= 1;
        i += 1;
    }
    acc
}

#[inline]
pub fn eval_cgroup_collar(cur_p: u32, high_p: u32, max_p: u32) -> u8 {
    if high_p == 0 || max_p == 0 || high_p > max_p {
        STATE_KILL
    } else if cur_p >= max_p {
        STATE_KILL
    } else if cur_p >= high_p {
        STATE_HOLD
    } else {
        CGROUP_CANDIDATE
    }
}

#[inline]
pub fn wal_mix32(prev_head: u32, seq_tick: u32, wit_id: u32, verdict: u8, u_bits: u16, payload: u32) -> u32 {
    let v0 = prev_head ^ 0x9E37_79B9;
    let v1 = v0 ^ seq_tick;
    let r1 = v1.rotate_left(7);
    let v2 = r1.wrapping_add(wit_id);
    let v3 = v2 ^ payload;
    let r2 = v3.rotate_left(13);
    let v4 = r2.wrapping_add(((verdict as u32) << 16) | (u_bits as u32));
    v4 ^ (v4 >> 16)
}

impl Mms160Ctx {
    pub const fn new() -> Self {
        Self {
            state: STATE_HOLD,
            scar_mask: 0,
            fault_code: FAULT_NONE,
            cooldown_cnt: 0,
            boot_verified: 0,
            prev_l01_req: 0,
            seq_started: 0,
            last_seq_tick: 0,
            u_out_reg: 0,
            pi_comb_reg: 0,
            margin_num_reg: 0,
            landauer_req_reg: 0,
            wal_count: 0,
            wal_head: 0,
        }
    }

    pub fn logic_reset(&mut self) {
        self.u_out_reg = 0;
        if self.state == STATE_OPEN {
            self.state = STATE_HOLD;
        }
    }

    pub fn step(&mut self, inp: &Mms160Input) -> Mms160Output {
        if self.state == STATE_OPEN {
            self.state = STATE_HOLD;
        }
        self.u_out_reg = 0;

        let claim_open = (inp.flags & FLAG_CLAIM_OPEN) != 0;
        let rail_p = (inp.flags & FLAG_RAIL_P) != 0;
        let rail_n = (inp.flags & FLAG_RAIL_N) != 0;
        let l01_req = (inp.flags & FLAG_L01_REQ) != 0;
        let l01_clrtrap = (inp.flags & FLAG_L01_CLRTRAP) != 0;
        let hpis_permit = (inp.flags & FLAG_HPIS_PERMIT) != 0;
        let hpis_bypass = (inp.flags & FLAG_HPIS_BYPASS) != 0;
        let sigsegv_caught = (inp.flags & FLAG_SIGSEGV_CAUGHT) != 0;

        let l01_rising = self.prev_l01_req == 0 && l01_req;
        let l01_auth = l01_rising && inp.l01_token == L01_MAGIC;

        let poison_hit = inp.u_cmd == POISON_I16 || inp.u_max == POISON_I16;
        let non_mono = self.seq_started != 0 && inp.seq_tick <= self.last_seq_tick;
        let weir_hit = inp.weir_geom_max == 0 || inp.weir_pressure > inp.weir_geom_max;
        let bad_params = inp.page_bytes == 0
            || inp.mem_high_pages == 0
            || inp.mem_max_pages == 0
            || inp.mem_high_pages > inp.mem_max_pages
            || inp.landauer_min_uj == 0
            || inp.hyst_min_pdq == 0
            || inp.watchdog_max_ticks == 0
            || inp.u_max <= 0;
        let rail_short = rail_p == rail_n;
        let self_wit = claim_open && inp.act_id != 0 && inp.act_id == inp.wit_id;

        let recovered_x = reversible_step(inp.fwd_bus_y, inp.mirror_key);
        let roundtrip_ok = recovered_x == inp.candidate_x;

        let mmu_xout_fault = (!bad_params) && inp.addr_offset >= inp.page_bytes;
        let cgroup_zone = eval_cgroup_collar(inp.mem_cur_pages, inp.mem_high_pages, inp.mem_max_pages);
        let margin_pages = if inp.mem_cur_pages < inp.mem_max_pages {
            inp.mem_max_pages - inp.mem_cur_pages
        } else {
            0
        };

        let landauer_req_uj = mul_u16_shift_add(inp.n_erased_bits, inp.landauer_min_uj);
        let thermo_violated = inp.q_diss_uj < landauer_req_uj;
        let hyst_weak = inp.hyst_area_pdq < inp.hyst_min_pdq;

        let dstate_hung_kill = (!bad_params) && inp.dstate_wait_ticks > inp.watchdog_max_ticks;
        let sigkill_wait_reap = inp.sigkill_sent != 0 && inp.os_proc_reaped == 0 && (!dstate_hung_kill);

        let new_fault = if inp.ext_kill != 0 {
            FAULT_EXT_KILL
        } else if hpis_bypass || self_wit {
            FAULT_HPIS_SABOTAGE
        } else if weir_hit {
            FAULT_WEIR_OVERFLOW
        } else if non_mono {
            FAULT_NON_MONOTONIC
        } else if poison_hit {
            FAULT_POISON_INT16
        } else if bad_params {
            FAULT_BAD_PARAMS
        } else if rail_short {
            FAULT_RAIL_SHORT
        } else if mmu_xout_fault {
            FAULT_MMU_PAGE_XOUT
        } else if cgroup_zone == STATE_KILL {
            FAULT_CGROUP_MEM_MAX
        } else if dstate_hung_kill {
            FAULT_DSTATE_WATCHDOG
        } else if claim_open && thermo_violated {
            FAULT_THERMO_HYSTERESIS
        } else {
            FAULT_NONE
        };

        let trap_trigger = (!roundtrip_ok) || sigsegv_caught;
        let eff_scar_bit = if inp.cand_scar != 0 { inp.cand_scar } else { 0x01 };
        let new_scars = if trap_trigger { eff_scar_bit } else { 0x00 };

        let mut pi_comb = 0u16;
        if cgroup_zone == STATE_HOLD {
            pi_comb |= PI_CGROUP_HIGH_COLLAR;
        }
        if hyst_weak || ((!claim_open) && thermo_violated) {
            pi_comb |= PI_HYST_LOOP_WEAK;
        }
        if sigkill_wait_reap {
            pi_comb |= PI_SIGKILL_WAIT_REAP;
        }
        if self.boot_verified == 0 {
            pi_comb |= PI_UNVERIFIED_BOOT;
        }
        if claim_open && (inp.act_id == 0 || inp.wit_id == 0 || (!hpis_permit)) {
            pi_comb |= PI_NO_WITNESS_HPIS;
        }

        /* SLUSE-12: scar_mask evaluated strictly BEFORE pi_comb != 0 */
        let accum_scars = self.scar_mask | new_scars;
        let clr_trap_ok = l01_auth && l01_clrtrap && new_scars == 0;
        let has_fault = new_fault != FAULT_NONE;
        let in_kill = (!has_fault) && self.state == STATE_KILL;
        let kill_cool = in_kill && self.cooldown_cnt > 0;
        let kill_recov = in_kill && self.cooldown_cnt == 0 && l01_auth;
        let trap_active = (!has_fault) && (!in_kill) && accum_scars != 0 && (!clr_trap_ok);
        let norm_branch = (!has_fault) && (!in_kill) && (!trap_active);

        let next_scar = if (kill_recov && clr_trap_ok) || (norm_branch && clr_trap_ok) {
            0
        } else {
            accum_scars
        };

        let cal_mask = pi_comb & (!PI_UNVERIFIED_BOOT);
        let cal_clean = (!claim_open) && cal_mask == 0 && next_scar == 0;
        let open_ok = norm_branch && claim_open && pi_comb == 0 && rail_p && (!rail_n) && hpis_permit;
        let kill_rec_st = if accum_scars != 0 && (!l01_clrtrap) {
            STATE_TRAP
        } else {
            STATE_HOLD
        };

        let next_state = if has_fault {
            STATE_KILL
        } else if in_kill {
            if kill_recov { kill_rec_st } else { STATE_KILL }
        } else if trap_active {
            STATE_TRAP
        } else if open_ok {
            STATE_OPEN
        } else {
            STATE_HOLD
        };

        let next_fault = if has_fault {
            new_fault
        } else if kill_recov {
            FAULT_NONE
        } else {
            self.fault_code
        };

        let next_cool = if has_fault {
            COOLDOWN_STEPS
        } else if kill_cool {
            self.cooldown_cnt - 1
        } else {
            self.cooldown_cnt
        };

        let next_boot = if has_fault || in_kill {
            0
        } else if trap_active {
            self.boot_verified
        } else if norm_branch && clr_trap_ok {
            if cal_clean { 1 } else { 0 }
        } else if norm_branch && cal_clean {
            1
        } else {
            self.boot_verified
        };

        let u_lim = if bad_params { 0 } else { inp.u_max };
        let u_clmp = clamp_i16(inp.u_cmd, u_lim);
        let next_u = if open_ok { u_clmp } else { 0 };

        self.prev_l01_req = if l01_req { 1 } else { 0 };
        if !non_mono {
            self.last_seq_tick = inp.seq_tick;
            self.seq_started = 1;
        }

        let wal_l01_ev = kill_recov || (norm_branch && clr_trap_ok);
        let mut wal_h = self.wal_head;
        let mut wal_c = self.wal_count;
        if wal_l01_ev {
            wal_h = wal_mix32(
                wal_h,
                inp.seq_tick,
                inp.l01_token,
                if kill_recov { kill_rec_st } else { STATE_HOLD },
                0,
                margin_pages,
            );
            wal_c = wal_c.saturating_add(1);
        }
        if open_ok {
            wal_h = wal_mix32(
                wal_h,
                inp.seq_tick,
                inp.wit_id,
                STATE_OPEN,
                next_u as u16,
                inp.candidate_x,
            );
            wal_c = wal_c.saturating_add(1);
        }

        self.state = next_state;
        self.scar_mask = next_scar;
        self.fault_code = next_fault;
        self.cooldown_cnt = next_cool;
        self.boot_verified = next_boot;
        self.u_out_reg = next_u;
        self.pi_comb_reg = pi_comb;
        self.margin_num_reg = margin_pages;
        self.landauer_req_reg = landauer_req_uj;
        self.wal_head = wal_h;
        self.wal_count = wal_c;

        Mms160Output {
            state: next_state,
            actuate_5v: if next_state == STATE_OPEN { 1 } else { 0 },
            weir_dump: if weir_hit || next_fault == FAULT_WEIR_OVERFLOW { 1 } else { 0 },
            scar_mask: next_scar,
            fault_code: next_fault,
            cooldown_cnt: next_cool,
            cgroup_zone,
            roundtrip_ok: if roundtrip_ok { 1 } else { 0 },
            wal_appended: if wal_l01_ev || open_ok { 1 } else { 0 },
            voltage_mv: if next_state == STATE_OPEN { 5000 } else { 0 },
            u_out: next_u,
            pi_comb,
            margin_pages,
            landauer_req_uj,
            wal_count: wal_c,
            wal_head: wal_h,
        }
    }
}
