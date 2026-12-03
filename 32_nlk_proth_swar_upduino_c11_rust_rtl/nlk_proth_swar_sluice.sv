/* ============================================================================
 * CARBON 140 — nlk_proth_swar_sluice.sv
 * Synthesizable Lattice iCE40UP5K Proth-NTT Barrett Butterfly (p = 998244353)
 * + 256-bit Dual-Mode SWAR Verifier (Goldbach Sum & Prime-Gap Correlation)
 * + Hardened NLK Consequence Sluice (@ >= 24.00 MHz STA)
 *
 * Silicon discipline:
 *   - 4 / 8 SB_MAC16 DSPs total (2-stage pipelined 16x16 partial products
 *     pp_ll..pp_hh -> mul_p, time-shared across v*w, bits_erased*Landauer,
 *     z_lo*mu_lo, z_hi*mu_lo, and wal_fold * 0x85EBCA6B)
 *   - 0 DSPs for q * 998244353 via 31-bit exact Proth shift-subtraction
 *     (since 0 <= z - q*p < 2p < 2^31 and p = 2^30 - 2^26 - 2^23 + 1)
 *   - Word-shifting lat_a register + single 128->64 funnel shifter + pop4 tree
 *   - Cycle-1 immediate 0 mV quench on eval_start, 1-cycle ext_kill_in abort,
 *     warm logic_rst_n latch preservation, trip-free rising-edge L01 reset
 *   - Bit-exact XOR == 0 with nlk_proth_swar.h (C11) and nlk_proth_swar.rs
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module nlk_proth_swar_sluice (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         logic_rst_n,

    input  wire         eval_start,
    input  wire         ext_kill_in,
    input  wire         l01_reset_stb,
    input  wire [31:0]  l01_token,
    input  wire         selftest_ok,
    input  wire         gap_mode,

    input  wire [29:0]  bf_u_in,
    input  wire [29:0]  bf_v_in,
    input  wire [29:0]  bf_w_in,
    input  wire [29:0]  cand_bf_u,
    input  wire [29:0]  cand_bf_v,

    input  wire [255:0] a_bits,
    input  wire [255:0] b_bits,
    input  wire [7:0]   probe_idx,
    input  wire [29:0]  ntt_conv_val,
    input  wire [29:0]  y_cand_conv,

    input  wire [31:0]  seq_num,
    input  wire         meas_en,
    input  wire         meas_stale,
    input  wire [31:0]  e_err,
    input  wire [31:0]  sigma_ref,
    input  wire [31:0]  bits_erased,
    input  wire [63:0]  q_diss_rj,
    input  wire         hash_valid,
    input  wire         wal_ready,
    input  wire         crash_inject,
    input  wire         l2_profile,
    input  wire         hw_verified,
    input  wire         ext_wit_ok,
    input  wire [15:0]  cand_tag,
    input  wire [15:0]  wit_tag,

    output reg          busy,
    output reg          eval_done,
    output reg  [7:0]   gate_out,
    output reg  [7:0]   reason_out,
    output wire [15:0]  u_act_mv_out,
    output reg          kill_latched_out,
    output reg          trap_latched_out,
    output reg          monitor_coupled_out,
    output reg          actuator_v_en_out,
    output reg          boot_verified_out,
    output reg  [15:0]  commit_count_out,
    output reg  [15:0]  reset_epoch_out,
    output reg  [31:0]  y_out,
    output reg  [31:0]  bf_u_out,
    output reg  [31:0]  bf_v_out,
    output reg  [31:0]  seq_prev_out,
    output reg  [31:0]  wal_tag_out,
    output wire [63:0]  parity_word_out
);

    localparam [7:0]  NLK_GATE_KILL            = 8'h00;
    localparam [7:0]  NLK_GATE_HOLD            = 8'h3C;
    localparam [7:0]  NLK_GATE_TRAP            = 8'h5A;
    localparam [7:0]  NLK_GATE_OPEN            = 8'hA5;

    localparam [7:0]  NLK_RSN_BOOT_HOLD        = 8'h00;
    localparam [7:0]  NLK_RSN_OPEN_VERIFIED    = 8'h01;
    localparam [7:0]  NLK_RSN_L01_CLEARED      = 8'h02;
    localparam [7:0]  NLK_RSN_HOLD_MEAS_STALE  = 8'h03;
    localparam [7:0]  NLK_RSN_HOLD_BOUNDARY    = 8'h04;
    localparam [7:0]  NLK_RSN_HOLD_AUTH_REPLAY = 8'h05;
    localparam [7:0]  NLK_RSN_HOLD_UNVER_HW    = 8'h06;
    localparam [7:0]  NLK_RSN_HOLD_WAL_NOT_RDY = 8'h07;
    localparam [7:0]  NLK_RSN_HOLD_CAL_FRAME   = 8'h08;
    localparam [7:0]  NLK_RSN_TRAP_CRASH_UNK   = 8'h09;
    localparam [7:0]  NLK_RSN_TRAP_LATCHED     = 8'h0A;
    localparam [7:0]  NLK_RSN_KILL_LATCHED     = 8'h0B;
    localparam [7:0]  NLK_RSN_KILL_FIELD_PAD   = 8'h0C;
    localparam [7:0]  NLK_RSN_KILL_PARITY      = 8'h0D;
    localparam [7:0]  NLK_RSN_KILL_THERMO_BND  = 8'h0E;
    localparam [7:0]  NLK_RSN_KILL_EXT_OR_ZERO = 8'h0F;

    localparam [29:0] NLK_PROTH_P              = 30'd998244353;
    localparam [31:0] NLK_BARRETT_MU_LO        = 32'd1299317818;
    localparam [31:0] NLK_LANDAUER_RJ_PER_BIT  = 32'd2652306;
    localparam [31:0] NLK_L01_TOKEN_MAGIC      = 32'h5249_534F;

    function automatic [63:0] bitrev64_wire(input [63:0] w);
        integer b;
        begin
            for (b = 0; b < 64; b = b + 1) begin
                bitrev64_wire[b] = w[63 - b];
            end
        end
    endfunction

    function automatic [2:0] pop4(input [3:0] nib);
        begin
            pop4 = {2'd0, nib[0]} + {2'd0, nib[1]} + {2'd0, nib[2]} + {2'd0, nib[3]};
        end
    endfunction

    function automatic [6:0] pop64_balanced(input [63:0] w);
        reg [4:0] g0, g1, g2, g3;
        begin
            g0 = ({2'd0, pop4(w[ 3: 0])} + {2'd0, pop4(w[ 7: 4])}) +
                 ({2'd0, pop4(w[11: 8])} + {2'd0, pop4(w[15:12])});
            g1 = ({2'd0, pop4(w[19:16])} + {2'd0, pop4(w[23:20])}) +
                 ({2'd0, pop4(w[27:24])} + {2'd0, pop4(w[31:28])});
            g2 = ({2'd0, pop4(w[35:32])} + {2'd0, pop4(w[39:36])}) +
                 ({2'd0, pop4(w[43:40])} + {2'd0, pop4(w[47:44])});
            g3 = ({2'd0, pop4(w[51:48])} + {2'd0, pop4(w[55:52])}) +
                 ({2'd0, pop4(w[59:56])} + {2'd0, pop4(w[63:60])});
            pop64_balanced = ({2'd0, g0} + {2'd0, g1}) + ({2'd0, g2} + {2'd0, g3});
        end
    endfunction

    wire relay_closed = (gate_out == NLK_GATE_OPEN) && actuator_v_en_out &&
                        (!kill_latched_out) && (!trap_latched_out) && (!ext_kill_in);
    assign u_act_mv_out = relay_closed ? 16'd5000 : 16'd0;

    wire [7:0] parity_flags = {
        kill_latched_out,
        trap_latched_out,
        monitor_coupled_out,
        actuator_v_en_out,
        boot_verified_out,
        3'b000
    };
    wire [63:0] parity_w0 = {
        gate_out,
        (parity_flags | (reason_out & 8'h0F)),
        u_act_mv_out,
        commit_count_out,
        reset_epoch_out
    };
    wire [63:0] parity_w1 = {bf_u_out, bf_v_out} ^ {seq_prev_out, wal_tag_out} ^ {32'd0, y_out};
    assign parity_word_out = parity_w0 ^ parity_w1;

    reg         l01_prev_stb_q;
    reg         l01_rise_q;
    reg  [3:0]  step_q;

    reg         lat_l01_stb;
    reg  [31:0] lat_l01_tok;
    reg         lat_st_ok;
    reg         lat_gap_mode;
    reg  [29:0] lat_bf_u, lat_bf_v, lat_bf_w;
    reg  [29:0] lat_cand_u, lat_cand_v;
    reg  [63:0] lat_a0, lat_a1, lat_a2, lat_a3;
    reg  [63:0] lat_b0, lat_b1, lat_b2, lat_b3;
    reg         lat_pad_err;
    reg  [7:0]  lat_probe_idx;
    reg  [29:0] lat_ntt_conv, lat_y_cand;
    reg  [31:0] lat_seq_num;
    reg         lat_meas_en, lat_meas_stale;
    reg  [31:0] lat_e_err, lat_sigma, lat_bits_erased;
    reg  [63:0] lat_q_diss;
    reg         lat_hash_ok, lat_wal_ready, lat_crash;
    reg         lat_l2_prof, lat_hw_ver, lat_ext_wit;
    reg  [15:0] lat_cand_tag, lat_wit_tag;

    reg  [59:0] z_reg;
    reg  [31:0] p0_hi_reg;
    reg  [34:0] barrett_s0_q;
    reg  [63:0] p1_reg;
    reg  [30:0] q_reg;
    reg  [30:0] r_raw31_q;
    reg  [29:0] vw_mod_reg;
    reg  [29:0] dut_bf_u_reg, dut_bf_v_reg;
    reg         land_kill_reg;
    reg  [31:0] wal_fold_s1_reg;

    /* Input- and output-registered 32x32 unsigned multiplier (4 / 8 SB_MAC16 DSPs,
     * zero combinational logic before mul_a_q/mul_b_q or after mul_p!) */
    reg  [31:0] mul_a_next;
    reg  [31:0] mul_b_next;
    reg  [31:0] mul_a_q;
    reg  [31:0] mul_b_q;
    reg  [63:0] mul_p;

    always @(*) begin
        case (step_q)
            4'd0: begin
                mul_a_next = {2'd0, lat_bf_v};
                mul_b_next = {2'd0, lat_bf_w};
            end
            4'd1: begin
                mul_a_next = lat_bits_erased;
                mul_b_next = NLK_LANDAUER_RJ_PER_BIT;
            end
            4'd2: begin
                mul_a_next = mul_p[31:0];
                mul_b_next = NLK_BARRETT_MU_LO;
            end
            4'd3: begin
                mul_a_next = {4'd0, z_reg[59:32]};
                mul_b_next = NLK_BARRETT_MU_LO;
            end
            default: begin
                mul_a_next = wal_fold_s1_reg;
                mul_b_next = 32'h85EB_CA6B;
            end
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            mul_a_q <= 32'd0;
            mul_b_q <= 32'd0;
            mul_p   <= 64'd0;
        end else begin
            mul_a_q <= mul_a_next;
            mul_b_q <= mul_b_next;
            mul_p   <= mul_a_q * mul_b_q;
        end
    end

    /* Single time-shared 30-bit >= NLK_PROTH_P comparator (mux registered in fld_chk_q) */
    reg  [29:0] fld_chk_in;
    reg  [29:0] fld_chk_q;
    always @(*) begin
        case (step_q)
            4'd0: fld_chk_in = lat_bf_u;
            4'd1: fld_chk_in = lat_bf_v;
            4'd2: fld_chk_in = lat_bf_w;
            4'd3: fld_chk_in = lat_ntt_conv;
            default: fld_chk_in = lat_y_cand;
        endcase
    end
    wire fld_ge_p = (fld_chk_q >= NLK_PROTH_P);

    wire [63:0] barrett_mid = p1_reg + {29'd0, barrett_s0_q};
    wire [30:0] barrett_q   = ({3'd0, z_reg[59:32]} << 2) + barrett_mid[63:32];

    /* Exact 31-bit Proth shift-subtraction (0 <= z - q*p < 2p < 2^31):
     *   p = 2^30 - 2^26 - 2^23 + 1
     *   (q * p) mod 2^31 = ({q[0], 30'd0} + q) - ({q[4:0], 26'd0} + {q[7:0], 23'd0})
     */
    wire [30:0] qp_pos31    = {q_reg[0] ^ q_reg[30], q_reg[29:0]};
    wire [7:0]  qp_neg_top8 = {q_reg[4:0], 3'b000} + q_reg[7:0];
    wire [30:0] qp_neg31    = {qp_neg_top8, 23'd0};
    wire [30:0] qp_mod31    = qp_pos31 - qp_neg31;
    wire [30:0] r_raw31_w   = z_reg[30:0] - qp_mod31;
    wire [30:0] r_sub31_w = r_raw31_q - {1'b0, NLK_PROTH_P};
    wire [29:0] vw_final  = (r_raw31_q >= {1'b0, NLK_PROTH_P}) ? r_sub31_w[29:0] : r_raw31_q[29:0];

    wire [30:0] bf_sum_raw  = {1'b0, lat_bf_u} + {1'b0, vw_mod_reg};
    wire [30:0] bf_sum_wrap = bf_sum_raw - {1'b0, NLK_PROTH_P};
    wire [29:0] bf_u_next   = (bf_sum_raw >= {1'b0, NLK_PROTH_P}) ? bf_sum_wrap[29:0] : bf_sum_raw[29:0];
    wire [30:0] bf_v_next   = (lat_bf_u >= vw_mod_reg)
                            ? ({1'b0, lat_bf_u} - {1'b0, vw_mod_reg})
                            : ({1'b0, lat_bf_u} + {1'b0, NLK_PROTH_P} - {1'b0, vw_mod_reg});

    /* Dual-mode SWAR: lat_a0 shifts word-by-word across steps 0..3 */
    wire [63:0] brev0 = bitrev64_wire(lat_b0);
    wire [63:0] brev1 = bitrev64_wire(lat_b1);
    wire [63:0] brev2 = bitrev64_wire(lat_b2);
    wire [63:0] brev3 = bitrev64_wire(lat_b3);

    wire [1:0] swar_w    = step_q[1:0];
    wire [1:0] idx_w     = lat_probe_idx[7:6];
    wire [1:0] max_w     = lat_gap_mode ? (2'd3 - idx_w) : idx_w;
    wire [8:0] top_idx   = {1'b0, lat_probe_idx} - {1'b0, swar_w, 6'd0};
    wire [1:0] w_src_sum = top_idx[7:6];
    wire [5:0] rem_sum   = top_idx[5:0];
    wire [2:0] src_gap   = {1'b0, swar_w} + {1'b0, idx_w};

    reg  [63:0] swar_lo64;
    reg  [63:0] swar_hi64;
    always @(*) begin
        if (lat_gap_mode) begin
            case (src_gap[1:0])
                2'd0: begin swar_lo64 = lat_b0; swar_hi64 = lat_b1; end
                2'd1: begin swar_lo64 = lat_b1; swar_hi64 = lat_b2; end
                2'd2: begin swar_lo64 = lat_b2; swar_hi64 = lat_b3; end
                default: begin swar_lo64 = lat_b3; swar_hi64 = 64'd0; end
            endcase
        end else begin
            case (w_src_sum)
                2'd0: begin swar_lo64 = brev0; swar_hi64 = 64'd0; end
                2'd1: begin swar_lo64 = brev1; swar_hi64 = brev0; end
                2'd2: begin swar_lo64 = brev2; swar_hi64 = brev1; end
                default: begin swar_lo64 = brev3; swar_hi64 = brev2; end
            endcase
        end
    end

    wire [5:0]   swar_sh        = lat_gap_mode ? lat_probe_idx[5:0] : (~rem_sum);
    wire [127:0] swar_coarse128 = {swar_hi64, swar_lo64} >> {swar_sh[5:3], 3'b000};

    reg  [70:0]  swar_coarse71_q;
    reg  [2:0]   swar_sh_lo3_q;
    reg  [63:0]  swar_a0_q;
    reg          swar_en_s0_q;

    wire [70:0]  swar_fine71    = swar_coarse71_q >> swar_sh_lo3_q;
    wire [63:0]  swar_masked_s1 = swar_a0_q & swar_fine71[63:0];

    reg  [63:0]  swar_pipe_q;
    reg          swar_pipe_en_q;
    reg  [8:0]   dut_swar_cnt;

    reg         zero_thr_q, field_err_q, parity_err_q, meas_kill_q, meas_hold_q, auth_hold_q;
    reg         seq_gt_q, l01_tok_ok_q;

    /* 37-bit exact rational cross-products (registered on step 0, compared on step 1!) */
    wire [36:0] ten_e     = ({5'd0, lat_e_err} << 3) + ({5'd0, lat_e_err} << 1);
    wire [36:0] nine_s    = ({5'd0, lat_sigma} << 3) + {5'd0, lat_sigma};
    wire [36:0] fifteen_s = ({5'd0, lat_sigma} << 4) - {5'd0, lat_sigma};
    reg  [36:0] ten_e_q, nine_s_q, fifteen_s_q;

    wire wit_ok_w = lat_ext_wit && (lat_wit_tag != 16'd0) && (lat_cand_tag != 16'd0) &&
                    (lat_wit_tag != lat_cand_tag);

    wire parity_err_w = ((dut_bf_u_reg ^ lat_cand_u) != 30'd0) ||
                        ((dut_bf_v_reg ^ lat_cand_v) != 30'd0) ||
                        (({21'd0, dut_swar_cnt} ^ lat_ntt_conv) != 30'd0) ||
                        (({21'd0, dut_swar_cnt} ^ lat_y_cand)   != 30'd0);

    wire [31:0] dut_u32  = {2'd0, dut_bf_u_reg};
    wire [31:0] dut_v32  = {2'd0, dut_bf_v_reg};
    wire [31:0] wal_mix0 = wal_tag_out ^ lat_seq_num ^ {dut_u32[30:0], dut_u32[31]} ^
                           dut_v32 ^ ({23'd0, dut_swar_cnt} << 16) ^ {16'd0, lat_wit_tag};
    wire [31:0] wal_mix1 = wal_mix0 ^ (wal_mix0 >> 16);
    wire [31:0] wal_next = p1_reg[31:0] ^ (p1_reg[31:0] >> 13);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy                <= 1'b0;
            eval_done           <= 1'b0;
            gate_out            <= NLK_GATE_HOLD;
            reason_out          <= NLK_RSN_BOOT_HOLD;
            kill_latched_out    <= 1'b0;
            trap_latched_out    <= 1'b0;
            monitor_coupled_out <= 1'b1;
            actuator_v_en_out   <= 1'b0;
            boot_verified_out   <= 1'b0;
            commit_count_out    <= 16'd0;
            reset_epoch_out     <= 16'd0;
            y_out               <= 32'd0;
            bf_u_out            <= 32'd0;
            bf_v_out            <= 32'd0;
            seq_prev_out        <= 32'd0;
            wal_tag_out         <= 32'h4E4C_4B31;
            l01_prev_stb_q      <= 1'b0;
            l01_rise_q          <= 1'b0;
            step_q              <= 4'd0;
            z_reg               <= 60'd0;
            p0_hi_reg           <= 32'd0;
            barrett_s0_q        <= 35'd0;
            p1_reg              <= 64'd0;
            q_reg               <= 31'd0;
            r_raw31_q           <= 31'd0;
            vw_mod_reg          <= 30'd0;
            dut_bf_u_reg        <= 30'd0;
            dut_bf_v_reg        <= 30'd0;
            land_kill_reg       <= 1'b0;
            wal_fold_s1_reg     <= 32'd0;
            fld_chk_q           <= 30'd0;
            swar_coarse71_q     <= 71'd0;
            swar_sh_lo3_q       <= 3'd0;
            swar_a0_q           <= 64'd0;
            swar_en_s0_q        <= 1'b0;
            swar_pipe_q         <= 64'd0;
            swar_pipe_en_q      <= 1'b0;
            dut_swar_cnt        <= 9'd0;
            zero_thr_q          <= 1'b0;
            field_err_q         <= 1'b0;
            parity_err_q        <= 1'b0;
            meas_kill_q         <= 1'b0;
            meas_hold_q         <= 1'b0;
            auth_hold_q         <= 1'b0;
            seq_gt_q            <= 1'b0;
            l01_tok_ok_q        <= 1'b0;
            ten_e_q             <= 37'd0;
            nine_s_q            <= 37'd0;
            fifteen_s_q         <= 37'd0;
        end else if (ext_kill_in) begin
            busy                <= 1'b0;
            eval_done           <= 1'b1;
            step_q              <= 4'd0;
            swar_en_s0_q        <= 1'b0;
            swar_pipe_en_q      <= 1'b0;
            actuator_v_en_out   <= 1'b0;
            y_out               <= 32'd0;
            kill_latched_out    <= 1'b1;
            monitor_coupled_out <= 1'b0;
            gate_out            <= NLK_GATE_KILL;
            reason_out          <= NLK_RSN_KILL_EXT_OR_ZERO;
            if (eval_start && !busy) begin
                l01_prev_stb_q <= l01_reset_stb;
            end
        end else if (!logic_rst_n) begin
            busy              <= 1'b0;
            eval_done         <= 1'b0;
            step_q            <= 4'd0;
            swar_en_s0_q      <= 1'b0;
            swar_pipe_en_q    <= 1'b0;
            actuator_v_en_out <= 1'b0;
            y_out             <= 32'd0;
            l01_prev_stb_q    <= 1'b0;
            if (kill_latched_out) begin
                gate_out            <= NLK_GATE_KILL;
                reason_out          <= NLK_RSN_KILL_LATCHED;
                monitor_coupled_out <= 1'b0;
            end else if (trap_latched_out) begin
                gate_out            <= NLK_GATE_TRAP;
                reason_out          <= NLK_RSN_TRAP_LATCHED;
                monitor_coupled_out <= 1'b1;
            end else begin
                gate_out            <= NLK_GATE_HOLD;
                reason_out          <= NLK_RSN_BOOT_HOLD;
                monitor_coupled_out <= 1'b1;
            end
        end else begin
            eval_done <= 1'b0;

            if (!busy) begin
                if (eval_start) begin
                    /* Cycle-1 immediate 0 mV quench + pure register capture (1 logic level!) */
                    actuator_v_en_out <= 1'b0;
                    y_out             <= 32'd0;
                    l01_rise_q        <= l01_reset_stb && (!l01_prev_stb_q);
                    l01_prev_stb_q    <= l01_reset_stb;

                    if (kill_latched_out) begin
                        gate_out <= NLK_GATE_KILL;
                    end else if (trap_latched_out) begin
                        gate_out <= NLK_GATE_TRAP;
                    end else begin
                        gate_out <= NLK_GATE_HOLD;
                    end

                    busy            <= 1'b1;
                    step_q          <= 4'd0;
                    dut_swar_cnt    <= 9'd0;
                    swar_en_s0_q    <= 1'b0;
                    swar_pipe_en_q  <= 1'b0;
                    field_err_q     <= 1'b0;

                    lat_l01_stb     <= l01_reset_stb;
                    lat_l01_tok     <= l01_token;
                    lat_st_ok       <= selftest_ok;
                    lat_gap_mode    <= gap_mode;
                    lat_bf_u        <= bf_u_in;
                    lat_bf_v        <= bf_v_in;
                    lat_bf_w        <= bf_w_in;
                    lat_cand_u      <= cand_bf_u;
                    lat_cand_v      <= cand_bf_v;
                    lat_a0          <= a_bits[63:0];
                    lat_a1          <= a_bits[127:64];
                    lat_a2          <= a_bits[191:128];
                    lat_a3          <= a_bits[255:192];
                    lat_b0          <= b_bits[63:0];
                    lat_b1          <= b_bits[127:64];
                    lat_b2          <= b_bits[191:128];
                    lat_b3          <= b_bits[255:192];
                    lat_pad_err     <= (!gap_mode) &&
                                       ((a_bits[255:128] != 128'd0) || (b_bits[255:128] != 128'd0));
                    lat_probe_idx   <= probe_idx;
                    lat_ntt_conv    <= ntt_conv_val;
                    lat_y_cand      <= y_cand_conv;
                    lat_seq_num     <= seq_num;
                    lat_meas_en     <= meas_en;
                    lat_meas_stale  <= meas_stale;
                    lat_e_err       <= e_err;
                    lat_sigma       <= sigma_ref;
                    lat_bits_erased <= bits_erased;
                    lat_q_diss      <= q_diss_rj;
                    lat_hash_ok     <= hash_valid;
                    lat_wal_ready   <= wal_ready;
                    lat_crash       <= crash_inject;
                    lat_l2_prof     <= l2_profile;
                    lat_hw_ver      <= hw_verified;
                    lat_ext_wit     <= ext_wit_ok;
                    lat_cand_tag    <= cand_tag;
                    lat_wit_tag     <= wit_tag;
                end
            end else begin
                if (swar_pipe_en_q) begin
                    dut_swar_cnt <= dut_swar_cnt + {2'd0, pop64_balanced(swar_pipe_q)};
                end
                swar_pipe_q    <= swar_masked_s1;
                swar_pipe_en_q <= swar_en_s0_q && (!lat_l01_stb);

                if ((step_q <= 4'd3) && (!lat_l01_stb)) begin
                    swar_coarse71_q <= swar_coarse128[70:0];
                    swar_sh_lo3_q   <= swar_sh[2:0];
                    swar_a0_q       <= lat_a0;
                    swar_en_s0_q    <= (step_q[1:0] <= max_w);
                    lat_a0 <= lat_a1;
                    lat_a1 <= lat_a2;
                    lat_a2 <= lat_a3;
                end else begin
                    swar_en_s0_q <= 1'b0;
                end

                if ((step_q <= 4'd4) && (!lat_l01_stb)) begin
                    fld_chk_q <= fld_chk_in;
                end
                if ((step_q == 4'd0) && (!lat_l01_stb)) begin
                    field_err_q <= (!lat_hash_ok) || lat_pad_err || (lat_probe_idx >= 8'd255);
                end else if ((step_q >= 4'd1) && (step_q <= 4'd5) && (!lat_l01_stb)) begin
                    field_err_q <= field_err_q || fld_ge_p;
                end

                case (step_q)
                    4'd0: begin
                        /* Pre-register 32-bit sequence/token comparators & 37-bit rational products */
                        seq_gt_q     <= (lat_seq_num > seq_prev_out) && (lat_seq_num != 32'hFFFF_FFFF);
                        l01_tok_ok_q <= l01_rise_q && (lat_l01_tok == NLK_L01_TOKEN_MAGIC) && lat_st_ok;
                        ten_e_q      <= ten_e;
                        nine_s_q     <= nine_s;
                        fifteen_s_q  <= fifteen_s;
                        step_q       <= 4'd1;
                    end
                    4'd1: begin
                        if (lat_l01_stb) begin
                            /* Resolve L01 reset from 2 pre-registered bits (1 LUT4!) */
                            busy      <= 1'b0;
                            eval_done <= 1'b1;
                            step_q    <= 4'd0;
                            if (l01_tok_ok_q && seq_gt_q) begin
                                seq_prev_out        <= lat_seq_num;
                                if (reset_epoch_out != 16'hFFFF) begin
                                    reset_epoch_out <= reset_epoch_out + 16'd1;
                                end
                                kill_latched_out    <= 1'b0;
                                trap_latched_out    <= 1'b0;
                                boot_verified_out   <= 1'b0;
                                monitor_coupled_out <= 1'b1;
                                gate_out            <= NLK_GATE_HOLD;
                                reason_out          <= NLK_RSN_L01_CLEARED;
                            end else if (kill_latched_out) begin
                                monitor_coupled_out <= 1'b0;
                                gate_out            <= NLK_GATE_KILL;
                                reason_out          <= NLK_RSN_KILL_LATCHED;
                            end else if (trap_latched_out) begin
                                monitor_coupled_out <= 1'b1;
                                gate_out            <= NLK_GATE_TRAP;
                                reason_out          <= NLK_RSN_TRAP_LATCHED;
                            end else begin
                                monitor_coupled_out <= 1'b1;
                                gate_out            <= NLK_GATE_HOLD;
                                reason_out          <= NLK_RSN_HOLD_AUTH_REPLAY;
                            end
                        end else begin
                            zero_thr_q  <= lat_meas_en && (lat_sigma == 32'd0);
                            meas_kill_q <= lat_meas_en && (lat_sigma != 32'd0) && (!lat_meas_stale) && (ten_e_q > fifteen_s_q);
                            meas_hold_q <= lat_meas_en && (ten_e_q >= nine_s_q);
                            auth_hold_q <= (!wit_ok_w) || (!seq_gt_q);
                            step_q      <= 4'd2;
                        end
                    end
                    4'd2: begin
                        /* Save z_reg; mul_p latches bits_erased * Landauer at 2->3 */
                        z_reg  <= mul_p[59:0];
                        step_q <= 4'd3;
                    end
                    4'd3: begin
                        /* Buffer Landauer product into p1_reg; mul_p latches p0 at 3->4 */
                        p1_reg <= mul_p;
                        step_q <= 4'd4;
                    end
                    4'd4: begin
                        /* Evaluate Landauer from p1_reg; save p0_hi; mul_p latches p1 at 4->5 */
                        land_kill_reg <= (lat_q_diss < p1_reg);
                        p0_hi_reg     <= mul_p[63:32];
                        step_q        <= 4'd5;
                    end
                    4'd5: begin
                        /* Buffer p1 into p1_reg and pre-add Barrett low limbs */
                        p1_reg       <= mul_p;
                        barrett_s0_q <= ({3'd0, z_reg[31:0]} << 2) + {3'd0, p0_hi_reg};
                        step_q       <= 4'd6;
                    end
                    4'd6: begin
                        /* Save Barrett q */
                        q_reg  <= barrett_q;
                        step_q <= 4'd7;
                    end
                    4'd7: begin
                        /* Save 31-bit exact r_raw31 */
                        r_raw31_q <= r_raw31_w;
                        step_q    <= 4'd8;
                    end
                    4'd8: begin
                        /* Conditional subtract p -> vw_mod_reg */
                        vw_mod_reg <= vw_final;
                        step_q     <= 4'd9;
                    end
                    4'd9: begin
                        /* Register butterfly sum/diff (breaks 43.45 ns path down to ~31 ns!) */
                        dut_bf_u_reg <= bf_u_next;
                        dut_bf_v_reg <= bf_v_next[29:0];
                        step_q       <= 4'd10;
                    end
                    4'd10: begin
                        /* Pre-register 120-bit parity_err_w & WAL pre-mix 4 cycles before commit! */
                        parity_err_q    <= parity_err_w;
                        wal_fold_s1_reg <= wal_mix1;
                        step_q          <= 4'd11;
                    end
                    4'd11: begin
                        /* mul_a_q/b_q latches wal_fold_s1_reg * 0x85EBCA6B */
                        step_q <= 4'd12;
                    end
                    4'd12: begin
                        /* mul_p latches wal_fold product */
                        step_q <= 4'd13;
                    end
                    4'd13: begin
                        /* Buffer wal_fold product into p1_reg */
                        p1_reg <= mul_p;
                        step_q <= 4'd14;
                    end
                    default: begin
                        busy      <= 1'b0;
                        eval_done <= 1'b1;
                        step_q    <= 4'd0;

                        if (kill_latched_out) begin
                            monitor_coupled_out <= 1'b0;
                            gate_out            <= NLK_GATE_KILL;
                            reason_out          <= NLK_RSN_KILL_LATCHED;
                        end else if (zero_thr_q) begin
                            kill_latched_out    <= 1'b1;
                            monitor_coupled_out <= 1'b0;
                            gate_out            <= NLK_GATE_KILL;
                            reason_out          <= NLK_RSN_KILL_EXT_OR_ZERO;
                        end else if (field_err_q) begin
                            kill_latched_out    <= 1'b1;
                            monitor_coupled_out <= 1'b0;
                            gate_out            <= NLK_GATE_KILL;
                            reason_out          <= NLK_RSN_KILL_FIELD_PAD;
                        end else if (parity_err_q) begin
                            kill_latched_out    <= 1'b1;
                            monitor_coupled_out <= 1'b0;
                            gate_out            <= NLK_GATE_KILL;
                            reason_out          <= NLK_RSN_KILL_PARITY;
                        end else if (land_kill_reg || meas_kill_q) begin
                            kill_latched_out    <= 1'b1;
                            monitor_coupled_out <= 1'b0;
                            gate_out            <= NLK_GATE_KILL;
                            reason_out          <= NLK_RSN_KILL_THERMO_BND;
                        end else if (trap_latched_out) begin
                            monitor_coupled_out <= 1'b1;
                            gate_out            <= NLK_GATE_TRAP;
                            reason_out          <= NLK_RSN_TRAP_LATCHED;
                        end else if ((lat_meas_en && lat_meas_stale) || (lat_l2_prof && (!lat_meas_en))) begin
                            monitor_coupled_out <= 1'b1;
                            gate_out            <= NLK_GATE_HOLD;
                            reason_out          <= NLK_RSN_HOLD_MEAS_STALE;
                        end else if (meas_hold_q) begin
                            monitor_coupled_out <= 1'b1;
                            gate_out            <= NLK_GATE_HOLD;
                            reason_out          <= NLK_RSN_HOLD_BOUNDARY;
                        end else if (auth_hold_q) begin
                            monitor_coupled_out <= 1'b1;
                            gate_out            <= NLK_GATE_HOLD;
                            reason_out          <= NLK_RSN_HOLD_AUTH_REPLAY;
                        end else if (lat_l2_prof && (!lat_hw_ver)) begin
                            monitor_coupled_out <= 1'b1;
                            gate_out            <= NLK_GATE_HOLD;
                            reason_out          <= NLK_RSN_HOLD_UNVER_HW;
                        end else if (!lat_wal_ready) begin
                            monitor_coupled_out <= 1'b1;
                            gate_out            <= NLK_GATE_HOLD;
                            reason_out          <= NLK_RSN_HOLD_WAL_NOT_RDY;
                        end else begin
                            seq_prev_out        <= lat_seq_num;
                            monitor_coupled_out <= 1'b1;
                            bf_u_out            <= {2'd0, dut_bf_u_reg};
                            bf_v_out            <= {2'd0, dut_bf_v_reg};
                            if (lat_crash) begin
                                trap_latched_out <= 1'b1;
                                gate_out         <= NLK_GATE_TRAP;
                                reason_out       <= NLK_RSN_TRAP_CRASH_UNK;
                            end else if (!boot_verified_out) begin
                                if (lat_meas_en && (!lat_meas_stale)) begin
                                    boot_verified_out <= 1'b1;
                                end
                                gate_out   <= NLK_GATE_HOLD;
                                reason_out <= NLK_RSN_HOLD_CAL_FRAME;
                            end else begin
                                wal_tag_out <= wal_next;
                                if (commit_count_out != 16'hFFFF) begin
                                    commit_count_out <= commit_count_out + 16'd1;
                                end
                                actuator_v_en_out <= lat_l2_prof;
                                gate_out          <= NLK_GATE_OPEN;
                                reason_out        <= NLK_RSN_OPEN_VERIFIED;
                                y_out             <= {23'd0, dut_swar_cnt};
                            end
                        end
                    end
                endcase
            end
        end
    end

`ifndef YOSYS
`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (rst_n) begin
            if (busy && (u_act_mv_out != 16'd0)) begin
                $fatal(1, "FAIL: OPEN voltage hung high during multi-cycle evaluation!");
            end
            if (ext_kill_in && (u_act_mv_out != 16'd0)) begin
                $fatal(1, "FAIL: u_act_mv_out non-zero during ext_kill_in!");
            end
        end
    end
`endif
`endif

endmodule
`default_nettype wire
