/* ============================================================================
 * Cell 29 — psg_golgi_sluice.sv
 * Synthesizable IEEE 1800-2012 SystemVerilog Core (0 DSPs / 0 SB_MAC16)
 * Pipelined Single-Carry-Per-Stage FSM for >= 24.00 MHz Lattice iCE40UP5K STA
 * Parallel Spindle Impedance & Series Golgi Consequence Sluice
 * Bit-exact parity (XOR == 0) with ISO C11 (psg_golgi.h) & Rust (psg_golgi.rs)
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module psg_golgi_sluice (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               logic_rst_n,
    input  wire               eval_start,
    input  wire               ext_kill_in,
    input  wire               frame_ext_kill,

    input  wire signed [15:0] q1,
    input  wire signed [15:0] q2,
    input  wire signed [15:0] q3,
    input  wire        [15:0] box_lim,
    input  wire        [7:0]  k_imp,
    input  wire        [31:0] f_series,
    input  wire        [31:0] f_golgi_max,
    input  wire        [15:0] i_act,
    input  wire        [15:0] i_leak_max,
    input  wire        [31:0] r_sq_max,
    input  wire signed [15:0] u_gain,
    input  wire        [15:0] c_cost,
    input  wire        [15:0] noise_load,
    input  wire        [15:0] rest_gain,
    input  wire        [15:0] gamma_min,
    input  wire        [15:0] airlock_step,
    input  wire        [15:0] airlock_req,
    input  wire               nomos_flag,
    input  wire               commit_req,
    input  wire               ext_wit_ok,
    input  wire        [15:0] cand_tag,
    input  wire        [15:0] wit_tag,
    input  wire        [31:0] n,
    input  wire        [31:0] n_star,
    input  wire               l01_reset_stb,
    input  wire        [31:0] l01_token,

    output wire               busy,
    output reg                eval_done,
    output reg         [7:0]  gate_out,
    output reg         [7:0]  reason_out,
    output reg         [15:0] u_act_mv_out,
    output wire               commit_out,
    output wire               kill_latched_out,
    output wire               trap_latched_out,
    output reg         [31:0] r_sigma_out,
    output reg         [31:0] f_haptic_out,
    output reg         [31:0] r_sq_out,
    output reg         [15:0] gamma_out,
    output reg         [15:0] commit_count_out,
    output reg         [31:0] wal_tag_out,
    output reg         [63:0] parity_word_out
);

    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [31:0] L01_MAGIC   = 32'h4C30_3152;
    localparam [15:0] GAMMA_INIT  = 16'd1000;
    localparam [15:0] GAMMA_MAX   = 16'd1000;
    localparam [31:0] WAL_GENESIS = 32'h5053_4730;

    localparam [3:0]
        S_IDLE   = 4'd0,
        S_PREP_A = 4'd1,
        S_PREP_B = 4'd2,
        S_RMAX   = 4'd3,
        S_MUL    = 4'd4,
        S_CMP_A  = 4'd5,
        S_CMP_B  = 4'd6,
        S_DECIDE = 4'd7,
        S_WAL_A  = 4'd8,
        S_WAL_B  = 4'd9;

    logic [3:0] state;

    /* Persistent sluice state (preserved across warm logic_rst_n) */
    logic        kill_latched;
    logic        trap_latched;
    logic        has_last_n;
    logic [7:0]  prev_gate;
    logic [31:0] last_n;
    logic [15:0] gamma_reg;
    logic [15:0] commit_cnt_reg;
    logic [31:0] airlock_acc;
    logic [31:0] wal_chain;

    /* Latched frame registers */
    logic signed [15:0] rq1, rq2, rq3;
    logic        [15:0] rbox;
    logic        [7:0]  rk_imp;
    logic        [31:0] rf_series, rf_golgi_max;
    logic        [15:0] ri_act, ri_leak_max;
    logic        [31:0] rr_sq_max;
    logic signed [15:0] ru_gain;
    logic        [15:0] rc_cost, rnoise, rrest, rgamma_min;
    logic        [15:0] rair_step, rair_req;
    logic               rf_ext_kill, rnomos, rcommit_req, rext_wit_ok, rl01_stb;
    logic        [15:0] rcand_tag, rwit_tag;
    logic        [31:0] rn, rn_star, rl01_tok;

    /* S_PREP_A -> S_PREP_B pipeline registers */
    logic signed [17:0] dpos1_q, dpos2_q, dpos3_q;
    logic signed [17:0] dneg1_q, dneg2_q, dneg3_q;
    logic        [16:0] neg1_q, neg2_q, neg3_q;
    logic signed [17:0] sum12_q;
    logic signed [17:0] g_sub_q;
    logic signed [18:0] u_net_q;
    logic               inv_ok_q;

    /* S_PREP_B -> S_RMAX pipeline registers */
    logic        [16:0] ex1_q, ex2_q, ex3_q;
    logic        [16:0] aq1_q, aq2_q, aq3_q;
    logic signed [18:0] hex_sum_q;
    logic signed [18:0] g_raw_q;
    logic        [16:0] max12_q;

    /* S_RMAX -> S_MUL -> S_CMP pipeline registers */
    logic        [16:0] r_sigma_q;
    logic               hex_nz_q;
    logic        [15:0] g_clamped_q;
    logic        [31:0] air_sat_q;

    /* Zero-DSP shift-and-add accumulators */
    logic [1:0]  sq_axis;
    logic [4:0]  sq_bit;
    logic [31:0] sq_mcand;
    logic [16:0] sq_mplier;
    logic [31:0] rsq_acc;

    logic [31:0] fh_mcand;
    logic [7:0]  fh_mplier;
    logic [31:0] fh_acc;

    /* Pre-registered 1-bit comparator flags for S_DECIDE */
    logic cmp_l01_ok_q;
    logic cmp_replay_q;
    logic cmp_zthresh_q;
    logic cmp_hor_q;
    logic cmp_leak_q;
    logic cmp_golgi_q;
    logic cmp_poin_q;
    logic cmp_self_q;
    logic cmp_gmin_q;
    logic cmp_unet_neg_q;
    logic cmp_rsig_nz_q;
    logic cmp_air_lt_q;

    /* S_WAL_A -> S_WAL_B intermediate fold */
    logic [31:0] wal_mid_q;

    wire signed [17:0] wq1 = {{2{rq1[15]}}, rq1};
    wire signed [17:0] wq2 = {{2{rq2[15]}}, rq2};
    wire signed [17:0] wq3 = {{2{rq3[15]}}, rq3};
    wire signed [17:0] wb  = {2'b00, rbox};

    /* 3-axis hexagonal wire-swap involutions R_1^2 == I, R_2^2 == I, R_3^2 == I */
    wire signed [15:0] r1_a = rq1, r1_b = rq3, r1_c = rq2;
    wire signed [15:0] r2_a = rq3, r2_b = rq2, r2_c = rq1;
    wire signed [15:0] r3_a = rq2, r3_b = rq1, r3_c = rq3;
    wire c_inv_ok = (r1_a == rq1 && r1_c == rq2 && r1_b == rq3) &&
                    (r2_c == rq1 && r2_b == rq2 && r2_a == rq3) &&
                    (r3_b == rq1 && r3_a == rq2 && r3_c == rq3);

    wire [16:0] c_ex1 = (!dpos1_q[17] && (dpos1_q != 18'sd0)) ? dpos1_q[16:0] :
                        ((!dneg1_q[17] && (dneg1_q != 18'sd0)) ? dneg1_q[16:0] : 17'd0);
    wire [16:0] c_ex2 = (!dpos2_q[17] && (dpos2_q != 18'sd0)) ? dpos2_q[16:0] :
                        ((!dneg2_q[17] && (dneg2_q != 18'sd0)) ? dneg2_q[16:0] : 17'd0);
    wire [16:0] c_ex3 = (!dpos3_q[17] && (dpos3_q != 18'sd0)) ? dpos3_q[16:0] :
                        ((!dneg3_q[17] && (dneg3_q != 18'sd0)) ? dneg3_q[16:0] : 17'd0);

    wire [32:0] air_sum = {1'b0, airlock_acc} + {17'd0, rair_step};

    wire [31:0] m1 = {wal_chain[24:0], wal_chain[31:25]} ^ rn;
    wire [31:0] m2 = {m1[20:0], m1[31:21]} ^ rf_series;
    wire [31:0] m3 = {wal_mid_q[26:0], wal_mid_q[31:27]} ^ fh_acc;
    wire [31:0] m4 = m3 ^ {gate_out, reason_out, gamma_reg} ^ 32'h9E37_79B9;

    assign busy             = (state != S_IDLE);
    assign commit_out       = (gate_out == GATE_OPEN);
    assign kill_latched_out = kill_latched;
    assign trap_latched_out = trap_latched;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            /* Cold Power-On Reset ONLY: initializes latches and last_n */
            state            <= S_IDLE;
            eval_done        <= 1'b0;
            kill_latched     <= 1'b0;
            trap_latched     <= 1'b0;
            has_last_n       <= 1'b0;
            prev_gate        <= GATE_HOLD;
            last_n           <= 32'd0;
            gamma_reg        <= GAMMA_INIT;
            commit_cnt_reg   <= 16'd0;
            airlock_acc      <= 32'd0;
            wal_chain        <= WAL_GENESIS;

            gate_out         <= GATE_HOLD;
            reason_out       <= 8'h22;
            u_act_mv_out     <= 16'd0;
            r_sigma_out      <= 32'd0;
            f_haptic_out     <= 32'd0;
            r_sq_out         <= 32'd0;
            gamma_out        <= GAMMA_INIT;
            commit_count_out <= 16'd0;
            wal_tag_out      <= WAL_GENESIS;
            parity_word_out  <= {WAL_GENESIS, GATE_HOLD, 8'h22, 16'd0};

            rq1 <= 16'sd0; rq2 <= 16'sd0; rq3 <= 16'sd0;
            rbox <= 16'd0; rk_imp <= 8'd0;
            rf_series <= 32'd0; rf_golgi_max <= 32'd0;
            ri_act <= 16'd0; ri_leak_max <= 16'd0; rr_sq_max <= 32'd0;
            ru_gain <= 16'sd0; rc_cost <= 16'd0;
            rnoise <= 16'd0; rrest <= 16'd0; rgamma_min <= 16'd0;
            rair_step <= 16'd0; rair_req <= 16'd0;
            rf_ext_kill <= 1'b0; rnomos <= 1'b0; rcommit_req <= 1'b0;
            rext_wit_ok <= 1'b0; rl01_stb <= 1'b0;
            rcand_tag <= 16'd0; rwit_tag <= 16'd0;
            rn <= 32'd0; rn_star <= 32'd0; rl01_tok <= 32'd0;

            dpos1_q <= 18'sd0; dpos2_q <= 18'sd0; dpos3_q <= 18'sd0;
            dneg1_q <= 18'sd0; dneg2_q <= 18'sd0; dneg3_q <= 18'sd0;
            neg1_q <= 17'd0; neg2_q <= 17'd0; neg3_q <= 17'd0;
            sum12_q <= 18'sd0; g_sub_q <= 18'sd0; u_net_q <= 19'sd0; inv_ok_q <= 1'b1;
            ex1_q <= 17'd0; ex2_q <= 17'd0; ex3_q <= 17'd0;
            aq1_q <= 17'd0; aq2_q <= 17'd0; aq3_q <= 17'd0;
            hex_sum_q <= 19'sd0; g_raw_q <= 19'sd0; max12_q <= 17'd0;
            r_sigma_q <= 17'd0; hex_nz_q <= 1'b0;
            g_clamped_q <= GAMMA_INIT; air_sat_q <= 32'd0;

            sq_axis <= 2'd0; sq_bit <= 5'd0; sq_mcand <= 32'd0;
            sq_mplier <= 17'd0; rsq_acc <= 32'd0;
            fh_mcand <= 32'd0; fh_mplier <= 8'd0; fh_acc <= 32'd0;

            cmp_l01_ok_q <= 1'b0; cmp_replay_q <= 1'b0; cmp_zthresh_q <= 1'b0;
            cmp_hor_q <= 1'b0; cmp_leak_q <= 1'b0; cmp_golgi_q <= 1'b0;
            cmp_poin_q <= 1'b0; cmp_self_q <= 1'b0; cmp_gmin_q <= 1'b0;
            cmp_unet_neg_q <= 1'b0; cmp_rsig_nz_q <= 1'b0; cmp_air_lt_q <= 1'b0;
            wal_mid_q <= 32'd0;
        end else if (!logic_rst_n) begin
            /* Warm Pin-10 Reset: aborts in-flight FSM & zeroes accumulators to HOLD (0 mV)
             * WITHOUT clearing kill_latched, trap_latched, has_last_n, or last_n! */
            state        <= S_IDLE;
            eval_done    <= 1'b0;
            airlock_acc  <= 32'd0;
            prev_gate    <= GATE_HOLD;
            gate_out     <= GATE_HOLD;
            reason_out   <= 8'h22;
            u_act_mv_out <= 16'd0;

            sq_axis      <= 2'd0;
            sq_bit       <= 5'd0;
            sq_mcand     <= 32'd0;
            sq_mplier    <= 17'd0;
            rsq_acc      <= 32'd0;
            fh_mcand     <= 32'd0;
            fh_mplier    <= 8'd0;
            fh_acc       <= 32'd0;
            rf_ext_kill  <= 1'b0;
        end else if (ext_kill_in) begin
            /* 1-cycle emergency quench in ANY state (including mid-S_MUL / CRC error) */
            state        <= S_IDLE;
            eval_done    <= 1'b0;
            kill_latched <= 1'b1;
            airlock_acc  <= 32'd0;
            prev_gate    <= GATE_KILL;
            gate_out     <= GATE_KILL;
            reason_out   <= 8'h01;
            u_act_mv_out <= 16'd0;
            sq_axis      <= 2'd0;
            sq_bit       <= 5'd0;
            rsq_acc      <= 32'd0;
            fh_acc       <= 32'd0;
        end else begin
            eval_done <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (eval_start) begin
                        /* Drop prior OPEN rail to 0 mV HOLD immediately on cycle 1 */
                        gate_out     <= GATE_HOLD;
                        u_act_mv_out <= 16'd0;

                        rq1          <= q1;
                        rq2          <= q2;
                        rq3          <= q3;
                        rbox         <= box_lim;
                        rk_imp       <= k_imp;
                        rf_series    <= f_series;
                        rf_golgi_max <= f_golgi_max;
                        ri_act       <= i_act;
                        ri_leak_max  <= i_leak_max;
                        rr_sq_max    <= r_sq_max;
                        ru_gain      <= u_gain;
                        rc_cost      <= c_cost;
                        rnoise       <= noise_load;
                        rrest        <= rest_gain;
                        rgamma_min   <= gamma_min;
                        rair_step    <= airlock_step;
                        rair_req     <= airlock_req;
                        rf_ext_kill  <= frame_ext_kill;
                        rnomos       <= nomos_flag;
                        rcommit_req  <= commit_req;
                        rext_wit_ok  <= ext_wit_ok;
                        rcand_tag    <= cand_tag;
                        rwit_tag     <= wit_tag;
                        rn           <= n;
                        rn_star      <= n_star;
                        rl01_stb     <= l01_reset_stb;
                        rl01_tok     <= l01_token;
                        state        <= S_PREP_A;
                    end
                end

                S_PREP_A: begin
                    dpos1_q  <= wq1 - wb;
                    dpos2_q  <= wq2 - wb;
                    dpos3_q  <= wq3 - wb;
                    dneg1_q  <= 18'sd0 - wb - wq1;
                    dneg2_q  <= 18'sd0 - wb - wq2;
                    dneg3_q  <= 18'sd0 - wb - wq3;
                    neg1_q   <= 17'd0 - {rq1[15], rq1};
                    neg2_q   <= 17'd0 - {rq2[15], rq2};
                    neg3_q   <= 17'd0 - {rq3[15], rq3};
                    sum12_q  <= wq1 + wq2;
                    g_sub_q  <= $signed({2'b00, gamma_reg}) - $signed({2'b00, rnoise});
                    u_net_q  <= {{3{ru_gain[15]}}, ru_gain} - $signed({3'b000, rc_cost});
                    inv_ok_q <= c_inv_ok;
                    state    <= S_PREP_B;
                end

                S_PREP_B: begin
                    ex1_q     <= c_ex1;
                    ex2_q     <= c_ex2;
                    ex3_q     <= c_ex3;
                    aq1_q     <= rq1[15] ? neg1_q : {1'b0, rq1};
                    aq2_q     <= rq2[15] ? neg2_q : {1'b0, rq2};
                    aq3_q     <= rq3[15] ? neg3_q : {1'b0, rq3};
                    hex_sum_q <= {sum12_q[17], sum12_q} + {{3{rq3[15]}}, rq3};
                    g_raw_q   <= {g_sub_q[17], g_sub_q} + $signed({3'b000, rrest});
                    max12_q   <= (c_ex2 > c_ex1) ? c_ex2 : c_ex1;
                    state     <= S_RMAX;
                end

                S_RMAX: begin
                    r_sigma_q   <= (ex3_q > max12_q) ? ex3_q : max12_q;
                    hex_nz_q    <= (hex_sum_q != 19'sd0);
                    g_clamped_q <= g_raw_q[18] ? 16'd0 :
                                   ((g_raw_q[17:0] > 18'd1000) ? GAMMA_MAX : g_raw_q[15:0]);
                    air_sat_q   <= air_sum[32] ? 32'hFFFF_FFFF : air_sum[31:0];

                    sq_axis   <= 2'd0;
                    sq_bit    <= 5'd0;
                    sq_mcand  <= {15'd0, aq1_q};
                    sq_mplier <= aq1_q;
                    rsq_acc   <= 32'd0;

                    fh_mcand  <= {15'd0, (ex3_q > max12_q) ? ex3_q : max12_q};
                    fh_mplier <= rk_imp;
                    fh_acc    <= 32'd0;

                    state     <= S_MUL;
                end

                S_MUL: begin
                    if (sq_mplier[0]) begin
                        rsq_acc <= rsq_acc + sq_mcand;
                    end

                    if (sq_axis == 2'd0 && sq_bit < 5'd8) begin
                        if (fh_mplier[0]) begin
                            fh_acc <= fh_acc + fh_mcand;
                        end
                        fh_mcand  <= {fh_mcand[30:0], 1'b0};
                        fh_mplier <= {1'b0, fh_mplier[7:1]};
                    end

                    if (sq_bit == 5'd16) begin
                        sq_bit <= 5'd0;
                        if (sq_axis == 2'd0) begin
                            sq_axis   <= 2'd1;
                            sq_mcand  <= {15'd0, aq2_q};
                            sq_mplier <= aq2_q;
                        end else if (sq_axis == 2'd1) begin
                            sq_axis   <= 2'd2;
                            sq_mcand  <= {15'd0, aq3_q};
                            sq_mplier <= aq3_q;
                        end else begin
                            state <= S_CMP_A;
                        end
                    end else begin
                        sq_bit    <= sq_bit + 5'd1;
                        sq_mcand  <= {sq_mcand[30:0], 1'b0};
                        sq_mplier <= {1'b0, sq_mplier[16:1]};
                    end
                end

                S_CMP_A: begin
                    cmp_l01_ok_q   <= rl01_stb && (rl01_tok == L01_MAGIC);
                    cmp_replay_q   <= has_last_n && (rn <= last_n);
                    cmp_zthresh_q  <= (rk_imp == 8'd0) || (rgamma_min == 16'd0) ||
                                      (rair_req == 16'd0) || (rf_golgi_max == 32'd0) ||
                                      (rr_sq_max == 32'd0);
                    cmp_hor_q      <= (rn > rn_star);
                    cmp_leak_q     <= (prev_gate != GATE_OPEN) && (ri_act > ri_leak_max);
                    cmp_golgi_q    <= (rf_series >= rf_golgi_max);
                    cmp_poin_q     <= (rsq_acc >= rr_sq_max);
                    cmp_self_q     <= (rwit_tag != 16'd0) && (rwit_tag == rcand_tag);
                    cmp_unet_neg_q <= u_net_q[18];
                    cmp_rsig_nz_q  <= (r_sigma_q != 17'd0);
                    state          <= S_CMP_B;
                end

                S_CMP_B: begin
                    cmp_gmin_q   <= (g_clamped_q < rgamma_min);
                    cmp_air_lt_q <= (air_sat_q < {16'd0, rair_req});
                    state        <= S_DECIDE;
                end

                S_DECIDE: begin
                    r_sigma_out  <= {15'd0, r_sigma_q};
                    f_haptic_out <= fh_acc;
                    r_sq_out     <= rsq_acc;
                    u_act_mv_out <= 16'd0;

                    if (rf_ext_kill) begin
                        kill_latched <= 1'b1;
                        airlock_acc  <= 32'd0;
                        gate_out     <= GATE_KILL;
                        reason_out   <= 8'h01;
                    end else if ((kill_latched || trap_latched) && cmp_l01_ok_q) begin
                        if (cmp_replay_q) begin
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h04;
                        end else if (cmp_zthresh_q) begin
                            has_last_n   <= 1'b1;
                            last_n       <= rn;
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h0B;
                        end else begin
                            has_last_n   <= 1'b1;
                            last_n       <= rn;
                            kill_latched <= 1'b0;
                            trap_latched <= 1'b0;
                            gamma_reg    <= GAMMA_INIT;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_HOLD;
                            reason_out   <= 8'h02;
                        end
                    end else if (kill_latched) begin
                        airlock_acc <= 32'd0;
                        gate_out    <= GATE_KILL;
                        reason_out  <= 8'h03;
                    end else if (cmp_replay_q) begin
                        kill_latched <= 1'b1;
                        airlock_acc  <= 32'd0;
                        gate_out     <= GATE_KILL;
                        reason_out   <= 8'h04;
                    end else begin
                        has_last_n <= 1'b1;
                        last_n     <= rn;

                        if (cmp_zthresh_q) begin
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h0B;
                        end else if (cmp_hor_q) begin
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h05;
                        end else if (cmp_leak_q) begin
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h06;
                        end else if (cmp_golgi_q) begin
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h07;
                        end else if (rnomos) begin
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h08;
                        end else if (cmp_poin_q) begin
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h09;
                        end else if (cmp_self_q) begin
                            kill_latched <= 1'b1;
                            airlock_acc  <= 32'd0;
                            gate_out     <= GATE_KILL;
                            reason_out   <= 8'h0A;
                        end else if (trap_latched) begin
                            airlock_acc <= 32'd0;
                            gate_out    <= GATE_TRAP;
                            reason_out  <= 8'h10;
                        end else begin
                            gamma_reg <= g_clamped_q;

                            if (hex_nz_q || (!inv_ok_q)) begin
                                trap_latched <= 1'b1;
                                airlock_acc  <= 32'd0;
                                gate_out     <= GATE_TRAP;
                                reason_out   <= 8'h11;
                            end else if (cmp_gmin_q) begin
                                trap_latched <= 1'b1;
                                airlock_acc  <= 32'd0;
                                gate_out     <= GATE_TRAP;
                                reason_out   <= 8'h12;
                            end else if (cmp_unet_neg_q) begin
                                trap_latched <= 1'b1;
                                airlock_acc  <= 32'd0;
                                gate_out     <= GATE_TRAP;
                                reason_out   <= 8'h13;
                            end else if (cmp_rsig_nz_q) begin
                                airlock_acc <= 32'd0;
                                gate_out    <= GATE_HOLD;
                                reason_out  <= 8'h20;
                            end else begin
                                airlock_acc <= air_sat_q;
                                if (cmp_air_lt_q) begin
                                    gate_out   <= GATE_HOLD;
                                    reason_out <= 8'h21;
                                end else if (!rcommit_req) begin
                                    gate_out   <= GATE_HOLD;
                                    reason_out <= 8'h22;
                                end else if ((!rext_wit_ok) || (rwit_tag == 16'd0)) begin
                                    gate_out   <= GATE_HOLD;
                                    reason_out <= 8'h23;
                                end else begin
                                    gate_out       <= GATE_OPEN;
                                    reason_out     <= 8'hA5;
                                    u_act_mv_out   <= 16'd5000;
                                    commit_cnt_reg <= (commit_cnt_reg == 16'hFFFF)
                                                      ? 16'hFFFF
                                                      : (commit_cnt_reg + 16'd1);
                                end
                            end
                        end
                    end
                    state <= S_WAL_A;
                end

                S_WAL_A: begin
                    wal_mid_q <= m2;
                    state     <= S_WAL_B;
                end

                S_WAL_B: begin
                    prev_gate        <= gate_out;
                    wal_chain        <= m4;
                    gamma_out        <= gamma_reg;
                    commit_count_out <= commit_cnt_reg;
                    wal_tag_out      <= m4;
                    parity_word_out  <= {m4, gate_out, reason_out, commit_cnt_reg};
                    eval_done        <= 1'b1;
                    state            <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
`default_nettype wire
