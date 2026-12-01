/* ============================================================================
 * carbon-bench // Cell 28 — h2_vesta_ors_sluice.sv
 * Synthesizable Zero-DSP 9-Channel SOEC Hydrogen Interlock (Lattice iCE40UP5K)
 *
 * Pipeline design (0 SB_MAC16 DSPs, 0 barrel shifters, >= 24.00 MHz STA):
 *   - ST_PRE_CMP / ST_PRE: Registered 1-bit comparators for 1-cycle emergency
 *     KILL quench (envelope N_h <= 0, 9-channel bounds, replay, horizon, self-wit)
 *     and sensor-decoupling TRAP (|r_EKF| >= 25 while V, I, Z_imp == 0).
 *   - ST_CH_LOAD / ST_CH_MUL / ST_CH_ACC: Sequential 9-channel x 6-bit shift-add
 *     computing exact two-time Gram matrix K_gamma = Z_hat^T Z_hat in int16_t.
 *   - ST_DIFF_A / ST_DIFF_B / ST_NORM_SQ / ST_SUM_A / ST_SUM_B: Squared Frobenius
 *     drift N_drift = e00^2 + 2*e01^2 + e11^2 via 1-bit shift registers.
 *   - ST_CROSS / ST_CMP / ST_DECIDE / ST_WAL: Split 26+26 rational three-tier
 *     gate (tau_1^2 < tau_2^2) + One-Way Witness & Thermal Standby Law.
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module h2_vesta_ors_sluice (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               logic_rst_n,
    input  wire               eval_start,
    input  wire               ext_kill_in,
    input  wire               frame_ext_kill,

    input  wire signed [7:0]  z0,
    input  wire signed [7:0]  z1,
    input  wire signed [7:0]  z2,
    input  wire signed [7:0]  z3,
    input  wire signed [7:0]  z4,
    input  wire signed [7:0]  z5,
    input  wire signed [7:0]  z6,
    input  wire signed [7:0]  z7,
    input  wire signed [7:0]  z8,

    input  wire               commit_req,
    input  wire               ext_wit_ok,
    input  wire        [15:0] cand_tag,
    input  wire        [15:0] wit_tag,
    input  wire        [31:0] n,
    input  wire        [31:0] n_star,
    input  wire signed [31:0] n_h,
    input  wire        [15:0] q_thermal,
    input  wire        [15:0] tau_soec,
    input  wire signed [15:0] kref00,
    input  wire signed [15:0] kref01,
    input  wire signed [15:0] kref11,
    input  wire        [15:0] d_ref,
    input  wire        [31:0] n_tau1,
    input  wire        [31:0] n_tau2,
    input  wire        [15:0] d_tau,
    input  wire               l01_reset_stb,
    input  wire        [31:0] l01_token,

    output wire               busy,
    output wire               eval_done,
    output wire        [7:0]  gate_out,
    output wire        [7:0]  reason_out,
    output wire               u_h2_active_out,
    output wire               kill_latched_out,
    output wire               trap_latched_out,
    output wire        [15:0] commit_count_out,
    output wire signed [15:0] kg00_out,
    output wire signed [15:0] kg01_out,
    output wire signed [15:0] kg11_out,
    output wire        [34:0] n_drift_out,
    output wire        [31:0] wal_tag_out,
    output wire        [63:0] parity_word_out
);

    localparam [3:0]
        ST_IDLE    = 4'd0,
        ST_PRE_CMP = 4'd1,
        ST_PRE     = 4'd2,
        ST_CH_LOAD = 4'd3,
        ST_CH_MUL  = 4'd4,
        ST_CH_ACC  = 4'd5,
        ST_DIFF_A  = 4'd6,
        ST_DIFF_B  = 4'd7,
        ST_NORM_SQ = 4'd8,
        ST_SUM_A   = 4'd9,
        ST_SUM_B   = 4'd10,
        ST_CROSS   = 4'd11,
        ST_CMP     = 4'd12,
        ST_DECIDE  = 4'd13,
        ST_WAL     = 4'd14;

    logic [3:0]  st_q;
    logic [3:0]  ch_idx;
    logic [4:0]  mdu_cnt;
    logic        eval_done_q;

    /* Persistent sliding-window & latch state */
    logic signed [7:0]  zp0, zp1, zp2, zp3, zp4, zp5, zp6, zp7, zp8;
    logic               has_prev_q;
    logic        [31:0] last_n_q;
    logic               epoch_started_q;
    logic               kill_latched_q;
    logic               trap_latched_q;
    logic        [15:0] commit_count_q;
    logic        [31:0] wal_tag_q;

    logic        [7:0]  gate_q, reason_q;
    logic               u_act_q, is_l01_rec_q;
    logic signed [15:0] kg00_q, kg01_q, kg11_q;
    logic        [34:0] n_drift_q;
    logic        [31:0] wal_sum_a_q;

    /* Latched frame inputs */
    logic signed [7:0]  rz0, rz1, rz2, rz3, rz4, rz5, rz6, rz7, rz8;
    logic               r_ext_kill, r_commit_req, r_ext_wit_ok, r_l01_stb;
    logic        [15:0] r_cand_tag, r_wit_tag, r_q_th, r_tau_soec, r_d_ref, r_d_tau;
    logic signed [15:0] r_kref00, r_kref01, r_kref11;
    logic        [31:0] r_n, r_n_star, r_n_tau1, r_n_tau2, r_l01_tok;
    logic signed [31:0] r_n_h;

    /* Registered ST_PRE_CMP flags */
    logic c_l01_tok, c_n_gt_last, c_replay, c_horizon, c_ccnt_full;
    logic c_bad_param, c_env_h, c_chan_oob, c_self_wit, c_decoup;

    /* Sequential 9-channel Gram working registers */
    logic signed [7:0]  cur_a_s, cur_b_s;
    logic        [5:0]  b_a, b_b;
    logic        [13:0] sh_a, sh_b;
    logic               neg_ab;
    logic        [13:0] p_aa, p_ab, p_bb;
    logic signed [15:0] acc_kg00, acc_kg01, acc_kg11;

    /* Frobenius drift & cross-multiplication registers */
    logic signed [16:0] diff00_q, diff01_q, diff11_q;
    logic        [15:0] b_e00, b_e01, b_e11;
    logic        [31:0] a_e00, a_e01, a_e11;
    logic        [31:0] sq00_q, sq01_q, sq11_q;
    logic        [34:0] sum_diag_q, two_sq01_q;

    logic        [15:0] b_dtau, b_dref;
    logic        [51:0] sh_nd, sh_nt1, sh_nt2;
    logic        [51:0] acc_lhs, acc_rhs1, acc_rhs2;
    logic               ge_tau2_q, ge_tau1_q, th_low_q;

    /* Split 26+26 comparators in ST_CMP */
    wire lhs_gt_r2_hi = (acc_lhs[51:26] >  acc_rhs2[51:26]);
    wire lhs_eq_r2_hi = (acc_lhs[51:26] == acc_rhs2[51:26]);
    wire lhs_ge_r2_lo = (acc_lhs[25:0]  >= acc_rhs2[25:0]);

    wire lhs_gt_r1_hi = (acc_lhs[51:26] >  acc_rhs1[51:26]);
    wire lhs_eq_r1_hi = (acc_lhs[51:26] == acc_rhs1[51:26]);
    wire lhs_ge_r1_lo = (acc_lhs[25:0]  >= acc_rhs1[25:0]);

    wire l01_tok_ok = (r_l01_tok == 32'h5249_534F);
    wire n_gt_last  = (!epoch_started_q) || (r_n > last_n_q);
    wire l01_all_ok = c_l01_tok && c_n_gt_last && (!c_horizon) && (!c_env_h);

    wire [7:0] abs_z6_w = rz6[7] ? (-rz6) : rz6;

    /* Mux channel ch_idx for (zp, rz) */
    reg signed [7:0] mux_zp, mux_rz;
    always @(*) begin
        case (ch_idx)
            4'd0: begin mux_zp = zp0; mux_rz = rz0; end
            4'd1: begin mux_zp = zp1; mux_rz = rz1; end
            4'd2: begin mux_zp = zp2; mux_rz = rz2; end
            4'd3: begin mux_zp = zp3; mux_rz = rz3; end
            4'd4: begin mux_zp = zp4; mux_rz = rz4; end
            4'd5: begin mux_zp = zp5; mux_rz = rz5; end
            4'd6: begin mux_zp = zp6; mux_rz = rz6; end
            4'd7: begin mux_zp = zp7; mux_rz = rz7; end
            default: begin mux_zp = zp8; mux_rz = rz8; end
        endcase
    end
    wire signed [7:0] eff_a_w = has_prev_q ? mux_zp : mux_rz;
    wire [7:0] abs_a_w = eff_a_w[7] ? (-eff_a_w) : eff_a_w;
    wire [7:0] abs_b_w = mux_rz[7]  ? (-mux_rz)  : mux_rz;

    wire [16:0] mag00_w = diff00_q[16] ? (-diff00_q) : diff00_q;
    wire [16:0] mag01_w = diff01_q[16] ? (-diff01_q) : diff01_q;
    wire [16:0] mag11_w = diff11_q[16] ? (-diff11_q) : diff11_q;

    /* WAL mix_in in ST_WAL (single 32-bit adder: wal_sum_a_q + mix_in_w) */
    wire [31:0] u00_w = {16'd0, kg00_q};
    wire [31:0] u01_w = {16'd0, kg01_q};
    wire [31:0] u11_w = {16'd0, kg11_q};
    wire [31:0] mix_in_w = r_n
        ^ {gate_q, 24'd0}
        ^ {8'd0, reason_q, 16'd0}
        ^ {16'd0, n_drift_q[15:0]}
        ^ (u00_w ^ {u01_w[26:0], 5'd0} ^ {u11_w[21:0], 10'd0})
        ^ (is_l01_rec_q ? 32'h5249_534F : 32'd0);
    wire [31:0] s32_w      = wal_sum_a_q + mix_in_w;
    wire [31:0] rot7_w     = {s32_w[24:0], s32_w[31:25]};
    wire [31:0] wal_next_w = rot7_w ^ {11'd0, s32_w[31:11]};

    always_ff @(posedge clk) begin
        if (!rst_n || !logic_rst_n) begin
            st_q            <= ST_IDLE;
            ch_idx          <= 4'd0;
            mdu_cnt         <= 5'd0;
            eval_done_q     <= 1'b0;
            zp0 <= 8'sd0; zp1 <= 8'sd0; zp2 <= 8'sd0; zp3 <= 8'sd0; zp4 <= 8'sd0;
            zp5 <= 8'sd0; zp6 <= 8'sd0; zp7 <= 8'sd0; zp8 <= 8'sd0;
            has_prev_q      <= 1'b0;
            last_n_q        <= 32'd0;
            epoch_started_q <= 1'b0;
            kill_latched_q  <= 1'b0;
            trap_latched_q  <= 1'b0;
            commit_count_q  <= 16'd0;
            wal_tag_q       <= 32'h4832_5653;
            gate_q          <= 8'h3C;
            reason_q        <= 8'h00;
            u_act_q         <= 1'b0;
            is_l01_rec_q    <= 1'b0;
            kg00_q <= 16'sd0; kg01_q <= 16'sd0; kg11_q <= 16'sd0;
            n_drift_q       <= 35'd0;
            wal_sum_a_q     <= 32'd0;
            rz0 <= 8'sd0; rz1 <= 8'sd0; rz2 <= 8'sd0; rz3 <= 8'sd0; rz4 <= 8'sd0;
            rz5 <= 8'sd0; rz6 <= 8'sd0; rz7 <= 8'sd0; rz8 <= 8'sd0;
            r_ext_kill <= 1'b0; r_commit_req <= 1'b0; r_ext_wit_ok <= 1'b0; r_l01_stb <= 1'b0;
            r_cand_tag <= 16'd0; r_wit_tag <= 16'd0; r_q_th <= 16'd0; r_tau_soec <= 16'd0;
            r_d_ref <= 16'd1; r_d_tau <= 16'd1;
            r_kref00 <= 16'sd0; r_kref01 <= 16'sd0; r_kref11 <= 16'sd0;
            r_n <= 32'd0; r_n_star <= 32'd0; r_n_tau1 <= 32'd1; r_n_tau2 <= 32'd2; r_l01_tok <= 32'd0;
            r_n_h <= 32'sd0;
            c_l01_tok <= 1'b0; c_n_gt_last <= 1'b0; c_replay <= 1'b0; c_horizon <= 1'b0; c_ccnt_full <= 1'b0;
            c_bad_param <= 1'b0; c_env_h <= 1'b0; c_chan_oob <= 1'b0; c_self_wit <= 1'b0; c_decoup <= 1'b0;
            cur_a_s <= 8'sd0; cur_b_s <= 8'sd0;
            b_a <= 6'd0; b_b <= 6'd0; sh_a <= 14'd0; sh_b <= 14'd0; neg_ab <= 1'b0;
            p_aa <= 14'd0; p_ab <= 14'd0; p_bb <= 14'd0;
            acc_kg00 <= 16'sd0; acc_kg01 <= 16'sd0; acc_kg11 <= 16'sd0;
            diff00_q <= 17'sd0; diff01_q <= 17'sd0; diff11_q <= 17'sd0;
            b_e00 <= 16'd0; b_e01 <= 16'd0; b_e11 <= 16'd0;
            a_e00 <= 32'd0; a_e01 <= 32'd0; a_e11 <= 32'd0;
            sq00_q <= 32'd0; sq01_q <= 32'd0; sq11_q <= 32'd0;
            sum_diag_q <= 35'd0; two_sq01_q <= 35'd0;
            b_dtau <= 16'd0; b_dref <= 16'd0;
            sh_nd <= 52'd0; sh_nt1 <= 52'd0; sh_nt2 <= 52'd0;
            acc_lhs <= 52'd0; acc_rhs1 <= 52'd0; acc_rhs2 <= 52'd0;
            ge_tau2_q <= 1'b0; ge_tau1_q <= 1'b0; th_low_q <= 1'b0;
        end else if (ext_kill_in) begin
            eval_done_q    <= 1'b0;
            st_q           <= ST_IDLE;
            kill_latched_q <= 1'b1;
            gate_q         <= 8'h00;
            reason_q       <= 8'h31;
            u_act_q        <= 1'b0;
        end else begin
            eval_done_q <= 1'b0;

            case (st_q)
                ST_IDLE: begin
                    if (eval_start) begin
                        rz0 <= z0; rz1 <= z1; rz2 <= z2; rz3 <= z3; rz4 <= z4;
                        rz5 <= z5; rz6 <= z6; rz7 <= z7; rz8 <= z8;
                        r_ext_kill   <= frame_ext_kill;
                        r_commit_req <= commit_req;
                        r_ext_wit_ok <= ext_wit_ok;
                        r_cand_tag   <= cand_tag;
                        r_wit_tag    <= wit_tag;
                        r_n          <= n;
                        r_n_star     <= n_star;
                        r_n_h        <= n_h;
                        r_q_th       <= q_thermal;
                        r_tau_soec   <= tau_soec;
                        r_kref00     <= kref00;
                        r_kref01     <= kref01;
                        r_kref11     <= kref11;
                        r_d_ref      <= d_ref;
                        r_n_tau1     <= n_tau1;
                        r_n_tau2     <= n_tau2;
                        r_d_tau      <= d_tau;
                        r_l01_stb    <= l01_reset_stb;
                        r_l01_tok    <= l01_token;
                        wal_sum_a_q  <= wal_tag_q + 32'h9E37_79B9;
                        is_l01_rec_q <= 1'b0;
                        kg00_q       <= 16'sd0;
                        kg01_q       <= 16'sd0;
                        kg11_q       <= 16'sd0;
                        n_drift_q    <= 35'd0;
                        st_q         <= ST_PRE_CMP;
                    end
                end

                ST_PRE_CMP: begin
                    c_l01_tok   <= l01_tok_ok;
                    c_n_gt_last <= n_gt_last;
                    c_replay    <= epoch_started_q && (r_n <= last_n_q);
                    c_horizon   <= (r_n > r_n_star);
                    c_ccnt_full <= (commit_count_q == 16'hFFFF);
                    c_bad_param <= (r_d_ref == 16'd0) || (r_d_tau == 16'd0) ||
                                   (r_n_tau1 == 32'd0) || (r_n_tau2 <= r_n_tau1);
                    c_env_h     <= (r_n_h <= 32'sd0);
                    c_chan_oob  <= (rz0 < -8'sd60) || (rz0 > 8'sd60) ||
                                   (rz1 < -8'sd60) || (rz1 > 8'sd60) ||
                                   (rz2 < -8'sd60) || (rz2 > 8'sd60) ||
                                   (rz3 < -8'sd60) || (rz3 > 8'sd60) ||
                                   (rz4 < -8'sd60) || (rz4 > 8'sd60) ||
                                   (rz5 < -8'sd60) || (rz5 > 8'sd60) ||
                                   (rz6 < -8'sd60) || (rz6 > 8'sd60) ||
                                   (rz7 < -8'sd60) || (rz7 > 8'sd60) ||
                                   (rz8 < -8'sd60) || (rz8 > 8'sd60);
                    c_self_wit  <= (r_wit_tag != 16'd0) && (r_wit_tag == r_cand_tag);
                    c_decoup    <= (abs_z6_w >= 8'd25) && (rz2 == 8'sd0) && (rz3 == 8'sd0) && (rz7 == 8'sd0);
                    th_low_q    <= (r_q_th < r_tau_soec);
                    ch_idx      <= 4'd0;
                    acc_kg00    <= 16'sd0;
                    acc_kg01    <= 16'sd0;
                    acc_kg11    <= 16'sd0;
                    st_q        <= ST_PRE;
                end

                ST_PRE: begin
                    if (r_ext_kill) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h31;
                        u_act_q        <= 1'b0;
                        st_q           <= ST_WAL;
                    end else if (r_l01_stb) begin
                        if (l01_all_ok) begin
                            kill_latched_q  <= 1'b0;
                            trap_latched_q  <= 1'b0;
                            zp0 <= 8'sd0; zp1 <= 8'sd0; zp2 <= 8'sd0; zp3 <= 8'sd0; zp4 <= 8'sd0;
                            zp5 <= 8'sd0; zp6 <= 8'sd0; zp7 <= 8'sd0; zp8 <= 8'sd0;
                            has_prev_q      <= 1'b0;
                            last_n_q        <= r_n;
                            epoch_started_q <= 1'b1;
                            gate_q          <= 8'h3C;
                            reason_q        <= 8'h02;
                            u_act_q         <= 1'b0;
                            is_l01_rec_q    <= 1'b1;
                            st_q            <= ST_WAL;
                        end else begin
                            kill_latched_q  <= 1'b1;
                            gate_q          <= 8'h00;
                            reason_q        <= 8'h39;
                            u_act_q         <= 1'b0;
                            st_q            <= ST_WAL;
                        end
                    end else if (kill_latched_q) begin
                        gate_q   <= 8'h00;
                        reason_q <= 8'h30;
                        u_act_q  <= 1'b0;
                        st_q     <= ST_WAL;
                    end else if (c_replay) begin
                        kill_latched_q <= 1'b1;
                        gate_q <= 8'h00; reason_q <= 8'h32; u_act_q <= 1'b0; st_q <= ST_WAL;
                    end else if (c_horizon) begin
                        kill_latched_q <= 1'b1;
                        gate_q <= 8'h00; reason_q <= 8'h33; u_act_q <= 1'b0; st_q <= ST_WAL;
                    end else if (c_bad_param) begin
                        kill_latched_q <= 1'b1;
                        gate_q <= 8'h00; reason_q <= 8'h38; u_act_q <= 1'b0; st_q <= ST_WAL;
                    end else if (c_env_h) begin
                        kill_latched_q <= 1'b1;
                        gate_q <= 8'h00; reason_q <= 8'h34; u_act_q <= 1'b0; st_q <= ST_WAL;
                    end else if (c_chan_oob) begin
                        kill_latched_q <= 1'b1;
                        gate_q <= 8'h00; reason_q <= 8'h35; u_act_q <= 1'b0; st_q <= ST_WAL;
                    end else if (c_self_wit) begin
                        kill_latched_q <= 1'b1;
                        gate_q <= 8'h00; reason_q <= 8'h37; u_act_q <= 1'b0; st_q <= ST_WAL;
                    end else begin
                        last_n_q        <= r_n;
                        epoch_started_q <= 1'b1;
                        if (trap_latched_q) begin
                            gate_q <= 8'h5A; reason_q <= 8'h21; u_act_q <= 1'b0; st_q <= ST_WAL;
                        end else if (c_decoup) begin
                            trap_latched_q <= 1'b1;
                            gate_q <= 8'h5A; reason_q <= 8'h20; u_act_q <= 1'b0; st_q <= ST_WAL;
                        end else begin
                            st_q <= ST_CH_LOAD;
                        end
                    end
                end

                ST_CH_LOAD: begin
                    b_a     <= abs_a_w[5:0];
                    b_b     <= abs_b_w[5:0];
                    sh_a    <= {8'd0, abs_a_w[5:0]};
                    sh_b    <= {8'd0, abs_b_w[5:0]};
                    neg_ab  <= eff_a_w[7] ^ mux_rz[7];
                    p_aa    <= 14'd0;
                    p_ab    <= 14'd0;
                    p_bb    <= 14'd0;
                    mdu_cnt <= 5'd0;
                    st_q    <= ST_CH_MUL;
                end

                ST_CH_MUL: begin
                    if (b_a[0]) p_aa <= p_aa + sh_a;
                    if (b_b[0]) begin
                        p_ab <= p_ab + sh_a;
                        p_bb <= p_bb + sh_b;
                    end
                    b_a  <= {1'b0, b_a[5:1]};
                    b_b  <= {1'b0, b_b[5:1]};
                    sh_a <= {sh_a[12:0], 1'b0};
                    sh_b <= {sh_b[12:0], 1'b0};
                    if (mdu_cnt == 5'd5) begin
                        st_q <= ST_CH_ACC;
                    end else begin
                        mdu_cnt <= mdu_cnt + 5'd1;
                    end
                end

                ST_CH_ACC: begin
                    acc_kg00 <= acc_kg00 + $signed({2'd0, p_aa});
                    acc_kg01 <= neg_ab ? (acc_kg01 - $signed({2'd0, p_ab})) : (acc_kg01 + $signed({2'd0, p_ab}));
                    acc_kg11 <= acc_kg11 + $signed({2'd0, p_bb});
                    if (ch_idx == 4'd8) begin
                        st_q <= ST_DIFF_A;
                    end else begin
                        ch_idx <= ch_idx + 4'd1;
                        st_q   <= ST_CH_LOAD;
                    end
                end

                ST_DIFF_A: begin
                    kg00_q   <= acc_kg00;
                    kg01_q   <= acc_kg01;
                    kg11_q   <= acc_kg11;
                    diff00_q <= $signed({acc_kg00[15], acc_kg00}) - $signed({r_kref00[15], r_kref00});
                    diff01_q <= $signed({acc_kg01[15], acc_kg01}) - $signed({r_kref01[15], r_kref01});
                    diff11_q <= $signed({acc_kg11[15], acc_kg11}) - $signed({r_kref11[15], r_kref11});
                    st_q     <= ST_DIFF_B;
                end

                ST_DIFF_B: begin
                    b_e00   <= mag00_w[15:0];
                    b_e01   <= mag01_w[15:0];
                    b_e11   <= mag11_w[15:0];
                    a_e00   <= {16'd0, mag00_w[15:0]};
                    a_e01   <= {16'd0, mag01_w[15:0]};
                    a_e11   <= {16'd0, mag11_w[15:0]};
                    sq00_q  <= 32'd0;
                    sq01_q  <= 32'd0;
                    sq11_q  <= 32'd0;
                    mdu_cnt <= 5'd0;
                    st_q    <= ST_NORM_SQ;
                end

                ST_NORM_SQ: begin
                    if (b_e00[0]) sq00_q <= sq00_q + a_e00;
                    if (b_e01[0]) sq01_q <= sq01_q + a_e01;
                    if (b_e11[0]) sq11_q <= sq11_q + a_e11;
                    b_e00 <= {1'b0, b_e00[15:1]};
                    b_e01 <= {1'b0, b_e01[15:1]};
                    b_e11 <= {1'b0, b_e11[15:1]};
                    a_e00 <= {a_e00[30:0], 1'b0};
                    a_e01 <= {a_e01[30:0], 1'b0};
                    a_e11 <= {a_e11[30:0], 1'b0};
                    if (mdu_cnt == 5'd15) begin
                        st_q <= ST_SUM_A;
                    end else begin
                        mdu_cnt <= mdu_cnt + 5'd1;
                    end
                end

                ST_SUM_A: begin
                    sum_diag_q <= {3'd0, sq00_q} + {3'd0, sq11_q};
                    two_sq01_q <= {2'd0, sq01_q, 1'b0};
                    st_q       <= ST_SUM_B;
                end

                ST_SUM_B: begin
                    n_drift_q <= sum_diag_q + two_sq01_q;
                    b_dtau    <= r_d_tau;
                    b_dref    <= r_d_ref;
                    sh_nd     <= {17'd0, sum_diag_q + two_sq01_q};
                    sh_nt1    <= {20'd0, r_n_tau1};
                    sh_nt2    <= {20'd0, r_n_tau2};
                    acc_lhs   <= 52'd0;
                    acc_rhs1  <= 52'd0;
                    acc_rhs2  <= 52'd0;
                    mdu_cnt   <= 5'd0;
                    st_q      <= ST_CROSS;
                end

                ST_CROSS: begin
                    if (b_dtau[0]) acc_lhs <= acc_lhs + sh_nd;
                    if (b_dref[0]) begin
                        acc_rhs1 <= acc_rhs1 + sh_nt1;
                        acc_rhs2 <= acc_rhs2 + sh_nt2;
                    end
                    b_dtau <= {1'b0, b_dtau[15:1]};
                    b_dref <= {1'b0, b_dref[15:1]};
                    sh_nd  <= {sh_nd[50:0], 1'b0};
                    sh_nt1 <= {sh_nt1[50:0], 1'b0};
                    sh_nt2 <= {sh_nt2[50:0], 1'b0};
                    if (mdu_cnt == 5'd15) begin
                        st_q <= ST_CMP;
                    end else begin
                        mdu_cnt <= mdu_cnt + 5'd1;
                    end
                end

                ST_CMP: begin
                    ge_tau2_q <= lhs_gt_r2_hi || (lhs_eq_r2_hi && lhs_ge_r2_lo);
                    ge_tau1_q <= lhs_gt_r1_hi || (lhs_eq_r1_hi && lhs_ge_r1_lo);
                    st_q      <= ST_DECIDE;
                end

                ST_DECIDE: begin
                    if (ge_tau2_q) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h36;
                        u_act_q        <= 1'b0;
                    end else begin
                        zp0 <= rz0; zp1 <= rz1; zp2 <= rz2; zp3 <= rz3; zp4 <= rz4;
                        zp5 <= rz5; zp6 <= rz6; zp7 <= rz7; zp8 <= rz8;
                        has_prev_q <= 1'b1;
                        if (ge_tau1_q) begin
                            gate_q   <= 8'h3C;
                            reason_q <= 8'h10;
                            u_act_q  <= 1'b0;
                        end else if (th_low_q) begin
                            gate_q   <= 8'h3C;
                            reason_q <= 8'h11;
                            u_act_q  <= 1'b0;
                        end else if ((!r_commit_req) || (!r_ext_wit_ok) || (r_wit_tag == 16'd0) || c_ccnt_full) begin
                            gate_q   <= 8'h3C;
                            reason_q <= 8'h12;
                            u_act_q  <= 1'b0;
                        end else begin
                            gate_q         <= 8'hA5;
                            reason_q       <= 8'h01;
                            u_act_q        <= 1'b1;
                            commit_count_q <= commit_count_q + 16'd1;
                        end
                    end
                    st_q <= ST_WAL;
                end

                ST_WAL: begin
                    wal_tag_q   <= wal_next_w;
                    eval_done_q <= 1'b1;
                    st_q        <= ST_IDLE;
                end

                default: st_q <= ST_IDLE;
            endcase
        end
    end

    assign busy             = (st_q != ST_IDLE);
    assign eval_done        = eval_done_q;
    assign gate_out         = gate_q;
    assign reason_out       = reason_q;
    assign u_h2_active_out  = u_act_q;
    assign kill_latched_out = kill_latched_q;
    assign trap_latched_out = trap_latched_q;
    assign commit_count_out = commit_count_q;
    assign kg00_out         = kg00_q;
    assign kg01_out         = kg01_q;
    assign kg11_out         = kg11_q;
    assign n_drift_out      = n_drift_q;
    assign wal_tag_out      = wal_tag_q;
    assign parity_word_out  = {
        gate_q,
        reason_q,
        u_act_q,
        kill_latched_q,
        trap_latched_q,
        1'b0,
        commit_count_q[11:0],
        wal_tag_q
    };

endmodule
`default_nettype wire
