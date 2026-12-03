/* ============================================================================
 * CARBON 144 — maxwell_plaquette_sluice.sv
 * Syntetiserbar IEEE 1800-2012 Maxwell-Rute & Virvelpumpesluse
 * Eksakt 32 -> 33 -> 64 -> 65-bits registervekst med 5-veis XOR == 0.
 * ============================================================================ */

`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

`default_nettype none

module maxwell_plaquette_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire        [31:0] l01_token,
    input  wire               eval_valid,
    input  wire        [31:0] seq_tick,
    input  wire signed [31:0] x1,
    input  wire signed [31:0] x2,
    input  wire signed [31:0] y1,
    input  wire signed [31:0] y2,
    input  wire signed [31:0] dx,
    input  wire signed [31:0] dy,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    input  wire signed [31:0] dx_min,
    input  wire signed [31:0] dy_min,
    input  wire signed [31:0] f_min_active,
    input  wire signed [63:0] tau_int,
    input  wire        [7:0]  curl_trap_limit,
    output reg         [7:0]  state_out,
    output reg         [7:0]  reason_out,
    output wire               actuate_5v,
    output wire        [15:0] voltage_mv_out,
    output reg                kill_latched_out,
    output reg                trap_latched_out,
    output reg                boot_verified_out,
    output reg         [7:0]  curl_streak_out,
    output reg         [15:0] commit_count_out
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] RSN_BOOT_HOLD     = 8'h00;
    localparam [7:0] RSN_OPEN_EXACT    = 8'h01;
    localparam [7:0] RSN_L01_CLEARED   = 8'h02;
    localparam [7:0] RSN_IDLE_HOLD     = 8'h03;
    localparam [7:0] RSN_DEAD_FIELD    = 8'h04;
    localparam [7:0] RSN_BOOT_CAL_OK   = 8'h05;
    localparam [7:0] RSN_NO_WITNESS    = 8'h06;
    localparam [7:0] RSN_CURL_HOLD     = 8'h07;
    localparam [7:0] RSN_VORTEX_TRAP   = 8'h08;
    localparam [7:0] RSN_TICK_REPLAY   = 8'h09;
    localparam [7:0] RSN_TRAP_LATCHED  = 8'h0A;
    localparam [7:0] RSN_KILL_LATCHED  = 8'h0B;
    localparam [7:0] RSN_EXT_OR_STATE  = 8'h0C;
    localparam [7:0] RSN_CFG_OR_POISON = 8'h0D;
    localparam [7:0] RSN_ZERO_AREA     = 8'h0E;

    localparam [31:0] L01_MAGIC = 32'h4D41_5835;
    localparam signed [31:0] POISON_32 = 32'sh8000_0000;
    localparam signed [63:0] POISON_64 = 64'sh8000_0000_0000_0000;

    (* keep = "true" *) reg l01_s1_q;
    (* keep = "true" *) reg l01_s2_q;
    reg l01_prev_q;
    reg [31:0] last_tick_q;

    wire l01_rise = l01_s2_q && (!l01_prev_q);
    wire state_valid = (state_out == GATE_KILL) || (state_out == GATE_HOLD) ||
                       (state_out == GATE_TRAP) || (state_out == GATE_OPEN);
    wire corrupt = !state_valid;

    wire cfg_poison = (dx_min == POISON_32) || (dy_min == POISON_32) ||
                      (f_min_active == POISON_32) || (tau_int == POISON_64);
    wire signed [63:0] min_arm_x = $signed({{32{f_min_active[31]}}, f_min_active}) *
                                   $signed({{32{dx_min[31]}}, dx_min});
    wire signed [63:0] min_arm_y = $signed({{32{f_min_active[31]}}, f_min_active}) *
                                   $signed({{32{dy_min[31]}}, dy_min});
    wire cfg_bad = cfg_poison || (dx_min <= 32'sd0) || (dy_min <= 32'sd0) ||
                   (f_min_active <= 32'sd0) || (tau_int < 64'sd0) ||
                   (curl_trap_limit == 8'd0) ||
                   (tau_int >= min_arm_x) || (tau_int >= min_arm_y);

    // Steg 1: Giftvakt (INT32_MIN) og ekte ruteareal (dx >= dx_min > 0, dy >= dy_min > 0)
    wire poison = (x1 == POISON_32) || (x2 == POISON_32) ||
                  (y1 == POISON_32) || (y2 == POISON_32) ||
                  (dx == POISON_32) || (dy == POISON_32);
    wire area_fail = (!cfg_bad && !poison) && ((dx < dx_min) || (dy < dy_min));

    wire [31:0] mx1 = x1[31] ? (32'd0 - x1) : x1;
    wire [31:0] mx2 = x2[31] ? (32'd0 - x2) : x2;
    wire [31:0] my1 = y1[31] ? (32'd0 - y1) : y1;
    wire [31:0] my2 = y2[31] ? (32'd0 - y2) : y2;
    wire [31:0] max_x = (mx1 > mx2) ? mx1 : mx2;
    wire [31:0] max_y = (my1 > my2) ? my1 : my2;
    wire [31:0] max_f = (max_x > max_y) ? max_x : max_y;

    // Steg 2: 32 -> 33 bit differanse (aldri overflyt)
    wire signed [32:0] delta_x_f = $signed({x2[31], x2}) - $signed({x1[31], x1});
    wire signed [32:0] delta_y_f = $signed({y2[31], y2}) - $signed({y1[31], y1});

    // Steg 3: 33 x 32 -> 64 bit produkt (|P| <= 2^63 - 2^33 + 2 < INT64_MAX)
    wire signed [63:0] prod_x = $signed({{31{delta_x_f[32]}}, delta_x_f}) *
                                $signed({{32{dx[31]}}, dx});
    wire signed [63:0] prod_y = $signed({{31{delta_y_f[32]}}, delta_y_f}) *
                                $signed({{32{dy[31]}}, dy});

    // Steg 4: 64 -> 65 bit eksakt sirkulasjon (d_maxwell = prod_x - prod_y)
    wire signed [64:0] d_maxwell = $signed({prod_x[63], prod_x}) - $signed({prod_y[63], prod_y});
    wire signed [64:0] tau_ext   = $signed({tau_int[63], tau_int});

    wire immediate_fault = ext_kill_in || corrupt || cfg_bad || poison || area_fail;
    wire curl_fail  = eval_valid && (!immediate_fault) &&
                      ((d_maxwell > tau_ext) || (d_maxwell < -tau_ext));

    wire tick_ok   = (seq_tick > last_tick_q);
    wire l01_auth  = l01_rise && (l01_token == L01_MAGIC) && tick_ok && (!immediate_fault);
    wire wit_valid = (wit_id != 32'd0) && (cand_id != 32'd0) && (wit_id != cand_id);
    wire [7:0] next_streak = (curl_streak_out == 8'hFF) ? 8'hFF : (curl_streak_out + 8'd1);

    always_ff @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            state_out         <= GATE_HOLD;
            reason_out        <= RSN_BOOT_HOLD;
            kill_latched_out  <= 1'b0;
            trap_latched_out  <= 1'b0;
            boot_verified_out <= 1'b0;
            curl_streak_out   <= 8'd0;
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
                    reason_out <= RSN_ZERO_AREA;
            end else if (kill_latched_out || trap_latched_out) begin
                if (l01_auth && !eval_valid) begin
                    kill_latched_out  <= 1'b0;
                    trap_latched_out  <= 1'b0;
                    boot_verified_out <= 1'b0;
                    curl_streak_out   <= 8'd0;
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
            end else if (curl_fail) begin
                curl_streak_out <= next_streak;
                last_tick_q     <= seq_tick;
                if (next_streak >= curl_trap_limit) begin
                    trap_latched_out <= 1'b1;
                    state_out        <= GATE_TRAP;
                    reason_out       <= RSN_VORTEX_TRAP;
                end else begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_CURL_HOLD;
                end
            end else if (max_f < f_min_active[31:0]) begin
                last_tick_q <= seq_tick;
                state_out   <= GATE_HOLD;
                reason_out  <= RSN_DEAD_FIELD;
            end else begin
                curl_streak_out <= 8'd0;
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
                    reason_out <= RSN_OPEN_EXACT;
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
