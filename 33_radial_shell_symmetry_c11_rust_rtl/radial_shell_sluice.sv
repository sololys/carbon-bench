/* ============================================================================
 * CARBON 142 — radial_shell_sluice.sv
 * Syntetiserbar IEEE 1800-2012 RTL for Radialt Fasespeil & Skallsymmetri-sluse
 * 0-syklus kombinatorisk kutt ved immediate_fault + trip-free L01-reset.
 * ============================================================================ */

`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

`default_nettype none

module radial_shell_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire        [31:0] l01_token,
    input  wire               eval_valid,
    input  wire        [31:0] seq_tick,
    input  wire signed [63:0] xi,
    input  wire signed [63:0] f_pos_0,
    input  wire signed [63:0] f_pos_1,
    input  wire signed [63:0] f_pos_2,
    input  wire signed [63:0] f_neg_0,
    input  wire signed [63:0] f_neg_1,
    input  wire signed [63:0] f_neg_2,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    input  wire signed [63:0] xi_min,
    input  wire signed [63:0] xi_max,
    input  wire signed [63:0] pi_tol,
    input  wire signed [63:0] f_min_active,
    input  wire        [7:0]  radial_shift_k,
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
    localparam [7:0] RSN_OPEN_VERIFIED  = 8'h01;
    localparam [7:0] RSN_L01_CLEARED    = 8'h02;
    localparam [7:0] RSN_IDLE_HOLD      = 8'h03;
    localparam [7:0] RSN_DEAD_SENSOR    = 8'h04;
    localparam [7:0] RSN_BOOT_CAL_OK    = 8'h05;
    localparam [7:0] RSN_NO_WITNESS     = 8'h06;
    localparam [7:0] RSN_ASYM_HOLD      = 8'h07;
    localparam [7:0] RSN_ASYM_TRAP      = 8'h08;
    localparam [7:0] RSN_TICK_REPLAY    = 8'h09;
    localparam [7:0] RSN_TRAP_LATCHED   = 8'h0A;
    localparam [7:0] RSN_KILL_LATCHED   = 8'h0B;
    localparam [7:0] RSN_EXT_OR_CORRUPT = 8'h0C;
    localparam [7:0] RSN_CFG_OR_POISON  = 8'h0D;
    localparam [7:0] RSN_FLOOR_OR_SCALE = 8'h0E;

    localparam [31:0] L01_MAGIC = 32'h5241_4435;
    localparam signed [63:0] POISON_MIN = 64'sh8000_0000_0000_0000;
    localparam [63:0] MAX_I64_U = 64'h7FFF_FFFF_FFFF_FFFF;

    (* keep = "true" *) reg l01_s1_q;
    (* keep = "true" *) reg l01_s2_q;
    reg l01_prev_q;
    reg [31:0] last_tick_q;

    wire l01_rise = l01_s2_q && (!l01_prev_q);

    wire state_valid = (state_out == GATE_KILL) || (state_out == GATE_HOLD) ||
                       (state_out == GATE_TRAP) || (state_out == GATE_OPEN);
    wire corrupt_state = !state_valid;

    wire cfg_poison = (xi_min == POISON_MIN) || (xi_max == POISON_MIN) ||
                      (pi_tol == POISON_MIN) || (f_min_active == POISON_MIN);
    wire cfg_bad = cfg_poison || (xi_min <= 64'sd0) || (xi_max < xi_min) ||
                   (pi_tol < 64'sd0) || (f_min_active <= 64'sd0) ||
                   (pi_tol >= f_min_active) || (radial_shift_k > 8'd31) ||
                   (asym_trap_limit == 8'd0);

    wire poison_hit = (xi == POISON_MIN) ||
                      (f_pos_0 == POISON_MIN) || (f_neg_0 == POISON_MIN) ||
                      (f_pos_1 == POISON_MIN) || (f_neg_1 == POISON_MIN) ||
                      (f_pos_2 == POISON_MIN) || (f_neg_2 == POISON_MIN);

    wire [5:0] shift_bits = (radial_shift_k <= 8'd31) ? {radial_shift_k[4:0], 1'b0} : 6'd0;
    wire [63:0] scale_cap = MAX_I64_U >> shift_bits;

    wire [63:0] mag_p0 = f_pos_0[63] ? (64'd0 - f_pos_0) : f_pos_0;
    wire [63:0] mag_p1 = f_pos_1[63] ? (64'd0 - f_pos_1) : f_pos_1;
    wire [63:0] mag_p2 = f_pos_2[63] ? (64'd0 - f_pos_2) : f_pos_2;
    wire [63:0] mag_n0 = f_neg_0[63] ? (64'd0 - f_neg_0) : f_neg_0;
    wire [63:0] mag_n1 = f_neg_1[63] ? (64'd0 - f_neg_1) : f_neg_1;
    wire [63:0] mag_n2 = f_neg_2[63] ? (64'd0 - f_neg_2) : f_neg_2;

    wire scale_ovf = (!cfg_bad && !poison_hit) &&
                     ((mag_p0 > scale_cap) || (mag_p1 > scale_cap) || (mag_p2 > scale_cap));

    wire signed [63:0] fp0_s = scale_ovf ? 64'sd0 : $signed(f_pos_0 << shift_bits);
    wire signed [63:0] fp1_s = scale_ovf ? 64'sd0 : $signed(f_pos_1 << shift_bits);
    wire signed [63:0] fp2_s = scale_ovf ? 64'sd0 : $signed(f_pos_2 << shift_bits);

    wire [63:0] mag_ps0 = scale_ovf ? 64'd0 : (mag_p0 << shift_bits);
    wire [63:0] mag_ps1 = scale_ovf ? 64'd0 : (mag_p1 << shift_bits);
    wire [63:0] mag_ps2 = scale_ovf ? 64'd0 : (mag_p2 << shift_bits);

    wire [63:0] max_0  = (mag_ps0 > mag_n0) ? mag_ps0 : mag_n0;
    wire [63:0] max_1  = (mag_ps1 > mag_n1) ? mag_ps1 : mag_n1;
    wire [63:0] max_2  = (mag_ps2 > mag_n2) ? mag_ps2 : mag_n2;
    wire [63:0] max_01 = (max_0 > max_1) ? max_0 : max_1;
    wire [63:0] max_mag = (max_01 > max_2) ? max_01 : max_2;

    wire floor_fail = (!cfg_bad && !poison_hit) &&
                      ((xi < xi_min) || (xi > xi_max) || scale_ovf);
    wire immediate_fault = ext_kill_in || corrupt_state || cfg_bad || poison_hit || floor_fail;

    wire signed [64:0] pi_0    = $signed({fp0_s[63], fp0_s}) + $signed({f_neg_0[63], f_neg_0});
    wire signed [64:0] pi_1    = $signed({fp1_s[63], fp1_s}) + $signed({f_neg_1[63], f_neg_1});
    wire signed [64:0] pi_2    = $signed({fp2_s[63], fp2_s}) + $signed({f_neg_2[63], f_neg_2});
    wire signed [64:0] tol_ext = $signed({pi_tol[63], pi_tol});

    wire sym_fail = eval_valid && (!immediate_fault) && (
        (pi_0 > tol_ext) || (pi_0 < -tol_ext) ||
        (pi_1 > tol_ext) || (pi_1 < -tol_ext) ||
        (pi_2 > tol_ext) || (pi_2 < -tol_ext)
    );

    wire tick_ok   = (seq_tick > last_tick_q);
    wire l01_auth  = l01_rise && (l01_token == L01_MAGIC) && tick_ok && (!immediate_fault);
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
                if (ext_kill_in || corrupt_state)
                    reason_out <= RSN_EXT_OR_CORRUPT;
                else if (cfg_bad || poison_hit)
                    reason_out <= RSN_CFG_OR_POISON;
                else
                    reason_out <= RSN_FLOOR_OR_SCALE;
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
            end else if (sym_fail) begin
                asym_streak_out <= next_streak;
                last_tick_q     <= seq_tick;
                if (next_streak >= asym_trap_limit) begin
                    trap_latched_out <= 1'b1;
                    state_out        <= GATE_TRAP;
                    reason_out       <= RSN_ASYM_TRAP;
                end else begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_ASYM_HOLD;
                end
            end else if (max_mag < f_min_active[63:0]) begin
                last_tick_q <= seq_tick;
                state_out   <= GATE_HOLD;
                reason_out  <= RSN_DEAD_SENSOR;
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
                    reason_out <= RSN_OPEN_VERIFIED;
                    if (commit_count_out != 16'hFFFF)
                        commit_count_out <= commit_count_out + 16'd1;
                end
            end
        end
    end

    // 0-syklus kombinatorisk kutt pa samtlige utganger straks immediate_fault gar hoy
    wire is_kill_comb     = immediate_fault || kill_latched_out || (state_out == GATE_KILL);
    assign actuate_5v     = (state_out == GATE_OPEN) && (!is_kill_comb) && state_valid;
    assign voltage_mv_out = actuate_5v ? 16'd5000 : 16'd0;

endmodule

`default_nettype wire
