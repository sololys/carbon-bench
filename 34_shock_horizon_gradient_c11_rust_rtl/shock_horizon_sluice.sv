/* ============================================================================
 * CARBON 143 — shock_horizon_sluice.sv
 * Syntetiserbar IEEE 1800-2012 0-DSP Sjokkhorisont- & Gradienteksplosjonssluse
 * Eksakt 8-taps skift-addisjon for K * dc (72-bit uten overflyt eller DSP).
 * ============================================================================ */

`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

`default_nettype none

module shock_horizon_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire        [31:0] l01_token,
    input  wire               eval_valid,
    input  wire        [31:0] seq_tick,
    input  wire signed [63:0] c_0,
    input  wire signed [63:0] c_1,
    input  wire signed [63:0] c_2,
    input  wire signed [63:0] c_3,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    input  wire signed [63:0] delta_x,
    input  wire signed [63:0] j_min,
    input  wire signed [63:0] c_min_active,
    input  wire        [7:0]  k_horizon,
    input  wire        [7:0]  comp_trap_limit,
    output reg         [7:0]  state_out,
    output reg         [7:0]  reason_out,
    output wire               actuate_5v,
    output wire        [15:0] voltage_mv_out,
    output reg                kill_latched_out,
    output reg                trap_latched_out,
    output reg                boot_verified_out,
    output reg         [7:0]  comp_streak_out,
    output reg         [15:0] commit_count_out
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] RSN_BOOT_HOLD     = 8'h00;
    localparam [7:0] RSN_OPEN_CLEAR    = 8'h01;
    localparam [7:0] RSN_L01_CLEARED   = 8'h02;
    localparam [7:0] RSN_IDLE_HOLD     = 8'h03;
    localparam [7:0] RSN_DEAD_LINE     = 8'h04;
    localparam [7:0] RSN_BOOT_CAL_OK   = 8'h05;
    localparam [7:0] RSN_NO_WITNESS    = 8'h06;
    localparam [7:0] RSN_HORIZON_HOLD  = 8'h07;
    localparam [7:0] RSN_HORIZON_TRAP  = 8'h08;
    localparam [7:0] RSN_TICK_REPLAY   = 8'h09;
    localparam [7:0] RSN_TRAP_LATCHED  = 8'h0A;
    localparam [7:0] RSN_KILL_LATCHED  = 8'h0B;
    localparam [7:0] RSN_EXT_OR_STATE  = 8'h0C;
    localparam [7:0] RSN_CFG_OR_POISON = 8'h0D;
    localparam [7:0] RSN_SHOCK_1BEAT   = 8'h0E;

    localparam [31:0] L01_MAGIC = 32'h5348_4B35;
    localparam signed [63:0] POISON_MIN = 64'sh8000_0000_0000_0000;

    (* keep = "true" *) reg l01_s1_q;
    (* keep = "true" *) reg l01_s2_q;
    reg l01_prev_q;
    reg [31:0] last_tick_q;

    wire l01_rise = l01_s2_q && (!l01_prev_q);
    wire state_valid = (state_out == GATE_KILL) || (state_out == GATE_HOLD) ||
                       (state_out == GATE_TRAP) || (state_out == GATE_OPEN);
    wire corrupt = !state_valid;

    wire cfg_poison = (delta_x == POISON_MIN) || (j_min == POISON_MIN) || (c_min_active == POISON_MIN);
    wire cfg_bad = cfg_poison || (delta_x <= 64'sd0) || (j_min < 64'sd1) ||
                   (j_min > delta_x) || (c_min_active <= 64'sd0) ||
                   (k_horizon == 8'd0) || (comp_trap_limit == 8'd0);

    wire poison = (c_0 == POISON_MIN) || (c_1 == POISON_MIN) ||
                  (c_2 == POISON_MIN) || (c_3 == POISON_MIN);

    wire [63:0] mag_0 = c_0[63] ? (64'd0 - c_0) : c_0;
    wire [63:0] mag_1 = c_1[63] ? (64'd0 - c_1) : c_1;
    wire [63:0] mag_2 = c_2[63] ? (64'd0 - c_2) : c_2;
    wire [63:0] mag_3 = c_3[63] ? (64'd0 - c_3) : c_3;
    wire [63:0] max_01 = (mag_0 > mag_1) ? mag_0 : mag_1;
    wire [63:0] max_23 = (mag_2 > mag_3) ? mag_2 : mag_3;
    wire [63:0] max_c_mag = (max_01 > max_23) ? max_01 : max_23;

    // 8-taps DSP-fri 72-bits eksakt multiplikasjon K * dc for hvert kompresjonsgap
    function automatic [71:0] mul_u64_u8(input [63:0] val, input [7:0] k_val);
        reg [71:0] v72;
        begin
            v72 = {8'd0, val};
            mul_u64_u8 = (k_val[0] ? v72         : 72'd0) +
                         (k_val[1] ? (v72 << 1)  : 72'd0) +
                         (k_val[2] ? (v72 << 2)  : 72'd0) +
                         (k_val[3] ? (v72 << 3)  : 72'd0) +
                         (k_val[4] ? (v72 << 4)  : 72'd0) +
                         (k_val[5] ? (v72 << 5)  : 72'd0) +
                         (k_val[6] ? (v72 << 6)  : 72'd0) +
                         (k_val[7] ? (v72 << 7)  : 72'd0);
        end
    endfunction

    wire [63:0] dx_u       = delta_x[63:0];
    wire [71:0] margin_72  = {8'd0, (dx_u - j_min[63:0])};

    wire comp_0 = (!cfg_bad && !poison) && (c_0 > c_1);
    wire comp_1 = (!cfg_bad && !poison) && (c_1 > c_2);
    wire comp_2 = (!cfg_bad && !poison) && (c_2 > c_3);

    wire [63:0] dc_0 = comp_0 ? (c_0 - c_1) : 64'd0;
    wire [63:0] dc_1 = comp_1 ? (c_1 - c_2) : 64'd0;
    wire [63:0] dc_2 = comp_2 ? (c_2 - c_3) : 64'd0;

    wire shock_0 = comp_0 && (dc_0 >= dx_u);
    wire shock_1 = comp_1 && (dc_1 >= dx_u);
    wire shock_2 = comp_2 && (dc_2 >= dx_u);
    wire shock_1beat = shock_0 || shock_1 || shock_2;

    wire warn_0 = comp_0 && (!shock_0) && (mul_u64_u8(dc_0, k_horizon) > margin_72);
    wire warn_1 = comp_1 && (!shock_1) && (mul_u64_u8(dc_1, k_horizon) > margin_72);
    wire warn_2 = comp_2 && (!shock_2) && (mul_u64_u8(dc_2, k_horizon) > margin_72);
    wire horizon_warn = eval_valid && (warn_0 || warn_1 || warn_2);

    wire immediate_fault = ext_kill_in || corrupt || cfg_bad || poison || shock_1beat;
    wire tick_ok    = (seq_tick > last_tick_q);
    wire l01_auth   = l01_rise && (l01_token == L01_MAGIC) && tick_ok && (!immediate_fault);
    wire wit_valid  = (wit_id != 32'd0) && (cand_id != 32'd0) && (wit_id != cand_id);
    wire [7:0] next_streak = (comp_streak_out == 8'hFF) ? 8'hFF : (comp_streak_out + 8'd1);

    always_ff @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            state_out         <= GATE_HOLD;
            reason_out        <= RSN_BOOT_HOLD;
            kill_latched_out  <= 1'b0;
            trap_latched_out  <= 1'b0;
            boot_verified_out <= 1'b0;
            comp_streak_out   <= 8'd0;
            commit_count_out  <= 16'd0;
            last_tick_q       <= 32'd0;
            l01_s1_q          <= 1'b0;
            l01_s2_q          <= 1'b0;
            l01_prev_q        <= 1'b0;
        end else begin
            l01_s1_q   <= l01_key_raw;
            l01_s2_q   <= l01_s1_q;
            l01_prev_q <= l01_s2_q;

            if (immediate_fault) begin
                kill_latched_out <= 1'b1;
                state_out        <= GATE_KILL;
                if (ext_kill_in || corrupt)
                    reason_out <= RSN_EXT_OR_STATE;
                else if (cfg_bad || poison)
                    reason_out <= RSN_CFG_OR_POISON;
                else
                    reason_out <= RSN_SHOCK_1BEAT;
            end else if (kill_latched_out || trap_latched_out) begin
                if (l01_auth && !eval_valid) begin
                    kill_latched_out  <= 1'b0;
                    trap_latched_out  <= 1'b0;
                    boot_verified_out <= 1'b0;
                    comp_streak_out   <= 8'd0;
                    last_tick_q       <= seq_tick;
                    state_out         <= GATE_HOLD;
                    reason_out        <= RSN_L01_CLEARED;
                end else begin
                    state_out  <= kill_latched_out ? GATE_KILL : GATE_TRAP;
                    reason_out <= kill_latched_out ? RSN_KILL_LATCHED : RSN_TRAP_LATCHED;
                end
            end else if (!eval_valid) begin
                state_out  <= GATE_HOLD;
                reason_out <= RSN_IDLE_HOLD;
            end else if (!tick_ok) begin
                trap_latched_out <= 1'b1;
                state_out        <= GATE_TRAP;
                reason_out       <= RSN_TICK_REPLAY;
            end else if (horizon_warn) begin
                comp_streak_out <= next_streak;
                last_tick_q     <= seq_tick;
                if (next_streak >= comp_trap_limit) begin
                    trap_latched_out <= 1'b1;
                    state_out        <= GATE_TRAP;
                    reason_out       <= RSN_HORIZON_TRAP;
                end else begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_HORIZON_HOLD;
                end
            end else if (max_c_mag < c_min_active[63:0]) begin
                last_tick_q <= seq_tick;
                state_out   <= GATE_HOLD;
                reason_out  <= RSN_DEAD_LINE;
            end else begin
                comp_streak_out <= 8'd0;
                last_tick_q     <= seq_tick;
                if (!boot_verified_out) begin
                    boot_verified_out <= 1'b1;
                    state_out         <= GATE_HOLD;
                    reason_out        <= RSN_BOOT_CAL_OK;
                end else if (!wit_valid) begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_NO_WITNESS;
                end else begin
                    state_out  <= GATE_OPEN;
                    reason_out <= RSN_OPEN_CLEAR;
                    if (commit_count_out != 16'hFFFF)
                        commit_count_out <= commit_count_out + 16'd1;
                end
            end
        end
    end

    wire is_kill_comb     = immediate_fault || kill_latched_out || (state_out == GATE_KILL);
    assign actuate_5v     = (state_out == GATE_OPEN) && (!is_kill_comb) && state_valid;
    assign voltage_mv_out = actuate_5v ? 16'd5000 : 16'd0;

endmodule

`default_nettype wire
