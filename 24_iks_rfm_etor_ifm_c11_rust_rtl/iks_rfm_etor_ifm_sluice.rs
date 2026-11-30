#![no_std]
#![forbid(unsafe_code)]

pub const IREI_GATE_KILL: u8 = 0x00;
pub const IREI_GATE_HOLD: u8 = 0x3C;
pub const IREI_GATE_TRAP: u8 = 0x5A;
pub const IREI_GATE_OPEN: u8 = 0xA5;

pub const IREI_LAT_ACTIVE_MAX: u16 = 25_000;
pub const IREI_LAT_LOCKED_MAX: u16 = 30_000;
pub const IREI_L01_TOKEN_MAGIC: u32 = 0x5249_534F;
pub const IREI_WAL_GENESIS_TAG: u32 = 0x811C_9DC5;

/// Sealed typestate token constructible ONLY when OPEN (0xA5) and IFM OR-fuse commit succeed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct IfmCommitWitness {
    ifm_fuse: u16,
    wal_tag: u32,
}

impl IfmCommitWitness {
    pub const fn ifm_fuse(&self) -> u16 {
        self.ifm_fuse
    }
    pub const fn wal_tag(&self) -> u32 {
        self.wal_tag
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct IreiSluiceState {
    pub last_tick: u16,
    pub rfm_a: u32,
    pub rfm_b: u32,
    pub rfm_p: u8,
    pub rosetta_tag_q: u16,
    pub cand_ifm_q: u16,
    pub ifm_fuse_q: u16,
    pub kill_latched: u8,
    pub trap_latched: u8,
    pub commit_count: u16,
    pub wal_tag: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct IreiStepIn {
    pub tick_in: u16,
    pub s_a: u16,
    pub s_b: u16,
    pub m_ab: u16,
    pub m_ba: u16,
    pub rfm_fault_xor: u32,
    pub tag_sym: u16,
    pub tag_ctl: u16,
    pub tag_hw: u16,
    pub cand_ifm_mask: u16,
    pub ifm_clear_mask: u16,
    pub g_barrier: i16,
    pub pi_risk: u16,
    pub tau_limit: u16,
    pub latency_ticks: u16,
    pub paid_heat_krj: u16,
    pub w_ext_id: u16,
    pub claim_d2_reversible: u8,
    pub req_raw_export: u8,
    pub l01_reset_stb: u8,
    pub l01_token: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct IreiStepOut {
    pub gate_state: u8,
    pub rail_mv: u16,
    pub rfm_p: u8,
    pub ifm_fuse: u16,
    pub kill_latched: u8,
    pub trap_latched: u8,
    pub commit_count: u16,
    pub wal_tag: u32,
    pub witness: Option<IfmCommitWitness>,
}

#[inline]
pub const fn rotl16_5(v: u16) -> u16 {
    (v << 5) | (v >> 11)
}

#[inline]
pub const fn rotl16_11(v: u16) -> u16 {
    (v << 11) | (v >> 5)
}

#[inline]
pub const fn rotl32_7(v: u32) -> u32 {
    (v << 7) | (v >> 25)
}

#[inline]
pub const fn naive_simultaneous_step(s_a: u16, s_b: u16, m_ab: u16, m_ba: u16) -> (u16, u16) {
    (s_a ^ (s_b & m_ba), s_b ^ (s_a & m_ab))
}

#[inline]
pub const fn iks_feistel_fwd(s_a: u16, s_b: u16, m_ab: u16, m_ba: u16) -> u32 {
    let t_a = s_a ^ rotl16_5(s_b & m_ba);
    let t_b = s_b ^ rotl16_11(t_a & m_ab);
    ((t_a as u32) << 16) | (t_b as u32)
}

#[inline]
pub const fn iks_feistel_inv(packed_t: u32, m_ab: u16, m_ba: u16) -> u32 {
    let r_a = (packed_t >> 16) as u16;
    let r_b = (packed_t & 0xFFFF) as u16;
    let u_b = r_b ^ rotl16_11(r_a & m_ab);
    let u_a = r_a ^ rotl16_5(u_b & m_ba);
    ((u_a as u32) << 16) | (u_b as u32)
}

#[inline]
pub const fn landauer_krj(n_bits: u16) -> u16 {
    (n_bits << 11)
        .wrapping_add(n_bits << 9)
        .wrapping_add(n_bits << 8)
        .wrapping_add(n_bits << 5)
        .wrapping_add(n_bits << 2)
        .wrapping_add(n_bits << 1)
}

impl IreiSluiceState {
    pub const fn new() -> Self {
        Self {
            last_tick: 0,
            rfm_a: 0,
            rfm_b: 0,
            rfm_p: 0,
            rosetta_tag_q: 0,
            cand_ifm_q: 0,
            ifm_fuse_q: 0,
            kill_latched: 0,
            trap_latched: 0,
            commit_count: 0,
            wal_tag: IREI_WAL_GENESIS_TAG,
        }
    }

    pub fn step(&mut self, inp: &IreiStepIn) -> IreiStepOut {
        let bad_tick = inp.tick_in <= self.last_tick;
        let next_tick = if bad_tick { self.last_tick } else { inp.tick_in };

        let bad_rc102 = inp.claim_d2_reversible != 0;
        let bad_raw = inp.req_raw_export != 0;
        let bad_ros = (inp.tag_sym != inp.tag_ctl)
            || (inp.tag_ctl != inp.tag_hw)
            || ((self.rfm_p == 1) && (inp.tag_sym != self.rosetta_tag_q));
        let bad_ifm = (inp.ifm_clear_mask & self.ifm_fuse_q) != 0;
        let bad_p1_k = (self.rfm_p == 1)
            && ((inp.g_barrier >= 0) || (inp.latency_ticks > IREI_LAT_LOCKED_MAX));

        let hard_kill = bad_tick || bad_rc102 || bad_raw || bad_ros || bad_ifm || bad_p1_k;

        let out_state: u8;
        let mut actuate: bool = false;
        let mut witness: Option<IfmCommitWitness> = None;

        self.last_tick = next_tick;

        if hard_kill {
            self.kill_latched = 1;
            self.rfm_p = 0;
            out_state = IREI_GATE_KILL;
        } else if self.kill_latched != 0 {
            if (inp.l01_reset_stb != 0) && (inp.l01_token == IREI_L01_TOKEN_MAGIC) {
                self.kill_latched = 0;
                self.trap_latched = 0;
                self.rfm_p = 0;
                out_state = IREI_GATE_HOLD;
            } else {
                out_state = IREI_GATE_KILL;
            }
        } else if self.trap_latched != 0 {
            if (inp.l01_reset_stb != 0) && (inp.l01_token == IREI_L01_TOKEN_MAGIC) {
                self.trap_latched = 0;
                self.rfm_p = 0;
                out_state = IREI_GATE_HOLD;
            } else {
                out_state = IREI_GATE_TRAP;
            }
        } else if self.rfm_p == 0 {
            self.rfm_a = ((inp.s_a as u32) << 16) | (inp.s_b as u32);
            self.rfm_b = iks_feistel_fwd(inp.s_a, inp.s_b, inp.m_ab, inp.m_ba);
            self.rosetta_tag_q = inp.tag_sym;
            self.cand_ifm_q = inp.cand_ifm_mask;
            self.rfm_p = 1;
            out_state = IREI_GATE_HOLD;
        } else {
            let rx_b = self.rfm_b ^ inp.rfm_fault_xor;
            let rec = iks_feistel_inv(rx_b, inp.m_ab, inp.m_ba);
            self.rfm_p = 0;

            if rec != self.rfm_a {
                self.trap_latched = 1;
                out_state = IREI_GATE_TRAP;
            } else if (inp.latency_ticks > IREI_LAT_ACTIVE_MAX) || (inp.pi_risk >= inp.tau_limit) {
                self.trap_latched = 1;
                out_state = IREI_GATE_TRAP;
            } else {
                let delta_ifm = self.cand_ifm_q & (!self.ifm_fuse_q);
                let delta_pop = delta_ifm.count_ones() as u16;
                let req_heat = landauer_krj(delta_pop);

                if (inp.w_ext_id == 0) || (inp.paid_heat_krj < req_heat) {
                    out_state = IREI_GATE_HOLD;
                } else {
                    let fuse_next = self.ifm_fuse_q | delta_ifm;
                    let tag_pack = ((self.rosetta_tag_q as u32) << 16) | (fuse_next as u32);
                    let mix_in = self.wal_tag ^ self.rfm_a ^ tag_pack;
                    self.ifm_fuse_q = fuse_next;
                    self.commit_count = self.commit_count.wrapping_add(1);
                    self.wal_tag = rotl32_7(mix_in).wrapping_add(inp.w_ext_id as u32);
                    out_state = IREI_GATE_OPEN;
                    actuate = true;
                    witness = Some(IfmCommitWitness {
                        ifm_fuse: fuse_next,
                        wal_tag: self.wal_tag,
                    });
                }
            }
        }

        IreiStepOut {
            gate_state: out_state,
            rail_mv: if actuate { 5000 } else { 0 },
            rfm_p: self.rfm_p,
            ifm_fuse: self.ifm_fuse_q,
            kill_latched: self.kill_latched,
            trap_latched: self.trap_latched,
            commit_count: self.commit_count,
            wal_tag: self.wal_tag,
            witness,
        }
    }
}
