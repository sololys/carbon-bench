`timescale 1ns/1ps
`default_nettype none

/*
 * Cell 46 — SI-2019 Josephson, rf-SQUID, Casimir & ZFC Meissner Sluice (RTL)
 * Synthesizable SystemVerilog-2012, 0 float, 0 SB_MAC16 DSPs (balanced CSD trees).
 */

module josephson_squid_meissner_sluice (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        ext_kill_in,
    input  wire        step_en,
    input  wire [31:0] seq_tick_in,
    input  wire signed [31:0] temp_uk_in,
    input  wire [23:0] freq_khz_in,
    input  wire [25:0] shapiro_pv_in,
    input  wire [9:0]  loop_ph_in,
    input  wire [11:0] ic_na_in,
    input  wire signed [15:0] bias_na_in,
    input  wire signed [15:0] dphi_awb_ns_in,
    input  wire [2:0]  shapiro_n_in,
    input  wire [7:0]  flags_in,
    output wire [7:0]  state_out,
    output wire [15:0] voltage_mv_out,
    output wire        actuate_5v,
    output wire        crowbar_out,
    output wire [15:0] pi_comb_out,
    output wire [7:0]  scar_mask_out,
    output wire [7:0]  fault_code_out,
    output wire [21:0] beta_prod_out
);

    localparam [7:0] STATE_KILL = 8'h00;
    localparam [7:0] STATE_TRAP = 8'h5A;
    localparam [7:0] STATE_HOLD = 8'h3C;
    localparam [7:0] STATE_OPEN = 8'hA5;

    localparam [59:0] SHAPIRO_TOL_5PV = 60'd2670294390;
    localparam [23:0] FREQ_MIN_KHZ    = 24'd1000000;
    localparam [21:0] BETA_PROD_MIN   = 22'd329107;
    localparam [21:0] BETA_PROD_MAX   = 22'd658212;

    localparam [7:0] FAULT_NONE          = 8'h00;
    localparam [7:0] FAULT_NON_MONOTONIC = 8'h01;
    localparam [7:0] FAULT_SENSOR_POISON = 8'h02;
    localparam [7:0] FAULT_THERMAL_R     = 8'h03;
    localparam [7:0] FAULT_IC_QUENCH     = 8'h04;
    localparam [7:0] FAULT_CASIMIR_KILL  = 8'h05;
    localparam [7:0] FAULT_COPPER_LEAK   = 8'h06;
    localparam [7:0] FAULT_NO_RDUMP      = 8'h07;
    localparam [7:0] FAULT_HPIS_BYPASS   = 8'h08;
    localparam [7:0] FAULT_UNPAID_CLAIM  = 8'h09;

    reg [7:0]  state_q;
    reg [7:0]  scar_mask_q;
    reg [7:0]  fault_code_q;
    reg        booted_q;
    reg        prev_l01_reset_q;
    reg        casimir_streak_q;
    reg [31:0] last_tick_q;
    reg [15:0] pi_comb_q;
    reg [21:0] beta_prod_q;

    wire [23:0] freq_24 = freq_khz_in;
    wire [25:0] pv_26   = shapiro_pv_in;
    wire [9:0]  l_10    = loop_ph_in;
    wire [11:0] ic_12   = ic_na_in;
    wire [2:0]  n_3     = shapiro_n_in;

    wire l01_line   = flags_in[7];
    wire l01_rising = l01_line & (~prev_l01_reset_q);

    wire tick_ok = (!booted_q) ? (seq_tick_in >= 32'd1) : (seq_tick_in == (last_tick_q + 32'd1));

    wire [15:0] bias_u16 = bias_na_in[15] ? (16'd0 - $unsigned(bias_na_in)) : $unsigned(bias_na_in);
    wire [15:0] dphi_u16 = dphi_awb_ns_in[15] ? (16'd0 - $unsigned(dphi_awb_ns_in)) : $unsigned(dphi_awb_ns_in);

    /* Balanced 10-bit shift-add tree for beta_prod = loop_ph_in * ic_na_in (0 DSP) */
    wire [21:0] bp0 = l_10[0] ? {10'd0, ic_12}        : 22'd0;
    wire [21:0] bp1 = l_10[1] ? ({10'd0, ic_12} << 1) : 22'd0;
    wire [21:0] bp2 = l_10[2] ? ({10'd0, ic_12} << 2) : 22'd0;
    wire [21:0] bp3 = l_10[3] ? ({10'd0, ic_12} << 3) : 22'd0;
    wire [21:0] bp4 = l_10[4] ? ({10'd0, ic_12} << 4) : 22'd0;
    wire [21:0] bp5 = l_10[5] ? ({10'd0, ic_12} << 5) : 22'd0;
    wire [21:0] bp6 = l_10[6] ? ({10'd0, ic_12} << 6) : 22'd0;
    wire [21:0] bp7 = l_10[7] ? ({10'd0, ic_12} << 7) : 22'd0;
    wire [21:0] bp8 = l_10[8] ? ({10'd0, ic_12} << 8) : 22'd0;
    wire [21:0] bp9 = l_10[9] ? ({10'd0, ic_12} << 9) : 22'd0;
    wire [21:0] beta_prod_w = (((bp0 + bp1) + (bp2 + bp3)) + ((bp4 + bp5) + (bp6 + bp7))) + (bp8 + bp9);

    /* 58-bit 3:2 Carry-Save Wallace tree + parallel dual-sign window check (0 DSP):
     * |534_058_878 * pv_26 - (n * freq_24) * 1_104_345_025| <= 2_670_294_390
     */
    wire [26:0] freq_x3  = {2'd0, freq_24, 1'b0} + {3'd0, freq_24};
    wire [26:0] freq_n27 = (n_3 == 3'd1) ? {3'd0, freq_24} :
                           (n_3 == 3'd2) ? {2'd0, freq_24, 1'b0} :
                           (n_3 == 3'd3) ? freq_x3 :
                           (n_3 == 3'd4) ? {1'b0, freq_24, 2'b00} : 27'd0;
    wire [57:0] csa_s_0_0 = ({32'd0, pv_26} << 13) ^ ({32'd0, pv_26} << 16) ^ ({32'd0, pv_26} << 18);
    wire [57:0] csa_c_0_0 = (((({32'd0, pv_26} << 13) & ({32'd0, pv_26} << 16)) | (({32'd0, pv_26} << 13) & ({32'd0, pv_26} << 18)) | (({32'd0, pv_26} << 16) & ({32'd0, pv_26} << 18))) << 1);
    wire [57:0] csa_s_0_1 = ({32'd0, pv_26} << 20) ^ ({32'd0, pv_26} << 29) ^ (~({32'd0, pv_26} << 1));
    wire [57:0] csa_c_0_1 = (((({32'd0, pv_26} << 20) & ({32'd0, pv_26} << 29)) | (({32'd0, pv_26} << 20) & (~({32'd0, pv_26} << 1))) | (({32'd0, pv_26} << 29) & (~({32'd0, pv_26} << 1)))) << 1);
    wire [57:0] csa_s_0_2 = (~({32'd0, pv_26} << 7)) ^ (~({32'd0, pv_26} << 11)) ^ (~({32'd0, pv_26} << 22));
    wire [57:0] csa_c_0_2 = ((((~({32'd0, pv_26} << 7)) & (~({32'd0, pv_26} << 11))) | ((~({32'd0, pv_26} << 7)) & (~({32'd0, pv_26} << 22))) | ((~({32'd0, pv_26} << 11)) & (~({32'd0, pv_26} << 22)))) << 1);
    wire [57:0] csa_s_0_3 = (~({31'd0, freq_n27} << 0)) ^ (~({31'd0, freq_n27} << 18)) ^ (~({31'd0, freq_n27} << 20));
    wire [57:0] csa_c_0_3 = ((((~({31'd0, freq_n27} << 0)) & (~({31'd0, freq_n27} << 18))) | ((~({31'd0, freq_n27} << 0)) & (~({31'd0, freq_n27} << 20))) | ((~({31'd0, freq_n27} << 18)) & (~({31'd0, freq_n27} << 20)))) << 1);
    wire [57:0] csa_s_0_4 = (~({31'd0, freq_n27} << 25)) ^ (~({31'd0, freq_n27} << 30)) ^ ({31'd0, freq_n27} << 6);
    wire [57:0] csa_c_0_4 = ((((~({31'd0, freq_n27} << 25)) & (~({31'd0, freq_n27} << 30))) | ((~({31'd0, freq_n27} << 25)) & ({31'd0, freq_n27} << 6)) | ((~({31'd0, freq_n27} << 30)) & ({31'd0, freq_n27} << 6))) << 1);
    wire [57:0] csa_s_0_5 = ({31'd0, freq_n27} << 11) ^ ({31'd0, freq_n27} << 16) ^ ({31'd0, freq_n27} << 22);
    wire [57:0] csa_c_0_5 = (((({31'd0, freq_n27} << 11) & ({31'd0, freq_n27} << 16)) | (({31'd0, freq_n27} << 11) & ({31'd0, freq_n27} << 22)) | (({31'd0, freq_n27} << 16) & ({31'd0, freq_n27} << 22))) << 1);
    wire [57:0] csa_s_1_0 = csa_s_0_0 ^ csa_c_0_0 ^ csa_s_0_1;
    wire [57:0] csa_c_1_0 = (((csa_s_0_0 & csa_c_0_0) | (csa_s_0_0 & csa_s_0_1) | (csa_c_0_0 & csa_s_0_1)) << 1);
    wire [57:0] csa_s_1_1 = csa_c_0_1 ^ csa_s_0_2 ^ csa_c_0_2;
    wire [57:0] csa_c_1_1 = (((csa_c_0_1 & csa_s_0_2) | (csa_c_0_1 & csa_c_0_2) | (csa_s_0_2 & csa_c_0_2)) << 1);
    wire [57:0] csa_s_1_2 = csa_s_0_3 ^ csa_c_0_3 ^ csa_s_0_4;
    wire [57:0] csa_c_1_2 = (((csa_s_0_3 & csa_c_0_3) | (csa_s_0_3 & csa_s_0_4) | (csa_c_0_3 & csa_s_0_4)) << 1);
    wire [57:0] csa_s_1_3 = csa_c_0_4 ^ csa_s_0_5 ^ csa_c_0_5;
    wire [57:0] csa_c_1_3 = (((csa_c_0_4 & csa_s_0_5) | (csa_c_0_4 & csa_c_0_5) | (csa_s_0_5 & csa_c_0_5)) << 1);
    wire [57:0] csa_s_2_0 = csa_s_1_0 ^ csa_c_1_0 ^ csa_s_1_1;
    wire [57:0] csa_c_2_0 = (((csa_s_1_0 & csa_c_1_0) | (csa_s_1_0 & csa_s_1_1) | (csa_c_1_0 & csa_s_1_1)) << 1);
    wire [57:0] csa_s_2_1 = csa_c_1_1 ^ csa_s_1_2 ^ csa_c_1_2;
    wire [57:0] csa_c_2_1 = (((csa_c_1_1 & csa_s_1_2) | (csa_c_1_1 & csa_c_1_2) | (csa_s_1_2 & csa_c_1_2)) << 1);
    wire [57:0] csa_s_3_0 = csa_s_2_0 ^ csa_c_2_0 ^ csa_s_2_1;
    wire [57:0] csa_c_3_0 = (((csa_s_2_0 & csa_c_2_0) | (csa_s_2_0 & csa_s_2_1) | (csa_c_2_0 & csa_s_2_1)) << 1);
    wire [57:0] csa_s_3_1 = csa_c_2_1 ^ csa_s_1_3 ^ csa_c_1_3;
    wire [57:0] csa_c_3_1 = (((csa_c_2_1 & csa_s_1_3) | (csa_c_2_1 & csa_c_1_3) | (csa_s_1_3 & csa_c_1_3)) << 1);
    wire [57:0] csa_s_4_0 = csa_s_3_0 ^ csa_c_3_0 ^ csa_s_3_1;
    wire [57:0] csa_c_4_0 = (((csa_s_3_0 & csa_c_3_0) | (csa_s_3_0 & csa_s_3_1) | (csa_c_3_0 & csa_s_3_1)) << 1);
    wire [57:0] csa_s_5_0 = csa_s_4_0 ^ csa_c_4_0 ^ csa_c_3_1;
    wire [57:0] csa_c_5_0 = (((csa_s_4_0 & csa_c_4_0) | (csa_s_4_0 & csa_c_3_1) | (csa_c_4_0 & csa_c_3_1)) << 1);
    wire [57:0] u_csa_s = csa_s_5_0 ^ csa_c_5_0 ^ 58'd2670294399;
    wire [57:0] u_csa_c = (((csa_s_5_0 & csa_c_5_0) | (csa_s_5_0 & 58'd2670294399) | (csa_c_5_0 & 58'd2670294399)) << 1);
    wire [57:0] u_sum58 = u_csa_s + u_csa_c;

    wire [57:0] na58 = ~csa_s_5_0;
    wire [57:0] nb58 = ~csa_c_5_0;
    wire [57:0] v_csa_s = na58 ^ nb58 ^ 58'd2670294383;
    wire [57:0] v_csa_c = (((na58 & nb58) | (na58 & 58'd2670294383) | (nb58 & 58'd2670294383)) << 1);
    wire [57:0] v_sum58 = v_csa_s + v_csa_c;

    wire shapiro_ok = (n_3 >= 3'd1) && (n_3 <= 3'd4) &&
                      (freq_24 >= FREQ_MIN_KHZ) &&
                      (~u_sum58[57]) && (~v_sum58[57]);

    wire [7:0] phys_fault_w =
        ((temp_uk_in < 32'sd0) || (temp_uk_in > 32'sd500000000)) ? FAULT_SENSOR_POISON :
        (temp_uk_in > 32'sd15000)                            ? FAULT_THERMAL_R :
        ((ic_12 == 12'd0) || (bias_u16 > {4'd0, ic_12}))   ? FAULT_IC_QUENCH :
        (dphi_u16 > 16'd173)                                 ? FAULT_CASIMIR_KILL :
        flags_in[1]                                          ? FAULT_COPPER_LEAK :
        (!flags_in[2])                                       ? FAULT_NO_RDUMP :
        flags_in[6]                                          ? FAULT_HPIS_BYPASS :
                                                               FAULT_NONE;

    wire [7:0] imm_fault_w = (!tick_ok) ? FAULT_NON_MONOTONIC : phys_fault_w;

    wire [15:0] res_creep   = (temp_uk_in > 32'sd12000)          ? 16'h0001 : 16'h0000;
    wire [15:0] res_shapiro = shapiro_ok                         ? 16'h0000 : 16'h0002;
    wire [15:0] res_low_b   = (beta_prod_w < BETA_PROD_MIN)      ? 16'h0004 : 16'h0000;
    wire [15:0] res_high_b  = (beta_prod_w > BETA_PROD_MAX)      ? 16'h0008 : 16'h0000;
    wire [15:0] res_casimir = (dphi_u16 > 16'd86)                ? 16'h0010 : 16'h0000;
    wire [15:0] res_vortex  = (!flags_in[0])                     ? 16'h0020 : 16'h0000;
    wire [15:0] pi_comb_w   = res_creep | res_shapiro | res_low_b | res_high_b | res_casimir | res_vortex;

    wire zfc_ok      = flags_in[0];
    wire claim_open  = flags_in[3];
    wire w_ext_valid = flags_in[4];
    wire hpis_permit = flags_in[5];

    wire [7:0] next_scar_w = scar_mask_q
                           | (zfc_ok ? 8'h00 : 8'h01)
                           | (((res_casimir != 16'h0000) && casimir_streak_q) ? 8'h02 : 8'h00);

    /* Combinational immediate-fault mask (SLUSE-09): severs 5.00 V in < 1 clk */
    wire immediate_fault = ext_kill_in || (booted_q && (phys_fault_w != FAULT_NONE));

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q          <= STATE_HOLD;
            scar_mask_q      <= 8'h00;
            fault_code_q     <= FAULT_NONE;
            booted_q         <= 1'b0;
            prev_l01_reset_q <= 1'b0;
            casimir_streak_q <= 1'b0;
            last_tick_q      <= 32'd0;
            pi_comb_q        <= 16'h0000;
            beta_prod_q      <= 22'd0;
        end else if (ext_kill_in) begin
            state_q          <= STATE_KILL;
            fault_code_q     <= FAULT_HPIS_BYPASS;
            casimir_streak_q <= 1'b0;
        end else if (step_en) begin
            prev_l01_reset_q <= l01_line;
            booted_q         <= 1'b1;
            last_tick_q      <= seq_tick_in;
            pi_comb_q        <= pi_comb_w;
            beta_prod_q      <= beta_prod_w;

            /* 1. Trip-free priority: active faults override L01 reset */
            if (imm_fault_w != FAULT_NONE) begin
                state_q          <= STATE_KILL;
                fault_code_q     <= imm_fault_w;
                casimir_streak_q <= 1'b0;
            end else if (l01_rising && (temp_uk_in <= 32'sd12000) && zfc_ok && (res_casimir == 16'h0000)) begin
                state_q          <= STATE_HOLD;
                scar_mask_q      <= 8'h00;
                fault_code_q     <= FAULT_NONE;
                casimir_streak_q <= 1'b0;
            end else if (state_q == STATE_KILL) begin
                state_q <= STATE_KILL;
            end else begin
                scar_mask_q      <= next_scar_w;
                casimir_streak_q <= (res_casimir != 16'h0000) ? 1'b1 : 1'b0;

                if (claim_open && ((pi_comb_w != 16'h0000) || (next_scar_w != 8'h00) || (!w_ext_valid) || (!hpis_permit))) begin
                    state_q      <= STATE_KILL;
                    fault_code_q <= FAULT_UNPAID_CLAIM;
                end else if (next_scar_w != 8'h00) begin
                    /* SLUSE-12: scar_mask -> TRAP evaluated before pi_comb != 0 -> HOLD */
                    state_q <= STATE_TRAP;
                end else if (pi_comb_w != 16'h0000) begin
                    state_q <= STATE_HOLD;
                end else if (w_ext_valid && hpis_permit) begin
                    state_q <= STATE_OPEN;
                end else begin
                    state_q <= STATE_HOLD;
                end
            end
        end
    end

    assign state_out      = immediate_fault ? STATE_KILL : state_q;
    assign actuate_5v     = (!immediate_fault) && (state_q == STATE_OPEN);
    assign voltage_mv_out = actuate_5v ? 16'd5000 : 16'd0;
    assign crowbar_out    = immediate_fault || (state_q == STATE_KILL);
    assign pi_comb_out    = pi_comb_q;
    assign scar_mask_out  = scar_mask_q;
    assign fault_code_out = fault_code_q;
    assign beta_prod_out  = beta_prod_q;

endmodule

`default_nettype wire
