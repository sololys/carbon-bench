/* ============================================================================
 * carbon-bench // Cell 27 — kpphs_boundary_null_sluice.sv
 * Synthesizable Zero-DSP SystemVerilog RTL for Lattice iCE40UP5K @ >= 24.00 MHz
 *
 * Implements:
 *   - 1-cycle emergency KILL quench (1 < o) on barrier pole N_h <= 0, replay,
 *     horizon n > n_star, involution defect, self-witnessing, or copper E-stop.
 *   - Zero-DSP 1-bit shift-register Sym(2) Gram matrix K_gamma = Phi(q)Phi(q)^T.
 *   - Registered convergent step_s(Delta) with exact identity e = mag_d - stp.
 *   - Zero-DSP shift-register Frobenius norm N_O = e00^2 + 2*e01^2 + e11^2.
 *   - Trace-preserving [0/1] Pade POVM weights (W_pass + W_perp == W_tot) and
 *     split 26+26 cross-multiplied threshold check (N_O * D_tol <= N_tol * D_O).
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module kpphs_boundary_null_sluice (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               logic_rst_n,
    input  wire               eval_start,
    input  wire               ext_kill_in,
    input  wire               frame_ext_kill,

    input  wire signed [15:0] phi0,
    input  wire signed [15:0] phi1,
    input  wire        [7:0]  shift_in,
    input  wire               commit_req,
    input  wire               ext_wit_ok,
    input  wire        [15:0] cand_tag,
    input  wire        [15:0] wit_tag,
    input  wire        [15:0] inv_defect,
    input  wire        [15:0] comm_norm,
    input  wire        [31:0] n,
    input  wire        [31:0] n_star,
    input  wire signed [31:0] n_h,
    input  wire        [15:0] d_h,
    input  wire        [15:0] d_o,
    input  wire        [31:0] n_tol,
    input  wire        [15:0] d_tol,
    input  wire        [15:0] n_alpha,
    input  wire        [15:0] d_alpha,
    input  wire               l01_reset_stb,
    input  wire        [31:0] l01_token,

    output wire               busy,
    output wire               eval_done,
    output wire        [7:0]  gate_out,
    output wire        [7:0]  reason_out,
    output wire               commit_out,
    output wire               kill_latched_out,
    output wire               trap_latched_out,
    output wire               null_dom_out,
    output wire        [15:0] commit_count_out,
    output wire signed [15:0] k00_out,
    output wire signed [15:0] k01_out,
    output wire signed [15:0] k11_out,
    output wire        [34:0] n_o_out,
    output wire        [31:0] wal_tag_out,
    output wire        [63:0] parity_word_out
);

    localparam [3:0]
        ST_IDLE     = 4'd0,
        ST_PRE_CMP  = 4'd1,
        ST_PRE      = 4'd2,
        ST_GRAM     = 4'd3,
        ST_STEP_K   = 4'd4,
        ST_DIFF_A   = 4'd5,
        ST_DIFF_B   = 4'd6,
        ST_STEP_STP = 4'd7,
        ST_NORM_SQ  = 4'd8,
        ST_SUM_NO_A = 4'd9,
        ST_SUM_NO_B = 4'd10,
        ST_CROSS    = 4'd11,
        ST_CMP      = 4'd12,
        ST_DECIDE   = 4'd13,
        ST_WAL      = 4'd14;

    logic [3:0]  st_q;
    logic [4:0]  mdu_cnt;
    logic        eval_done_q;

    /* Persistent kernel & sluice state */
    logic signed [15:0] k00_q, k01_q, k11_q;
    logic        [31:0] last_n_q;
    logic               epoch_started_q;
    logic               kill_latched_q;
    logic               trap_latched_q;
    logic        [15:0] commit_count_q;
    logic        [31:0] wal_tag_q;

    logic        [7:0]  gate_q, reason_q;
    logic               commit_q, null_dom_q, is_l01_rec_q;
    logic        [34:0] n_o_q;
    logic        [31:0] wal_sum_a_q;

    /* Latched frame registers */
    logic signed [15:0] r_phi0, r_phi1;
    logic        [7:0]  r_shift;
    logic               r_ext_kill, r_commit_req, r_ext_wit_ok, r_l01_stb;
    logic        [15:0] r_cand_tag, r_wit_tag, r_inv_def, r_comm_norm;
    logic        [31:0] r_n, r_n_star, r_n_tol, r_l01_tok;
    logic signed [31:0] r_n_h;
    logic        [15:0] r_d_h, r_d_o, r_d_tol, r_n_alpha, r_d_alpha;

    /* 1-bit shift-add registers for Gram (0 barrel shifters) */
    logic        [7:0]  b_p0, b_p1;
    logic        [15:0] a_p0, a_p1;
    logic               neg_phi01;
    logic        [15:0] acc_g00, acc_g01, acc_g11;
    logic signed [15:0] g00_s, g01_s, g11_s;

    /* Pipelined relaxation registers (<= 1 carry chain per cycle) */
    logic signed [16:0] diff00_q, diff01_q, diff11_q;
    logic        [16:0] mag_d00, mag_d01, mag_d11;
    logic               neg_d00, neg_d01, neg_d11;
    logic        [15:0] stp00_q, stp01_q, stp11_q;
    logic signed [15:0] kc00_q, kc01_q, kc11_q;

    /* 1-bit shift-add registers for Frobenius squaring (0 barrel shifters) */
    logic        [15:0] b_e00, b_e01, b_e11;
    logic        [31:0] a_e00, a_e01, a_e11;
    logic        [31:0] sq00_q, sq01_q, sq11_q;
    logic        [34:0] sum_diag_q, two_sq01_q;

    /* 1-bit shift-add registers for rational cross-multiplication (0 barrel shifters) */
    logic        [15:0] b_dtol, b_do, b_nalp;
    logic        [51:0] sh_no, sh_ntol;
    logic        [31:0] sh_dalp;
    logic        [51:0] acc_lhs_tol, acc_rhs_tol, acc_w_perp;
    logic        [31:0] acc_w_pass;
    logic               tol_ok_q, null_gt_q;
    logic               c_l01_tok, c_n_gt_last, c_replay, c_horizon, c_dh_ok, c_ccnt_full;
    logic               c_bad_param, c_pole, c_inv, c_self_wit;

    /* Split 26+26 comparators in ST_CMP */
    wire lhs_hi_lt = (acc_lhs_tol[51:26] <  acc_rhs_tol[51:26]);
    wire lhs_hi_eq = (acc_lhs_tol[51:26] == acc_rhs_tol[51:26]);
    wire lhs_lo_le = (acc_lhs_tol[25:0]  <= acc_rhs_tol[25:0]);

    wire wp_hi_nz  = (acc_w_perp[51:32] != 20'd0);
    wire wp_lo_gt  = (acc_w_perp[31:0]  >  acc_w_pass);

    wire l01_tok_ok = (r_l01_tok == 32'h5249_534F);
    wire n_gt_last  = (!epoch_started_q) || (r_n > last_n_q);
    wire l01_all_ok = c_l01_tok && c_n_gt_last && (!c_horizon) && (!c_pole) && c_dh_ok;

    wire [16:0] sh_d00_w = mag_d00 >> r_shift[2:0];
    wire [16:0] sh_d01_w = mag_d01 >> r_shift[2:0];
    wire [16:0] sh_d11_w = mag_d11 >> r_shift[2:0];

    /* WAL mix_in in ST_WAL (single 32-bit adder: wal_sum_a_q + mix_in) */
    wire [31:0] ku00_w = {16'd0, k00_q};
    wire [31:0] ku01_w = {16'd0, k01_q};
    wire [31:0] ku11_w = {16'd0, k11_q};
    wire [31:0] mix_in_w = r_n
        ^ {gate_q, 24'd0}
        ^ {8'd0, reason_q, 16'd0}
        ^ {16'd0, n_o_q[15:0]}
        ^ (ku00_w ^ {ku01_w[26:0], 5'd0} ^ {ku11_w[21:0], 10'd0})
        ^ (is_l01_rec_q ? 32'h5249_534F : 32'd0);
    wire [31:0] s32_w      = wal_sum_a_q + mix_in_w;
    wire [31:0] rot7_w     = {s32_w[24:0], s32_w[31:25]};
    wire [31:0] wal_next_w = rot7_w ^ {11'd0, s32_w[31:11]};

    wire [7:0] init_abs_p0 = r_phi0[15] ? (-r_phi0[7:0]) : r_phi0[7:0];
    wire [7:0] init_abs_p1 = r_phi1[15] ? (-r_phi1[7:0]) : r_phi1[7:0];

    wire [15:0] init_e00 = mag_d00[15:0] - stp00_q;
    wire [15:0] init_e01 = mag_d01[15:0] - stp01_q;
    wire [15:0] init_e11 = mag_d11[15:0] - stp11_q;

    always_ff @(posedge clk) begin
        if (!rst_n || !logic_rst_n) begin
            st_q            <= ST_IDLE;
            mdu_cnt         <= 5'd0;
            eval_done_q     <= 1'b0;
            k00_q           <= 16'sd0;
            k01_q           <= 16'sd0;
            k11_q           <= 16'sd0;
            last_n_q        <= 32'd0;
            epoch_started_q <= 1'b0;
            kill_latched_q  <= 1'b0;
            trap_latched_q  <= 1'b0;
            commit_count_q  <= 16'd0;
            wal_tag_q       <= 32'h4B50_5048;
            gate_q          <= 8'h3C;
            reason_q        <= 8'h00;
            commit_q        <= 1'b0;
            null_dom_q      <= 1'b0;
            is_l01_rec_q    <= 1'b0;
            n_o_q           <= 35'd0;
            wal_sum_a_q     <= 32'd0;
            r_phi0 <= 16'sd0; r_phi1 <= 16'sd0; r_shift <= 8'd1;
            r_ext_kill <= 1'b0; r_commit_req <= 1'b0; r_ext_wit_ok <= 1'b0; r_l01_stb <= 1'b0;
            r_cand_tag <= 16'd0; r_wit_tag <= 16'd0; r_inv_def <= 16'd0; r_comm_norm <= 16'd0;
            r_n <= 32'd0; r_n_star <= 32'd0; r_n_tol <= 32'd0; r_l01_tok <= 32'd0;
            r_n_h <= 32'sd0;
            r_d_h <= 16'd1; r_d_o <= 16'd1; r_d_tol <= 16'd1; r_n_alpha <= 16'd0; r_d_alpha <= 16'd1;
            b_p0 <= 8'd0; b_p1 <= 8'd0; a_p0 <= 16'd0; a_p1 <= 16'd0; neg_phi01 <= 1'b0;
            acc_g00 <= 16'd0; acc_g01 <= 16'd0; acc_g11 <= 16'd0;
            g00_s <= 16'sd0; g01_s <= 16'sd0; g11_s <= 16'sd0;
            diff00_q <= 17'sd0; diff01_q <= 17'sd0; diff11_q <= 17'sd0;
            mag_d00 <= 17'd0; mag_d01 <= 17'd0; mag_d11 <= 17'd0;
            neg_d00 <= 1'b0; neg_d01 <= 1'b0; neg_d11 <= 1'b0;
            stp00_q <= 16'd0; stp01_q <= 16'd0; stp11_q <= 16'd0;
            kc00_q <= 16'sd0; kc01_q <= 16'sd0; kc11_q <= 16'sd0;
            b_e00 <= 16'd0; b_e01 <= 16'd0; b_e11 <= 16'd0;
            a_e00 <= 32'd0; a_e01 <= 32'd0; a_e11 <= 32'd0;
            sq00_q <= 32'd0; sq01_q <= 32'd0; sq11_q <= 32'd0;
            sum_diag_q <= 35'd0; two_sq01_q <= 35'd0;
            b_dtol <= 16'd0; b_do <= 16'd0; b_nalp <= 16'd0;
            sh_no <= 52'd0; sh_ntol <= 52'd0; sh_dalp <= 32'd0;
            acc_lhs_tol <= 52'd0; acc_rhs_tol <= 52'd0; acc_w_perp <= 52'd0;
            acc_w_pass <= 32'd0; tol_ok_q <= 1'b0; null_gt_q <= 1'b0;
            c_l01_tok <= 1'b0; c_n_gt_last <= 1'b0; c_replay <= 1'b0; c_horizon <= 1'b0;
            c_dh_ok <= 1'b0; c_ccnt_full <= 1'b0;
            c_bad_param <= 1'b0; c_pole <= 1'b0; c_inv <= 1'b0; c_self_wit <= 1'b0;
        end else if (ext_kill_in) begin
            eval_done_q    <= 1'b0;
            st_q           <= ST_IDLE;
            kill_latched_q <= 1'b1;
            gate_q         <= 8'h00;
            reason_q       <= 8'h31;
            commit_q       <= 1'b0;
        end else begin
            eval_done_q <= 1'b0;

            case (st_q)
                ST_IDLE: begin
                    if (eval_start) begin
                        r_phi0       <= phi0;
                        r_phi1       <= phi1;
                        r_shift      <= shift_in;
                        r_ext_kill   <= frame_ext_kill;
                        r_commit_req <= commit_req;
                        r_ext_wit_ok <= ext_wit_ok;
                        r_cand_tag   <= cand_tag;
                        r_wit_tag    <= wit_tag;
                        r_inv_def    <= inv_defect;
                        r_comm_norm  <= comm_norm;
                        r_n          <= n;
                        r_n_star     <= n_star;
                        r_n_h        <= n_h;
                        r_d_h        <= d_h;
                        r_d_o        <= d_o;
                        r_n_tol      <= n_tol;
                        r_d_tol      <= d_tol;
                        r_n_alpha    <= n_alpha;
                        r_d_alpha    <= d_alpha;
                        r_l01_stb    <= l01_reset_stb;
                        r_l01_tok    <= l01_token;
                        wal_sum_a_q  <= wal_tag_q + 32'h9E37_79B9;
                        is_l01_rec_q <= 1'b0;
                        n_o_q        <= 35'd0;
                        st_q         <= ST_PRE_CMP;
                    end
                end

                ST_PRE_CMP: begin
                    c_l01_tok   <= l01_tok_ok;
                    c_n_gt_last <= n_gt_last;
                    c_replay    <= epoch_started_q && (r_n <= last_n_q);
                    c_horizon   <= (r_n > r_n_star);
                    c_dh_ok     <= (r_d_h != 16'd0);
                    c_ccnt_full <= (commit_count_q == 16'hFFFF);
                    c_bad_param <= (r_shift == 8'd0) || (r_shift > 8'd7) ||
                                   (r_d_o == 16'd0) || (r_d_tol == 16'd0) ||
                                   (r_d_alpha == 16'd0) || (r_d_h == 16'd0) ||
                                   (r_phi0 < -16'sd180) || (r_phi0 > 16'sd180) ||
                                   (r_phi1 < -16'sd180) || (r_phi1 > 16'sd180);
                    c_pole      <= (r_n_h <= 32'sd0);
                    c_inv       <= (r_inv_def != 16'd0);
                    c_self_wit  <= (r_wit_tag != 16'd0) && (r_wit_tag == r_cand_tag);
                    b_p0        <= init_abs_p0;
                    b_p1        <= init_abs_p1;
                    a_p0        <= {8'd0, init_abs_p0};
                    a_p1        <= {8'd0, init_abs_p1};
                    neg_phi01   <= r_phi0[15] ^ r_phi1[15];
                    acc_g00     <= 16'd0;
                    acc_g01     <= 16'd0;
                    acc_g11     <= 16'd0;
                    mdu_cnt     <= 5'd0;
                    st_q        <= ST_PRE;
                end

                ST_PRE: begin
                    if (r_ext_kill) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h31;
                        commit_q       <= 1'b0;
                        null_dom_q     <= 1'b0;
                        st_q           <= ST_WAL;
                    end else if (r_l01_stb) begin
                        if (l01_all_ok) begin
                            kill_latched_q  <= 1'b0;
                            trap_latched_q  <= 1'b0;
                            k00_q           <= 16'sd0;
                            k01_q           <= 16'sd0;
                            k11_q           <= 16'sd0;
                            last_n_q        <= r_n;
                            epoch_started_q <= 1'b1;
                            gate_q          <= 8'h3C;
                            reason_q        <= 8'h02;
                            commit_q        <= 1'b0;
                            null_dom_q      <= 1'b0;
                            is_l01_rec_q    <= 1'b1;
                            st_q            <= ST_WAL;
                        end else begin
                            kill_latched_q  <= 1'b1;
                            gate_q          <= 8'h00;
                            reason_q        <= 8'h38;
                            commit_q        <= 1'b0;
                            null_dom_q      <= 1'b0;
                            st_q            <= ST_WAL;
                        end
                    end else if (kill_latched_q) begin
                        gate_q     <= 8'h00;
                        reason_q   <= 8'h30;
                        commit_q   <= 1'b0;
                        null_dom_q <= 1'b0;
                        st_q       <= ST_WAL;
                    end else if (c_replay) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h32;
                        commit_q       <= 1'b0;
                        null_dom_q     <= 1'b0;
                        st_q           <= ST_WAL;
                    end else if (c_horizon) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h33;
                        commit_q       <= 1'b0;
                        null_dom_q     <= 1'b0;
                        st_q           <= ST_WAL;
                    end else if (c_bad_param) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h37;
                        commit_q       <= 1'b0;
                        null_dom_q     <= 1'b0;
                        st_q           <= ST_WAL;
                    end else if (c_pole) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h34;
                        commit_q       <= 1'b0;
                        null_dom_q     <= 1'b0;
                        st_q           <= ST_WAL;
                    end else if (c_inv) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h35;
                        commit_q       <= 1'b0;
                        null_dom_q     <= 1'b0;
                        st_q           <= ST_WAL;
                    end else if (c_self_wit) begin
                        kill_latched_q <= 1'b1;
                        gate_q         <= 8'h00;
                        reason_q       <= 8'h36;
                        commit_q       <= 1'b0;
                        null_dom_q     <= 1'b0;
                        st_q           <= ST_WAL;
                    end else begin
                        last_n_q        <= r_n;
                        epoch_started_q <= 1'b1;
                        if (trap_latched_q) begin
                            gate_q     <= 8'h5A;
                            reason_q   <= 8'h21;
                            commit_q   <= 1'b0;
                            null_dom_q <= 1'b0;
                            st_q       <= ST_WAL;
                        end else begin
                            st_q <= ST_GRAM;
                        end
                    end
                end

                ST_GRAM: begin
                    if (b_p0[0]) acc_g00 <= acc_g00 + a_p0;
                    if (b_p1[0]) begin
                        acc_g01 <= acc_g01 + a_p0;
                        acc_g11 <= acc_g11 + a_p1;
                    end
                    b_p0 <= {1'b0, b_p0[7:1]};
                    b_p1 <= {1'b0, b_p1[7:1]};
                    a_p0 <= {a_p0[14:0], 1'b0};
                    a_p1 <= {a_p1[14:0], 1'b0};
                    if (mdu_cnt == 5'd7) begin
                        st_q <= ST_STEP_K;
                    end else begin
                        mdu_cnt <= mdu_cnt + 5'd1;
                    end
                end

                ST_STEP_K: begin
                    g00_s <= $signed(acc_g00);
                    g01_s <= neg_phi01 ? (-$signed(acc_g01)) : $signed(acc_g01);
                    g11_s <= $signed(acc_g11);
                    st_q  <= ST_DIFF_A;
                end

                ST_DIFF_A: begin
                    diff00_q <= $signed({g00_s[15], g00_s}) - $signed({k00_q[15], k00_q});
                    diff01_q <= $signed({g01_s[15], g01_s}) - $signed({k01_q[15], k01_q});
                    diff11_q <= $signed({g11_s[15], g11_s}) - $signed({k11_q[15], k11_q});
                    st_q     <= ST_DIFF_B;
                end

                ST_DIFF_B: begin
                    neg_d00 <= diff00_q[16];
                    neg_d01 <= diff01_q[16];
                    neg_d11 <= diff11_q[16];
                    mag_d00 <= diff00_q[16] ? (-diff00_q) : diff00_q;
                    mag_d01 <= diff01_q[16] ? (-diff01_q) : diff01_q;
                    mag_d11 <= diff11_q[16] ? (-diff11_q) : diff11_q;
                    st_q    <= ST_STEP_STP;
                end

                ST_STEP_STP: begin
                    stp00_q <= (mag_d00 == 17'd0) ? 16'd0 : ((sh_d00_w == 17'd0) ? 16'd1 : sh_d00_w[15:0]);
                    stp01_q <= (mag_d01 == 17'd0) ? 16'd0 : ((sh_d01_w == 17'd0) ? 16'd1 : sh_d01_w[15:0]);
                    stp11_q <= (mag_d11 == 17'd0) ? 16'd0 : ((sh_d11_w == 17'd0) ? 16'd1 : sh_d11_w[15:0]);
                    mdu_cnt <= 5'd16;
                    st_q    <= ST_NORM_SQ;
                end

                ST_NORM_SQ: begin
                    if (mdu_cnt == 5'd16) begin
                        kc00_q  <= neg_d00 ? (k00_q - $signed({1'b0, stp00_q})) : (k00_q + $signed({1'b0, stp00_q}));
                        kc01_q  <= neg_d01 ? (k01_q - $signed({1'b0, stp01_q})) : (k01_q + $signed({1'b0, stp01_q}));
                        kc11_q  <= neg_d11 ? (k11_q - $signed({1'b0, stp11_q})) : (k11_q + $signed({1'b0, stp11_q}));
                        b_e00   <= init_e00;
                        b_e01   <= init_e01;
                        b_e11   <= init_e11;
                        a_e00   <= {16'd0, init_e00};
                        a_e01   <= {16'd0, init_e01};
                        a_e11   <= {16'd0, init_e11};
                        sq00_q  <= 32'd0;
                        sq01_q  <= 32'd0;
                        sq11_q  <= 32'd0;
                        mdu_cnt <= 5'd0;
                    end else begin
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
                            st_q <= ST_SUM_NO_A;
                        end else begin
                            mdu_cnt <= mdu_cnt + 5'd1;
                        end
                    end
                end

                ST_SUM_NO_A: begin
                    sum_diag_q <= {3'd0, sq00_q} + {3'd0, sq11_q};
                    two_sq01_q <= {2'd0, sq01_q, 1'b0};
                    st_q       <= ST_SUM_NO_B;
                end

                ST_SUM_NO_B: begin
                    n_o_q       <= sum_diag_q + two_sq01_q;
                    b_dtol      <= r_d_tol;
                    b_do        <= r_d_o;
                    b_nalp      <= r_n_alpha;
                    sh_no       <= {17'd0, sum_diag_q + two_sq01_q};
                    sh_ntol     <= {20'd0, r_n_tol};
                    sh_dalp     <= {16'd0, r_d_alpha};
                    acc_lhs_tol <= 52'd0;
                    acc_rhs_tol <= 52'd0;
                    acc_w_perp  <= 52'd0;
                    acc_w_pass  <= 32'd0;
                    mdu_cnt     <= 5'd0;
                    st_q        <= ST_CROSS;
                end

                ST_CROSS: begin
                    if (b_dtol[0]) acc_lhs_tol <= acc_lhs_tol + sh_no;
                    if (b_do[0])   acc_rhs_tol <= acc_rhs_tol + sh_ntol;
                    if (b_nalp[0]) acc_w_perp  <= acc_w_perp  + sh_no;
                    if (b_do[0])   acc_w_pass  <= acc_w_pass  + sh_dalp;
                    b_dtol  <= {1'b0, b_dtol[15:1]};
                    b_do    <= {1'b0, b_do[15:1]};
                    b_nalp  <= {1'b0, b_nalp[15:1]};
                    sh_no   <= {sh_no[50:0], 1'b0};
                    sh_ntol <= {sh_ntol[50:0], 1'b0};
                    sh_dalp <= {sh_dalp[30:0], 1'b0};
                    if (mdu_cnt == 5'd15) begin
                        st_q <= ST_CMP;
                    end else begin
                        mdu_cnt <= mdu_cnt + 5'd1;
                    end
                end

                ST_CMP: begin
                    tol_ok_q  <= lhs_hi_lt || (lhs_hi_eq && lhs_lo_le);
                    null_gt_q <= wp_hi_nz  || wp_lo_gt;
                    st_q      <= ST_DECIDE;
                end

                ST_DECIDE: begin
                    null_dom_q <= null_gt_q;
                    if ((n_o_q != 35'd0) && (r_comm_norm == 16'd0)) begin
                        trap_latched_q <= 1'b1;
                        gate_q         <= 8'h5A;
                        reason_q       <= 8'h20;
                        commit_q       <= 1'b0;
                    end else begin
                        k00_q <= kc00_q;
                        k01_q <= kc01_q;
                        k11_q <= kc11_q;
                        if (!tol_ok_q) begin
                            gate_q   <= 8'h3C;
                            reason_q <= 8'h10;
                            commit_q <= 1'b0;
                        end else if ((!r_commit_req) || (!r_ext_wit_ok) || (r_wit_tag == 16'd0) || c_ccnt_full) begin
                            gate_q   <= 8'h3C;
                            reason_q <= 8'h11;
                            commit_q <= 1'b0;
                        end else begin
                            gate_q         <= 8'hA5;
                            reason_q       <= 8'h01;
                            commit_q       <= 1'b1;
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
    assign commit_out       = commit_q;
    assign kill_latched_out = kill_latched_q;
    assign trap_latched_out = trap_latched_q;
    assign null_dom_out     = null_dom_q;
    assign commit_count_out = commit_count_q;
    assign k00_out          = k00_q;
    assign k01_out          = k01_q;
    assign k11_out          = k11_q;
    assign n_o_out          = n_o_q;
    assign wal_tag_out      = wal_tag_q;
    assign parity_word_out  = {
        gate_q,
        reason_q,
        commit_q,
        kill_latched_q,
        trap_latched_q,
        null_dom_q,
        commit_count_q[11:0],
        wal_tag_q
    };

endmodule
`default_nettype wire
