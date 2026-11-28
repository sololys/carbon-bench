#![no_std]
#![forbid(unsafe_code)]

pub const MP_PORT_KILL: u8 = 0x00;
pub const MP_PORT_HOLD: u8 = 0x3C;
pub const MP_PORT_TRAP: u8 = 0x5A;
pub const MP_PORT_OPEN: u8 = 0xA5;
pub const MP_VAKT_ANKER_8: u32 = 0xA5;
pub const MP_PRESENT_SBOX64: u64 = 0x2174_8FE3_DA09_B65C;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Vec3I32 {
    pub u1: i32,
    pub u2: i32,
    pub u3: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Koord {
    pub kart_id: u8,
    pub u: Vec3I32,
    pub g: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ParadoksMeter {
    pub pi_rosetta: u64,
    pub pi_loschmidt: i64,
    pub pi_godel: u64,
}

#[derive(Clone, Copy, Debug)]
pub struct SluseCtx {
    pub min_k: Vec3I32,
    pub max_k: Vec3I32,
    pub grunn_nokkel: u32,
    pub tau_rosetta_hold: u32,
    pub q_commit_max: u32,
    pub aktiv_g: u32,
    pub trap_laas: bool,
    pub kill_laas: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct EvalOut {
    pub port_verdict: u8,
    pub gate_open: bool,
    pub koord_ut: Koord,
    pub meter: ParadoksMeter,
    pub kill_laas_ut: bool,
    pub trap_laas_ut: bool,
}

#[inline]
pub const fn sbox4(nib: u16) -> u16 {
    ((MP_PRESENT_SBOX64 >> (((nib & 0x0F) as u32) << 2)) & 0x0F) as u16
}

#[inline]
pub const fn sbox_lag16(v: u16) -> u16 {
    (sbox4(v >> 12) << 12) | (sbox4(v >> 8) << 8) | (sbox4(v >> 4) << 4) | sbox4(v)
}

#[inline]
pub const fn lut_runde16(halvdel: u16, nokkel: u16) -> u16 {
    let s = sbox_lag16(halvdel ^ nokkel);
    s.rotate_left(3) ^ s.rotate_left(11)
}

#[inline]
pub const fn koblet_involutt32(tilstand: u32, nokkel: u32) -> u32 {
    let mut v = (tilstand >> 16) as u16;
    let mut h = (tilstand & 0xFFFF) as u16;
    let kv = (nokkel >> 16) as u16;
    let kh = (nokkel & 0xFFFF) as u16;

    v ^= lut_runde16(h, kh);
    h ^= lut_runde16(v, kv);
    v ^= lut_runde16(h, kh);

    ((v as u32) << 16) | (h as u32)
}

#[inline]
pub const fn sbox_perm32(w: u32) -> u32 {
    let p = ((sbox_lag16((w >> 16) as u16) as u32) << 16) | (sbox_lag16((w & 0xFFFF) as u16) as u32);
    p ^ p.rotate_left(7) ^ p.rotate_left(19)
}

#[inline]
pub const fn mangfoldighet_nokkel32(grunn: u32, k: Koord) -> u32 {
    let cid = (k.kart_id as u32).wrapping_mul(0x0101_0101);
    let fold = 0x9E37_79B9
        ^ (k.u.u1 as u32)
        ^ (k.u.u2 as u32).rotate_left(11)
        ^ (k.u.u3 as u32).rotate_left(23)
        ^ k.g.rotate_left(5)
        ^ cid;
    grunn ^ sbox_perm32(fold)
}

#[inline]
pub const fn beregn_tag32(k: Koord, f_lokal: Vec3I32) -> u32 {
    let cid = (k.kart_id as u32).wrapping_mul(0x0101_0101);
    let fa = 0x243F_6A88
        ^ (k.u.u1 as u32)
        ^ (k.u.u2 as u32).rotate_left(13)
        ^ (k.u.u3 as u32).rotate_left(23)
        ^ k.g;
    let fb = cid
        ^ (f_lokal.u1 as u32)
        ^ (f_lokal.u2 as u32).rotate_left(9)
        ^ (f_lokal.u3 as u32).rotate_left(21);
    let acc = sbox_perm32(fa ^ fb.rotate_left(7));
    (acc & 0xFFFF_FF00) | MP_VAKT_ANKER_8
}

#[inline]
pub const fn pakk_billett32(grunn: u32, k: Koord, f_lokal: Vec3I32) -> u32 {
    koblet_involutt32(beregn_tag32(k, f_lokal), mangfoldighet_nokkel32(grunn, k))
}

#[inline]
pub const fn kart_0_til_1(a: Vec3I32) -> Option<Vec3I32> {
    let nu1 = -(a.u2 as i64) + 40;
    let nu2 = (a.u1 as i64) - 20;
    let nu3 = a.u3 as i64;
    if nu1 < (i32::MIN as i64)
        || nu1 > (i32::MAX as i64)
        || nu2 < (i32::MIN as i64)
        || nu2 > (i32::MAX as i64)
    {
        None
    } else {
        Some(Vec3I32 {
            u1: nu1 as i32,
            u2: nu2 as i32,
            u3: nu3 as i32,
        })
    }
}

#[inline]
pub const fn kart_1_til_0(b: Vec3I32) -> Option<Vec3I32> {
    let nu1 = (b.u2 as i64) + 20;
    let nu2 = -(b.u1 as i64) + 40;
    let nu3 = b.u3 as i64;
    if nu1 < (i32::MIN as i64)
        || nu1 > (i32::MAX as i64)
        || nu2 < (i32::MIN as i64)
        || nu2 > (i32::MAX as i64)
    {
        None
    } else {
        Some(Vec3I32 {
            u1: nu1 as i32,
            u2: nu2 as i32,
            u3: nu3 as i32,
        })
    }
}

#[inline]
const fn uabs_i64(v: i64) -> u64 {
    if v < 0 {
        0u64.wrapping_sub(v as u64)
    } else {
        v as u64
    }
}

#[inline]
const fn klem_i64(val: i64, lo: i64, hi: i64) -> i64 {
    if val < lo {
        lo
    } else if val > hi {
        hi
    } else {
        val
    }
}

#[inline]
const fn i_boks(v: Vec3I32, lo: Vec3I32, hi: Vec3I32) -> bool {
    (v.u1 >= lo.u1 && v.u1 <= hi.u1)
        && (v.u2 >= lo.u2 && v.u2 <= hi.u2)
        && (v.u3 >= lo.u3 && v.u3 <= hi.u3)
}

#[allow(clippy::too_many_arguments)]
pub fn evaluer_paradoks_sluse(
    ctx: &mut SluseCtx,
    l01_kill_reset: bool,
    l01_trap_clear: bool,
    koord_inn: Koord,
    kraft_f: Vec3I32,
    overlap_aktiv: bool,
    u_nabo: Vec3I32,
    intervensjon_dekning: u32,
    speil_billett: u32,
    speil_puls_ok: bool,
    arbeid_w: i32,
    fri_energi_df: i32,
    slettede_biter: u32,
    commit_kutt_tillatt: bool,
    indre_paastand_open: bool,
    w_ext_ok: bool,
) -> EvalOut {
    let null_koord = Koord {
        kart_id: 0,
        u: Vec3I32 { u1: 0, u2: 0, u3: 0 },
        g: 0,
    };
    let mut meter = ParadoksMeter {
        pi_rosetta: 0,
        pi_loschmidt: 0,
        pi_godel: 0,
    };

    let boks_ok = (ctx.min_k.u1 <= ctx.max_k.u1)
        && (ctx.min_k.u2 <= ctx.max_k.u2)
        && (ctx.min_k.u3 <= ctx.max_k.u3);

    let (kart_ok, u0) = match koord_inn.kart_id {
        0 => (true, koord_inn.u),
        1 => match kart_1_til_0(koord_inn.u) {
            Some(a) => match kart_0_til_1(a) {
                Some(_) => (true, a),
                None => (false, null_koord.u),
            },
            None => (false, null_koord.u),
        },
        _ => (false, null_koord.u),
    };

    let u_i_k = boks_ok && kart_ok && i_boks(u0, ctx.min_k, ctx.max_k);

    if l01_kill_reset && u_i_k {
        ctx.kill_laas = false;
        ctx.trap_laas = false;
        ctx.aktiv_g = koord_inn.g;
        return EvalOut {
            port_verdict: MP_PORT_HOLD,
            gate_open: false,
            koord_ut: koord_inn,
            meter,
            kill_laas_ut: false,
            trap_laas_ut: false,
        };
    }

    if l01_trap_clear && !ctx.kill_laas && u_i_k {
        ctx.trap_laas = false;
        ctx.aktiv_g = koord_inn.g;
        return EvalOut {
            port_verdict: MP_PORT_HOLD,
            gate_open: false,
            koord_ut: koord_inn,
            meter,
            kill_laas_ut: false,
            trap_laas_ut: false,
        };
    }

    if ctx.kill_laas {
        return EvalOut {
            port_verdict: MP_PORT_KILL,
            gate_open: false,
            koord_ut: null_koord,
            meter,
            kill_laas_ut: true,
            trap_laas_ut: ctx.trap_laas,
        };
    }

    let f_ok = !(koord_inn.kart_id == 1 && kraft_f.u1 == i32::MIN);
    let f0 = if koord_inn.kart_id == 1 && f_ok {
        Vec3I32 {
            u1: kraft_f.u2,
            u2: -kraft_f.u1,
            u3: kraft_f.u3,
        }
    } else {
        kraft_f
    };

    let (nabo_kart_ok, exp_nabo) = if overlap_aktiv && kart_ok && koord_inn.kart_id == 0 {
        match kart_0_til_1(u0) {
            Some(en) => (true, en),
            None => (false, u0),
        }
    } else {
        (true, u0)
    };

    if !speil_puls_ok || !boks_ok || !kart_ok || !f_ok || !nabo_kart_ok {
        ctx.kill_laas = true;
        ctx.trap_laas = false;
        ctx.aktiv_g = 0;
        return EvalOut {
            port_verdict: MP_PORT_KILL,
            gate_open: false,
            koord_ut: null_koord,
            meter,
            kill_laas_ut: true,
            trap_laas_ut: false,
        };
    }

    if overlap_aktiv {
        meter.pi_rosetta = uabs_i64((exp_nabo.u1 as i64) - (u_nabo.u1 as i64))
            + uabs_i64((exp_nabo.u2 as i64) - (u_nabo.u2 as i64))
            + uabs_i64((exp_nabo.u3 as i64) - (u_nabo.u3 as i64));
    }

    let q_diss = (arbeid_w as i64) - (fri_energi_df as i64);
    let q_net = q_diss - (slettede_biter as i64);
    meter.pi_loschmidt = if q_net < 0 { q_net } else { q_diss };

    let sx = (u0.u1 as i64) + (f0.u1 as i64);
    let sy = (u0.u2 as i64) + (f0.u2 as i64);
    let sz = (u0.u3 as i64) + (f0.u3 as i64);

    let px = klem_i64(sx, ctx.min_k.u1 as i64, ctx.max_k.u1 as i64);
    let py = klem_i64(sy, ctx.min_k.u2 as i64, ctx.max_k.u2 as i64);
    let pz = klem_i64(sz, ctx.min_k.u3 as i64, ctx.max_k.u3 as i64);

    let likevekts_gap =
        uabs_i64(px - (u0.u1 as i64)) + uabs_i64(py - (u0.u2 as i64)) + uabs_i64(pz - (u0.u3 as i64));
    meter.pi_godel = if indre_paastand_open { likevekts_gap } else { 0 };

    let u0_ny = Vec3I32 {
        u1: px as i32,
        u2: py as i32,
        u3: pz as i32,
    };
    let bytt_til_1 = u0_ny.u1 > 60;
    let (neste_kart_ok, u1_ny) = if bytt_til_1 {
        match kart_0_til_1(u0_ny) {
            Some(u1v) => (true, u1v),
            None => (false, null_koord.u),
        }
    } else {
        (true, u0_ny)
    };

    let rosetta_kill = (meter.pi_rosetta > (ctx.tau_rosetta_hold as u64))
        || (meter.pi_rosetta > (intervensjon_dekning as u64));
    let rosetta_hold = meter.pi_rosetta != 0;

    if !u_i_k || rosetta_kill || q_net < 0 || meter.pi_godel != 0 || !neste_kart_ok {
        ctx.kill_laas = true;
        ctx.trap_laas = false;
        ctx.aktiv_g = 0;
        return EvalOut {
            port_verdict: MP_PORT_KILL,
            gate_open: false,
            koord_ut: null_koord,
            meter,
            kill_laas_ut: true,
            trap_laas_ut: false,
        };
    }

    if ctx.trap_laas {
        return EvalOut {
            port_verdict: MP_PORT_TRAP,
            gate_open: false,
            koord_ut: koord_inn,
            meter,
            kill_laas_ut: false,
            trap_laas_ut: true,
        };
    }

    let eq_ok = (px == u0.u1 as i64) && (py == u0.u2 as i64) && (pz == u0.u3 as i64);
    let commit_vindu = eq_ok && !rosetta_hold && w_ext_ok && commit_kutt_tillatt;
    let q_tillatt = if commit_vindu { ctx.q_commit_max as i64 } else { 0 };

    let k_geo = mangfoldighet_nokkel32(ctx.grunn_nokkel, koord_inn);
    let speil_retur = koblet_involutt32(speil_billett, k_geo);
    let forventet_32 = beregn_tag32(koord_inn, kraft_f);
    let i_k = (sx == px) && (sy == py) && (sz == pz);

    if koord_inn.g != ctx.aktiv_g
        || speil_retur != forventet_32
        || meter.pi_loschmidt > q_tillatt
        || (!eq_ok && !i_k)
    {
        ctx.trap_laas = true;
        return EvalOut {
            port_verdict: MP_PORT_TRAP,
            gate_open: false,
            koord_ut: koord_inn,
            meter,
            kill_laas_ut: false,
            trap_laas_ut: true,
        };
    }

    let neste_c = if bytt_til_1 { 1 } else { 0 };
    let neste_u = if bytt_til_1 { u1_ny } else { u0_ny };
    let will_open = eq_ok && !rosetta_hold && w_ext_ok;
    let stationary_hold = !will_open
        && eq_ok
        && (neste_c == koord_inn.kart_id)
        && (f0.u1 == 0 && f0.u2 == 0 && f0.u3 == 0)
        && !rosetta_hold;

    let salt = if will_open { 0xA55A_6996 } else { 0x3C3C_3C3C };
    let neste_g = if stationary_hold {
        koord_inn.g
    } else {
        sbox_perm32(
            koord_inn.g
                ^ (u0_ny.u1 as u32)
                ^ (u0_ny.u2 as u32).rotate_left(9)
                ^ (u0_ny.u3 as u32).rotate_left(21)
                ^ salt,
        )
    };

    ctx.aktiv_g = neste_g;
    EvalOut {
        port_verdict: if will_open { MP_PORT_OPEN } else { MP_PORT_HOLD },
        gate_open: will_open,
        koord_ut: Koord {
            kart_id: neste_c,
            u: neste_u,
            g: neste_g,
        },
        meter,
        kill_laas_ut: false,
        trap_laas_ut: false,
    }
}
