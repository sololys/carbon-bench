/* ============================================================================
 * arithmetic_codex_sluice.sv
 * Synthesizable SystemVerilog RTL for CELL_21 (0 float, 0 SB_MAC16 DSPs!)
 *   - 16-tick Kurt Hensel (1897) 2-adic shift-subtractor (rem <= (rem - d) >> 1)
 *   - 16-tick Martin (1979) rational interval cross-multiplier + 7-tuple SI lock
 *   - Combinational Zeckendorf (z & (z >> 1)) == 0 + 8-trit balanced ternary
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module arithmetic_codex_sluice #(
    parameter logic [7:0] COOLDOWN_STEPS = 8'd2
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               async_kill_n,
    input  wire               step_start,

    input  wire        [31:0] s_anchor,
    input  wire        [31:0] y_cand,
    input  wire        [31:0] q_pass1,
    input  wire        [31:0] q_pass2,

    input  wire        [55:0] dim_num_flat, /* 7 x 8b */
    input  wire        [55:0] dim_den_flat, /* 7 x 8b */
    input  wire        [55:0] dim_req_flat, /* 7 x 8b */

    input  wire signed [15:0] p_l,
    input  wire signed [15:0] q_l,
    input  wire signed [15:0] p_r,
    input  wire signed [15:0] q_r,
    input  wire signed [15:0] a_l,
    input  wire signed [15:0] b_l,
    input  wire signed [15:0] a_r,
    input  wire signed [15:0] b_r,

    input  wire        [15:0] hensel_odd_d,
    input  wire        [15:0] hensel_rhs,
    input  wire        [15:0] hensel_x_claimed,

    input  wire        [15:0] zeck_bits,
    input  wire        [15:0] zeck_expected_val,
    input  wire        [15:0] btern_rails,

    input  wire               mandate_granted,
    input  wire        [31:0] action_id,
    input  wire        [31:0] witness_id,
    input  wire               l01_kill_reset,
    input  wire               l01_trap_clear,

    output reg                step_done,
    output reg         [7:0]  state_out,
    output wire        [3:0]  hpis_vec,
    output wire signed [15:0] u_btern_out,
    output reg         [15:0] hensel_inv_out,
    output wire        [15:0] zeck_decoded_out,
    output wire               si_ok_out,
    output wire               zeck_ok_out,
    output wire               q_open,
    output wire               kill_latched_out,
    output reg                trap_latched_out,
    output wire               cooling_active_out,
    output reg         [31:0] wal_head_out,
    output reg         [31:0] wal_count_out
);

    localparam logic [7:0] AC_GATE_KILL = 8'h00;
    localparam logic [7:0] AC_GATE_HOLD = 8'h3C;
    localparam logic [7:0] AC_GATE_TRAP = 8'h5A;
    localparam logic [7:0] AC_GATE_OPEN = 8'hA5;

    function automatic [3:0] sbox4(input [3:0] nib);
        case (nib)
            4'h0: sbox4 = 4'hC; 4'h1: sbox4 = 4'h5; 4'h2: sbox4 = 4'h6; 4'h3: sbox4 = 4'hB;
            4'h4: sbox4 = 4'h9; 4'h5: sbox4 = 4'h0; 4'h6: sbox4 = 4'hA; 4'h7: sbox4 = 4'hD;
            4'h8: sbox4 = 4'h3; 4'h9: sbox4 = 4'hE; 4'hA: sbox4 = 4'hF; 4'hB: sbox4 = 4'h8;
            4'hC: sbox4 = 4'h4; 4'hD: sbox4 = 4'h7; 4'hE: sbox4 = 4'h1; 4'hF: sbox4 = 4'h2;
        endcase
    endfunction

    function automatic [15:0] sbox16(input [15:0] v);
        sbox16 = {sbox4(v[15:12]), sbox4(v[11:8]), sbox4(v[7:4]), sbox4(v[3:0])};
    endfunction

    function automatic [15:0] feistel_f16(input [15:0] h, input [15:0] k);
        logic [15:0] s;
        begin
            s = sbox16(h ^ k);
            feistel_f16 = {s[12:0], s[15:13]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] nlk_involute(input [31:0] st, input [31:0] qk);
        logic [15:0] l, r, kl, kr;
        begin
            l = st[31:16]; r = st[15:0]; kl = qk[31:16]; kr = qk[15:0];
            l = l ^ feistel_f16(r, kr); r = r ^ feistel_f16(l, kl); l = l ^ feistel_f16(r, kr);
            nlk_involute = {l, r};
        end
    endfunction

    function automatic [31:0] perm32(input [31:0] w);
        logic [31:0] p;
        begin
            p = {sbox16(w[31:16]), sbox16(w[15:0])};
            perm32 = p ^ {p[24:0], p[31:25]} ^ {p[12:0], p[31:13]};
        end
    endfunction

    function automatic [31:0] wal_advance(
        input [31:0] prev, input [31:0] act, input [31:0] wit,
        input [7:0] st, input [15:0] u_bt, input [15:0] h_inv
    );
        logic [31:0] w0, w1, p1;
        begin
            w0 = prev ^ act ^ 32'h9E37_79B9 ^ {16'h0000, h_inv};
            w1 = wit ^ {st, 8'h00, u_bt};
            p1 = perm32(w1);
            wal_advance = perm32(w0) ^ {p1[20:0], p1[31:21]};
        end
    endfunction

    /* 1. SI 7-tuple QuotientLaw check */
    wire [6:0] dim_match;
    genvar gi;
    generate
        for (gi = 0; gi < 7; gi = gi + 1) begin : g_si
            wire signed [8:0] dn = $signed({dim_num_flat[gi*8 + 7], dim_num_flat[gi*8 +: 8]});
            wire signed [8:0] dd = $signed({dim_den_flat[gi*8 + 7], dim_den_flat[gi*8 +: 8]});
            wire signed [8:0] dr = $signed({dim_req_flat[gi*8 + 7], dim_req_flat[gi*8 +: 8]});
            assign dim_match[gi] = ((dn - dd) == dr);
        end
    endgenerate
    wire si_ok_w = &dim_match;
    assign si_ok_out = si_ok_w;

    /* 2. Zeckendorf Fibonacci decoder + 1-cycle non-adjacent check */
    wire zeck_non_adj = ((zeck_bits & (zeck_bits >> 1)) == 16'h0000);
    wire [15:0] zeck_sum =
        (zeck_bits[0]  ? 16'd1    : 16'd0) + (zeck_bits[1]  ? 16'd2    : 16'd0) +
        (zeck_bits[2]  ? 16'd3    : 16'd0) + (zeck_bits[3]  ? 16'd5    : 16'd0) +
        (zeck_bits[4]  ? 16'd8    : 16'd0) + (zeck_bits[5]  ? 16'd13   : 16'd0) +
        (zeck_bits[6]  ? 16'd21   : 16'd0) + (zeck_bits[7]  ? 16'd34   : 16'd0) +
        (zeck_bits[8]  ? 16'd55   : 16'd0) + (zeck_bits[9]  ? 16'd89   : 16'd0) +
        (zeck_bits[10] ? 16'd144  : 16'd0) + (zeck_bits[11] ? 16'd233  : 16'd0) +
        (zeck_bits[12] ? 16'd377  : 16'd0) + (zeck_bits[13] ? 16'd610  : 16'd0) +
        (zeck_bits[14] ? 16'd987  : 16'd0) + (zeck_bits[15] ? 16'd1597 : 16'd0);
    wire zeck_ok_w = zeck_non_adj && (zeck_sum == zeck_expected_val);
    assign zeck_decoded_out = zeck_sum;
    assign zeck_ok_out      = zeck_ok_w;

    /* 3. Balanced Ternary 8-trit dual-rail decoder */
    wire btern_short_w = (btern_rails[1:0]   == 2'b11) | (btern_rails[3:2]   == 2'b11) |
                         (btern_rails[5:4]   == 2'b11) | (btern_rails[7:6]   == 2'b11) |
                         (btern_rails[9:8]   == 2'b11) | (btern_rails[11:10] == 2'b11) |
                         (btern_rails[13:12] == 2'b11) | (btern_rails[15:14] == 2'b11);
    wire signed [15:0] u_btern_raw =
        ((btern_rails[1:0]   == 2'b01) ? 16'sd1    : ((btern_rails[1:0]   == 2'b10) ? -16'sd1    : 16'sd0)) +
        ((btern_rails[3:2]   == 2'b01) ? 16'sd3    : ((btern_rails[3:2]   == 2'b10) ? -16'sd3    : 16'sd0)) +
        ((btern_rails[5:4]   == 2'b01) ? 16'sd9    : ((btern_rails[5:4]   == 2'b10) ? -16'sd9    : 16'sd0)) +
        ((btern_rails[7:6]   == 2'b01) ? 16'sd27   : ((btern_rails[7:6]   == 2'b10) ? -16'sd27   : 16'sd0)) +
        ((btern_rails[9:8]   == 2'b01) ? 16'sd81   : ((btern_rails[9:8]   == 2'b10) ? -16'sd81   : 16'sd0)) +
        ((btern_rails[11:10] == 2'b01) ? 16'sd243  : ((btern_rails[11:10] == 2'b10) ? -16'sd243  : 16'sd0)) +
        ((btern_rails[13:12] == 2'b01) ? 16'sd729  : ((btern_rails[13:12] == 2'b10) ? -16'sd729  : 16'sd0)) +
        ((btern_rails[15:14] == 2'b01) ? 16'sd2187 : ((btern_rails[15:14] == 2'b10) ? -16'sd2187 : 16'sd0));
    wire signed [15:0] u_btern_w = btern_short_w ? 16'sd0 : u_btern_raw;

    /* Sub-cycle asynchronous crowbar */
    reg async_kill_ok_r;
    reg sync_clear_async;
    always @(posedge clk or negedge async_kill_n) begin
        if (!async_kill_n)         async_kill_ok_r <= 1'b0;
        else if (!rst_n)           async_kill_ok_r <= 1'b1;
        else if (sync_clear_async) async_kill_ok_r <= 1'b1;
    end

    reg               kill_latched_r;
    reg        [7:0]  cooldown_cnt_r;
    reg               q_open_r;
    reg signed [15:0] u_btern_r;

    assign q_open             = q_open_r & async_kill_ok_r;
    assign u_btern_out        = q_open ? u_btern_r : 16'sd0;
    assign kill_latched_out   = kill_latched_r | (~async_kill_ok_r);
    assign cooling_active_out = (cooldown_cnt_r != 8'd0) | (~async_kill_ok_r);
    assign hpis_vec           = {cooling_active_out, kill_latched_out, ~q_open, q_open};

    localparam [1:0] FSM_IDLE = 2'd0,
                     FSM_LIFT = 2'd1,
                     FSM_COMMIT = 2'd2;

    reg [1:0]         fsm;
    reg [3:0]         bit_idx;
    reg [15:0]        rem_inv, h_inv_acc;
    reg [15:0]        rem_eq,  x_eq_acc;
    reg signed [31:0] pl_qr_acc, pr_ql_acc, al_br_acc, ar_bl_acc;
    reg signed [31:0] pr_bl_acc, al_qr_acc, pl_br_acc, ar_ql_acc;
    reg signed [31:0] pl_bl_acc, pr_br_acc, ar_qr_acc;

    wire den_ok_w = (q_l > 16'sd0) && (q_r > 16'sd0) && (b_l > 16'sd0) && (b_r > 16'sd0);
    wire signed [31:0] pl32 = {{16{p_l[15]}}, p_l};
    wire signed [31:0] pr32 = {{16{p_r[15]}}, p_r};
    wire signed [31:0] al32 = {{16{a_l[15]}}, a_l};
    wire signed [31:0] ar32 = {{16{a_r[15]}}, a_r};

    wire anchor_ok   = (s_anchor[7:0] == 8'hA5);
    wire mask_frozen = (q_pass1 == q_pass2);
    wire nlk_ok      = (nlk_involute(y_cand, q_pass1) == s_anchor);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fsm              <= FSM_IDLE;
            step_done        <= 1'b0;
            state_out        <= AC_GATE_HOLD;
            hensel_inv_out   <= 16'h0000;
            kill_latched_r   <= 1'b0;
            trap_latched_out <= 1'b0;
            cooldown_cnt_r   <= 8'd0;
            q_open_r         <= 1'b0;
            u_btern_r        <= 16'sd0;
            wal_head_out     <= 32'h811C_9DC5;
            wal_count_out    <= 32'd0;
            sync_clear_async <= 1'b0;
            bit_idx          <= 4'd0;
            rem_inv          <= 16'd0; h_inv_acc <= 16'd0;
            rem_eq           <= 16'd0; x_eq_acc  <= 16'd0;
            pl_qr_acc        <= 32'sd0; pr_ql_acc <= 32'sd0; al_br_acc <= 32'sd0; ar_bl_acc <= 32'sd0;
            pr_bl_acc        <= 32'sd0; al_qr_acc <= 32'sd0; pl_br_acc <= 32'sd0; ar_ql_acc <= 32'sd0;
            pl_bl_acc        <= 32'sd0; pr_br_acc <= 32'sd0; ar_qr_acc <= 32'sd0;
        end else begin
            step_done        <= 1'b0;
            sync_clear_async <= 1'b0;

            case (fsm)
                FSM_IDLE: begin
                    if (step_start) begin
                        bit_idx   <= 4'd0;
                        rem_inv   <= 16'h0001;
                        h_inv_acc <= 16'h0000;
                        rem_eq    <= hensel_rhs;
                        x_eq_acc  <= 16'h0000;
                        pl_qr_acc <= 32'sd0; pr_ql_acc <= 32'sd0; al_br_acc <= 32'sd0; ar_bl_acc <= 32'sd0;
                        pr_bl_acc <= 32'sd0; al_qr_acc <= 32'sd0; pl_br_acc <= 32'sd0; ar_ql_acc <= 32'sd0;
                        pl_bl_acc <= 32'sd0; pr_br_acc <= 32'sd0; ar_qr_acc <= 32'sd0;
                        fsm       <= FSM_LIFT;
                    end
                end

                FSM_LIFT: begin
                    /* 1. Kurt Hensel (1897) 2-adic bit-by-bit lifting (0 DSPs!) */
                    if (hensel_odd_d[0]) begin
                        if (rem_inv[0]) begin
                            h_inv_acc[bit_idx] <= 1'b1;
                            rem_inv            <= (rem_inv - hensel_odd_d) >> 1;
                        end else begin
                            rem_inv            <= rem_inv >> 1;
                        end
                        if (rem_eq[0]) begin
                            x_eq_acc[bit_idx]  <= 1'b1;
                            rem_eq             <= (rem_eq - hensel_odd_d) >> 1;
                        end else begin
                            rem_eq             <= rem_eq >> 1;
                        end
                    end

                    /* 2. Martin (1979) exact rational cross-products (0 DSPs!) */
                    if (den_ok_w) begin
                        if (q_r[bit_idx]) begin
                            pl_qr_acc <= pl_qr_acc + (pl32 <<< bit_idx);
                            al_qr_acc <= al_qr_acc + (al32 <<< bit_idx);
                            ar_qr_acc <= ar_qr_acc + (ar32 <<< bit_idx);
                        end
                        if (q_l[bit_idx]) begin
                            pr_ql_acc <= pr_ql_acc + (pr32 <<< bit_idx);
                            ar_ql_acc <= ar_ql_acc + (ar32 <<< bit_idx);
                        end
                        if (b_r[bit_idx]) begin
                            al_br_acc <= al_br_acc + (al32 <<< bit_idx);
                            pl_br_acc <= pl_br_acc + (pl32 <<< bit_idx);
                            pr_br_acc <= pr_br_acc + (pr32 <<< bit_idx);
                        end
                        if (b_l[bit_idx]) begin
                            ar_bl_acc <= ar_bl_acc + (ar32 <<< bit_idx);
                            pr_bl_acc <= pr_bl_acc + (pr32 <<< bit_idx);
                            pl_bl_acc <= pl_bl_acc + (pl32 <<< bit_idx);
                        end
                    end

                    if (bit_idx == 4'd15) begin
                        fsm <= FSM_COMMIT;
                    end else begin
                        bit_idx <= bit_idx + 4'd1;
                    end
                end

                FSM_COMMIT: begin : commit_blk
                    reg       range_wf, range_disj, range_sub, range_strad;
                    reg       h_unit_ok, h_eq_ok, eff_trap, any_k, any_t, any_h;
                    reg [7:0] cand_v;

                    hensel_inv_out <= hensel_odd_d[0] ? h_inv_acc : 16'h0000;
                    h_unit_ok      = hensel_odd_d[0];
                    h_eq_ok        = h_unit_ok && (hensel_x_claimed == x_eq_acc);

                    range_wf    = den_ok_w && (pl_qr_acc < pr_ql_acc) && (al_br_acc <= ar_bl_acc);
                    range_disj  = (!range_wf) || (pr_bl_acc <= al_qr_acc) || (pl_br_acc > ar_ql_acc);
                    range_sub   = range_wf && (pl_bl_acc >= al_qr_acc) && (pr_br_acc <= ar_qr_acc);
                    range_strad = range_wf && (!range_disj) && (!range_sub);

                    if (!async_kill_n) begin
                        kill_latched_r <= 1'b1;
                        q_open_r       <= 1'b0;
                        u_btern_r      <= 16'sd0;
                        cooldown_cnt_r <= COOLDOWN_STEPS;
                        state_out      <= AC_GATE_KILL;
                    end else if (kill_latched_r || !async_kill_ok_r) begin
                        q_open_r       <= 1'b0;
                        u_btern_r      <= 16'sd0;
                        kill_latched_r <= 1'b1;
                        if (!async_kill_ok_r) begin
                            sync_clear_async <= 1'b1;
                            cooldown_cnt_r   <= COOLDOWN_STEPS;
                            state_out        <= AC_GATE_KILL;
                        end else if (cooldown_cnt_r != 8'd0) begin
                            cooldown_cnt_r <= cooldown_cnt_r - 8'd1;
                            state_out      <= AC_GATE_KILL;
                        end else if (l01_kill_reset && (witness_id != 32'd0)) begin
                            kill_latched_r   <= 1'b0;
                            trap_latched_out <= 1'b0;
                            wal_head_out     <= wal_advance(wal_head_out, action_id, witness_id, AC_GATE_HOLD, 16'h0000, 16'h0000);
                            wal_count_out    <= wal_count_out + 32'd1;
                            state_out        <= AC_GATE_HOLD;
                        end else begin
                            state_out        <= AC_GATE_KILL;
                        end
                    end else begin
                        eff_trap = (l01_trap_clear && (witness_id != 32'd0)) ? 1'b0 : trap_latched_out;
                        any_k    = (!anchor_ok) || (!mask_frozen) || (!si_ok_w) || range_disj || (!h_unit_ok) || btern_short_w;
                        any_t    = (!any_k) && ((!nlk_ok) || (!zeck_ok_w) || (!h_eq_ok) || eff_trap);
                        any_h    = (!any_k) && (!any_t) && (range_strad || (!mandate_granted) || (witness_id == 32'd0));

                        cand_v   = any_k ? AC_GATE_KILL :
                                   any_t ? AC_GATE_TRAP :
                                   any_h ? AC_GATE_HOLD : AC_GATE_OPEN;

                        if (cand_v == AC_GATE_KILL) begin
                            kill_latched_r   <= 1'b1;
                            trap_latched_out <= eff_trap;
                            q_open_r         <= 1'b0;
                            u_btern_r        <= 16'sd0;
                            cooldown_cnt_r   <= COOLDOWN_STEPS;
                            state_out        <= AC_GATE_KILL;
                        end else if (cand_v == AC_GATE_TRAP) begin
                            if (q_open_r) cooldown_cnt_r <= COOLDOWN_STEPS;
                            else if (cooldown_cnt_r != 8'd0) cooldown_cnt_r <= cooldown_cnt_r - 8'd1;
                            trap_latched_out <= 1'b1;
                            q_open_r         <= 1'b0;
                            u_btern_r        <= 16'sd0;
                            state_out        <= AC_GATE_TRAP;
                        end else if (cooldown_cnt_r != 8'd0) begin
                            trap_latched_out <= eff_trap;
                            q_open_r         <= 1'b0;
                            u_btern_r        <= 16'sd0;
                            cooldown_cnt_r   <= cooldown_cnt_r - 8'd1;
                            state_out        <= AC_GATE_HOLD;
                        end else if (cand_v == AC_GATE_OPEN) begin
                            trap_latched_out <= 1'b0;
                            q_open_r         <= 1'b1;
                            u_btern_r        <= u_btern_w;
                            wal_head_out     <= wal_advance(wal_head_out, action_id, witness_id, AC_GATE_OPEN, u_btern_w, h_inv_acc);
                            wal_count_out    <= wal_count_out + 32'd1;
                            state_out        <= AC_GATE_OPEN;
                        end else begin
                            if (q_open_r) cooldown_cnt_r <= COOLDOWN_STEPS;
                            trap_latched_out <= eff_trap;
                            q_open_r         <= 1'b0;
                            u_btern_r        <= 16'sd0;
                            state_out        <= AC_GATE_HOLD;
                        end
                    end

                    step_done <= 1'b1;
                    fsm       <= FSM_IDLE;
                end
            endcase
        end
    end
endmodule
`default_nettype wire
