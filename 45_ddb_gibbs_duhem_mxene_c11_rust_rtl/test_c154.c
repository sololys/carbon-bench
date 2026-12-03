#define _POSIX_C_SOURCE 200809L

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "ddb_gibbs_duhem_mxene_sluice.h"
#include "ddb_gibbs_duhem_mxene_wal.h"

static ddb_gd_mxene_in_t nominal_in(uint32_t tick, bool auth) {
    ddb_gd_mxene_in_t s;
    s.eval_valid               = true;
    s.ext_kill_in              = false;
    s.l01_key_raw              = false;
    s.anaerobic_ok             = true;
    s.gde_meniscus_ok          = false;
    s.nh3_scrubber_ok          = true;
    s.claim_dc_mag_shield      = false;
    s.has_mumetal_or_zfc_liner = false;
    s.claim_direct_open        = false;
    s.authorize_open           = auth;
    s.force_illegal_open       = false;
    s.hpis_permit              = true;
    s.wal_committed            = true;
    s.channel_id               = 1u;
    s.trap_lim                 = 2u;
    s.m_a_deci                 = 1u;
    s.m_b_deci                 = 2u;
    s.m_salt_deci              = 1u;
    s.free_fluoride_ppm        = 0u;
    s.gde_overpressure_kpa     = 15u;
    s.na2so4_mmol_kg           = 150u;
    s.phi_a_pm                 = 793u;
    s.phi_b_pm                 = 753u;
    s.gd_tol                   = 80u;
    s.p_n2_kpa                 = 200u;
    s.c_n2_min_umol            = 800u;
    s.ph_centi                 = 700u;
    s.lease_cycles             = 3u;
    s.ln_gam_a_milli           = -807;
    s.ln_gam_b_milli           = -981;
    s.mxene_pot_mv_agcl        = -300;
    s.temp_mk                  = 298150u;
    s.seq_tick                 = tick;
    s.cand_id                  = 17u;
    s.wit_id                   = 404u;
    return s;
}

