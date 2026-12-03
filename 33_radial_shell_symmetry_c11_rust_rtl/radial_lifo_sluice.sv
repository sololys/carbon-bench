/* ============================================================================
 * CARBON 142 — radial_lifo_sluice.sv
 * Syntetiserbar IEEE 1800-2012 1-kanals Palindromisk LIFO + 4-slags klokke-sluse
 * 0-syklus kombinatorisk kutt ved immediate_fault + partallsnodesjekk (0, 2).
 * ============================================================================ */

`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

`default_nettype none

module radial_lifo_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire        [31:0] l01_token,
    input  wire        [1:0]  op_mode,
    input  wire        [1:0]  phase_tag_in,
    input  wire        [31:0] seq_tick,
    input  wire signed [63:0] theta_sample,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    input  wire signed [63:0] c0_bound,
    input  wire signed [63:0] pi_tol,
    input  wire signed [63:0] f_min_peak,
    output reg         [7:0]  state_out,
    output reg         [7:0]  reason_out,
    output wire               actuate_5v,
    output wire        [15:0] voltage_mv_out,
    output reg         [7:0]  sp_out,
    output reg                kill_latched_out,
    output reg                trap_latched_out,
    output reg         [15:0] commit_count_out
);
    localparam [7:0] MAX_SHELLS = 8'd24;

    localparam [1:0] OP_IDLE    = 2'd0;
    localparam [1:0] OP_PUSH_IN = 2'd1;
    localparam [1:0] OP_HINGE   = 2'd2;
    localparam [1:0] OP_POP_OUT = 2'd3;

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
    localparam [7:0] RSN_ASYM_TRAP      = 8'h08;
    localparam [7:0] RSN_TICK_REPLAY    = 8'h09;
    localparam [7:0] RSN_TRAP_LATCHED   = 8'h0A;
    localparam [7:0] RSN_KILL_LATCHED   = 8'h0B;
    localparam [7:0] RSN_EXT_OR_CORRUPT = 8'h0C;
    localparam [7:0] RSN_CFG_OR_POISON  = 8'h0D;
    localparam [7:0] RSN_FLOOR_OR_SCALE = 8'h0E;

    localparam [31:0] L01_MAGIC = 32'h5241_4435;
    localparam signed [63:0] POISON_MIN = 64'sh8000_0000_0000_0000;

    reg signed [63:0] stack_mem [0:23];
    reg        [7:0]  hinge_depth_q;
    reg               hinge_locked_q;
    reg               peak_seen_q;
    reg        [1:0]  phase_expect_q;
    reg               boot_verified_q;
    reg        [31:0] last_tick_q;
    (* keep = "true" *) reg l01_s1_q;
    (* keep = "true" *) reg l01_s2_q;
    reg l01_prev_q;

    wire l01_rise = l01_s2_q && (!l01_prev_q);
    wire active_op = (op_mode != OP_IDLE);
    wire state_valid = (state_out == GATE_KILL) || (state_out == GATE_HOLD) ||
                       (state_out == GATE_TRAP) || (state_out == GATE_OPEN);
    wire corrupt = !state_valid;

    wire cfg_poison = (c0_bound == POISON_MIN) || (pi_tol == POISON_MIN) || (f_min_peak == POISON_MIN);
    wire cfg_bad = cfg_poison || (c0_bound <= 64'sd0) || (pi_tol < 64'sd0) ||
                   (f_min_peak <= 64'sd0) || (pi_tol >= f_min_peak);
    wire poison = (theta_sample == POISON_MIN);

    wire [63:0] sample_mag = poison ? 64'd0 : (theta_sample[63] ? (64'd0 - theta_sample) : theta_sample);
    wire bound_exceed = (!cfg_bad) && (!poison) && (sample_mag > c0_bound[63:0]);
    wire stack_ovf = (op_mode == OP_PUSH_IN) && (sp_out >= MAX_SHELLS);

    wire [7:0] j_shell = ((hinge_depth_q >= sp_out) && (sp_out != 8'd0))
                         ? ((hinge_depth_q - sp_out) + 8'd1)
                         : 8'd1;
    wire [5:0] shift_s = {j_shell[4:0], 1'b0};

    wire signed [63:0] sh_cand  = $signed(theta_sample << shift_s);
    wire signed [63:0] sh_round = sh_cand >>> shift_s;
    wire [63:0] sh_mag = (sh_cand == POISON_MIN) ? 64'hFFFF_FFFF_FFFF_FFFF
                         : (sh_cand[63] ? (64'd0 - sh_cand) : sh_cand);
    wire shift_ok = (!poison) && (j_shell != 8'd0) && (j_shell <= 8'd31) &&
                    (sh_cand != POISON_MIN) && (sh_round == theta_sample) &&
                    (sh_mag <= c0_bound[63:0]);

    wire pop_active = (op_mode == OP_POP_OUT) && hinge_locked_q && (sp_out != 8'd0) && (!poison) && (!cfg_bad);
    wire pop_shift_ovf = pop_active && (!shift_ok);

    wire immediate_fault = ext_kill_in || corrupt || cfg_bad || poison ||
                           bound_exceed || stack_ovf || pop_shift_ovf;
    wire tick_ok   = (seq_tick > last_tick_q);
    wire l01_auth  = l01_rise && (l01_token == L01_MAGIC) && tick_ok && (!immediate_fault);
    wire wit_valid = (wit_id != 32'd0) && (cand_id != 32'd0) && (wit_id != cand_id);
    wire even_node_bad = (!phase_tag_in[0]) && (sample_mag > pi_tol[63:0]);

    wire [4:0] top_idx = (sp_out != 8'd0) ? (sp_out[4:0] - 5'd1) : 5'd0;
    wire signed [63:0] theta_inn = stack_mem[top_idx];
    wire signed [64:0] pi_pop  = $signed({sh_cand[63], sh_cand}) + $signed({theta_inn[63], theta_inn});
    wire signed [64:0] tol_ext = $signed({pi_tol[63], pi_tol});
    wire pop_sym_ok = (pi_pop <= tol_ext) && (pi_pop >= -tol_ext);

    integer idx;
    always_ff @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            for (idx = 0; idx < 24; idx = idx + 1)
                stack_mem[idx] <= 64'sd0;
            sp_out           <= 8'd0;
            hinge_depth_q    <= 8'd0;
            hinge_locked_q   <= 1'b0;
            peak_seen_q      <= 1'b0;
            phase_expect_q   <= 2'd0;
            boot_verified_q  <= 1'b0;
            state_out        <= GATE_HOLD;
            reason_out       <= RSN_BOOT_HOLD;
            kill_latched_out <= 1'b0;
            trap_latched_out <= 1'b0;
            commit_count_out <= 16'd0;
            last_tick_q      <= 32'd0;
            l01_s1_q         <= 1'b0;
            l01_s2_q         <= 1'b0;
            l01_prev_q       <= 1'b0;
        end else begin
            l01_s1_q   <= l01_key_raw;
            l01_s2_q   <= l01_s1_q;
            l01_prev_q <= l01_s2_q;

            if (immediate_fault) begin
                kill_latched_out <= 1'b1;
                state_out        <= GATE_KILL;
                if (ext_kill_in || corrupt)
                    reason_out <= RSN_EXT_OR_CORRUPT;
                else if (cfg_bad || poison)
                    reason_out <= RSN_CFG_OR_POISON;
                else
                    reason_out <= RSN_FLOOR_OR_SCALE;
            end else if (kill_latched_out || trap_latched_out) begin
                if (l01_auth && !active_op) begin
                    kill_latched_out <= 1'b0;
                    trap_latched_out <= 1'b0;
                    boot_verified_q  <= 1'b0;
                    sp_out           <= 8'd0;
                    hinge_depth_q    <= 8'd0;
                    hinge_locked_q   <= 1'b0;
                    peak_seen_q      <= 1'b0;
                    phase_expect_q   <= 2'd0;
                    last_tick_q      <= seq_tick;
                    state_out        <= GATE_HOLD;
                    reason_out       <= RSN_L01_CLEARED;
                end else begin
                    state_out  <= kill_latched_out ? GATE_KILL : GATE_TRAP;
                    reason_out <= kill_latched_out ? RSN_KILL_LATCHED : RSN_TRAP_LATCHED;
                end
            end else if (!active_op) begin
                if ((sp_out != 8'd0) || hinge_locked_q) begin
                    sp_out           <= 8'd0;
                    hinge_depth_q    <= 8'd0;
                    hinge_locked_q   <= 1'b0;
                    peak_seen_q      <= 1'b0;
                    phase_expect_q   <= 2'd0;
                    trap_latched_out <= 1'b1;
                    state_out        <= GATE_TRAP;
                    reason_out       <= RSN_ASYM_TRAP;
                end else begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_IDLE_HOLD;
                end
            end else if (!tick_ok || (phase_tag_in != phase_expect_q)) begin
                trap_latched_out <= 1'b1;
                state_out        <= GATE_TRAP;
                reason_out       <= RSN_TICK_REPLAY;
            end else if (op_mode == OP_PUSH_IN) begin
                if (hinge_locked_q || even_node_bad) begin
                    trap_latched_out <= 1'b1;
                    state_out        <= GATE_TRAP;
                    reason_out       <= RSN_ASYM_TRAP;
                end else begin
                    stack_mem[sp_out[4:0]] <= theta_sample;
                    sp_out                 <= sp_out + 8'd1;
                    phase_expect_q         <= phase_expect_q + 2'd1;
                    last_tick_q            <= seq_tick;
                    if (sample_mag >= f_min_peak[63:0])
                        peak_seen_q <= 1'b1;
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_IDLE_HOLD;
                end
            end else if (op_mode == OP_HINGE) begin
                if ((sp_out == 8'd0) || hinge_locked_q || (sample_mag > pi_tol[63:0])) begin
                    trap_latched_out <= 1'b1;
                    state_out        <= GATE_TRAP;
                    reason_out       <= RSN_ASYM_TRAP;
                end else begin
                    hinge_locked_q <= 1'b1;
                    hinge_depth_q  <= sp_out;
                    phase_expect_q <= phase_expect_q + 2'd1;
                    last_tick_q    <= seq_tick;
                    state_out      <= GATE_HOLD;
                    reason_out     <= RSN_IDLE_HOLD;
                end
            end else if (!hinge_locked_q || (sp_out == 8'd0) || !pop_sym_ok) begin
                if (hinge_locked_q && (sp_out != 8'd0)) begin
                    sp_out         <= {3'd0, top_idx};
                    phase_expect_q <= phase_expect_q + 2'd1;
                    last_tick_q    <= seq_tick;
                end
                trap_latched_out <= 1'b1;
                state_out        <= GATE_TRAP;
                reason_out       <= RSN_ASYM_TRAP;
            end else if (top_idx != 5'd0) begin
                sp_out         <= {3'd0, top_idx};
                phase_expect_q <= phase_expect_q + 2'd1;
                last_tick_q    <= seq_tick;
                state_out      <= GATE_HOLD;
                reason_out     <= RSN_IDLE_HOLD;
            end else begin
                sp_out         <= 8'd0;
                hinge_locked_q <= 1'b0;
                hinge_depth_q  <= 8'd0;
                peak_seen_q    <= 1'b0;
                phase_expect_q <= 2'd0;
                last_tick_q    <= seq_tick;
                if (!peak_seen_q) begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_DEAD_SENSOR;
                end else if (!boot_verified_q) begin
                    boot_verified_q <= 1'b1;
                    state_out       <= GATE_HOLD;
                    reason_out      <= RSN_BOOT_CAL_OK;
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

    wire is_kill_comb     = immediate_fault || kill_latched_out || (state_out == GATE_KILL);
    assign actuate_5v     = (state_out == GATE_OPEN) && (!is_kill_comb) && state_valid;
    assign voltage_mv_out = actuate_5v ? 16'd5000 : 16'd0;

endmodule

`default_nettype wire
