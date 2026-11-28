#![no_std]

pub const MN_PORT_HOLD: u8 = 0x3C;
pub const MN_PORT_OPEN: u8 = 0xA5;
pub const MN_PORT_TRAP: u8 = 0x5A;
pub const MN_PORT_KILL: u8 = 0x00;
pub const MN_VAKT_ANKER: u32 = 0xA5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Vec3I32 {
    pub x: i32,
    pub y: i32,
    pub z: i32,
}

#[derive(Clone, Copy, Debug)]
pub struct SluseCtx {
    pub min_boks: Vec3I32,
    pub max_boks: Vec3I32,
    pub grunn_nokkel: u32,
    pub klokke_syklus: u32,
    pub kill_laas: bool,
    pub trap_laas: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct EvalOut {
    pub port_verdict: u8,
    pub gate_open: bool,
    pub x_ut: Vec3I32,
    pub ny_syklus: u32,
    pub kill_laas_ut: bool,
    pub trap_laas_ut: bool,
}

#[inline]
pub const fn sbox4(n: u16) -> u16 {
    ((0x2174_8FE3_DA09_B65Cu64 >> (((n & 0xF) as u32) << 2)) & 0xF) as u16
}

#[inline]
pub const fn runde_f16(halvdel: u16, nokkel: u16) -> u16 {
    let x = halvdel ^ nokkel;
    let s = sbox4(x)
        | (sbox4(x >> 4) << 4)
        | (sbox4(x >> 8) << 8)
        | (sbox4(x >> 12) << 12);
    s ^ s.rotate_left(5) ^ s.rotate_left(11)
}

#[inline]
pub const fn koblet_involutt32(tilstand: u32, nokkel: u32) -> u32 {
    let mut v = (tilstand >> 16) as u16;
    let mut h = (tilstand & 0xFFFF) as u16;
    let kv = (nokkel >> 16) as u16;
    let kh = (nokkel & 0xFFFF) as u16;

    v ^= runde_f16(h, kh);
    h ^= runde_f16(v, kv);
    v ^= runde_f16(h, kh);

    ((v as u32) << 16) | (h as u32)
}

#[inline]
pub const fn syklus_nokkel32(grunn: u32, syklus: u32) -> u32 {
    let mix = syklus
        ^ 0x517C_C1B7
        ^ syklus.rotate_left(7)
        ^ syklus.rotate_left(19)
        ^ (syklus >> 3);
    grunn ^ mix
}

#[inline]
pub const fn fold_tag32(x: Vec3I32, f: Vec3I32, syklus: u32) -> u32 {
    let ux = x.x as u32;
    let uy = x.y as u32;
    let uz = x.z as u32;
    let fx = f.x as u32;
    let fy = f.y as u32;
    let fz = f.z as u32;
    let a = ux ^ uy.rotate_left(11) ^ uz.rotate_left(23);
    let b = fx ^ fy.rotate_left(7) ^ fz.rotate_left(17) ^ syklus;
    let ah = ((a >> 16) as u16).wrapping_add(0x811C);
    let al = ((a & 0xFFFF) as u16).wrapping_add(0x9DC5);
    let ac = ((ah as u32) << 16) | (al as u32);
    let m = ac ^ b ^ (a ^ b).rotate_left(5);
    (m & 0xFFFF_FF00) | MN_VAKT_ANKER
}

#[inline]
pub const fn mint_ticket32(grunn: u32, syklus: u32, x: Vec3I32, f: Vec3I32) -> u32 {
    koblet_involutt32(fold_tag32(x, f, syklus), syklus_nokkel32(grunn, syklus))
}

#[inline]
const fn clamp64(val: i64, lo: i32, hi: i32) -> i32 {
    if val < (lo as i64) {
        lo
    } else if val > (hi as i64) {
        hi
    } else {
        val as i32
    }
}

#[inline]
const fn in_box(v: Vec3I32, lo: Vec3I32, hi: Vec3I32) -> bool {
    (v.x >= lo.x && v.x <= hi.x) && (v.y >= lo.y && v.y <= hi.y) && (v.z >= lo.z && v.z <= hi.z)
}

pub fn eval_nash_speil_step(
    ctx: &mut SluseCtx,
    l01_kill_reset: bool,
    l01_trap_clear: bool,
    x_naa: Vec3I32,
    kraft_f: Vec3I32,
    speil_kandidat: u32,
    pakke_syklus: u32,
    speil_puls_ok: bool,
    w_ext_ok: bool,
) -> EvalOut {
    let zero_v = Vec3I32 { x: 0, y: 0, z: 0 };
    let box_valid = (ctx.min_boks.x <= ctx.max_boks.x)
        && (ctx.min_boks.y <= ctx.max_boks.y)
        && (ctx.min_boks.z <= ctx.max_boks.z);

    if l01_kill_reset
        && box_valid
        && in_box(x_naa, ctx.min_boks, ctx.max_boks)
        && ctx.klokke_syklus != u32::MAX
    {
        ctx.kill_laas = false;
        ctx.trap_laas = false;
        ctx.klokke_syklus += 1;
        return EvalOut {
            port_verdict: MN_PORT_HOLD,
            gate_open: false,
            x_ut: x_naa,
            ny_syklus: ctx.klokke_syklus,
            kill_laas_ut: false,
            trap_laas_ut: false,
        };
    }

    if l01_trap_clear
        && !ctx.kill_laas
        && box_valid
        && in_box(x_naa, ctx.min_boks, ctx.max_boks)
        && ctx.klokke_syklus != u32::MAX
    {
        ctx.trap_laas = false;
        ctx.klokke_syklus += 1;
        return EvalOut {
            port_verdict: MN_PORT_HOLD,
            gate_open: false,
            x_ut: x_naa,
            ny_syklus: ctx.klokke_syklus,
            kill_laas_ut: false,
            trap_laas_ut: false,
        };
    }

    if ctx.kill_laas {
        return EvalOut {
            port_verdict: MN_PORT_KILL,
            gate_open: false,
            x_ut: zero_v,
            ny_syklus: ctx.klokke_syklus,
            kill_laas_ut: true,
            trap_laas_ut: ctx.trap_laas,
        };
    }

    if !speil_puls_ok
        || pakke_syklus != ctx.klokke_syklus
        || ctx.klokke_syklus == u32::MAX
        || !box_valid
        || !in_box(x_naa, ctx.min_boks, ctx.max_boks)
    {
        ctx.kill_laas = true;
        ctx.trap_laas = false;
        return EvalOut {
            port_verdict: MN_PORT_KILL,
            gate_open: false,
            x_ut: zero_v,
            ny_syklus: ctx.klokke_syklus,
            kill_laas_ut: true,
            trap_laas_ut: false,
        };
    }

    if ctx.trap_laas {
        ctx.klokke_syklus += 1;
        return EvalOut {
            port_verdict: MN_PORT_TRAP,
            gate_open: false,
            x_ut: x_naa,
            ny_syklus: ctx.klokke_syklus,
            kill_laas_ut: false,
            trap_laas_ut: true,
        };
    }

    let aktiv_k = syklus_nokkel32(ctx.grunn_nokkel, ctx.klokke_syklus);
    let retur = koblet_involutt32(speil_kandidat, aktiv_k);
    let expected = fold_tag32(x_naa, kraft_f, ctx.klokke_syklus);

    if retur != expected {
        ctx.trap_laas = true;
        ctx.klokke_syklus += 1;
        return EvalOut {
            port_verdict: MN_PORT_TRAP,
            gate_open: false,
            x_ut: x_naa,
            ny_syklus: ctx.klokke_syklus,
            kill_laas_ut: false,
            trap_laas_ut: true,
        };
    }

    let cx = (x_naa.x as i64) + (kraft_f.x as i64);
    let cy = (x_naa.y as i64) + (kraft_f.y as i64);
    let cz = (x_naa.z as i64) + (kraft_f.z as i64);

    let x_proj = Vec3I32 {
        x: clamp64(cx, ctx.min_boks.x, ctx.max_boks.x),
        y: clamp64(cy, ctx.min_boks.y, ctx.max_boks.y),
        z: clamp64(cz, ctx.min_boks.z, ctx.max_boks.z),
    };

    let nash_eq = x_proj == x_naa;
    let clip_ok = (cx == x_proj.x as i64) && (cy == x_proj.y as i64) && (cz == x_proj.z as i64);

    ctx.klokke_syklus += 1;

    if nash_eq {
        return EvalOut {
            port_verdict: if w_ext_ok { MN_PORT_OPEN } else { MN_PORT_HOLD },
            gate_open: w_ext_ok,
            x_ut: x_proj,
            ny_syklus: ctx.klokke_syklus,
            kill_laas_ut: false,
            trap_laas_ut: false,
        };
    }

    if clip_ok {
        return EvalOut {
            port_verdict: MN_PORT_HOLD,
            gate_open: false,
            x_ut: x_proj,
            ny_syklus: ctx.klokke_syklus,
            kill_laas_ut: false,
            trap_laas_ut: false,
        };
    }

    ctx.trap_laas = true;
    EvalOut {
        port_verdict: MN_PORT_TRAP,
        gate_open: false,
        x_ut: x_naa,
        ny_syklus: ctx.klokke_syklus,
        kill_laas_ut: false,
        trap_laas_ut: true,
    }
}