int main(void) {
    ddb_gd_mxene_ctx_t ctx;
    ddb_gd_mxene_init(&ctx);
    assert(ctx.state == DDB154_GATE_HOLD && ctx.voltage_mv == 0u);

    /* 1. Obligatorisk oppstarts-kalibrering i HOLD -> deretter REALIZED OPEN */
    ddb_gd_mxene_in_t s1 = nominal_in(1u, true);
    assert(ddb_gd_mxene_step(&ctx, &s1) == DDB154_GATE_HOLD);
    assert(ctx.gd_residual == 52u);

    ddb_gd_mxene_in_t s2 = nominal_in(2u, true);
    assert(ddb_gd_mxene_step(&ctx, &s2) == DDB154_GATE_OPEN);
    assert(ctx.voltage_mv == 5000u && ctx.outcome == DDB154_OUT_REALIZED);

    /* 2. Forfalsket Pitzer/DDB-tabell (phi_b=950 ved uendret ln_gam_b=-981) -> GD=736 > 80 -> HOLD */
    ddb_gd_mxene_in_t s3 = nominal_in(3u, true);
    s3.trap_lim = 5u;
    s3.phi_b_pm = 950u;
    assert(ddb_gd_mxene_step(&ctx, &s3) == DDB154_GATE_HOLD);
    assert(ctx.gd_residual == 736u && (ctx.pi_residual & DDB154_RES_GIBBS_DUHEM) != 0u);

    /* 3. Retrograd Na2SO4 thenarditt-felling over +32,38 C (3350 mmol/kg: OK ved 33 C, feller ved 50 C) */
    ddb_gd_mxene_in_t s4 = nominal_in(4u, true);
    s4.na2so4_mmol_kg = 3350u;
    s4.m_salt_deci    = 33u;
    s4.gde_meniscus_ok = true;
    s4.temp_mk        = 306150u; /* +33,000 C -> m_sat = 3400 */
    assert(ddb_gd_mxene_step(&ctx, &s4) == DDB154_GATE_OPEN);

    ddb_gd_mxene_in_t s5 = s4;
    s5.seq_tick = 5u;
    s5.trap_lim = 5u;
    s5.temp_mk  = 323150u; /* +50,000 C -> m_sat = 3180 < 3350 -> RES_PRECIPITATION! */
    assert(ddb_gd_mxene_step(&ctx, &s5) == DDB154_GATE_HOLD);
    assert((ctx.pi_residual & DDB154_RES_PRECIPITATION) != 0u);

    /* 4. Weisenberger-Schumpe N2-utsalting ved 1,0 m Na2SO4 i bulk -> HOLD, reddet av <2 um GDE -> OPEN */
    ddb_gd_mxene_in_t s6 = nominal_in(6u, true);
    s6.trap_lim       = 5u;
    s6.na2so4_mmol_kg = 1020u;
    s6.m_salt_deci    = 10u; /* S_Q10 = 439 (57,1 % tap!) */
    s6.gde_meniscus_ok = false;
    assert(ddb_gd_mxene_step(&ctx, &s6) == DDB154_GATE_HOLD);
    assert((ctx.pi_residual & DDB154_RES_N2_SALTED_OUT) != 0u);

    s6.seq_tick        = 7u;
    s6.gde_meniscus_ok = true;
    assert(ddb_gd_mxene_step(&ctx, &s6) == DDB154_GATE_OPEN);

    /* 5. MXene anodisk TiO2-kollaps (> +450 mV vs Ag/AgCl) -> umiddelbar KILL */
    ddb_gd_mxene_in_t s7 = nominal_in(8u, false);
    s7.mxene_pot_mv_agcl = 500;
    assert(ddb_gd_mxene_step(&ctx, &s7) == DDB154_GATE_KILL);

    /* 6. Durable-First POSIX fsync WAL + /dev/full ENOSPC + 1-bits manipulasjon */
    char tmpl[] = "/tmp/c154_wal_XXXXXX";
    int tfd = mkstemp(tmpl);
    assert(tfd >= 0);
    (void)close(tfd);
    (void)unlink(tmpl);

    uint32_t head_crc = 0u;
    assert(ddb154_wal_append_durable(tmpl, "/tmp", &head_crc, 2u, 17u, 404u, 52u, 6022400u, 1970u, 0u, 0u, DDB154_GATE_OPEN, DDB154_OUT_REALIZED));
    uint32_t saved_crc = head_crc;

    /* Skriving til /dev/full skal feile og IKKE mutere head_crc i RAM */
    bool full_ok = ddb154_wal_append_durable("/dev/full", "/dev", &head_crc, 3u, 17u, 404u, 52u, 6022400u, 1970u, 0u, 0u, DDB154_GATE_OPEN, DDB154_OUT_REALIZED);
    assert(!full_ok);
    assert(head_crc == saved_crc);

    size_t n_rec = 0u;
    uint32_t ver_crc = 0u;
    assert(ddb154_wal_verify_chain(tmpl, &n_rec, &ver_crc));
    assert(n_rec == 1u && ver_crc == saved_crc);

    /* 1-bits manipulasjon skal fanges */
    int mfd = open(tmpl, O_RDWR);
    assert(mfd >= 0);
    uint8_t b = 0u;
    assert(pread(mfd, &b, 1u, 12) == 1);
    b ^= 0x01u;
    assert(pwrite(mfd, &b, 1u, 12) == 1);
    (void)close(mfd);
    assert(!ddb154_wal_verify_chain(tmpl, &n_rec, &ver_crc));
    (void)unlink(tmpl);

    printf("[C154 C11 + WAL PASS] All DDB/Gibbs-Duhem/MXene/N2 & /dev/full WAL tests passed.\n");
    return 0;
}
