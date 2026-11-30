`timescale 1ns / 1ps

module punkt_og_bane_sluice (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               logic_rst_n,
    input  wire               step_en,

    input  wire        [1:0]  op_mode,
    input  wire       [15:0]  tick_in,
    input  wire signed [15:0] x0,
    input  wire signed [15:0] x1,
    input  wire signed [15:0] x2,
    input  wire signed [15:0] x3,
    input  wire       [15:0]  box_limit,
    input  wire       [15:0]  q_cool_max,
    input  wire        [1:0]  t0_shift,
    input  wire        [2:0]  delta_axes_3b,
    input  wire        [2:0]  stiefel_mask_3b,
    input  wire signed [15:0] wave_omega,
    input  wire signed [15:0] wave_k,
    input  wire signed [15:0] force_n,
    input  wire       [15:0]  paid_diss,
    input  wire        [1:0]  tau_shift,
    input  wire        [7:0]  pruned_mask,
    input  wire       [15:0]  paid_heat_krj,
    input  wire       [15:0]  w_ext_id,
    input  wire               wal_fsync_ack,
    input  wire               hazard_in,
    input  wire               req_raw_readout,
    input  wire               claim_zero_work,
    input  wire               claim_work_at_rest,
    input  wire               req_d2_undo,
    input  wire        [7:0]  ky2_upper_leak,
    input  wire       [31:0]  l01_token,

    output wire        [7:0]  gate_state_out,
    output wire               actuate_5v_out,
    output wire signed [15:0] anchor_x_out,
    output wire       [15:0]  seal_cnt_out,
    output wire               cand_armed_out,
    output wire               kill_latched_out,
    output wire       [15:0]  epoch_out,
    output wire       [15:0]  last_tick_out,
    output wire       [31:0]  wal_tag_out
);
    localparam [7:0]  GATE_KILL = 8'h00;
    localparam [7:0]  GATE_HOLD = 8'h3C;
    localparam [7:0]  GATE_OPEN = 8'hA5;

    localparam [1:0]  OP_ARM_CANDIDATE = 2'd0;
    localparam [1:0]  OP_FRISCH_PULSE  = 2'd1;
    localparam [1:0]  OP_L01_RECOVER   = 2'd2;

    localparam [15:0] SEAL_CYCLES      = 16'd400;
    localparam [31:0] L01_MAGIC        = 32'h5249534F;
    localparam [31:0] WAL_GENESIS      = 32'h811C9DC5;

    function automatic [15:0] abs_i16(input signed [15:0] v);
        begin
            abs_i16 = v[15] ? (16'd0 - v) : v;
        end
    endfunction

    function automatic [15:0] abs_diff_i16(input signed [15:0] a, input signed [15:0] b);
        reg [15:0] ab;
        reg [15:0] ba;
        begin
            ab = a - b;
            ba = b - a;
            abs_diff_i16 = (a < b) ? ba : ab;
        end
    endfunction

    /* Zero-DSP exact 12-bit integer square root: floor(sqrt(x)) in 0..63 via 6-step abacus */
    function automatic [5:0] isqrt12(input [11:0] x);
        reg [11:0] rem;
        reg [5:0]  root;
        reg [11:0] term;
        begin
            rem  = x;
            root = 6'd0;

            if (rem >= 12'd1024) begin rem = rem - 12'd1024; root[5] = 1'b1; end
            term = {1'b0, root[5], 10'd0} | 12'd256;
            if (rem >= term)     begin rem = rem - term;     root[4] = 1'b1; end
            term = {1'b0, root[5:4], 9'd0} | 12'd64;
            if (rem >= term)     begin rem = rem - term;     root[3] = 1'b1; end
            term = {1'b0, root[5:3], 8'd0} | 12'd16;
            if (rem >= term)     begin rem = rem - term;     root[2] = 1'b1; end
            term = {1'b0, root[5:2], 7'd0} | 12'd4;
            if (rem >= term)     begin rem = rem - term;     root[1] = 1'b1; end
            term = {1'b0, root[5:1], 6'd0} | 12'd1;
            if (rem >= term)     begin rem = rem - term;     root[0] = 1'b1; end

            isqrt12 = root;
        end
    endfunction

    function automatic [31:0] wal_mix(
        input [31:0] prev_tag,
        input [15:0] tick,
        input [15:0] x_u16,
        input [15:0] ep,
        input [7:0]  verdict
    );
        reg [31:0] m;
        reg [31:0] r;
        reg [31:0] a;
        begin
            m = prev_tag ^ {tick, x_u16};
            r = {m[24:0], m[31:25]};
            a = r + 32'h9E3779B9;
            wal_mix = a ^ {8'd0, ep, verdict};
        end
    endfunction

    logic       [15:0] last_tick_q    = 16'd0;
    logic signed [15:0] anchor_x_q    = 16'sd0;
    logic signed [15:0] cand_x_q      = 16'sd0;
    logic       [15:0] seal_cnt_q     = 16'd0;
    logic              cand_armed_q   = 1'b0;
    logic              open_latched_q = 1'b0;
    logic              kill_latched_q = 1'b0;
    logic       [15:0] epoch_q        = 16'd0;
    logic       [31:0] wal_tag_q      = WAL_GENESIS;

    /* Short-carry 6-bit path length & exact 12-bit quadratic checks */
    wire [15:0] d1 = abs_diff_i16(x1, x0);
    wire [15:0] d2 = abs_diff_i16(x2, x1);
    wire [15:0] d3 = abs_diff_i16(x3, x2);

    wire d1_ok6 = !(|d1[15:6]);
    wire d2_ok6 = !(|d2[15:6]);
    wire d3_ok6 = !(|d3[15:6]);

    wire [7:0] csa_s8  = {2'd0, d1[5:0]} ^ {2'd0, d2[5:0]} ^ {2'd0, d3[5:0]};
    wire [7:0] csa_c8  = (({2'd0, d1[5:0]} & {2'd0, d2[5:0]}) |
                          ({2'd0, d2[5:0]} & {2'd0, d3[5:0]}) |
                          ({2'd0, d1[5:0]} & {2'd0, d3[5:0]})) << 1;
    wire [7:0] l_path8 = csa_s8 + csa_c8;
    wire       l_ok6   = d1_ok6 && d2_ok6 && d3_ok6 && (!(|l_path8[7:6]));

    wire tick_ok      = (tick_in > last_tick_q);
    wire anchor_match = (x0 == anchor_x_q);
    wire box_ok       = (box_limit > 16'd0) && (box_limit <= 16'd1024) &&
                        (abs_i16(x0) <= box_limit) &&
                        (abs_i16(x1) <= box_limit) &&
                        (abs_i16(x2) <= box_limit) &&
                        (abs_i16(x3) <= box_limit);

    wire [15:0] q_cool_eff   = q_cool_max >> t0_shift;
    wire [5:0]  max_d_slew   = (|q_cool_eff[15:12]) ? 6'd63 : isqrt12(q_cool_eff[11:0]);
    wire slew_ok             = d1_ok6 && d2_ok6 && d3_ok6 &&
                               (d1[5:0] <= max_d_slew) &&
                               (d2[5:0] <= max_d_slew) &&
                               (d3[5:0] <= max_d_slew);

    wire [2:0] stiefel_unreach = delta_axes_3b & (~stiefel_mask_3b);
    wire       stiefel_ok      = (stiefel_unreach == 3'd0);

    wire wave_active = (wave_omega != 16'sd0) || (wave_k != 16'sd0);
    wire wave_ok     = (!wave_active) || ((!wave_omega[15]) && (wave_omega != 16'sd0) && (wave_omega == wave_k));

    wire force_ok         = (!force_n[15]);
    wire has_motion       = (x1 != x0) || (x2 != x1) || (x3 != x2);
    wire zero_work_breach = has_motion && claim_zero_work;
    wire rest_work_breach = (!has_motion) && claim_work_at_rest;

    wire [18:0] paid_diss_sh = ({3'd0, paid_diss} << tau_shift);
    wire [5:0]  max_l_diss   = (|paid_diss_sh[18:12]) ? 6'd63 : isqrt12(paid_diss_sh[11:0]);
    wire        diss_ok      = (!has_motion) || (l_ok6 && (l_path8[5:0] <= max_l_diss));

    wire [3:0] pop8 = {3'd0, pruned_mask[0]} + {3'd0, pruned_mask[1]} +
                      {3'd0, pruned_mask[2]} + {3'd0, pruned_mask[3]} +
                      {3'd0, pruned_mask[4]} + {3'd0, pruned_mask[5]} +
                      {3'd0, pruned_mask[6]} + {3'd0, pruned_mask[7]};
    wire [15:0] req_heat = ({12'd0, pop8} << 11) + ({12'd0, pop8} << 9) +
                           ({12'd0, pop8} << 8)  + ({12'd0, pop8} << 5) +
                           ({12'd0, pop8} << 2)  + ({12'd0, pop8} << 1);
    wire landauer_ok = (paid_heat_krj >= req_heat);

    wire hard_fault = (!tick_ok) || (!anchor_match) || (!box_ok) || (!slew_ok) ||
                      (!stiefel_ok) || (!wave_ok) || (!force_ok) ||
                      zero_work_breach || rest_work_breach || (!diss_ok) ||
                      hazard_in || req_raw_readout || req_d2_undo || (ky2_upper_leak != 8'd0);

    wire pulse_fault = hazard_in || req_raw_readout || claim_zero_work || claim_work_at_rest || req_d2_undo || (ky2_upper_leak != 8'd0);
    wire clean_l01   = tick_ok && (l01_token == L01_MAGIC) && (!pulse_fault);
    wire [15:0] next_cnt = (seal_cnt_q < SEAL_CYCLES) ? (seal_cnt_q + 16'd1) : SEAL_CYCLES;
    wire [15:0] next_epoch = (epoch_q < 16'hFFFF) ? (epoch_q + 16'd1) : 16'hFFFF;

    /* Precompute next-state data MUXes so ONLY step_en drives FF clock-enable (eliminates $glb_ce routing) */
    wire [31:0] wal_hold_anchor = wal_mix(wal_tag_q, tick_in, anchor_x_q, epoch_q, GATE_HOLD);
    wire [31:0] wal_kill_anchor = wal_mix(wal_tag_q, tick_in, anchor_x_q, epoch_q, GATE_KILL);
    wire [31:0] wal_open_cand   = wal_mix(wal_tag_q, tick_in, cand_x_q, next_epoch, GATE_OPEN);

    logic       [15:0] last_tick_d;
    logic signed [15:0] anchor_x_d;
    logic signed [15:0] cand_x_d;
    logic       [15:0] seal_cnt_d;
    logic              cand_armed_d;
    logic              open_latched_d;
    logic              kill_latched_d;
    logic       [15:0] epoch_d;
    logic       [31:0] wal_tag_d;

    always_comb begin
        last_tick_d    = last_tick_q;
        anchor_x_d     = anchor_x_q;
        cand_x_d       = cand_x_q;
        seal_cnt_d     = seal_cnt_q;
        cand_armed_d   = cand_armed_q;
        open_latched_d = open_latched_q;
        kill_latched_d = kill_latched_q;
        epoch_d        = epoch_q;
        wal_tag_d      = wal_tag_q;

        if (op_mode == OP_L01_RECOVER) begin
            cand_armed_d   = 1'b0;
            open_latched_d = 1'b0;
            seal_cnt_d     = 16'd0;
            if (clean_l01) begin
                kill_latched_d = 1'b0;
                last_tick_d    = tick_in;
                wal_tag_d      = wal_hold_anchor;
            end else begin
                kill_latched_d = 1'b1;
                wal_tag_d      = wal_kill_anchor;
            end
        end else if (kill_latched_q) begin
            cand_armed_d   = 1'b0;
            open_latched_d = 1'b0;
            seal_cnt_d     = 16'd0;
        end else if (op_mode == OP_FRISCH_PULSE) begin
            if (pulse_fault) begin
                kill_latched_d = 1'b1;
                cand_armed_d   = 1'b0;
                open_latched_d = 1'b0;
                seal_cnt_d     = 16'd0;
                wal_tag_d      = wal_kill_anchor;
            end else begin
                if (tick_ok) begin
                    last_tick_d = tick_in;
                end
                if (cand_armed_q) begin
                seal_cnt_d = next_cnt;
                if ((next_cnt >= SEAL_CYCLES) && wal_fsync_ack) begin
                    wal_tag_d      = wal_open_cand;
                    anchor_x_d     = cand_x_q;
                    epoch_d        = next_epoch;
                    cand_armed_d   = 1'b0;
                    open_latched_d = 1'b1;
                end else begin
                    open_latched_d = 1'b0;
                end
                end
            end
        end else begin
            if (hard_fault) begin
                kill_latched_d = 1'b1;
                cand_armed_d   = 1'b0;
                open_latched_d = 1'b0;
                seal_cnt_d     = 16'd0;
                wal_tag_d      = wal_kill_anchor;
            end else begin
                last_tick_d    = tick_in;
                open_latched_d = 1'b0;
                if ((!has_motion) || (!landauer_ok) || (w_ext_id == 16'd0) || (epoch_q == 16'hFFFF)) begin
                    cand_armed_d = 1'b0;
                    seal_cnt_d   = 16'd0;
                end else begin
                    cand_x_d     = x3;
                    cand_armed_d = 1'b1;
                    seal_cnt_d   = 16'd1;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            last_tick_q    <= 16'd0;
            anchor_x_q     <= 16'sd0;
            cand_x_q       <= 16'sd0;
            seal_cnt_q     <= 16'd0;
            cand_armed_q   <= 1'b0;
            open_latched_q <= 1'b0;
            kill_latched_q <= 1'b0;
            epoch_q        <= 16'd0;
            wal_tag_q      <= WAL_GENESIS;
        end else if (!logic_rst_n) begin
            cand_x_q       <= 16'sd0;
            seal_cnt_q     <= 16'd0;
            cand_armed_q   <= 1'b0;
            open_latched_q <= 1'b0;
        end else if (step_en) begin
            last_tick_q    <= last_tick_d;
            anchor_x_q     <= anchor_x_d;
            cand_x_q       <= cand_x_d;
            seal_cnt_q     <= seal_cnt_d;
            cand_armed_q   <= cand_armed_d;
            open_latched_q <= open_latched_d;
            kill_latched_q <= kill_latched_d;
            epoch_q        <= epoch_d;
            wal_tag_q      <= wal_tag_d;
        end
    end

    assign gate_state_out   = kill_latched_q ? GATE_KILL : (open_latched_q ? GATE_OPEN : GATE_HOLD);
    assign actuate_5v_out   = (!kill_latched_q) && open_latched_q;
    assign anchor_x_out     = anchor_x_q;
    assign seal_cnt_out     = seal_cnt_q;
    assign cand_armed_out   = cand_armed_q;
    assign kill_latched_out = kill_latched_q;
    assign epoch_out        = epoch_q;
    assign last_tick_out    = last_tick_q;
    assign wal_tag_out      = wal_tag_q;
endmodule
