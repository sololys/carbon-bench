/* ============================================================================
 * atomic_sluice_3600.sv
 * Synthesizable SystemVerilog RTL for SALON NOTE #8 // ATOMIC_SLUICE_3600_v1_0
 *   - 0 float, 0 SB_MAC16 DSPs (16-tick restoring shift-subtractor + shift-add tau_R)
 *   - Sub-cycle asynchronous crowbar flip-flop (async_kill_n -> SB_DFFER)
 *   - Exact 3600-Rydberg shell LUT, Pauli exclusion & electric-dipole selection
 * ============================================================================ */

`default_nettype none

module atomic_sluice_3600 #(
    parameter logic [31:0] TAU_FRESH_MAX  = 32'd100,
    parameter logic [7:0]  COOLDOWN_STEPS = 8'd2
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               async_kill_n,
    input  wire               step_start,

    /* L0 NLK */
    input  wire        [31:0] s_anchor,
    input  wire        [31:0] y_cand,
    input  wire        [31:0] q_pass1,
    input  wire        [31:0] q_pass2,

    /* Atomic Quantum Numbers & Rydberg-3600 Claim */
    input  wire signed [7:0]  n_init,
    input  wire signed [7:0]  l_init,
    input  wire signed [7:0]  ml_init,
    input  wire signed [7:0]  two_ms_init,
    input  wire signed [7:0]  n_final,
    input  wire signed [7:0]  l_final,
    input  wire signed [7:0]  ml_final,
    input  wire signed [7:0]  two_ms_final,
    input  wire               occ_valid,
    input  wire signed [7:0]  occ_n,
    input  wire signed [7:0]  occ_l,
    input  wire signed [7:0]  occ_ml,
    input  wire signed [7:0]  occ_two_ms,
    input  wire signed [15:0] de_rydberg_claimed,

    /* L1 E-TOR & CAPA */
    input  wire signed [15:0] error_count,
    input  wire signed [15:0] rho_min_pm,
    input  wire signed [15:0] load_pm,
    input  wire        [31:0] witness_age_cycles,

    /* L2 CVTK & Seam */
    input  wire               symmetry_peer_equal,
    input  wire               mandate_granted,
    input  wire        [31:0] action_id,
    input  wire        [31:0] witness_id,
    input  wire signed [15:0] loop_residual_pi,

    /* L3 Q4.12 CPCA-B */
    input  wire signed [15:0] u_nom,
    input  wire signed [15:0] u_lo,
    input  wire signed [15:0] u_hi,
    input  wire signed [15:0] g_t,
    input  wire signed [15:0] g_prev,
    input  wire signed [15:0] beta,
    input  wire signed [15:0] b_t,
    input  wire signed [15:0] tau_hold,
    input  wire signed [15:0] tau_kill,

    /* L4 Resets & Faults */
    input  wire               l01_kill_reset,
    input  wire               l01_trap_clear,
    input  wire               inject_rail_fault,

    /* Outputs */
    output reg                step_done,
    output reg         [7:0]  state_out,
    output wire        [3:0]  hpis_vec,
    output wire signed [15:0] u_out,
    output wire signed [15:0] de_photon,
    output wire               q_open,
    output wire               kill_latched_out,
    output reg                trap_latched_out,
    output wire               cooling_active_out,
    output reg         [31:0] wal_head_out,
    output reg         [31:0] wal_count_out
);

    localparam logic [7:0] AS_GATE_KILL = 8'h00;
    localparam logic [7:0] AS_GATE_HOLD = 8'h3C;
    localparam logic [7:0] AS_GATE_TRAP = 8'h5A;
    localparam logic [7:0] AS_GATE_OPEN = 8'hA5;
    localparam logic [7:0] AS_GUARD_B   = 8'hA5;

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

    function automatic [15:0] feistel_f16(input [15:0] half, input [15:0] key);
        logic [15:0] s;
        begin
            s = sbox16(half ^ key);
            feistel_f16 = {s[12:0], s[15:13]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] nlk_involute(input [31:0] st, input [31:0] qk);
        logic [15:0] l, r, kl, kr;
        begin
            l  = st[31:16]; r  = st[15:0];
            kl = qk[31:16]; kr = qk[15:0];
            l  = l ^ feistel_f16(r, kr);
            r  = r ^ feistel_f16(l, kl);
            l  = l ^ feistel_f16(r, kr);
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
        input [7:0] st, input [15:0] u_app, input [15:0] de_ph
    );
        logic [31:0] w0, w1, p1;
        begin
            w0 = prev ^ act ^ 32'h9E37_79B9 ^ {8'h00, de_ph, 8'h00};
            w1 = wit ^ {st, 8'h00, u_app};
            p1 = perm32(w1);
            wal_advance = perm32(w0) ^ {p1[20:0], p1[31:21]};
        end
    endfunction

    function automatic signed [15:0] shell_e3600(input signed [7:0] n);
        case (n)
            8'sd1:   shell_e3600 = -16'sd3600;
            8'sd2:   shell_e3600 = -16'sd900;
            8'sd3:   shell_e3600 = -16'sd400;
            8'sd4:   shell_e3600 = -16'sd225;
            8'sd5:   shell_e3600 = -16'sd144;
            8'sd6:   shell_e3600 = -16'sd100;
            default: shell_e3600 = 16'sd0;
        endcase
    endfunction

    function automatic logic qnum_ok(
        input signed [7:0] n, input signed [7:0] l,
        input signed [7:0] ml, input signed [7:0] tms
    );
        qnum_ok = (n >= 8'sd1) && (n <= 8'sd6) &&
                  (l >= 8'sd0) && (l < n) &&
                  (ml >= -l) && (ml <= l) &&
                  ((tms == -8'sd1) || (tms == 8'sd1));
    endfunction

    /* Sub-cycle asynchronous crowbar latch (maps to SB_DFFER on iCE40UP5K) */
    reg async_kill_ok_r;
    reg sync_clear_async_fault;
    wire async_rst = (!rst_n) ? 1'b0 : async_kill_n;

    always @(posedge clk or negedge async_kill_n) begin
        if (!async_kill_n) begin
            async_kill_ok_r <= 1'b0;
        end else if (!rst_n) begin
            async_kill_ok_r <= 1'b1;
        end else if (sync_clear_async_fault) begin
            async_kill_ok_r <= 1'b1;
        end
    end

    reg               kill_latched_r;
    reg        [7:0]  cooldown_cnt_r;
    reg               q_open_r;
    reg signed [15:0] u_out_r;
    reg signed [15:0] de_out_r;

    assign q_open             = q_open_r & async_kill_ok_r;
    assign u_out              = q_open ? u_out_r  : 16'sd0;
    assign de_photon          = q_open ? de_out_r : 16'sd0;
    assign kill_latched_out   = kill_latched_r | (~async_kill_ok_r);
    assign cooling_active_out = (cooldown_cnt_r != 8'd0) | (~async_kill_ok_r);
    assign hpis_vec           = {cooling_active_out, kill_latched_out, ~q_open, q_open};

    /* 16-tick restoring shift-subtractor + shift-add tau_R + shift-add beta*u_cpca (0 DSPs!) */
    localparam [1:0] FSM_IDLE = 2'd0,
                     FSM_CALC = 2'd1,
                     FSM_POST = 2'd2,
                     FSM_COMMIT = 2'd3;

    reg  [1:0]  fsm;
    reg  [4:0]  bit_idx;
    reg  [31:0] div_rem;
    reg  [31:0] div_quot;
    reg  [31:0] div_den;
    reg  [47:0] tau_kill_acc;
    reg  [47:0] tau_hold_acc;
    reg  [31:0] tau_denom_r;
    reg  [47:0] post_prod_acc;
    reg  [16:0] abs_u_r;
    reg         prod_neg_r;
    reg signed [15:0] u_cpca_r;
    reg         cpca_feas_r;
    reg         cpca_nom_safe_r;
    reg         tau_le_kill_r;
    reg         tau_lt_hold_r;

    wire signed [17:0] dg_w = $signed({{2{g_t[15]}}, g_t}) - $signed({{2{g_prev[15]}}, g_prev});
    wire [31:0] denom_init  = (dg_w > 18'sd256) ? {14'd0, dg_w[17:0]} : 32'd256;
    wire [31:0] lhs_tau_w   = (g_t < 16'sd0) ? ({16'd0, (-g_t)} << 12) : 32'd0;
    wire signed [31:0] b_sc = $signed({{16{b_t[15]}}, b_t}) <<< 12;
    wire [31:0] beta_abs_w  = (beta >= 16'sd0) ? {16'd0, beta} : {16'd0, (-beta)};
    wire signed [31:0] lo_pos_w = -$signed(beta_abs_w << 15);
    wire signed [31:0] hi_pos_w =  $signed((beta_abs_w << 15) - beta_abs_w);
    wire signed [31:0] lo_neg_w = -$signed((beta_abs_w << 15) - beta_abs_w);
    wire signed [31:0] hi_neg_w =  $signed(beta_abs_w << 15);

    wire [31:0] n_pos_init = (beta > 16'sd0) ? $unsigned(b_sc - lo_pos_w) : $unsigned(b_sc + hi_neg_w);

    /* Combinational atomic & L0..L2 checks */
    wire qn_all_ok = qnum_ok(n_init, l_init, ml_init, two_ms_init) &&
                     qnum_ok(n_final, l_final, ml_final, two_ms_final) &&
                     (!occ_valid || qnum_ok(occ_n, occ_l, occ_ml, occ_two_ms));
    wire signed [15:0] e_init_w  = shell_e3600(n_init);
    wire signed [15:0] e_final_w = shell_e3600(n_final);
    wire signed [15:0] de_exact_w = e_init_w - e_final_w;

    wire pauli_kill_w = occ_valid && (n_final == occ_n) && (l_final == occ_l) &&
                        (ml_final == occ_ml) && (two_ms_final == occ_two_ms);
    wire stationary_hold_w = qn_all_ok && (n_init == n_final) && (l_init == l_final) &&
                             (ml_init == ml_final) && (two_ms_init == two_ms_final) &&
                             (de_rydberg_claimed == 16'sd0);
    wire interstitial_kill_w = (!qn_all_ok) || (n_init < n_final) ||
                               (de_rydberg_claimed != de_exact_w) ||
                               ((n_init == n_final) && !stationary_hold_w);
    wire [7:0] dl_abs  = (l_init >= l_final)   ? (l_init - l_final)   : (l_final - l_init);
    wire [7:0] dml_abs = (ml_init >= ml_final) ? (ml_init - ml_final) : (ml_final - ml_init);
    wire dipole_ok_w   = (n_init > n_final) && (dl_abs == 8'd1) && (dml_abs <= 8'd1) &&
                         (two_ms_init == two_ms_final);
    wire metastable_hold_w = qn_all_ok && !interstitial_kill_w && !stationary_hold_w && !dipole_ok_w;

    wire anchor_ok_w   = (s_anchor[7:0] == AS_GUARD_B);
    wire mask_frozen_w = (q_pass1 == q_pass2);
    wire nlk_ok_w      = (nlk_involute(y_cand, q_pass1) == s_anchor);

    wire range_ok_w = (error_count >= 16'sd0) && (error_count <= 16'sd1000) &&
                      (rho_min_pm  >= 16'sd0) && (rho_min_pm  <= 16'sd1000) &&
                      (load_pm     >= 16'sd0) && (load_pm     <= 16'sd1000);
    wire signed [17:0] g_e_w = ((error_count >= 16'sd0) && (error_count < 16'sd500))
                               ? (18'sd1000 - ($signed({{2{error_count[15]}}, error_count}) <<< 1))
                               : 18'sd0;
    wire etor_kill_w = (!range_ok_w) || (g_e_w < $signed({{2{rho_min_pm[15]}}, rho_min_pm}));
    wire etor_hold_w = ((g_e_w - $signed({{2{rho_min_pm[15]}}, rho_min_pm})) < 18'sd50) ||
                       (load_pm > 16'sd540) ||
                       (witness_age_cycles > TAU_FRESH_MAX);

    wire cvtk_kill_w = !symmetry_peer_equal;
    wire cvtk_hold_w = (!mandate_granted) || (witness_id == 32'd0) || (loop_residual_pi != 16'sd0);
    wire bounds_bad_w = (u_lo > u_hi) || (g_t >= 16'sd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fsm                    <= FSM_IDLE;
            step_done              <= 1'b0;
            state_out              <= AS_GATE_HOLD;
            kill_latched_r         <= 1'b0;
            trap_latched_out       <= 1'b0;
            cooldown_cnt_r         <= 8'd0;
            q_open_r               <= 1'b0;
            u_out_r                <= 16'sd0;
            de_out_r               <= 16'sd0;
            wal_head_out           <= 32'h811C_9DC5;
            wal_count_out          <= 32'd0;
            sync_clear_async_fault <= 1'b0;
            bit_idx                <= 5'd0;
            div_rem                <= 32'd0;
            div_quot               <= 32'd0;
            div_den                <= 32'd1;
            tau_kill_acc           <= 48'd0;
            tau_hold_acc           <= 48'd0;
            tau_denom_r            <= 32'd0;
            post_prod_acc          <= 48'd0;
            abs_u_r                <= 17'd0;
            prod_neg_r             <= 1'b0;
            u_cpca_r               <= 16'sd0;
            cpca_feas_r            <= 1'b0;
            cpca_nom_safe_r        <= 1'b0;
            tau_le_kill_r          <= 1'b0;
            tau_lt_hold_r          <= 1'b0;
        end else begin
            step_done              <= 1'b0;
            sync_clear_async_fault <= 1'b0;

            case (fsm)
                FSM_IDLE: begin
                    if (step_start) begin
                        if (!async_kill_n) begin
                            kill_latched_r <= 1'b1;
                            q_open_r       <= 1'b0;
                            u_out_r        <= 16'sd0;
                            de_out_r       <= 16'sd0;
                            cooldown_cnt_r <= COOLDOWN_STEPS;
                            state_out      <= AS_GATE_KILL;
                            step_done      <= 1'b1;
                        end else if (kill_latched_r || !async_kill_ok_r) begin
                            q_open_r       <= 1'b0;
                            u_out_r        <= 16'sd0;
                            de_out_r       <= 16'sd0;
                            kill_latched_r <= 1'b1;
                            if (!async_kill_ok_r) begin
                                sync_clear_async_fault <= 1'b1;
                                cooldown_cnt_r         <= COOLDOWN_STEPS;
                                state_out              <= AS_GATE_KILL;
                            end else if (cooldown_cnt_r != 8'd0) begin
                                cooldown_cnt_r <= cooldown_cnt_r - 8'd1;
                                state_out      <= AS_GATE_KILL;
                            end else if (l01_kill_reset && (witness_id != 32'd0)) begin
                                kill_latched_r <= 1'b0;
                                trap_latched_out <= 1'b0;
                                wal_head_out   <= wal_advance(wal_head_out, action_id, witness_id, AS_GATE_HOLD, 16'h0000, 16'h0000);
                                wal_count_out  <= wal_count_out + 32'd1;
                                state_out      <= AS_GATE_HOLD;
                            end else begin
                                state_out      <= AS_GATE_KILL;
                            end
                            step_done <= 1'b1;
                        end else begin
                            /* Launch 32-bit restoring division + 16-bit tau_R shift-add */
                            div_rem      <= 32'd0;
                            div_quot     <= n_pos_init;
                            div_den      <= (beta_abs_w == 32'd0) ? 32'd1 : beta_abs_w;
                            tau_denom_r  <= denom_init;
                            tau_kill_acc <= 48'd0;
                            tau_hold_acc <= 48'd0;
                            bit_idx      <= 5'd0;
                            fsm          <= FSM_CALC;
                        end
                    end
                end

                FSM_CALC: begin
                    /* 2 bits of 32-bit restoring division per clock => 16 clocks total! */
                    begin : div_2bit_step
                        reg [32:0] r1, r2;
                        reg [31:0] q1, q2;
                        r1 = {div_rem[31:0], div_quot[31]};
                        if (r1 >= {1'b0, div_den}) begin
                            r1 = r1 - {1'b0, div_den};
                            q1 = {div_quot[30:0], 1'b1};
                        end else begin
                            q1 = {div_quot[30:0], 1'b0};
                        end
                        r2 = {r1[31:0], q1[31]};
                        if (r2 >= {1'b0, div_den}) begin
                            r2 = r2 - {1'b0, div_den};
                            q2 = {q1[30:0], 1'b1};
                        end else begin
                            q2 = {q1[30:0], 1'b0};
                        end
                        div_rem  <= r2[31:0];
                        div_quot <= q2;
                    end

                    /* 1 bit of 16-bit shift-add for tau_kill * denom and tau_hold * denom */
                    if ((tau_kill > 16'sd0) && tau_kill[bit_idx[3:0]]) begin
                        tau_kill_acc <= tau_kill_acc + ({16'd0, tau_denom_r} << bit_idx[3:0]);
                    end
                    if ((tau_hold > 16'sd0) && tau_hold[bit_idx[3:0]]) begin
                        tau_hold_acc <= tau_hold_acc + ({16'd0, tau_denom_r} << bit_idx[3:0]);
                    end

                    if (bit_idx == 5'd15) begin
                        fsm     <= FSM_POST;
                        bit_idx <= 5'd0;
                    end else begin
                        bit_idx <= bit_idx + 5'd1;
                    end
                end

                FSM_POST: begin
                    if (bit_idx == 5'd0) begin
                        tau_le_kill_r <= (tau_kill > 16'sd0) && ({16'd0, lhs_tau_w} <= tau_kill_acc);
                        tau_lt_hold_r <= (tau_hold > 16'sd0) && ({16'd0, lhs_tau_w} <  tau_hold_acc);

                        if (bounds_bad_w) begin
                            cpca_feas_r     <= 1'b0;
                            cpca_nom_safe_r <= 1'b0;
                            u_cpca_r        <= 16'sd0;
                        end else if (beta == 16'sd0) begin
                            cpca_feas_r     <= (b_t >= 16'sd0);
                            cpca_nom_safe_r <= (b_t >= 16'sd0) && (u_nom >= u_lo) && (u_nom <= u_hi);
                            u_cpca_r        <= (b_t >= 16'sd0)
                                               ? ((u_nom < u_lo) ? u_lo : ((u_nom > u_hi) ? u_hi : u_nom))
                                               : 16'sd0;
                        end else if (beta > 16'sd0) begin
                            if (b_sc < lo_pos_w) begin
                                cpca_feas_r     <= 1'b0;
                                cpca_nom_safe_r <= 1'b0;
                                u_cpca_r        <= 16'sd0;
                            end else if (b_sc >= hi_pos_w) begin
                                cpca_feas_r     <= 1'b1;
                                cpca_nom_safe_r <= (u_nom >= u_lo) && (u_nom <= u_hi);
                                u_cpca_r        <= (u_nom < u_lo) ? u_lo : ((u_nom > u_hi) ? u_hi : u_nom);
                            end else begin : pos_clamp_blk
                                reg signed [31:0] u_bnd;
                                reg signed [15:0] u_mx;
                                reg               feas;
                                u_bnd = $signed(div_quot) - 32'sd32768;
                                feas  = (u_bnd >= $signed({{16{u_lo[15]}}, u_lo}));
                                u_mx  = (u_bnd > $signed({{16{u_hi[15]}}, u_hi})) ? u_hi : $signed(u_bnd[15:0]);
                                cpca_feas_r     <= feas;
                                cpca_nom_safe_r <= feas && (u_nom >= u_lo) && (u_nom <= u_mx) && (u_nom <= u_hi);
                                u_cpca_r        <= feas ? ((u_nom < u_lo) ? u_lo : ((u_nom > u_mx) ? u_mx : u_nom)) : 16'sd0;
                            end
                        end else begin
                            if (b_sc < lo_neg_w) begin
                                cpca_feas_r     <= 1'b0;
                                cpca_nom_safe_r <= 1'b0;
                                u_cpca_r        <= 16'sd0;
                            end else if (b_sc >= hi_neg_w) begin
                                cpca_feas_r     <= 1'b1;
                                cpca_nom_safe_r <= (u_nom >= u_lo) && (u_nom <= u_hi);
                                u_cpca_r        <= (u_nom < u_lo) ? u_lo : ((u_nom > u_hi) ? u_hi : u_nom);
                            end else begin : neg_clamp_blk
                                reg signed [31:0] u_bnd;
                                reg signed [15:0] u_mn;
                                reg               feas;
                                u_bnd = 32'sd32768 - $signed(div_quot);
                                feas  = (u_bnd <= $signed({{16{u_hi[15]}}, u_hi}));
                                u_mn  = (u_bnd < $signed({{16{u_lo[15]}}, u_lo})) ? u_lo : $signed(u_bnd[15:0]);
                                cpca_feas_r     <= feas;
                                cpca_nom_safe_r <= feas && (u_nom >= u_mn) && (u_nom >= u_lo) && (u_nom <= u_hi);
                                u_cpca_r        <= feas ? ((u_nom < u_mn) ? u_mn : ((u_nom > u_hi) ? u_hi : u_nom)) : 16'sd0;
                            end
                        end
                        post_prod_acc <= 48'd0;
                        bit_idx       <= 5'd1;
                    end else if (bit_idx == 5'd1) begin
                        abs_u_r    <= (u_cpca_r >= 16'sd0) ? {1'b0, u_cpca_r} : {1'b0, (-u_cpca_r)};
                        prod_neg_r <= (beta[15] ^ u_cpca_r[15]) && (beta != 16'sd0) && (u_cpca_r != 16'sd0);
                        bit_idx    <= 5'd2;
                    end else begin
                        /* 17 ticks (bit_idx 2..18) shift-add for |beta| * |u_cpca| (0 DSPs) */
                        if (abs_u_r[bit_idx - 5'd2]) begin
                            post_prod_acc <= post_prod_acc + ({16'd0, beta_abs_w} << (bit_idx - 5'd2));
                        end
                        if (bit_idx == 5'd18) begin
                            fsm <= FSM_COMMIT;
                        end else begin
                            bit_idx <= bit_idx + 5'd1;
                        end
                    end
                end

                FSM_COMMIT: begin : commit_blk
                    reg signed [47:0] lhs_b, rhs_b;
                    reg               eff_trap, post_ok, cpca_k, cpca_h;
                    reg               any_k, any_t, any_h, d_c, d_cn, rail_ok;
                    reg        [7:0]  cand_v;

                    lhs_b    = prod_neg_r ? -$signed(post_prod_acc) : $signed(post_prod_acc);
                    rhs_b    = $signed({{32{b_t[15]}}, b_t}) <<< 12;
                    post_ok  = cpca_feas_r && (lhs_b <= rhs_b);
                    eff_trap = (l01_trap_clear && (witness_id != 32'd0)) ? 1'b0 : trap_latched_out;
                    cpca_k   = bounds_bad_w || (!cpca_feas_r && tau_le_kill_r);
                    cpca_h   = (!cpca_feas_r && !tau_le_kill_r) || (cpca_feas_r && tau_lt_hold_r && !cpca_nom_safe_r);

                    any_k = (!anchor_ok_w) || (!mask_frozen_w) || pauli_kill_w || interstitial_kill_w ||
                            etor_kill_w || cvtk_kill_w || cpca_k || (cpca_feas_r && !post_ok);
                    any_t = (!any_k) && ((!nlk_ok_w) || eff_trap);
                    any_h = (!any_k) && (!any_t) &&
                            (stationary_hold_w || metastable_hold_w || etor_hold_w || cvtk_hold_w || cpca_h);

                    cand_v = any_k ? AS_GATE_KILL :
                             any_t ? AS_GATE_TRAP :
                             any_h ? AS_GATE_HOLD : AS_GATE_OPEN;

                    d_c     = (cand_v == AS_GATE_OPEN) && (cooldown_cnt_r == 8'd0);
                    d_cn    = inject_rail_fault ? d_c : (~d_c);
                    rail_ok = (d_c != d_cn);

                    if (!async_kill_ok_r) begin
                        sync_clear_async_fault <= 1'b1;
                        kill_latched_r         <= 1'b1;
                        q_open_r               <= 1'b0;
                        u_out_r                <= 16'sd0;
                        de_out_r               <= 16'sd0;
                        cooldown_cnt_r         <= COOLDOWN_STEPS;
                        state_out              <= AS_GATE_KILL;
                    end else if ((cand_v == AS_GATE_KILL) || !rail_ok) begin
                        kill_latched_r   <= 1'b1;
                        trap_latched_out <= eff_trap;
                        q_open_r         <= 1'b0;
                        u_out_r          <= 16'sd0;
                        de_out_r         <= 16'sd0;
                        cooldown_cnt_r   <= COOLDOWN_STEPS;
                        state_out        <= AS_GATE_KILL;
                    end else if (cand_v == AS_GATE_TRAP) begin
                        if (q_open_r) cooldown_cnt_r <= COOLDOWN_STEPS;
                        else if (cooldown_cnt_r != 8'd0) cooldown_cnt_r <= cooldown_cnt_r - 8'd1;
                        trap_latched_out <= 1'b1;
                        q_open_r         <= 1'b0;
                        u_out_r          <= 16'sd0;
                        de_out_r         <= 16'sd0;
                        state_out        <= AS_GATE_TRAP;
                    end else if (cooldown_cnt_r != 8'd0) begin
                        trap_latched_out <= eff_trap;
                        q_open_r         <= 1'b0;
                        u_out_r          <= 16'sd0;
                        de_out_r         <= 16'sd0;
                        cooldown_cnt_r   <= cooldown_cnt_r - 8'd1;
                        state_out        <= AS_GATE_HOLD;
                    end else if (cand_v == AS_GATE_OPEN) begin
                        trap_latched_out <= 1'b0;
                        q_open_r         <= 1'b1;
                        u_out_r          <= u_cpca_r;
                        de_out_r         <= de_exact_w;
                        wal_head_out     <= wal_advance(wal_head_out, action_id, witness_id, AS_GATE_OPEN, u_cpca_r, de_exact_w);
                        wal_count_out    <= wal_count_out + 32'd1;
                        state_out        <= AS_GATE_OPEN;
                    end else begin
                        if (q_open_r) cooldown_cnt_r <= COOLDOWN_STEPS;
                        trap_latched_out <= eff_trap;
                        q_open_r         <= 1'b0;
                        u_out_r          <= 16'sd0;
                        de_out_r         <= 16'sd0;
                        state_out        <= AS_GATE_HOLD;
                    end

                    step_done <= 1'b1;
                    fsm       <= FSM_IDLE;
                end
            endcase
        end
    end
endmodule
`default_nettype wire
