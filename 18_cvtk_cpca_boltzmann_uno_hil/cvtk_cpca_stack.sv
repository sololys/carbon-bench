`timescale 1ns/1ps
/* ============================================================================
 * cvtk_cpca_stack.sv
 * Synthesizable 6-Layer CVTK + CPCA-B Authorization & Safety Stack
 * Zero-Float, Zero-DSP, 16-Tick Shift-Subtract Restoring Divider + SB_DFFER
 * ============================================================================ */

module cvtk_cpca_stack #(
    parameter [31:0] TAU_FRESH_MAX  = 32'd100,
    parameter [1:0]  COOLDOWN_STEPS = 2'd2
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               eval_start,
    input  logic               async_kill_n,

    /* L0: NLK */
    input  logic [31:0]        s_anchor,
    input  logic [31:0]        y_cand,
    input  logic [31:0]        q_key_pass1,
    input  logic [31:0]        q_key_pass2,

    /* L1: E-TOR & CAPA */
    input  logic signed [15:0] uncertainty_permille,
    input  logic signed [15:0] irreversib_permille,
    input  logic signed [15:0] capa_load_permille,
    input  logic [31:0]        witness_age_cycles,

    /* L2: CVTK & Article 36 */
    input  logic               symmetry_peer_equal,
    input  logic               mandate_granted,
    input  logic [31:0]        action_id,
    input  logic [31:0]        witness_id,

    /* L3: CPCA-B Q4.12 */
    input  logic signed [15:0] u_nom,
    input  logic signed [15:0] u_lo,
    input  logic signed [15:0] u_hi,
    input  logic signed [15:0] g_t,
    input  logic signed [15:0] g_prev,
    input  logic signed [15:0] beta,
    input  logic signed [15:0] b_t,
    input  logic signed [15:0] tau_hold,
    input  logic signed [15:0] tau_kill,

    /* L4: HPIS controls */
    input  logic               l01_kill_reset,
    input  logic               l01_trap_clear,
    input  logic               inject_rail_fault,

    output logic               eval_done,
    output logic [7:0]         verdict_out,
    output logic [3:0]         hpis_vec,
    output logic signed [15:0] u_out,
    output logic               q_open,
    output logic               kill_latched,
    output logic               trap_latched_out,
    output logic               cooling_active,
    output logic [31:0]        wal_head,
    output logic [31:0]        wal_count
);
    localparam [7:0] STACK_KILL = 8'h00;
    localparam [7:0] STACK_HOLD = 8'h3C;
    localparam [7:0] STACK_TRAP = 8'h5A;
    localparam [7:0] STACK_OPEN = 8'hA5;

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
        reg [15:0] s;
        begin
            s = sbox16(half ^ key);
            feistel_f16 = {s[12:0], s[15:13]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] nlk_involute(input [31:0] st, input [31:0] qk);
        reg [15:0] l0, r1, l2;
        begin
            l0 = st[31:16] ^ feistel_f16(st[15:0],  qk[15:0]);
            r1 = st[15:0]  ^ feistel_f16(l0,        qk[31:16]);
            l2 = l0        ^ feistel_f16(r1,        qk[15:0]);
            nlk_involute = {l2, r1};
        end
    endfunction

    function automatic [31:0] perm32(input [31:0] w);
        reg [31:0] p;
        begin
            p = {sbox16(w[31:16]), sbox16(w[15:0])};
            perm32 = p ^ {p[24:0], p[31:25]} ^ {p[12:0], p[31:13]};
        end
    endfunction

    function automatic [31:0] wal_advance(
        input [31:0] prev_h,
        input [31:0] act_id,
        input [31:0] wit_id,
        input [7:0]  verd,
        input [15:0] u_app
    );
        reg [31:0] w0, w1, p1;
        begin
            w0 = prev_h ^ act_id ^ 32'h9E37_79B9;
            w1 = wit_id ^ {verd, 8'h00, u_app};
            p1 = perm32(w1);
            wal_advance = perm32(w0) ^ {p1[20:0], p1[31:21]};
        end
    endfunction

    function automatic signed [15:0] clip16(
        input signed [15:0] x,
        input signed [15:0] lo,
        input signed [15:0] hi
    );
        if (x < lo) clip16 = lo;
        else if (x > hi) clip16 = hi;
        else clip16 = x;
    endfunction

    /* Single-async-edge hardware E-stop flip-flop (maps to iCE40 SB_DFFER) */
    logic commit_clear_async;
    logic ff_async_ok;
    always_ff @(posedge clk or negedge async_kill_n) begin
        if (!async_kill_n) begin
            ff_async_ok <= 1'b0;
        end else if (!rst_n || commit_clear_async) begin
            ff_async_ok <= 1'b1;
        end
    end

    /* Pre-computed setup wires for 16-tick divider & multiplier engine */
    wire signed [17:0] dg_18   = $signed(g_t) - $signed(g_prev);
    wire [15:0]        denom_w = (dg_18 > 18'sd256) ? dg_18[15:0] : 16'd256;
    wire [31:0]        lhs_tau = g_t[15] ? ({16'd0, (16'd0 - g_t)} << 12) : 32'd0;
    wire [15:0]        tk_u    = (tau_kill > 16'sd0) ? tau_kill[15:0] : 16'd0;
    wire [15:0]        th_u    = (tau_hold > 16'sd0) ? tau_hold[15:0] : 16'd0;

    wire               beta_pos = (beta > 16'sd0);
    wire               beta_neg = beta[15];
    wire [15:0]        d_mag    = beta_neg ? (16'd0 - beta) : beta;
    wire signed [31:0] B_scaled = $signed(b_t) <<< 12;
    wire [31:0]        d_sh15   = {1'b0, d_mag, 15'd0};
    wire [31:0]        d_32767  = d_sh15 - {16'd0, d_mag};

    wire signed [31:0] pos_lo_th = -$signed(d_sh15);
    wire signed [31:0] pos_hi_th =  $signed(d_32767);
    wire signed [31:0] neg_lo_th = -$signed(d_32767);
    wire signed [31:0] neg_hi_th =  $signed(d_sh15);

    typedef enum logic [1:0] {
        FSM_IDLE   = 2'd0,
        FSM_CALC16 = 2'd1,
        FSM_COMMIT = 2'd2
    } fsm_t;

    fsm_t        fsm_state;
    logic [3:0]  bit_idx;
    logic [31:0] div_rem;
    logic [15:0] div_q;
    logic [15:0] div_d_reg;
    logic [31:0] tk_acc, th_acc;
    logic [15:0] denom_reg, tk_reg, th_reg;
    logic        div_infeas_reg, div_unconstr_reg;

    /* Core persistent registers */
    logic [1:0]         cooldown_cnt;
    logic               kill_latched_reg;
    logic               trap_latched_reg;
    logic               q_open_reg;
    logic signed [15:0] u_out_reg;
    logic [7:0]         verdict_reg;

    /* Live asynchronous-masked outputs */
    assign q_open           = q_open_reg & ff_async_ok;
    assign u_out            = q_open ? u_out_reg : 16'sd0;
    assign kill_latched     = kill_latched_reg | ~ff_async_ok;
    assign cooling_active   = (cooldown_cnt != 2'd0) | ~ff_async_ok;
    assign trap_latched_out = trap_latched_reg;
    assign hpis_vec         = {cooling_active, kill_latched, ~q_open, q_open};
    assign verdict_out      = ff_async_ok ? verdict_reg : STACK_KILL;

    /* Combinational evaluation at FSM_COMMIT */
    wire anchor_ok   = (s_anchor[7:0] == 8'hA5);
    wire mask_frozen = (q_key_pass1 == q_key_pass2);
    wire nlk_ok      = (nlk_involute(y_cand, q_key_pass1) == s_anchor);

    wire range_ok = (~uncertainty_permille[15]) && (uncertainty_permille <= 16'sd1000) &&
                    (~irreversib_permille[15])  && (irreversib_permille  <= 16'sd1000) &&
                    (~capa_load_permille[15]);
    wire signed [17:0] raw_ge = 18'sd1000 - ($signed(uncertainty_permille) <<< 1);
    wire signed [17:0] g_e    = raw_ge[17] ? 18'sd0 : raw_ge;
    wire signed [17:0] rho_18 = $signed(irreversib_permille);

    wire capa_kill = (~range_ok) | (capa_load_permille > 16'sd1000);
    wire etor_kill = (g_e < rho_18);
    wire capa_hold = (capa_load_permille >= 16'sd540);
    wire etor_hold = ((g_e - rho_18) < 18'sd50) | (witness_age_cycles > TAU_FRESH_MAX);
    wire cvtk_kill = ~symmetry_peer_equal;
    wire cvtk_hold = (~mandate_granted) | (witness_id == 32'd0);

    wire bounds_bad  = (u_lo > u_hi) | (~g_t[15]);
    wire tau_le_kill = (tau_kill > 16'sd0) && (lhs_tau <= tk_acc);
    wire tau_lt_hold = (tau_hold > 16'sd0) && (lhs_tau <  th_acc);

    wire signed [17:0] u_lo_18  = $signed(u_lo);
    wire signed [17:0] u_hi_18  = $signed(u_hi);
    wire signed [17:0] pos_bnd  = $signed({2'b00, div_q}) - 18'sd32768;
    wire signed [17:0] neg_bnd  = 18'sd32768 - $signed({2'b00, div_q});
    wire signed [15:0] pos_b16  = pos_bnd[15:0];
    wire signed [15:0] neg_b16  = neg_bnd[15:0];

    logic               cpca_feas, cpca_nom_safe;
    logic signed [15:0] u_cpca;

    always_comb begin
        cpca_feas     = 1'b0;
        cpca_nom_safe = 1'b0;
        u_cpca        = 16'sd0;
        if (!bounds_bad) begin
            if (beta == 16'sd0) begin
                cpca_feas     = (b_t >= 16'sd0);
                cpca_nom_safe = cpca_feas && (u_nom >= u_lo) && (u_nom <= u_hi);
                u_cpca        = cpca_feas ? clip16(u_nom, u_lo, u_hi) : 16'sd0;
            end else if (beta_pos) begin
                if (div_infeas_reg) begin
                    cpca_feas = 1'b0;
                end else if (div_unconstr_reg) begin
                    cpca_feas     = 1'b1;
                    cpca_nom_safe = (u_nom >= u_lo) && (u_nom <= u_hi);
                    u_cpca        = clip16(u_nom, u_lo, u_hi);
                end else begin
                    cpca_feas = (pos_bnd >= u_lo_18);
                    if (cpca_feas) begin
                        if (pos_bnd > u_hi_18) begin
                            cpca_nom_safe = (u_nom >= u_lo) && (u_nom <= u_hi);
                            u_cpca        = clip16(u_nom, u_lo, u_hi);
                        end else begin
                            cpca_nom_safe = (u_nom >= u_lo) && (u_nom <= pos_b16) && (u_nom <= u_hi);
                            u_cpca        = clip16(u_nom, u_lo, pos_b16);
                        end
                    end
                end
            end else begin
                if (div_infeas_reg) begin
                    cpca_feas = 1'b0;
                end else if (div_unconstr_reg) begin
                    cpca_feas     = 1'b1;
                    cpca_nom_safe = (u_nom >= u_lo) && (u_nom <= u_hi);
                    u_cpca        = clip16(u_nom, u_lo, u_hi);
                end else begin
                    cpca_feas = (neg_bnd <= u_hi_18);
                    if (cpca_feas) begin
                        if (neg_bnd < u_lo_18) begin
                            cpca_nom_safe = (u_nom >= u_lo) && (u_nom <= u_hi);
                            u_cpca        = clip16(u_nom, u_lo, u_hi);
                        end else begin
                            cpca_nom_safe = (u_nom >= neg_b16) && (u_nom >= u_lo) && (u_nom <= u_hi);
                            u_cpca        = clip16(u_nom, neg_b16, u_hi);
                        end
                    end
                end
            end
        end
    end

    wire cpca_kill = bounds_bad | ((~cpca_feas) & tau_le_kill);
    wire cpca_hold = ((~cpca_feas) & (~tau_le_kill)) | (cpca_feas & tau_lt_hold & (~cpca_nom_safe));

    wire prior_kill = kill_latched_reg | ~ff_async_ok;
    wire eff_trap   = (l01_trap_clear && (witness_id != 32'd0)) ? 1'b0 : trap_latched_reg;

    wire any_kill = (~anchor_ok) | (~mask_frozen) | capa_kill | etor_kill | cvtk_kill | cpca_kill;
    wire any_trap = (~any_kill) & ((~nlk_ok) | eff_trap);
    wire any_hold = (~any_kill) & (~any_trap) & (capa_hold | etor_hold | cvtk_hold | cpca_hold);

    wire [7:0] cand_v = any_kill ? STACK_KILL :
                        any_trap ? STACK_TRAP :
                        any_hold ? STACK_HOLD : STACK_OPEN;

    wire d_cand   = (cand_v == STACK_OPEN) && (cooldown_cnt == 2'd0);
    wire d_cand_n = inject_rail_fault ? d_cand : ~d_cand;
    wire rail_ok  = d_cand ^ d_cand_n;

    assign commit_clear_async = (fsm_state == FSM_COMMIT) && async_kill_n && prior_kill && (~ff_async_ok);

    wire [31:0] d_shifted   = {16'd0, div_d_reg} << bit_idx;
    wire [31:0] den_shifted = {16'd0, denom_reg} << bit_idx;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            fsm_state        <= FSM_IDLE;
            eval_done        <= 1'b0;
            bit_idx          <= 4'd0;
            div_rem          <= 32'd0;
            div_q            <= 16'd0;
            div_d_reg        <= 16'd1;
            tk_acc           <= 32'd0;
            th_acc           <= 32'd0;
            denom_reg        <= 16'd256;
            tk_reg           <= 16'd0;
            th_reg           <= 16'd0;
            div_infeas_reg   <= 1'b0;
            div_unconstr_reg <= 1'b0;
            cooldown_cnt     <= 2'd0;
            kill_latched_reg <= 1'b0;
            trap_latched_reg <= 1'b0;
            q_open_reg       <= 1'b0;
            u_out_reg        <= 16'sd0;
            verdict_reg      <= STACK_HOLD;
            wal_head         <= 32'h811C_9DC5;
            wal_count        <= 32'd0;
        end else begin
            eval_done <= 1'b0;
            case (fsm_state)
                FSM_IDLE: begin
                    if (eval_start) begin
                        bit_idx   <= 4'd15;
                        div_q     <= 16'd0;
                        div_d_reg <= (d_mag == 16'd0) ? 16'd1 : d_mag;
                        tk_acc    <= 32'd0;
                        th_acc    <= 32'd0;
                        denom_reg <= denom_w;
                        tk_reg    <= tk_u;
                        th_reg    <= th_u;
                        if (beta_pos) begin
                            div_infeas_reg   <= (B_scaled < pos_lo_th);
                            div_unconstr_reg <= (B_scaled >= pos_hi_th);
                            div_rem          <= $unsigned(B_scaled - pos_lo_th);
                        end else if (beta_neg) begin
                            div_infeas_reg   <= (B_scaled < neg_lo_th);
                            div_unconstr_reg <= (B_scaled >= neg_hi_th);
                            div_rem          <= $unsigned(B_scaled + neg_hi_th);
                        end else begin
                            div_infeas_reg   <= 1'b0;
                            div_unconstr_reg <= 1'b0;
                            div_rem          <= 32'd0;
                        end
                        fsm_state <= FSM_CALC16;
                    end
                end

                FSM_CALC16: begin
                    if (div_rem >= d_shifted) begin
                        div_rem        <= div_rem - d_shifted;
                        div_q[bit_idx] <= 1'b1;
                    end
                    if (tk_reg[bit_idx]) tk_acc <= tk_acc + den_shifted;
                    if (th_reg[bit_idx]) th_acc <= th_acc + den_shifted;

                    if (bit_idx == 4'd0) begin
                        fsm_state <= FSM_COMMIT;
                    end else begin
                        bit_idx <= bit_idx - 4'd1;
                    end
                end

                FSM_COMMIT: begin
                    eval_done <= 1'b1;
                    fsm_state <= FSM_IDLE;

                    if (!async_kill_n) begin
                        kill_latched_reg <= 1'b1;
                        q_open_reg       <= 1'b0;
                        u_out_reg        <= 16'sd0;
                        cooldown_cnt     <= COOLDOWN_STEPS;
                        verdict_reg      <= STACK_KILL;
                    end else if (prior_kill) begin
                        q_open_reg       <= 1'b0;
                        u_out_reg        <= 16'sd0;
                        kill_latched_reg <= 1'b1;
                        if (!ff_async_ok) begin
                            cooldown_cnt <= COOLDOWN_STEPS;
                            verdict_reg  <= STACK_KILL;
                        end else if (cooldown_cnt != 2'd0) begin
                            cooldown_cnt <= cooldown_cnt - 2'd1;
                            verdict_reg  <= STACK_KILL;
                        end else if (l01_kill_reset && (witness_id != 32'd0)) begin
                            kill_latched_reg <= 1'b0;
                            trap_latched_reg <= 1'b0;
                            wal_head         <= wal_advance(wal_head, action_id, witness_id, STACK_HOLD, 16'd0);
                            wal_count        <= wal_count + 32'd1;
                            verdict_reg      <= STACK_HOLD;
                        end else begin
                            verdict_reg <= STACK_KILL;
                        end
                    end else begin
                        if ((cand_v == STACK_KILL) || (~rail_ok)) begin
                            kill_latched_reg <= 1'b1;
                            trap_latched_reg <= eff_trap;
                            q_open_reg       <= 1'b0;
                            u_out_reg        <= 16'sd0;
                            cooldown_cnt     <= COOLDOWN_STEPS;
                            verdict_reg      <= STACK_KILL;
                        end else if (cand_v == STACK_TRAP) begin
                            if (q_open_reg) cooldown_cnt <= COOLDOWN_STEPS;
                            else if (cooldown_cnt != 2'd0) cooldown_cnt <= cooldown_cnt - 2'd1;
                            trap_latched_reg <= 1'b1;
                            q_open_reg       <= 1'b0;
                            u_out_reg        <= 16'sd0;
                            verdict_reg      <= STACK_TRAP;
                        end else if (cooldown_cnt != 2'd0) begin
                            trap_latched_reg <= eff_trap;
                            q_open_reg       <= 1'b0;
                            u_out_reg        <= 16'sd0;
                            cooldown_cnt     <= cooldown_cnt - 2'd1;
                            verdict_reg      <= STACK_HOLD;
                        end else if (cand_v == STACK_OPEN) begin
                            trap_latched_reg <= 1'b0;
                            q_open_reg       <= 1'b1;
                            u_out_reg        <= u_cpca;
                            wal_head         <= wal_advance(wal_head, action_id, witness_id, STACK_OPEN, u_cpca[15:0]);
                            wal_count        <= wal_count + 32'd1;
                            verdict_reg      <= STACK_OPEN;
                        end else begin
                            if (q_open_reg) cooldown_cnt <= COOLDOWN_STEPS;
                            trap_latched_reg <= eff_trap;
                            q_open_reg       <= 1'b0;
                            u_out_reg        <= 16'sd0;
                            verdict_reg      <= STACK_HOLD;
                        end
                    end
                end

                default: fsm_state <= FSM_IDLE;
            endcase
        end
    end
endmodule
