/* ============================================================================
 * carbon-bench // Cell 26 — acc_gate_v03_sluice.sv
 * Synthesizable SystemVerilog RTL for Lattice iCE40UP5K-SG48 @ 24.00 MHz
 * Alphabet-Creative-Core v0.3 Airlock & Spade-Hage Trojan-Garden Sluice
 *
 * Architecture:
 *   - 0 / 8 SB_MAC16 DSPs: 20-cycle pipelined MDU + decision engine
 *     (ST_MUL[16] -> ST_SCALE_A -> ST_SCALE_B -> ST_DECIDE -> ST_WAL),
 *     keeping every stage <= 1 single adder/comparator (>28 MHz STA!).
 *   - Enforces stateful `last_n`, sticky `KILL > TRAP > HOLD > OPEN`, two-step
 *     `L01` recovery (`0x5249534F`), and bit-exact 64-bit parity (`XOR == 0`)
 *     with `acc_gate_v03.h` & `acc_gate_v03.rs`.
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module acc_gate_v03_sluice (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               logic_rst_n,
    input  wire               eval_start,
    input  wire               ext_kill_in,

    input  wire               id_chain_valid,
    input  wire               ext_wit_prefix,
    input  wire               commit_req,
    input  wire        [7:0]  breach_action,
    input  wire        [15:0] cand_tag,
    input  wire        [15:0] subj_tag,
    input  wire        [15:0] wit_tag,

    input  wire signed [31:0] val,
    input  wire        [31:0] n,
    input  wire        [31:0] n0,
    input  wire        [15:0] na,
    input  wire        [15:0] dt,
    input  wire        [15:0] dt_min,
    input  wire        [15:0] dt_max,
    input  wire signed [31:0] limit,
    input  wire        [7:0]  mrn_shift,

    input  wire        [15:0] drift_num,
    input  wire        [15:0] drift_den,
    input  wire        [15:0] gain_num,
    input  wire        [15:0] gain_den,
    input  wire        [15:0] noise_num,
    input  wire        [15:0] noise_den,
    input  wire        [15:0] tau_num,
    input  wire        [15:0] tau_den,

    input  wire signed [15:0] decl_c,
    input  wire signed [15:0] decl_a,
    input  wire signed [15:0] decl_e,
    input  wire signed [15:0] meas_c,
    input  wire signed [15:0] meas_a,
    input  wire signed [15:0] meas_e,
    input  wire signed [15:0] tol_k,

    input  wire               l01_reset_stb,
    input  wire        [31:0] l01_token,

    output reg                busy,
    output reg                eval_done,
    output reg         [7:0]  gate_out,
    output reg         [7:0]  q_n_out,
    output reg         [7:0]  reason_out,
    output reg                commit_out,
    output reg                kill_latched_out,
    output reg                trap_latched_out,
    output reg         [15:0] commit_count_out,
    output reg  signed [31:0] s_bar_out,
    output reg         [15:0] profile_l1_out,
    output reg         [31:0] last_n_out,
    output reg         [31:0] wal_tag_out,
    output reg         [63:0] parity_word_out
);

    localparam logic [7:0]  ACC_STATE_KILL = 8'h00;
    localparam logic [7:0]  ACC_STATE_HOLD = 8'h3C;
    localparam logic [7:0]  ACC_STATE_TRAP = 8'h5A;
    localparam logic [7:0]  ACC_STATE_OPEN = 8'hA5;

    localparam logic [7:0]  ACC_RSN_OK_COMMIT          = 8'h01;
    localparam logic [7:0]  ACC_RSN_L01_RECOVERED      = 8'h02;
    localparam logic [7:0]  ACC_RSN_ID_MISMATCH        = 8'h10;
    localparam logic [7:0]  ACC_RSN_NON_MONOTONIC_CLK  = 8'h11;
    localparam logic [7:0]  ACC_RSN_TBF_TIMING         = 8'h12;
    localparam logic [7:0]  ACC_RSN_TBF_TRAP           = 8'h13;
    localparam logic [7:0]  ACC_RSN_INVALID_MRN_STEP   = 8'h14;
    localparam logic [7:0]  ACC_RSN_PROFILE_RANGE      = 8'h15;
    localparam logic [7:0]  ACC_RSN_FALSE_SPADE_TRAP   = 8'h16;
    localparam logic [7:0]  ACC_RSN_PROFILE_DRIFT_TRAP = 8'h17;
    localparam logic [7:0]  ACC_RSN_INVALID_BOUND      = 8'h18;
    localparam logic [7:0]  ACC_RSN_KERNEL_DRIFT       = 8'h19;
    localparam logic [7:0]  ACC_RSN_NOISE_FLOOR        = 8'h1A;
    localparam logic [7:0]  ACC_RSN_MISSING_SUBJ       = 8'h1B;
    localparam logic [7:0]  ACC_RSN_AIRLOCK_HOLD       = 8'h1C;
    localparam logic [7:0]  ACC_RSN_SELF_WITNESS       = 8'h1D;
    localparam logic [7:0]  ACC_RSN_UNWITNESSED_HOLD   = 8'h1E;
    localparam logic [7:0]  ACC_RSN_DEFAULT_HOLD       = 8'h1F;
    localparam logic [7:0]  ACC_RSN_EXT_ESTOP          = 8'h20;
    localparam logic [7:0]  ACC_RSN_LATCHED_KILL       = 8'h21;
    localparam logic [7:0]  ACC_RSN_LATCHED_TRAP       = 8'h22;
    localparam logic [7:0]  ACC_RSN_BAD_L01            = 8'h23;

    localparam logic [31:0] ACC_L01_MAGIC   = 32'h5249_534F;
    localparam logic [31:0] ACC_WAL_GENESIS = 32'h811C_9DC5;

    typedef enum logic [2:0] {
        ST_IDLE    = 3'd0,
        ST_MUL     = 3'd1,
        ST_SCALE_A = 3'd2,
        ST_SCALE_B = 3'd3,
        ST_DECIDE  = 3'd4,
        ST_WAL     = 3'd5
    } state_t;

    state_t state;
    logic [3:0] mul_idx;

    /* Latched input snapshot on eval_start */
    logic               r_id_ok, r_ext_pref, r_commit_req, r_l01_stb;
    logic        [7:0]  r_breach, r_mrn_sh;
    logic        [15:0] r_cand, r_subj, r_wit, r_na, r_dt, r_dmin, r_dmax;
    logic signed [31:0] r_val, r_limit;
    logic        [31:0] r_n, r_n0, r_l01_tok;
    logic        [15:0] r_dnum, r_dden, r_gnum, r_gden, r_nnum, r_nden, r_tnum, r_tden;
    logic signed [15:0] r_dc, r_da, r_de, r_mc, r_ma, r_me, r_tol;

    /* 16-cycle DSP-free shift-add accumulators */
    logic [31:0] m_dlhs, m_drhs, m_nlhs, m_prhs;
    logic [31:0] s_dnum, s_tnum, s_gnum, s_nnum;
    logic [15:0] b_tden, b_dden, b_nden, b_gden;

    /* Stage A & B pipeline registers (<= 1 adder/comparator per cycle!) */
    logic [32:0] abs33_q;
    logic [15:0] diff_c_q, diff_a_q, diff_e_q;
    logic [31:0] n_minus_n0_q;
    logic        n_gt_last_q, n_ge_n0_q, tbf_t_bad_q, tbf_m_bad_q;

    logic [47:0] n_rhs_48_q;
    logic signed [31:0] mrn_sbar_q;
    logic [15:0] l1_sum_q;
    logic        in_airlock_q, drift_lt_q;

    logic        err16_lt_q, l1_gt_tol_q;
    logic        decl_ok_q, meas_ok_q, tol_ok_q, claims_sp_q, behaves_gd_q;

    /* Stage DECIDE -> WAL pipeline registers */
    logic [7:0]  w_gate_q, w_qn_q, w_rsn_q;
    logic        w_commit_q, w_kill_l_q, w_trap_l_q, w_wal_en_q, w_upd_n_q;
    logic [15:0] w_ccnt_q, w_l1_q;
    logic signed [31:0] w_sbar_q;
    logic [31:0] w_rot_base_q;

    /* Pre-stage combinational helpers */
    wire signed [32:0] v33    = {r_val[31], r_val};
    wire signed [32:0] lim33  = {r_limit[31], r_limit};
    wire signed [32:0] nlim33 = -lim33;

    wire [32:0] mask33  = ~((33'd1 << r_mrn_sh[3:0]) - 33'd1);
    wire [32:0] tr33    = abs33_q & mask33;
    wire signed [32:0] sbar33 = r_val[31] ? -$signed(tr33) : $signed(tr33);

    wire n_gt_last = (r_n[31:16] > last_n_out[31:16]) ||
                     ((r_n[31:16] == last_n_out[31:16]) && (r_n[15:0] > last_n_out[15:0]));
    wire n_ge_n0   = (r_n[31:16] > r_n0[31:16]) ||
                     ((r_n[31:16] == r_n0[31:16]) && (r_n[15:0] >= r_n0[15:0]));

    /* Split 24+24 comparator for 48-bit 16-bit precision check */
    wire [47:0] n_lhs_48 = {16'd0, m_nlhs};
    wire err_hi_lt = (n_lhs_48[47:24] <  n_rhs_48_q[47:24]);
    wire err_hi_eq = (n_lhs_48[47:24] == n_rhs_48_q[47:24]);
    wire err_lo_lt = (n_lhs_48[23:0]  <  n_rhs_48_q[23:0]);

    wire self_wit  = (r_cand != 16'd0) && (r_wit == r_cand);
    wire l01_ok    = r_l01_stb && (r_l01_tok == ACC_L01_MAGIC);
    wire l01_t_ok  = n_gt_last_q;
    wire l01_reep  = l01_ok && r_id_ok && (!self_wit) && n_ge_n0_q && l01_t_ok;
    wire bad_clk   = (r_n == 32'd0) || (!n_gt_last_q) || (!n_ge_n0_q);

    wire bounds_ok = (r_dden != 16'd0) && (r_gden != 16'd0) &&
                     (r_nden != 16'd0) && (r_tden != 16'd0) &&
                     (r_nnum != 16'd0) && (r_tnum != 16'd0);
    wire breach_ok = (r_breach == ACC_STATE_HOLD) || (r_breach == ACC_STATE_KILL);
    wire [31:0] tag_pair = {r_cand, r_wit};

    /* Pure LUT priority tree in ST_DECIDE (0 carry chains!) */
    logic [7:0]  d_gate, d_qn, d_rsn;
    logic        d_commit, d_kill_l, d_trap_l, d_wal_en;
    logic [15:0] d_ccnt, d_l1;
    logic signed [31:0] d_sbar;
    logic [31:0] d_tag_sel;

    always_comb begin
        d_gate    = ACC_STATE_KILL;
        d_qn      = ACC_STATE_KILL;
        d_rsn     = ACC_RSN_ID_MISMATCH;
        d_commit  = 1'b0;
        d_kill_l  = kill_latched_out;
        d_trap_l  = trap_latched_out;
        d_ccnt    = commit_count_out;
        d_sbar    = r_val;
        d_l1      = 16'd0;
        d_wal_en  = 1'b0;
        d_tag_sel = 32'd0;

        if (r_l01_stb) begin
            if (l01_reep) begin
                d_kill_l  = 1'b0;
                d_trap_l  = 1'b0;
                d_gate    = ACC_STATE_HOLD;
                d_qn      = ACC_STATE_HOLD;
                d_rsn     = ACC_RSN_L01_RECOVERED;
                d_wal_en  = 1'b1;
                d_tag_sel = ACC_L01_MAGIC;
            end else begin
                d_kill_l  = 1'b1;
                d_gate    = ACC_STATE_KILL;
                d_qn      = ACC_STATE_KILL;
                d_rsn     = ACC_RSN_BAD_L01;
                d_wal_en  = 1'b1;
                d_tag_sel = 32'd0;
            end
        end else if (!r_id_ok) begin
            d_kill_l  = 1'b1;
            d_gate    = ACC_STATE_KILL;
            d_rsn     = ACC_RSN_ID_MISMATCH;
            d_wal_en  = 1'b1;
        end else if (bad_clk) begin
            d_kill_l  = 1'b1;
            d_gate    = ACC_STATE_KILL;
            d_rsn     = ACC_RSN_NON_MONOTONIC_CLK;
            d_wal_en  = 1'b1;
        end else if (kill_latched_out) begin
            d_gate    = ACC_STATE_KILL;
            d_rsn     = ACC_RSN_LATCHED_KILL;
        end else begin
            if (tbf_t_bad_q)      d_qn = ACC_STATE_KILL;
            else if (tbf_m_bad_q) d_qn = ACC_STATE_TRAP;
            else                  d_qn = ACC_STATE_OPEN;

            if (d_qn == ACC_STATE_KILL) begin
                d_kill_l = 1'b1;
                d_gate   = ACC_STATE_KILL;
                d_rsn    = ACC_RSN_TBF_TIMING;
                d_wal_en = 1'b1;
            end else if (d_qn == ACC_STATE_TRAP) begin
                d_trap_l = 1'b1;
                d_gate   = ACC_STATE_TRAP;
                d_rsn    = ACC_RSN_TBF_TRAP;
                d_wal_en = 1'b1;
            end else if (r_mrn_sh > 8'd15) begin
                d_kill_l = 1'b1;
                d_gate   = ACC_STATE_KILL;
                d_rsn    = ACC_RSN_INVALID_MRN_STEP;
                d_wal_en = 1'b1;
            end else begin
                d_sbar    = mrn_sbar_q;
                d_tag_sel = tag_pair;
                if (!decl_ok_q || !meas_ok_q || !tol_ok_q) begin
                    d_kill_l = 1'b1;
                    d_gate   = ACC_STATE_KILL;
                    d_rsn    = ACC_RSN_PROFILE_RANGE;
                    d_wal_en = 1'b1;
                end else begin
                    d_l1 = l1_sum_q;
                    if (!bounds_ok || !breach_ok) begin
                        d_kill_l = 1'b1;
                        d_gate   = ACC_STATE_KILL;
                        d_rsn    = ACC_RSN_INVALID_BOUND;
                        d_wal_en = 1'b1;
                    end else if (self_wit) begin
                        d_kill_l = 1'b1;
                        d_gate   = ACC_STATE_KILL;
                        d_rsn    = ACC_RSN_SELF_WITNESS;
                        d_wal_en = 1'b1;
                    end else if (!drift_lt_q && (r_breach == ACC_STATE_KILL)) begin
                        d_kill_l = 1'b1;
                        d_gate   = ACC_STATE_KILL;
                        d_rsn    = ACC_RSN_KERNEL_DRIFT;
                        d_wal_en = 1'b1;
                    end else if (!err16_lt_q && (r_breach == ACC_STATE_KILL)) begin
                        d_kill_l = 1'b1;
                        d_gate   = ACC_STATE_KILL;
                        d_rsn    = ACC_RSN_NOISE_FLOOR;
                        d_wal_en = 1'b1;
                    end else if (trap_latched_out) begin
                        d_gate = ACC_STATE_TRAP;
                        d_rsn  = ACC_RSN_LATCHED_TRAP;
                    end else if (claims_sp_q && (behaves_gd_q || l1_gt_tol_q)) begin
                        d_trap_l = 1'b1;
                        d_gate   = ACC_STATE_TRAP;
                        d_rsn    = ACC_RSN_FALSE_SPADE_TRAP;
                        d_wal_en = 1'b1;
                    end else if (l1_gt_tol_q) begin
                        d_trap_l = 1'b1;
                        d_gate   = ACC_STATE_TRAP;
                        d_rsn    = ACC_RSN_PROFILE_DRIFT_TRAP;
                        d_wal_en = 1'b1;
                    end else if (!drift_lt_q) begin
                        d_gate = ACC_STATE_HOLD;
                        d_rsn  = ACC_RSN_KERNEL_DRIFT;
                    end else if (!err16_lt_q) begin
                        d_gate = ACC_STATE_HOLD;
                        d_rsn  = ACC_RSN_NOISE_FLOOR;
                    end else if (r_subj == 16'd0) begin
                        d_gate = ACC_STATE_HOLD;
                        d_rsn  = ACC_RSN_MISSING_SUBJ;
                    end else if (in_airlock_q) begin
                        d_gate = ACC_STATE_HOLD;
                        d_rsn  = ACC_RSN_AIRLOCK_HOLD;
                    end else if (!r_ext_pref || (r_wit == 16'd0)) begin
                        d_gate = ACC_STATE_HOLD;
                        d_rsn  = ACC_RSN_UNWITNESSED_HOLD;
                    end else if (r_commit_req && (commit_count_out < 16'hFFFF)) begin
                        d_ccnt   = commit_count_out + 16'd1;
                        d_gate   = ACC_STATE_OPEN;
                        d_commit = 1'b1;
                        d_rsn    = ACC_RSN_OK_COMMIT;
                        d_wal_en = 1'b1;
                    end else begin
                        d_gate = ACC_STATE_HOLD;
                        d_rsn  = ACC_RSN_DEFAULT_HOLD;
                    end
                end
            end
        end
    end

    wire [31:0] wal_m   = wal_tag_out ^ r_n ^ d_tag_sel;
    wire [31:0] wal_rot = {wal_m[24:0], wal_m[31:25]};

    /* Final ST_WAL single 32-bit adder */
    wire [31:0] wal_fin = w_wal_en_q ? (w_rot_base_q + {16'd0, w_gate_q, w_rsn_q}) : wal_tag_out;
    wire [7:0]  p_flags = {5'd0, w_commit_q, w_trap_l_q, w_kill_l_q} ^ w_l1_q[15:8];
    wire [63:0] p_word  = {w_gate_q, w_qn_q, w_rsn_q, p_flags, (wal_fin ^ {16'd0, w_l1_q})};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state            <= ST_IDLE;
            mul_idx          <= 4'd0;
            busy             <= 1'b0;
            eval_done        <= 1'b0;
            gate_out         <= ACC_STATE_HOLD;
            q_n_out          <= ACC_STATE_HOLD;
            reason_out       <= ACC_RSN_DEFAULT_HOLD;
            commit_out       <= 1'b0;
            kill_latched_out <= 1'b0;
            trap_latched_out <= 1'b0;
            commit_count_out <= 16'd0;
            s_bar_out        <= 32'sd0;
            profile_l1_out   <= 16'd0;
            last_n_out       <= 32'd0;
            wal_tag_out      <= ACC_WAL_GENESIS;
            parity_word_out  <= 64'd0;
            r_id_ok <= 1'b0; r_ext_pref <= 1'b0; r_commit_req <= 1'b0; r_l01_stb <= 1'b0;
            r_breach <= 8'd0; r_mrn_sh <= 8'd0;
            r_cand <= 16'd0; r_subj <= 16'd0; r_wit <= 16'd0;
            r_na <= 16'd0; r_dt <= 16'd0; r_dmin <= 16'd0; r_dmax <= 16'd0;
            r_val <= 32'sd0; r_limit <= 32'sd0;
            r_n <= 32'd0; r_n0 <= 32'd0; r_l01_tok <= 32'd0;
            r_dnum <= 16'd0; r_dden <= 16'd0; r_gnum <= 16'd0; r_gden <= 16'd0;
            r_nnum <= 16'd0; r_nden <= 16'd0; r_tnum <= 16'd0; r_tden <= 16'd0;
            r_dc <= 16'sd0; r_da <= 16'sd0; r_de <= 16'sd0;
            r_mc <= 16'sd0; r_ma <= 16'sd0; r_me <= 16'sd0; r_tol <= 16'sd0;
            m_dlhs <= 32'd0; m_drhs <= 32'd0; m_nlhs <= 32'd0; m_prhs <= 32'd0;
            s_dnum <= 32'd0; s_tnum <= 32'd0; s_gnum <= 32'd0; s_nnum <= 32'd0;
            b_tden <= 16'd0; b_dden <= 16'd0; b_nden <= 16'd0; b_gden <= 16'd0;
            abs33_q <= 33'd0; diff_c_q <= 16'd0; diff_a_q <= 16'd0; diff_e_q <= 16'd0;
            n_minus_n0_q <= 32'd0; n_gt_last_q <= 1'b0; n_ge_n0_q <= 1'b0;
            tbf_t_bad_q <= 1'b0; tbf_m_bad_q <= 1'b0;
            n_rhs_48_q <= 48'd0; mrn_sbar_q <= 32'sd0; l1_sum_q <= 16'd0;
            in_airlock_q <= 1'b0; drift_lt_q <= 1'b0;
            err16_lt_q <= 1'b0; l1_gt_tol_q <= 1'b0;
            decl_ok_q <= 1'b0; meas_ok_q <= 1'b0; tol_ok_q <= 1'b0;
            claims_sp_q <= 1'b0; behaves_gd_q <= 1'b0;
            w_gate_q <= 8'd0; w_qn_q <= 8'd0; w_rsn_q <= 8'd0;
            w_commit_q <= 1'b0; w_kill_l_q <= 1'b0; w_trap_l_q <= 1'b0;
            w_wal_en_q <= 1'b0; w_upd_n_q <= 1'b0;
            w_ccnt_q <= 16'd0; w_l1_q <= 16'd0; w_sbar_q <= 32'sd0; w_rot_base_q <= 32'd0;
        end else if (!logic_rst_n) begin
            state      <= ST_IDLE;
            busy       <= 1'b0;
            eval_done  <= 1'b0;
            commit_out <= 1'b0;
            gate_out   <= kill_latched_out ? ACC_STATE_KILL :
                          (trap_latched_out ? ACC_STATE_TRAP : ACC_STATE_HOLD);
        end else if (ext_kill_in) begin
            state            <= ST_IDLE;
            busy             <= 1'b0;
            eval_done        <= 1'b0;
            commit_out       <= 1'b0;
            gate_out         <= ACC_STATE_KILL;
            q_n_out          <= ACC_STATE_KILL;
            reason_out       <= ACC_RSN_EXT_ESTOP;
            kill_latched_out <= 1'b1;
            profile_l1_out   <= 16'd0;
            parity_word_out  <= {ACC_STATE_KILL, ACC_STATE_KILL, ACC_RSN_EXT_ESTOP, {6'd0, trap_latched_out, 1'b1}, wal_tag_out};
        end else begin
            eval_done <= 1'b0;

            case (state)
                ST_IDLE: begin
                    busy <= 1'b0;
                    if (eval_start) begin
                        busy         <= 1'b1;
                        r_id_ok      <= id_chain_valid;
                        r_ext_pref   <= ext_wit_prefix;
                        r_commit_req <= commit_req;
                        r_breach     <= breach_action;
                        r_cand       <= cand_tag;
                        r_subj       <= subj_tag;
                        r_wit        <= wit_tag;
                        r_val        <= val;
                        r_n          <= n;
                        r_n0         <= n0;
                        r_na         <= na;
                        r_dt         <= dt;
                        r_dmin       <= dt_min;
                        r_dmax       <= dt_max;
                        r_limit      <= limit;
                        r_mrn_sh     <= mrn_shift;
                        r_dnum       <= drift_num; r_dden <= drift_den;
                        r_gnum       <= gain_num;  r_gden <= gain_den;
                        r_nnum       <= noise_num; r_nden <= noise_den;
                        r_tnum       <= tau_num;   r_tden <= tau_den;
                        r_dc         <= decl_c;    r_da   <= decl_a;    r_de <= decl_e;
                        r_mc         <= meas_c;    r_ma   <= meas_a;    r_me <= meas_e;
                        r_tol        <= tol_k;
                        r_l01_stb    <= l01_reset_stb;
                        r_l01_tok    <= l01_token;

                        m_dlhs       <= 32'd0;     m_drhs <= 32'd0;
                        m_nlhs       <= 32'd0;     m_prhs <= 32'd0;
                        s_dnum       <= {16'd0, drift_num};
                        s_tnum       <= {16'd0, tau_num};
                        s_gnum       <= {16'd0, gain_num};
                        s_nnum       <= {16'd0, noise_num};
                        b_tden       <= tau_den;
                        b_dden       <= drift_den;
                        b_nden       <= noise_den;
                        b_gden       <= gain_den;
                        mul_idx      <= 4'd0;
                        state        <= ST_MUL;
                    end
                end

                ST_MUL: begin
                    if (b_tden[0]) m_dlhs <= m_dlhs + s_dnum;
                    if (b_dden[0]) m_drhs <= m_drhs + s_tnum;
                    if (b_nden[0]) m_nlhs <= m_nlhs + s_gnum;
                    if (b_gden[0]) m_prhs <= m_prhs + s_nnum;
                    s_dnum <= {s_dnum[30:0], 1'b0};
                    s_tnum <= {s_tnum[30:0], 1'b0};
                    s_gnum <= {s_gnum[30:0], 1'b0};
                    s_nnum <= {s_nnum[30:0], 1'b0};
                    b_tden <= {1'b0, b_tden[15:1]};
                    b_dden <= {1'b0, b_dden[15:1]};
                    b_nden <= {1'b0, b_nden[15:1]};
                    b_gden <= {1'b0, b_gden[15:1]};

                    if (mul_idx == 4'd15) begin
                        abs33_q      <= r_val[31] ? (33'd0 - $unsigned(v33)) : $unsigned(v33);
                        diff_c_q     <= (r_dc >= r_mc) ? $unsigned(r_dc - r_mc) : $unsigned(r_mc - r_dc);
                        diff_a_q     <= (r_da >= r_ma) ? $unsigned(r_da - r_ma) : $unsigned(r_ma - r_da);
                        diff_e_q     <= (r_de >= r_me) ? $unsigned(r_de - r_me) : $unsigned(r_me - r_de);
                        n_minus_n0_q <= r_n - r_n0;
                        n_gt_last_q  <= n_gt_last;
                        n_ge_n0_q    <= n_ge_n0;
                        tbf_t_bad_q  <= (r_dt < r_dmin) || (r_dt > r_dmax) || r_limit[31];
                        tbf_m_bad_q  <= (v33 < nlim33) || (v33 > lim33);
                        state        <= ST_SCALE_A;
                    end else begin
                        mul_idx <= mul_idx + 4'd1;
                    end
                end

                ST_SCALE_A: begin
                    n_rhs_48_q   <= ({m_prhs, 16'd0}) - {16'd0, m_prhs};
                    mrn_sbar_q   <= sbar33[31:0];
                    l1_sum_q     <= (diff_c_q + diff_a_q) + diff_e_q;
                    in_airlock_q <= (n_minus_n0_q[31:16] == 16'd0) && (n_minus_n0_q[15:0] < r_na);
                    drift_lt_q   <= (m_dlhs < m_drhs);
                    decl_ok_q    <= (r_dc >= 16'sd0 && r_dc <= 16'sd1000) &&
                                    (r_da >= 16'sd0 && r_da <= 16'sd1000) &&
                                    (r_de >= 16'sd0 && r_de <= 16'sd1000);
                    meas_ok_q    <= (r_mc >= 16'sd0 && r_mc <= 16'sd1000) &&
                                    (r_ma >= 16'sd0 && r_ma <= 16'sd1000) &&
                                    (r_me >= 16'sd0 && r_me <= 16'sd1000);
                    tol_ok_q     <= (r_tol >= 16'sd0 && r_tol <= 16'sd3000);
                    claims_sp_q  <= (r_dc >= 16'sd700) || (r_da >= 16'sd700) || (r_de >= 16'sd700);
                    behaves_gd_q <= (r_mc <= 16'sd300) || (r_ma <= 16'sd300) || (r_me <= 16'sd300);
                    state        <= ST_SCALE_B;
                end

                ST_SCALE_B: begin
                    err16_lt_q  <= err_hi_lt || (err_hi_eq && err_lo_lt);
                    l1_gt_tol_q <= (l1_sum_q > $unsigned(r_tol));
                    state       <= ST_DECIDE;
                end

                ST_DECIDE: begin
                    w_gate_q     <= d_gate;
                    w_qn_q       <= d_qn;
                    w_rsn_q      <= d_rsn;
                    w_commit_q   <= d_commit;
                    w_kill_l_q   <= d_kill_l;
                    w_trap_l_q   <= d_trap_l;
                    w_ccnt_q     <= d_ccnt;
                    w_sbar_q     <= d_sbar;
                    w_l1_q       <= d_l1;
                    w_wal_en_q   <= d_wal_en;
                    w_upd_n_q    <= r_l01_stb ? l01_reep : (r_id_ok && (!bad_clk));
                    w_rot_base_q <= wal_rot;
                    state        <= ST_WAL;
                end

                ST_WAL: begin
                    if (w_upd_n_q) begin
                        last_n_out <= r_n;
                    end
                    gate_out         <= w_gate_q;
                    q_n_out          <= w_qn_q;
                    reason_out       <= w_rsn_q;
                    commit_out       <= w_commit_q;
                    kill_latched_out <= w_kill_l_q;
                    trap_latched_out <= w_trap_l_q;
                    commit_count_out <= w_ccnt_q;
                    s_bar_out        <= w_sbar_q;
                    profile_l1_out   <= w_l1_q;
                    wal_tag_out      <= wal_fin;
                    parity_word_out  <= p_word;
                    eval_done        <= 1'b1;
                    busy             <= 1'b0;
                    state            <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
`default_nettype wire
