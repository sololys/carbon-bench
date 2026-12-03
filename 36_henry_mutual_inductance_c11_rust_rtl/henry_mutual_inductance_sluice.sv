/* ============================================================================
 * CARBON 145 — henry_mutual_inductance_sluice.sv
 * Syntetiserbar IEEE 1800-2012 Joseph Henry Gjensidig-Induktans- & Metningssluse
 * Eksakt SI-heltallsaritmetikk (1 nWb = 1 mV * 1 us = 1 uH * 1 mA, 0 float).
 * ============================================================================ */

`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

`default_nettype none

module henry_mutual_inductance_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire        [31:0] l01_token,
    input  wire               eval_valid,
    input  wire        [31:0] seq_tick,
    input  wire signed [31:0] i1_ma,
    input  wire signed [31:0] i2_ma,
    input  wire signed [31:0] di1_ma,
    input  wire signed [31:0] di2_ma,
    input  wire signed [31:0] dphi11_nwb,
    input  wire signed [31:0] dphi21_nwb,
    input  wire signed [31:0] dphi12_nwb,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    input  wire signed [31:0] i_sat_max_ma,
    input  wire signed [31:0] i_bleed_max_ma,
    input  wire signed [31:0] di_min_ma,
    input  wire signed [31:0] l_kill_uh,
    input  wire signed [31:0] l_warn_uh,
    input  wire signed [31:0] m_min_uh,
    input  wire signed [63:0] tau_rec,
    input  wire        [7:0]  asym_trap_limit,
    output reg         [7:0]  state_out,
    output reg         [7:0]  reason_out,
    output wire               actuate_5v,
    output wire        [15:0] voltage_mv_out,
    output reg                kill_latched_out,
    output reg                trap_latched_out,
    output reg                boot_verified_out,
    output reg         [7:0]  asym_streak_out,
    output reg         [15:0] commit_count_out
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] RSN_BOOT_HOLD      = 8'h00;
    localparam [7:0] RSN_OPEN_COUPLED   = 8'h01;
    localparam [7:0] RSN_L01_CLEARED    = 8'h02;
    localparam [7:0] RSN_IDLE_HOLD      = 8'h03;
    localparam [7:0] RSN_QUIET_DC_BLOCK = 8'h04;
    localparam [7:0] RSN_BOOT_CAL_OK    = 8'h05;
    localparam [7:0] RSN_NO_WITNESS     = 8'h06;
    localparam [7:0] RSN_KNEE_OR_ASYM_H = 8'h07;
    localparam [7:0] RSN_TAMPER_TRAP    = 8'h08;
    localparam [7:0] RSN_TICK_REPLAY    = 8'h09;
    localparam [7:0] RSN_TRAP_LATCHED   = 8'h0A;
    localparam [7:0] RSN_KILL_LATCHED   = 8'h0B;
    localparam [7:0] RSN_EXT_OR_STATE   = 8'h0C;
    localparam [7:0] RSN_CFG_OR_POISON  = 8'h0D;
    localparam [7:0] RSN_CORE_SAT_KILL  = 8'h0E;

    localparam [31:0] L01_MAGIC = 32'h4845_4E35;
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

    wire cfg_poison = (i_sat_max_ma == POISON_32) || (i_bleed_max_ma == POISON_32) ||
                      (di_min_ma == POISON_32) || (l_kill_uh == POISON_32) ||
                      (l_warn_uh == POISON_32) || (m_min_uh == POISON_32) ||
                      (tau_rec == POISON_64);
    wire [63:0] mr_64  = {32'd0, m_min_uh[31:0]} * {32'd0, di_min_ma[31:0]};
    wire [63:0] arm_lo = {32'd0, mr_64[31:0]}    * {32'd0, di_min_ma[31:0]};
    wire [63:0] arm_hi = ({32'd0, mr_64[63:32]}  * {32'd0, di_min_ma[31:0]}) + {32'd0, arm_lo[63:32]};
    wire tau_too_wide  = (tau_rec == 64'sh7FFF_FFFF_FFFF_FFFF) ||
                         ((arm_hi[63:32] == 32'd0) && (tau_rec[63:0] >= {arm_hi[31:0], arm_lo[31:0]}));
    wire cfg_bad = cfg_poison || (i_sat_max_ma <= 32'sd0) ||
                   (i_bleed_max_ma < 32'sd0) || (i_bleed_max_ma >= i_sat_max_ma) ||
                   (di_min_ma <= 32'sd0) || (l_kill_uh <= 32'sd0) ||
                   (l_warn_uh <= l_kill_uh) || (m_min_uh <= 32'sd0) ||
                   (tau_rec < 64'sd0) || tau_too_wide || (asym_trap_limit == 8'd0);

    wire in_poison = (i1_ma == POISON_32) || (i2_ma == POISON_32) ||
                     (di1_ma == POISON_32) || (di2_ma == POISON_32) ||
                     (dphi11_nwb == POISON_32) ||
                     (dphi21_nwb == POISON_32) || (dphi12_nwb == POISON_32);

    wire [31:0] abs_i1  = i1_ma[31]      ? (32'd0 - i1_ma)      : i1_ma;
    wire [31:0] abs_i2  = i2_ma[31]      ? (32'd0 - i2_ma)      : i2_ma;
    wire [31:0] abs_di1 = di1_ma[31]     ? (32'd0 - di1_ma)     : di1_ma;
    wire [31:0] abs_di2 = di2_ma[31]     ? (32'd0 - di2_ma)     : di2_ma;
    wire [31:0] abs_p11 = dphi11_nwb[31] ? (32'd0 - dphi11_nwb) : dphi11_nwb;
    wire [31:0] abs_p21 = dphi21_nwb[31] ? (32'd0 - dphi21_nwb) : dphi21_nwb;
    wire [31:0] abs_p12 = dphi12_nwb[31] ? (32'd0 - dphi12_nwb) : dphi12_nwb;

    wire coil_cooled = (!in_poison && !cfg_bad) &&
                       (abs_i1 <= i_bleed_max_ma[31:0]) &&
                       (abs_i2 <= i_bleed_max_ma[31:0]);
    wire overcurrent = (!cfg_bad && !in_poison) &&
                       ((abs_i1 > i_sat_max_ma[31:0]) || (abs_i2 > i_sat_max_ma[31:0]));
    wire dc_quiet    = (!cfg_bad && !in_poison) &&
                       ((abs_di1 < di_min_ma[31:0]) || (abs_di2 < di_min_ma[31:0]));

    wire sign_mismatch = ((di1_ma > 32'sd0) && (dphi11_nwb <= 32'sd0)) ||
                         ((di1_ma < 32'sd0) && (dphi11_nwb >= 32'sd0));

    wire [63:0] kill_floor = {32'd0, l_kill_uh[31:0]} * {32'd0, abs_di1};
    wire [63:0] warn_floor = {32'd0, l_warn_uh[31:0]} * {32'd0, abs_di1};
    wire [63:0] m_req_21   = {32'd0, m_min_uh[31:0]}  * {32'd0, abs_di1};
    wire [63:0] m_req_12   = {32'd0, m_min_uh[31:0]}  * {32'd0, abs_di2};

    wire signed [63:0] p21 = $signed({{32{dphi21_nwb[31]}}, dphi21_nwb}) *
                             $signed({{32{di2_ma[31]}}, di2_ma});
    wire signed [63:0] p12 = $signed({{32{dphi12_nwb[31]}}, dphi12_nwb}) *
                             $signed({{32{di1_ma[31]}}, di1_ma});
    wire signed [63:0] d_henry = p21 - p12;

    wire ac_present = (!cfg_bad) && (!in_poison) && (!overcurrent) && (!dc_quiet);
    wire sat_kill   = ac_present && (sign_mismatch || ({32'd0, abs_p11} < kill_floor));
    wire knee_or_asym = eval_valid && ac_present && (!sat_kill) && (
        ({32'd0, abs_p11} < warn_floor) ||
        ({32'd0, abs_p21} < m_req_21) ||
        ({32'd0, abs_p12} < m_req_12) ||
        (d_henry > tau_rec) || (d_henry < -tau_rec)
    );

    wire immediate_fault = ext_kill_in || corrupt || cfg_bad || in_poison || overcurrent || sat_kill;
    wire tick_ok   = (seq_tick > last_tick_q);
    wire l01_auth  = l01_rise && (l01_token == L01_MAGIC) && tick_ok && coil_cooled && (!immediate_fault);
    wire wit_valid = (wit_id != 32'd0) && (cand_id != 32'd0) && (wit_id != cand_id);
    wire [7:0] next_streak = (asym_streak_out == 8'hFF) ? 8'hFF : (asym_streak_out + 8'd1);

    always_ff @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            state_out         <= GATE_HOLD;
            reason_out        <= RSN_BOOT_HOLD;
            kill_latched_out  <= 1'b0;
            trap_latched_out  <= 1'b0;
            boot_verified_out <= 1'b0;
            asym_streak_out   <= 8'd0;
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
                else if (cfg_bad || in_poison)
                    reason_out <= RSN_CFG_OR_POISON;
                else
                    reason_out <= RSN_CORE_SAT_KILL;
            end else if (kill_latched_out || trap_latched_out) begin
                if (l01_auth && !eval_valid) begin
                    kill_latched_out  <= 1'b0;
                    trap_latched_out  <= 1'b0;
                    boot_verified_out <= 1'b0;
                    asym_streak_out   <= 8'd0;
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
            end else if (dc_quiet) begin
                last_tick_q <= seq_tick;
                state_out   <= GATE_HOLD;
                reason_out  <= RSN_QUIET_DC_BLOCK;
            end else if (knee_or_asym) begin
                asym_streak_out <= next_streak;
                last_tick_q     <= seq_tick;
                if (next_streak >= asym_trap_limit) begin
                    trap_latched_out <= 1'b1;
                    state_out        <= GATE_TRAP;
                    reason_out       <= RSN_TAMPER_TRAP;
                end else begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_KNEE_OR_ASYM_H;
                end
            end else begin
                asym_streak_out <= 8'd0;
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
                    reason_out <= RSN_OPEN_COUPLED;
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
