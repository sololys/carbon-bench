`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 154 — ddb_gibbs_duhem_mxene_sluice.sv (v1.0)
// Syntetiserbar SystemVerilog-2012 DDB / Gibbs-Duhem, Na2SO4-H2O SLE, MXene
// anodisk TiO2-vern og sub-3-bar Weisenberger-Schumpe N2/H2/NH3 konsekvenssluse
// for Lattice iCE40UP5K-SG48 (0 flyttall, 0 SB_MAC16 DSP).
//
// Epistemisk skranke: INSPIRED_BY != IMPLEMENTS != PROVES.
// =============================================================================

module ddb_gibbs_duhem_mxene_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               eval_valid,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire               anaerobic_ok,
    input  wire               gde_meniscus_ok,
    input  wire               nh3_scrubber_ok,
    input  wire               claim_dc_mag_shield,
    input  wire               has_mumetal_or_zfc_liner,
    input  wire               claim_direct_open,
    input  wire               authorize_open,
    input  wire               force_illegal_open,
    input  wire               hpis_permit,
    input  wire               wal_committed,
    input  wire        [7:0]  channel_id,
    input  wire        [7:0]  trap_lim,
    input  wire        [7:0]  m_a_deci,
    input  wire        [7:0]  m_b_deci,
    input  wire        [7:0]  m_salt_deci,
    input  wire        [7:0]  free_fluoride_ppm,
    input  wire        [7:0]  gde_overpressure_kpa,
    input  wire        [15:0] na2so4_mmol_kg,
    input  wire        [15:0] phi_a_pm,
    input  wire        [15:0] phi_b_pm,
    input  wire        [15:0] gd_tol,
    input  wire        [15:0] p_n2_kpa,
    input  wire        [15:0] c_n2_min_umol,
    input  wire        [15:0] ph_centi,
    input  wire        [15:0] lease_cycles,
    input  wire signed [15:0] ln_gam_a_milli,
    input  wire signed [15:0] ln_gam_b_milli,
    input  wire signed [15:0] mxene_pot_mv_agcl,
    input  wire        [31:0] temp_mk,
    input  wire        [31:0] seq_tick,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    output wire        [7:0]  state_out,
    output wire        [7:0]  outcome_out,
    output wire        [15:0] pi_residual_out,
    output wire        [15:0] chem_scar_mask_out,
    output wire        [15:0] m_sat_mmol_out,
    output wire        [31:0] gd_residual_out,
    output wire        [31:0] n2_scaled_lhs_out,
    output wire               actuate_5v,
    output wire        [15:0] voltage_mv_out
);

    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] OUT_SAFE_HOLD        = 8'h00;
    localparam [7:0] OUT_REALIZED         = 8'h01;
    localparam [7:0] OUT_HW_INCONSISTENCY = 8'h02;
    localparam [7:0] OUT_SHADOW_TRAP      = 8'h03;
    localparam [7:0] OUT_KILLED           = 8'h04;

    function automatic [10:0] salting_q10_fn(input [5:0] md);
        begin
            case (md)
                6'd0: salting_q10_fn = 11'd1024;
                6'd1: salting_q10_fn = 11'd941;
                6'd2: salting_q10_fn = 11'd864;
                6'd3: salting_q10_fn = 11'd794;
                6'd4: salting_q10_fn = 11'd730;
                6'd5: salting_q10_fn = 11'd670;
                6'd6: salting_q10_fn = 11'd616;
                6'd7: salting_q10_fn = 11'd566;
                6'd8: salting_q10_fn = 11'd520;
                6'd9: salting_q10_fn = 11'd478;
                6'd10: salting_q10_fn = 11'd439;
                6'd11: salting_q10_fn = 11'd403;
                6'd12: salting_q10_fn = 11'd371;
                6'd13: salting_q10_fn = 11'd340;
                6'd14: salting_q10_fn = 11'd313;
                6'd15: salting_q10_fn = 11'd287;
                6'd16: salting_q10_fn = 11'd264;
                6'd17: salting_q10_fn = 11'd243;
                6'd18: salting_q10_fn = 11'd223;
                6'd19: salting_q10_fn = 11'd205;
                6'd20: salting_q10_fn = 11'd188;
                6'd21: salting_q10_fn = 11'd173;
                6'd22: salting_q10_fn = 11'd159;
                6'd23: salting_q10_fn = 11'd146;
                6'd24: salting_q10_fn = 11'd134;
                6'd25: salting_q10_fn = 11'd123;
                6'd26: salting_q10_fn = 11'd113;
                6'd27: salting_q10_fn = 11'd104;
                6'd28: salting_q10_fn = 11'd96;
                6'd29: salting_q10_fn = 11'd88;
                6'd30: salting_q10_fn = 11'd81;
                6'd31: salting_q10_fn = 11'd74;
                6'd32: salting_q10_fn = 11'd68;
                6'd33: salting_q10_fn = 11'd63;
                6'd34: salting_q10_fn = 11'd57;
                6'd35: salting_q10_fn = 11'd53;
                default: salting_q10_fn = 11'd53;
            endcase
        end
    endfunction

    function automatic [15:0] na2so4_msat_fn(input [31:0] t_mk);
        begin
            if (t_mk < 32'd278150)      na2so4_msat_fn = 16'd330;
            else if (t_mk < 32'd283150) na2so4_msat_fn = 16'd450;
            else if (t_mk < 32'd288150) na2so4_msat_fn = 16'd640;
            else if (t_mk < 32'd293150) na2so4_msat_fn = 16'd925;
            else if (t_mk < 32'd298150) na2so4_msat_fn = 16'd1370;
            else if (t_mk < 32'd303150) na2so4_msat_fn = 16'd1970;
            else if (t_mk < 32'd305530) na2so4_msat_fn = 16'd2870;
            else if (t_mk <= 32'd313150) na2so4_msat_fn = 16'd3400;
            else                         na2so4_msat_fn = 16'd3180;
        end
    endfunction

    // 0-DSP 6-bit usignert x 14-bit signert balansert tre-addisjon -> 22-bit signert
    function automatic signed [21:0] mul_u6_s14(input [5:0] u, input signed [13:0] s);
        reg signed [21:0] ext;
        reg signed [21:0] p0, p1, p2, p3, p4, p5;
        begin
            ext = $signed({{8{s[13]}}, s});
            p0 = u[0] ? ext         : 22'sd0;
            p1 = u[1] ? (ext <<< 1) : 22'sd0;
            p2 = u[2] ? (ext <<< 2) : 22'sd0;
            p3 = u[3] ? (ext <<< 3) : 22'sd0;
            p4 = u[4] ? (ext <<< 4) : 22'sd0;
            p5 = u[5] ? (ext <<< 5) : 22'sd0;
            mul_u6_s14 = ((p0 + p1) + (p2 + p3)) + (p4 + p5);
        end
    endfunction

    // 0-DSP 7-bit usignert x 14-bit signert balansert tre-addisjon -> 22-bit signert
    function automatic signed [21:0] mul_u7_s14(input [6:0] u, input signed [13:0] s);
        reg signed [21:0] ext;
        reg signed [21:0] p0, p1, p2, p3, p4, p5, p6;
        begin
            ext = $signed({{8{s[13]}}, s});
            p0 = u[0] ? ext         : 22'sd0;
            p1 = u[1] ? (ext <<< 1) : 22'sd0;
            p2 = u[2] ? (ext <<< 2) : 22'sd0;
            p3 = u[3] ? (ext <<< 3) : 22'sd0;
            p4 = u[4] ? (ext <<< 4) : 22'sd0;
            p5 = u[5] ? (ext <<< 5) : 22'sd0;
            p6 = u[6] ? (ext <<< 6) : 22'sd0;
            mul_u7_s14 = ((p0 + p1) + (p2 + p3)) + ((p4 + p5) + p6);
        end
    endfunction

    // 0-DSP 9-bit usignert x 11-bit usignert balansert tre-addisjon -> 20-bit usignert
    function automatic [19:0] mul_u9_u11(input [8:0] a, input [10:0] b);
        reg [19:0] ext;
        reg [19:0] p0, p1, p2, p3, p4, p5, p6, p7, p8;
        begin
            ext = {9'd0, b};
            p0 = a[0] ? ext        : 20'd0;
            p1 = a[1] ? (ext << 1) : 20'd0;
            p2 = a[2] ? (ext << 2) : 20'd0;
            p3 = a[3] ? (ext << 3) : 20'd0;
            p4 = a[4] ? (ext << 4) : 20'd0;
            p5 = a[5] ? (ext << 5) : 20'd0;
            p6 = a[6] ? (ext << 6) : 20'd0;
            p7 = a[7] ? (ext << 7) : 20'd0;
            p8 = a[8] ? (ext << 8) : 20'd0;
            mul_u9_u11 = (((p0 + p1) + (p2 + p3)) + ((p4 + p5) + (p6 + p7))) + p8;
        end
    endfunction

    reg        kill_latched;
    reg        p_trap_latched;
    reg        boot_verified;
    reg        tick_seeded;
    reg        l01_s0, l01_s1, l01_prev;
    reg [31:0] last_tick;
    reg [31:0] gd_reg;
    reg [31:0] n2_reg;
    reg [15:0] msat_reg;
    reg [15:0] chem_scar_mask;
    reg [15:0] pi_reg;
    reg [15:0] lease_rem;
    reg [15:0] mv_reg;
    reg [7:0]  fail_streak;
    reg [7:0]  state_reg;
    reg [7:0]  outcome_reg;

    wire l01_rising = l01_s1 && (!l01_prev);

    wire [15:0] salt_lo = ({8'd0, m_salt_deci} << 6) + ({8'd0, m_salt_deci} << 5) + ({8'd0, m_salt_deci} << 2);
    wire [15:0] salt_hi = salt_lo + 16'd100;

    wire cfg_bad = (trap_lim == 8'd0) ||
                   (lease_cycles == 16'd0) ||
                   (gd_tol == 16'd0) ||
                   (c_n2_min_umol == 16'd0) ||
                   (na2so4_mmol_kg == 16'd0) ||
                   (na2so4_mmol_kg > 16'd5000) ||
                   (m_a_deci == 8'd0) || (m_a_deci > 8'd35) ||
                   (m_b_deci == 8'd0) || (m_b_deci > 8'd35) ||
                   (m_a_deci >= m_b_deci) ||
                   (m_salt_deci > 8'd35) ||
                   (na2so4_mmol_kg < salt_lo) ||
                   (na2so4_mmol_kg >= salt_hi);

    wire env_hard_kill = (temp_mk <= 32'd272150) ||
                         (temp_mk > 32'd333150) ||
                         (p_n2_kpa == 16'd0) || (p_n2_kpa > 16'd300) ||
                         (ph_centi < 16'd200) || (ph_centi > 16'd1200) ||
                         (free_fluoride_ppm > 8'd5) ||
                         (mxene_pot_mv_agcl < -16'sd1100) || (mxene_pot_mv_agcl > 16'sd450) ||
                         (phi_a_pm < 16'd400) || (phi_a_pm > 16'd1500) ||
                         (phi_b_pm < 16'd400) || (phi_b_pm > 16'd1500) ||
                         (ln_gam_a_milli < -16'sd3000) || (ln_gam_a_milli > 16'sd500) ||
                         (ln_gam_b_milli < -16'sd3000) || (ln_gam_b_milli > 16'sd500);

    wire async_hw_fault = ext_kill_in || (!anaerobic_ok) || cfg_bad || env_hard_kill;

    wire [15:0] m_sat = na2so4_msat_fn(temp_mk);
    wire [10:0] s_q10 = salting_q10_fn(m_salt_deci[5:0]);

    wire signed [13:0] dphi_a  = $signed({1'b0, phi_a_pm[12:0]}) - 14'sd1000;
    wire signed [13:0] dphi_b  = $signed({1'b0, phi_b_pm[12:0]}) - 14'sd1000;
    wire signed [13:0] dlg_ba  = $signed({ln_gam_b_milli[15], ln_gam_b_milli[12:0]}) -
                                 $signed({ln_gam_a_milli[15], ln_gam_a_milli[12:0]});
    wire        [6:0]  m_sum   = {1'b0, m_a_deci[5:0]} + {1'b0, m_b_deci[5:0]};
    wire signed [21:0] prod_mb = mul_u6_s14(m_b_deci[5:0], dphi_b);
    wire signed [21:0] prod_ma = mul_u6_s14(m_a_deci[5:0], dphi_a);
    wire signed [21:0] prod_ms = mul_u7_s14(m_sum, dlg_ba);
    wire signed [22:0] gd_lhs  = ($signed({prod_mb[21], prod_mb}) - $signed({prod_ma[21], prod_ma})) <<< 1;
    wire signed [22:0] gd_rhs  = $signed({prod_ms[21], prod_ms});
    wire signed [23:0] gd_diff = $signed({gd_lhs[22], gd_lhs}) - $signed({gd_rhs[22], gd_rhs});
    wire        [23:0] gd_unsg = gd_diff;
    wire        [23:0] gd_abs24 = gd_diff[23] ? (24'd0 - gd_unsg) : gd_unsg;
    wire        [31:0] gd_abs   = {8'd0, gd_abs24};

    wire [19:0] p_mul_s = mul_u9_u11(p_n2_kpa[8:0], s_q10);
    wire [31:0] n2_lhs  = {7'd0, p_mul_s, 5'd0};
    wire [31:0] n2_rhs  = ({16'd0, c_n2_min_umol} << 12) + ({16'd0, c_n2_min_umol} << 10);

    wire gde_pressure_ok = (gde_overpressure_kpa >= 8'd5) && (gde_overpressure_kpa <= 8'd25);
    wire gde_rescue      = gde_meniscus_ok && gde_pressure_ok && (p_n2_kpa >= 16'd100);
    wire n2_starved      = (n2_lhs < n2_rhs) && (!gde_rescue);

    wire [15:0] pi_comb = {
        8'd0,
        ((!nh3_scrubber_ok) || (ph_centi > 16'd900) || (ph_centi < 16'd550)),
        (gde_meniscus_ok && (!gde_pressure_ok)),
        n2_starved,
        (claim_dc_mag_shield && (!has_mumetal_or_zfc_liner)),
        ((mxene_pot_mv_agcl < -16'sd900) || (mxene_pot_mv_agcl > 16'sd200)),
        (gd_abs > {16'd0, gd_tol}),
        (na2so4_mmol_kg > m_sat),
        (temp_mk < 32'd278150)
    };

    wire [15:0] chan_bit     = (16'd1 << channel_id[3:0]);
    wire        wit_ok       = wal_committed && (cand_id != 32'd0) && (wit_id != 32'd0) && (wit_id != cand_id);
    wire        tick_replay  = tick_seeded && (seq_tick <= last_tick);
    wire        illegal_open = eval_valid && force_illegal_open &&
                               ((pi_comb != 16'd0) || (!wal_committed) || ((chem_scar_mask & chan_bit) != 16'd0));

    wire [7:0]  next_fail       = (fail_streak < 8'd255) ? (fail_streak + 8'd1) : 8'd255;
    wire        immediate_fault = async_hw_fault;

    assign state_out          = immediate_fault ? GATE_KILL : (!por_rst_n ? GATE_HOLD : state_reg);
    assign outcome_out        = immediate_fault ? OUT_KILLED : (!por_rst_n ? OUT_SAFE_HOLD : outcome_reg);
    assign pi_residual_out    = (immediate_fault || !por_rst_n) ? 16'd0 : pi_reg;
    assign chem_scar_mask_out = (!por_rst_n) ? 16'd0 : chem_scar_mask;
    assign m_sat_mmol_out     = (immediate_fault || !por_rst_n) ? 16'd0 : msat_reg;
    assign gd_residual_out    = (immediate_fault || !por_rst_n) ? 32'd0 : gd_reg;
    assign n2_scaled_lhs_out  = (immediate_fault || !por_rst_n) ? 32'd0 : n2_reg;
    assign voltage_mv_out     = (immediate_fault || !por_rst_n) ? 16'd0 : mv_reg;
    assign actuate_5v         = (!immediate_fault) && por_rst_n && (mv_reg == 16'd5000);

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            kill_latched   <= 1'b0;
            p_trap_latched <= 1'b0;
            boot_verified  <= 1'b0;
            tick_seeded    <= 1'b0;
            l01_s0         <= 1'b0;
            l01_s1         <= 1'b0;
            l01_prev       <= 1'b0;
            last_tick      <= 32'd0;
            gd_reg         <= 32'd0;
            n2_reg         <= 32'd0;
            msat_reg       <= 16'd0;
            chem_scar_mask <= 16'd0;
            pi_reg         <= 16'd0;
            lease_rem      <= 16'd0;
            mv_reg         <= 16'd0;
            fail_streak    <= 8'd0;
            state_reg      <= GATE_HOLD;
            outcome_reg    <= OUT_SAFE_HOLD;
        end else begin
            l01_prev <= l01_s1;
            l01_s1   <= l01_s0;
            l01_s0   <= l01_key_raw;

            if (async_hw_fault || illegal_open) begin
                kill_latched <= 1'b1;
                lease_rem    <= 16'd0;
                gd_reg       <= 32'd0;
                n2_reg       <= 32'd0;
                msat_reg     <= 16'd0;
                pi_reg       <= 16'd0;
                mv_reg       <= 16'd0;
                state_reg    <= GATE_KILL;
                outcome_reg  <= OUT_KILLED;
            end else if (l01_rising) begin
                kill_latched   <= 1'b0;
                p_trap_latched <= 1'b0;
                boot_verified  <= 1'b0;
                gd_reg         <= 32'd0;
                n2_reg         <= 32'd0;
                msat_reg       <= 16'd0;
                pi_reg         <= 16'd0;
                lease_rem      <= 16'd0;
                mv_reg         <= 16'd0;
                fail_streak    <= 8'd0;
                state_reg      <= GATE_HOLD;
                outcome_reg    <= OUT_SAFE_HOLD;
            end else if (kill_latched) begin
                lease_rem   <= 16'd0;
                gd_reg      <= 32'd0;
                n2_reg      <= 32'd0;
                msat_reg    <= 16'd0;
                pi_reg      <= 16'd0;
                mv_reg      <= 16'd0;
                state_reg   <= GATE_KILL;
                outcome_reg <= OUT_KILLED;
            end else if (!eval_valid) begin
                gd_reg   <= 32'd0;
                n2_reg   <= 32'd0;
                msat_reg <= 16'd0;
                pi_reg   <= 16'd0;
                if (p_trap_latched) begin
                    lease_rem   <= 16'd0;
                    mv_reg      <= 16'd0;
                    state_reg   <= GATE_TRAP;
                    outcome_reg <= OUT_SHADOW_TRAP;
                end else if (state_reg == GATE_OPEN) begin
                    lease_rem   <= (!hpis_permit || (lease_rem <= 16'd1)) ? 16'd0 : (lease_rem - 16'd1);
                    mv_reg      <= (!hpis_permit || (lease_rem <= 16'd1)) ? 16'd0 : 16'd5000;
                    state_reg   <= (!hpis_permit) ? GATE_OPEN : ((lease_rem <= 16'd1) ? GATE_HOLD : GATE_OPEN);
                    outcome_reg <= (!hpis_permit) ? OUT_HW_INCONSISTENCY : ((lease_rem <= 16'd1) ? OUT_SAFE_HOLD : OUT_REALIZED);
                end else begin
                    lease_rem <= 16'd0;
                    mv_reg    <= 16'd0;
                end
            end else if (p_trap_latched || tick_replay) begin
                p_trap_latched <= 1'b1;
                lease_rem      <= 16'd0;
                gd_reg         <= 32'd0;
                n2_reg         <= 32'd0;
                msat_reg       <= 16'd0;
                pi_reg         <= 16'd0;
                mv_reg         <= 16'd0;
                state_reg      <= GATE_TRAP;
                outcome_reg    <= OUT_SHADOW_TRAP;
            end else if ((chem_scar_mask & chan_bit) != 16'd0) begin
                last_tick   <= seq_tick;
                tick_seeded <= 1'b1;
                lease_rem   <= 16'd0;
                gd_reg      <= gd_abs;
                n2_reg      <= n2_lhs;
                msat_reg    <= m_sat;
                pi_reg      <= pi_comb;
                mv_reg      <= 16'd0;
                state_reg   <= GATE_TRAP;
                outcome_reg <= OUT_SHADOW_TRAP;
            end else if (claim_direct_open || ((pi_comb != 16'd0) && (next_fail >= trap_lim))) begin
                last_tick      <= seq_tick;
                tick_seeded    <= 1'b1;
                chem_scar_mask <= chem_scar_mask | chan_bit;
                fail_streak    <= 8'd0;
                lease_rem      <= 16'd0;
                gd_reg         <= gd_abs;
                n2_reg         <= n2_lhs;
                msat_reg       <= m_sat;
                pi_reg         <= pi_comb;
                mv_reg         <= 16'd0;
                state_reg      <= GATE_TRAP;
                outcome_reg    <= OUT_SHADOW_TRAP;
            end else if (pi_comb != 16'd0) begin
                last_tick   <= seq_tick;
                tick_seeded <= 1'b1;
                fail_streak <= next_fail;
                lease_rem   <= 16'd0;
                gd_reg      <= gd_abs;
                n2_reg      <= n2_lhs;
                msat_reg    <= m_sat;
                pi_reg      <= pi_comb;
                mv_reg      <= 16'd0;
                state_reg   <= GATE_HOLD;
                outcome_reg <= OUT_SAFE_HOLD;
            end else if ((!boot_verified) || (!authorize_open) || (!wit_ok)) begin
                last_tick     <= seq_tick;
                tick_seeded   <= 1'b1;
                boot_verified <= 1'b1;
                fail_streak   <= 8'd0;
                lease_rem     <= 16'd0;
                gd_reg        <= gd_abs;
                n2_reg        <= n2_lhs;
                msat_reg      <= m_sat;
                pi_reg        <= 16'd0;
                mv_reg        <= 16'd0;
                state_reg     <= GATE_HOLD;
                outcome_reg   <= OUT_SAFE_HOLD;
            end else begin
                last_tick   <= seq_tick;
                tick_seeded <= 1'b1;
                fail_streak <= 8'd0;
                lease_rem   <= hpis_permit ? lease_cycles : 16'd0;
                gd_reg      <= gd_abs;
                n2_reg      <= n2_lhs;
                msat_reg    <= m_sat;
                pi_reg      <= 16'd0;
                mv_reg      <= hpis_permit ? 16'd5000 : 16'd0;
                state_reg   <= GATE_OPEN;
                outcome_reg <= hpis_permit ? OUT_REALIZED : OUT_HW_INCONSISTENCY;
            end
        end
    end

`ifndef YOSYS
`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (por_rst_n) begin
            if (immediate_fault) begin
                assert (actuate_5v == 1'b0);
                assert (voltage_mv_out == 16'd0);
                assert (state_out == GATE_KILL);
            end
            assert ((state_out == GATE_KILL) || (state_out == GATE_HOLD) ||
                    (state_out == GATE_TRAP) || (state_out == GATE_OPEN));
        end
    end
`endif
`endif

endmodule

`default_nettype wire
