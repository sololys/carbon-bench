// kora_sylvester_hw_gate.sv
//
// Sluse-revidert SystemVerilog-2012 konsekvenssluse for KORA Full 3x3
// Joseph-Form EKF Kovariansoppdatering + Divisjonsfri 3x3 Sylvester-Sjekk +
// Hybrid Q12 Epistemisk Derating + HardwareRaw Sabotasje-/HPIS-Sperre:
//   1. Strengt DSP-tak på iCE40UP5K: tidsdeler nøyaktig 3 delte 32x16->48
//      DSP-kanaler (= 6 / 8 SB_MAC16-blokker, 0 myke LUT-multiplikatorer).
//   2. Atomisk TOCTOU-frysing av alle innganger (w_*) ved frame_start, pluss
//      umiddelbart GATE_KILL ved overlappende frame_start midt i aktiv pipeline.
//   3. Full 3x3 Joseph-oppdatering i Q12:
//        P_post = (I - K*H) * P * (I - K*H)^T + K * R * K^T
//      etterfulgt av divisjonsfri 3x3 Sylvester-sjekk (Delta_1..3 > 0) og
//      avvisning av degenerert R <= 0 når K != 0 eller H != 0.
//   4. 0-syklus råkobber-kutt (u_out_safe == 0 på samme ns) og 1-syklus
//      GATE_KILL (0x00) avbrudd midt i Stage 1 / Stage 2 ved hw_fault_async
//      eller fastsveiset relé ((verdict != OPEN) && hw_line_active).
//   5. Strengt stigende tick på BÅDE frame_start og L01-reset, 64-syklus
//      OPEN-leietidsvakt (open_lease_cnt), og GATE_TRAP (0x5A) karantene ved
//      fastlåst 0xFFFF epistemisk bussfeil.
//
// Epistemic boundary: INSPIRED_BY != IMPLEMENTS != PROVES.

`default_nettype none

module kora_sylvester_hw_gate (
    input  wire                clk,
    input  wire                rst_n,
    input  wire                frame_start,
    input  wire         [31:0] tick,
    input  wire  signed [15:0] p11_in,
    input  wire  signed [15:0] p12_in,
    input  wire  signed [15:0] p13_in,
    input  wire  signed [15:0] p22_in,
    input  wire  signed [15:0] p23_in,
    input  wire  signed [15:0] p33_in,
    input  wire  signed [15:0] k1_q12,
    input  wire  signed [15:0] k2_q12,
    input  wire  signed [15:0] k3_q12,
    input  wire  signed [15:0] h1_q12,
    input  wire  signed [15:0] h2_q12,
    input  wire  signed [15:0] h3_q12,
    input  wire  signed [15:0] r_q12,
    input  wire  signed [31:0] u_classical,
    input  wire  signed [15:0] u_quantum,
    input  wire         [15:0] eps_q_q12,
    input  wire  signed [31:0] u_clamp_max,
    input  wire                wal_pre_committed,
    input  wire                hw_line_active,
    input  wire                hw_fault_async,
    input  wire                operator_ack,
    input  wire                l01_reset,
    output logic        [7:0]  verdict,
    output wire  signed [31:0] u_out_safe,
    output wire         [2:0]  pipe_stage,
    output logic               frame_done,
    output wire  signed [31:0] p11_post,
    output wire  signed [31:0] p12_post,
    output wire  signed [31:0] p13_post,
    output wire  signed [31:0] p22_post,
    output wire  signed [31:0] p23_post,
    output wire  signed [31:0] p33_post,
    output logic signed [15:0] delta1,
    output logic signed [31:0] delta2,
    output logic signed [51:0] delta3,
    output logic               sylvester_pd_ok,
    output logic               sabotage_latched,
    output logic               hw_open_fault,
    output logic        [7:0]  open_debounce,
    output logic        [7:0]  sabotage_count
);

    localparam logic [7:0] GATE_KILL = 8'h00;
    localparam logic [7:0] GATE_HOLD = 8'h3C;
    localparam logic [7:0] GATE_TRAP = 8'h5A;
    localparam logic [7:0] GATE_OPEN = 8'hA5;

    localparam logic [7:0] MIN_OPEN_DEBOUNCE     = 8'd3;
    localparam logic [7:0] MAX_OPEN_LEASE_CYCLES = 8'd64;
    localparam logic [4:0] STEP_IDLE             = 5'd31;

    logic        [4:0]  step;
    logic signed [31:0] reg_u_out;
    logic        [7:0]  open_lease_cnt;
    logic        [31:0] last_tick;
    logic               tick_seen;
    logic               prev_l01_reset;
    logic               joseph_ovf;
    logic               w_eps_bus_fault;

    logic signed [15:0] p11_q, p12_q, p13_q, p22_q, p23_q, p33_q;

    // Atomically frozen TOCTOU-proof frame registers (no async reset)
    logic signed [15:0] w_p11, w_p12, w_p13, w_p22, w_p23, w_p33;
    logic signed [15:0] w_k [0:2];
    logic signed [15:0] w_h [0:2];
    logic signed [15:0] w_r;
    logic signed [31:0] w_u_cls;
    logic signed [15:0] w_u_qnt;
    logic        [12:0] w_weight_u13;
    logic signed [31:0] w_u_max;

    // Pipeline intermediate matrices & Sylvester accumulators
    // Note: mat_b[1][0..2] (last read at step 16) is reused at steps 19..21
    // to hold vec_kr[0..2], saving 96 DFFs + muxes without changing behavior.
    logic signed [15:0] mat_a    [0:2][0:2];
    logic signed [31:0] mat_b    [0:2][0:2];
    logic signed [15:0] u_q_eff;
    logic signed [31:0] sylv_sq12, sylv_sq13, sylv_sq23, sylv_p23;
    logic signed [47:0] sylv_t4;

    // Registered outputs of the 3 shared 32x16->48 DSP channels (= 6 SB_MAC16)
    logic signed [31:0] dsp_a0, dsp_a1, dsp_a2;
    logic signed [15:0] dsp_b0, dsp_b1, dsp_b2;
    wire  signed [47:0] dsp_p0 = dsp_a0 * dsp_b0;
    wire  signed [47:0] dsp_p1 = dsp_a1 * dsp_b1;
    wire  signed [47:0] dsp_p2 = dsp_a2 * dsp_b2;
    logic signed [47:0] r_p0, r_p1, r_p2;

    function automatic signed [31:0] sext16 (input signed [15:0] x);
        begin
            sext16 = $signed({{16{x[15]}}, x});
        end
    endfunction

    function automatic signed [15:0] sat_i16 (input signed [47:0] x);
        begin
            if (x > 48'sd32767) begin
                sat_i16 = 16'sd32767;
            end else if (x < -48'sd32768) begin
                sat_i16 = -16'sd32768;
            end else begin
                sat_i16 = x[15:0];
            end
        end
    endfunction

    assign p11_post = sext16(p11_q);
    assign p12_post = sext16(p12_q);
    assign p13_post = sext16(p13_q);
    assign p22_post = sext16(p22_q);
    assign p23_post = sext16(p23_q);
    assign p33_post = sext16(p33_q);

    assign pipe_stage = (step == STEP_IDLE) ? 3'd0 :
                        (step <= 5'd12)     ? 3'd1 :
                        (step <= 5'd21)     ? 3'd2 :
                        (step <= 5'd26)     ? 3'd3 : 3'd4;

    wire signed [15:0] s_m11 = p11_q;
    wire signed [15:0] s_m12 = p12_q;
    wire signed [15:0] s_m13 = p13_q;
    wire signed [15:0] s_m22 = p22_q;
    wire signed [15:0] s_m23 = p23_q;
    wire signed [15:0] s_m33 = p33_q;

    // Factored 3-to-1 pre-muxes for A rows, B rows, and symmetric P columns
    logic [1:0] a_row_sel;
    logic [1:0] b_row_sel;
    logic [1:0] p_col_sel;

    always_comb begin
        case (step)
            5'd3, 5'd4, 5'd5, 5'd12:             a_row_sel = 2'd0;
            5'd6, 5'd7, 5'd8, 5'd13, 5'd15:      a_row_sel = 2'd1;
            default:                             a_row_sel = 2'd2;
        endcase

        case (step)
            5'd12, 5'd13, 5'd14: b_row_sel = 2'd0;
            5'd15, 5'd16:        b_row_sel = 2'd1;
            default:             b_row_sel = 2'd2;
        endcase

        case (step)
            5'd3, 5'd6, 5'd9:  p_col_sel = 2'd0;
            5'd4, 5'd7, 5'd10: p_col_sel = 2'd1;
            default:           p_col_sel = 2'd2;
        endcase
    end

    wire signed [15:0] sel_a0 = (a_row_sel == 2'd0) ? mat_a[0][0] :
                                (a_row_sel == 2'd1) ? mat_a[1][0] : mat_a[2][0];
    wire signed [15:0] sel_a1 = (a_row_sel == 2'd0) ? mat_a[0][1] :
                                (a_row_sel == 2'd1) ? mat_a[1][1] : mat_a[2][1];
    wire signed [15:0] sel_a2 = (a_row_sel == 2'd0) ? mat_a[0][2] :
                                (a_row_sel == 2'd1) ? mat_a[1][2] : mat_a[2][2];

    wire signed [31:0] sel_b0 = (b_row_sel == 2'd0) ? mat_b[0][0] :
                                (b_row_sel == 2'd1) ? mat_b[1][0] : mat_b[2][0];
    wire signed [31:0] sel_b1 = (b_row_sel == 2'd0) ? mat_b[0][1] :
                                (b_row_sel == 2'd1) ? mat_b[1][1] : mat_b[2][1];
    wire signed [31:0] sel_b2 = (b_row_sel == 2'd0) ? mat_b[0][2] :
                                (b_row_sel == 2'd1) ? mat_b[1][2] : mat_b[2][2];

    wire signed [15:0] sel_p0 = (p_col_sel == 2'd0) ? w_p11 :
                                (p_col_sel == 2'd1) ? w_p12 : w_p13;
    wire signed [15:0] sel_p1 = (p_col_sel == 2'd0) ? w_p12 :
                                (p_col_sel == 2'd1) ? w_p22 : w_p23;
    wire signed [15:0] sel_p2 = (p_col_sel == 2'd0) ? w_p13 :
                                (p_col_sel == 2'd1) ? w_p23 : w_p33;

    wire signed [15:0] sel_k  = (step == 5'd0) ? w_k[0] :
                                (step == 5'd1) ? w_k[1] : w_k[2];

    // Time-multiplexed schedule for the 3 shared 32x16->48 DSP channels
    always_comb begin
        dsp_a0 = 32'sd0; dsp_b0 = 16'sd0;
        dsp_a1 = 32'sd0; dsp_b1 = 16'sd0;
        dsp_a2 = 32'sd0; dsp_b2 = 16'sd0;

        if (step <= 5'd2) begin
            dsp_a0 = sext16(sel_k); dsp_b0 = w_h[0];
            dsp_a1 = sext16(sel_k); dsp_b1 = w_h[1];
            dsp_a2 = sext16(sel_k); dsp_b2 = w_h[2];
        end else if (step <= 5'd11) begin
            dsp_a0 = sext16(sel_p0); dsp_b0 = sel_a0;
            dsp_a1 = sext16(sel_p1); dsp_b1 = sel_a1;
            dsp_a2 = sext16(sel_p2); dsp_b2 = sel_a2;
        end else if (step <= 5'd17) begin
            dsp_a0 = sel_b0; dsp_b0 = sel_a0;
            dsp_a1 = sel_b1; dsp_b1 = sel_a1;
            dsp_a2 = sel_b2; dsp_b2 = sel_a2;
        end else begin
            case (step)
                5'd18: begin
                    dsp_a0 = sext16(w_k[0]); dsp_b0 = w_r;
                    dsp_a1 = sext16(w_k[1]); dsp_b1 = w_r;
                    dsp_a2 = sext16(w_k[2]); dsp_b2 = w_r;
                end
                5'd19: begin
                    dsp_a0 = $signed({19'd0, w_weight_u13}); dsp_b0 = w_u_qnt;
                end
                5'd20: begin
                    dsp_a0 = mat_b[1][0]; dsp_b0 = w_k[0];
                    dsp_a1 = mat_b[1][0]; dsp_b1 = w_k[1];
                    dsp_a2 = mat_b[1][0]; dsp_b2 = w_k[2];
                end
                5'd21: begin
                    dsp_a0 = mat_b[1][1]; dsp_b0 = w_k[1];
                    dsp_a1 = mat_b[1][1]; dsp_b1 = w_k[2];
                    dsp_a2 = mat_b[1][2]; dsp_b2 = w_k[2];
                end
                5'd22: begin
                    dsp_a0 = sext16(s_m12); dsp_b0 = s_m12;
                    dsp_a1 = sext16(s_m13); dsp_b1 = s_m13;
                end
                5'd23: begin
                    dsp_a0 = sext16(s_m11); dsp_b0 = s_m22;
                    dsp_a1 = sext16(s_m23); dsp_b1 = s_m23;
                    dsp_a2 = sext16(s_m12); dsp_b2 = s_m23;
                end
                5'd24: begin
                    dsp_a0 = sylv_sq13; dsp_b0 = s_m22;
                end
                5'd25: begin
                    dsp_a0 = delta2;    dsp_b0 = s_m33;
                    dsp_a1 = sylv_p23;  dsp_b1 = s_m13;
                    dsp_a2 = sylv_sq23; dsp_b2 = s_m11;
                end
                default: begin
                    dsp_a0 = 32'sd0; dsp_b0 = 16'sd0;
                    dsp_a1 = 32'sd0; dsp_b1 = 16'sd0;
                    dsp_a2 = 32'sd0; dsp_b2 = 16'sd0;
                end
            endcase
        end
    end

    // Registered FF-to-FF sums (zero DSPs on adder paths!)
    wire signed [49:0] sum3_48   = $signed({{2{r_p0[47]}}, r_p0}) +
                                   $signed({{2{r_p1[47]}}, r_p1}) +
                                   $signed({{2{r_p2[47]}}, r_p2});
    wire signed [31:0] sum3_q12  = $signed(sum3_48 >>> 12);

    wire signed [47:0] a_cand0   = ((step == 5'd1) ? 48'sd4096 : 48'sd0) - (r_p0 >>> 12);
    wire signed [47:0] a_cand1   = ((step == 5'd2) ? 48'sd4096 : 48'sd0) - (r_p1 >>> 12);
    wire signed [47:0] a_cand2   = ((step == 5'd3) ? 48'sd4096 : 48'sd0) - (r_p2 >>> 12);
    wire               a_row_ovf = (a_cand0 > 48'sd32767) || (a_cand0 < -48'sd32768) ||
                                   (a_cand1 > 48'sd32767) || (a_cand1 < -48'sd32768) ||
                                   (a_cand2 > 48'sd32767) || (a_cand2 < -48'sd32768);

    // c_11..33 reuse sylv_sq12/sq13/sq23/p23 + mat_b[0][0..1] during steps 13..22
    wire signed [31:0] p_cand0   = ((step == 5'd21) ? sylv_sq12 : sylv_p23)    + $signed(r_p0 >>> 24);
    wire signed [31:0] p_cand1   = ((step == 5'd21) ? sylv_sq13 : mat_b[0][0]) + $signed(r_p1 >>> 24);
    wire signed [31:0] p_cand2   = ((step == 5'd21) ? sylv_sq23 : mat_b[0][1]) + $signed(r_p2 >>> 24);
    wire               p_grp_ovf = (p_cand0 > 32'sd32767) || (p_cand0 < -32'sd32768) ||
                                   (p_cand1 > 32'sd32767) || (p_cand1 < -32'sd32768) ||
                                   (p_cand2 > 32'sd32767) || (p_cand2 < -32'sd32768);

    wire signed [48:0] t2_shl1   = $signed({r_p1[47], r_p1}) <<< 1;
    wire signed [51:0] d3_commit = $signed({{4{r_p0[47]}}, r_p0}) +
                                   $signed({{3{t2_shl1[48]}}, t2_shl1}) -
                                   $signed({{4{r_p2[47]}}, r_p2}) -
                                   $signed({{4{sylv_t4[47]}}, sylv_t4});

    // Reject degenerate R <= 0 whenever Kalman update is active (K != 0 or H != 0)
    wire kh_all_zero  = (w_k[0] == 16'sd0) && (w_k[1] == 16'sd0) && (w_k[2] == 16'sd0) &&
                        (w_h[0] == 16'sd0) && (w_h[1] == 16'sd0) && (w_h[2] == 16'sd0);
    wire r_noise_ok   = kh_all_zero ? (w_r == 16'sd0) : (w_r > 16'sd0);

    wire commit_pd_ok = (!joseph_ovf) && r_noise_ok &&
                        (delta1 > 16'sd0) && (delta2 > 32'sd0) && (d3_commit > 52'sd0);

    // Outer Pi_K clamp AFTER hybrid addition (using frozen w_u_cls and w_u_max)
    wire signed [34:0] u_sum   = $signed({{3{w_u_cls[31]}}, w_u_cls}) +
                                 $signed({{19{u_q_eff[15]}}, u_q_eff});
    wire signed [34:0] lim_pos = $signed({{3{w_u_max[31]}}, w_u_max});
    wire signed [34:0] lim_neg = -lim_pos;

    logic signed [31:0] u_clamped;
    always_comb begin
        if (w_u_max <= 32'sd0) begin
            u_clamped = 32'sd0;
        end else if (u_sum > lim_pos) begin
            u_clamped = w_u_max;
        end else if (u_sum < lim_neg) begin
            u_clamped = -w_u_max;
        end else begin
            u_clamped = u_sum[31:0];
        end
    end

    wire rising_reset   = l01_reset & ~prev_l01_reset;
    wire tick_monotonic = (!tick_seen && (tick > 32'd0)) || (tick > last_tick);
    wire start_req      = frame_start && (step == STEP_IDLE);
    wire overlap_flt    = frame_start && (step != STEP_IDLE);
    wire bad_start      = start_req && ((!tick_monotonic) || (u_clamp_max <= 32'sd0));
    wire bad_reset_tick = rising_reset && (!tick_monotonic);

    wire sabotage_now   = (verdict != GATE_OPEN) && hw_line_active;
    wire hw_open_now    = (verdict == GATE_OPEN) && (!hw_line_active);

    wire active_hw_flt  = hw_fault_async || sabotage_now || hw_open_now ||
                          overlap_flt || bad_start || bad_reset_tick;

    wire [7:0] next_deb     = (open_debounce < 8'd255) ? (open_debounce + 8'd1) : 8'd255;
    wire [7:0] next_sab_cnt = sabotage_now
                              ? ((sabotage_count < 8'd255) ? (sabotage_count + 8'd1) : 8'd255)
                              : sabotage_count;

    wire [15:0] eps_sat_in = (eps_q_q12 > 16'd4096) ? 16'd4096 : eps_q_q12;

    // 0-cycle raw-copper combinational output shutoff (cuts on the SAME nanosecond
    // even if the pipeline is mid-Stage 1 or Stage 2!)
    assign u_out_safe = (!hw_fault_async && !sabotage_now && !sabotage_latched &&
                         sylvester_pd_ok && (verdict == GATE_OPEN))
                        ? reg_u_out : 32'sd0;

    wire can_launch = (rst_n) && (!active_hw_flt) &&
                      (verdict != GATE_KILL) && (!sabotage_latched) &&
                      (!rising_reset) && (step == STEP_IDLE) && frame_start;
    wire pipe_run   = (rst_n) && (!active_hw_flt) &&
                      (verdict != GATE_KILL) && (!sabotage_latched) &&
                      (!rising_reset) && (step != STEP_IDLE);

    // Scratchpad & TOCTOU-frozen frame registers (no async reset; shift rows for B[1..2])
    always_ff @(posedge clk) begin
        if (can_launch) begin
            w_p11        <= p11_in;
            w_p12        <= p12_in;
            w_p13        <= p13_in;
            w_p22        <= p22_in;
            w_p23        <= p23_in;
            w_p33        <= p33_in;
            w_k[0]       <= k1_q12;
            w_k[1]       <= k2_q12;
            w_k[2]       <= k3_q12;
            w_h[0]       <= h1_q12;
            w_h[1]       <= h2_q12;
            w_h[2]       <= h3_q12;
            w_r          <= r_q12;
            w_u_cls      <= u_classical;
            w_u_qnt      <= u_quantum;
            w_weight_u13 <= 13'd4096 - eps_sat_in[12:0];
            w_u_max      <= u_clamp_max;
        end

        if (pipe_run) begin
            if (step != 5'd26) begin
                r_p0 <= dsp_p0;
                r_p1 <= dsp_p1;
                r_p2 <= dsp_p2;
            end

            if ((step >= 5'd7) && (step <= 5'd9)) begin
                mat_b[1][0] <= mat_b[1][1];
                mat_b[1][1] <= mat_b[1][2];
                mat_b[1][2] <= sum3_q12;
            end

            if ((step >= 5'd10) && (step <= 5'd12)) begin
                mat_b[2][0] <= mat_b[2][1];
                mat_b[2][1] <= mat_b[2][2];
                mat_b[2][2] <= sum3_q12;
            end

            case (step)
                5'd1: begin
                    mat_a[0][0] <= sat_i16(a_cand0);
                    mat_a[0][1] <= sat_i16(a_cand1);
                    mat_a[0][2] <= sat_i16(a_cand2);
                end
                5'd2: begin
                    mat_a[1][0] <= sat_i16(a_cand0);
                    mat_a[1][1] <= sat_i16(a_cand1);
                    mat_a[1][2] <= sat_i16(a_cand2);
                end
                5'd3: begin
                    mat_a[2][0] <= sat_i16(a_cand0);
                    mat_a[2][1] <= sat_i16(a_cand1);
                    mat_a[2][2] <= sat_i16(a_cand2);
                end
                5'd4:  mat_b[0][0] <= sum3_q12;
                5'd5:  mat_b[0][1] <= sum3_q12;
                5'd6:  mat_b[0][2] <= sum3_q12;
                5'd13: sylv_sq12   <= sum3_q12;
                5'd14: sylv_sq13   <= sum3_q12;
                5'd15: sylv_sq23   <= sum3_q12;
                5'd16: sylv_p23    <= sum3_q12;
                5'd17: mat_b[0][0] <= sum3_q12;
                5'd18: mat_b[0][1] <= sum3_q12;
                5'd19: begin
                    mat_b[1][0] <= r_p0[31:0];
                    mat_b[1][1] <= r_p1[31:0];
                    mat_b[1][2] <= r_p2[31:0];
                end
                5'd20: u_q_eff <= $signed(r_p0[27:12]);
                5'd23: begin
                    sylv_sq12 <= r_p0[31:0];
                    sylv_sq13 <= r_p1[31:0];
                end
                5'd24: begin
                    sylv_sq23 <= r_p1[31:0];
                    sylv_p23  <= r_p2[31:0];
                end
                5'd25: sylv_t4 <= r_p0;
                default: ;
            endcase
        end
    end

    // Fail-closed control, safety latches, lease timer, and externally visible outputs
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            verdict          <= GATE_HOLD;
            reg_u_out        <= 32'sd0;
            open_lease_cnt   <= 8'd0;
            step             <= STEP_IDLE;
            frame_done       <= 1'b0;
            last_tick        <= 32'd0;
            tick_seen        <= 1'b0;
            prev_l01_reset   <= 1'b0;
            joseph_ovf       <= 1'b0;
            w_eps_bus_fault  <= 1'b0;
            p11_q            <= 16'sd0;
            p12_q            <= 16'sd0;
            p13_q            <= 16'sd0;
            p22_q            <= 16'sd0;
            p23_q            <= 16'sd0;
            p33_q            <= 16'sd0;
            delta1           <= 16'sd0;
            delta2           <= 32'sd0;
            delta3           <= 52'sd0;
            sylvester_pd_ok  <= 1'b0;
            sabotage_latched <= 1'b0;
            hw_open_fault    <= 1'b0;
            open_debounce    <= 8'd0;
            sabotage_count   <= 8'd0;
        end else begin
            prev_l01_reset <= l01_reset;
            frame_done     <= 1'b0;
            sabotage_count <= next_sab_cnt;

            if (sabotage_now) begin
                sabotage_latched <= 1'b1;
            end
            if (hw_open_now) begin
                hw_open_fault <= 1'b1;
            end

            // 1. Immediate 1-cycle KILL + pipeline abort on any active fault
            if (active_hw_flt) begin
                verdict        <= GATE_KILL;
                reg_u_out      <= 32'sd0;
                open_lease_cnt <= 8'd0;
                open_debounce  <= 8'd0;
                step           <= STEP_IDLE;
            end else if ((verdict == GATE_KILL) || sabotage_latched) begin
                step           <= STEP_IDLE;
                open_lease_cnt <= 8'd0;
                if (rising_reset) begin
                    last_tick        <= tick;
                    tick_seen        <= 1'b1;
                    verdict          <= GATE_HOLD;
                    reg_u_out        <= 32'sd0;
                    open_debounce    <= 8'd0;
                    sabotage_latched <= 1'b0;
                    hw_open_fault    <= 1'b0;
                    sylvester_pd_ok  <= 1'b0;
                end else begin
                    verdict       <= GATE_KILL;
                    reg_u_out     <= 32'sd0;
                    open_debounce <= 8'd0;
                end
            end else if (rising_reset) begin
                last_tick       <= tick;
                tick_seen       <= 1'b1;
                verdict         <= GATE_HOLD;
                reg_u_out       <= 32'sd0;
                open_lease_cnt  <= 8'd0;
                open_debounce   <= 8'd0;
                hw_open_fault   <= 1'b0;
                sylvester_pd_ok <= 1'b0;
                step            <= STEP_IDLE;
            end else begin
                // Immediate release or lease expiry while OPEN
                if (verdict == GATE_OPEN) begin
                    if ((!operator_ack) || (!wal_pre_committed) || (open_lease_cnt == 8'd0)) begin
                        verdict        <= GATE_HOLD;
                        reg_u_out      <= 32'sd0;
                        open_lease_cnt <= 8'd0;
                        if (!wal_pre_committed || (open_lease_cnt == 8'd0)) begin
                            open_debounce <= 8'd0;
                        end
                    end else begin
                        open_lease_cnt <= open_lease_cnt - 8'd1;
                    end
                end else begin
                    open_lease_cnt <= 8'd0;
                    if (!wal_pre_committed) begin
                        open_debounce <= 8'd0;
                    end
                end

                if (step == STEP_IDLE) begin
                    if (frame_start) begin
                        last_tick       <= tick;
                        tick_seen       <= 1'b1;
                        joseph_ovf      <= (r_q12 < 16'sd0);
                        w_eps_bus_fault <= (eps_q_q12 == 16'hFFFF);
                        step            <= 5'd0;
                    end
                end else begin
                    if (step <= 5'd26) begin
                        step <= step + 5'd1;
                    end

                    if (((step == 5'd1) || (step == 5'd2) || (step == 5'd3)) && a_row_ovf) begin
                        joseph_ovf <= 1'b1;
                    end

                    case (step)
                        5'd21: begin
                            p11_q <= sat_i16($signed({{16{p_cand0[31]}}, p_cand0}));
                            p12_q <= sat_i16($signed({{16{p_cand1[31]}}, p_cand1}));
                            p13_q <= sat_i16($signed({{16{p_cand2[31]}}, p_cand2}));
                            if (p_grp_ovf) joseph_ovf <= 1'b1;
                        end
                        5'd22: begin
                            p22_q <= sat_i16($signed({{16{p_cand0[31]}}, p_cand0}));
                            p23_q <= sat_i16($signed({{16{p_cand1[31]}}, p_cand1}));
                            p33_q <= sat_i16($signed({{16{p_cand2[31]}}, p_cand2}));
                            if (p_grp_ovf) joseph_ovf <= 1'b1;
                        end
                        5'd23: begin
                            delta1 <= s_m11;
                        end
                        5'd24: begin
                            delta2 <= r_p0[31:0] - sylv_sq12;
                        end
                        5'd27: begin
                            delta3          <= d3_commit;
                            sylvester_pd_ok <= commit_pd_ok;
                            frame_done      <= 1'b1;
                            step            <= STEP_IDLE;

                            if (!commit_pd_ok) begin
                                verdict        <= GATE_KILL;
                                reg_u_out      <= 32'sd0;
                                open_lease_cnt <= 8'd0;
                                open_debounce  <= 8'd0;
                            end else if (w_eps_bus_fault) begin
                                verdict        <= GATE_TRAP;
                                reg_u_out      <= 32'sd0;
                                open_lease_cnt <= 8'd0;
                                open_debounce  <= 8'd0;
                            end else if (!wal_pre_committed) begin
                                verdict        <= GATE_HOLD;
                                reg_u_out      <= 32'sd0;
                                open_lease_cnt <= 8'd0;
                                open_debounce  <= 8'd0;
                            end else begin
                                open_debounce <= next_deb;
                                if (operator_ack && (next_deb >= MIN_OPEN_DEBOUNCE)) begin
                                    verdict        <= GATE_OPEN;
                                    reg_u_out      <= u_clamped;
                                    open_lease_cnt <= MAX_OPEN_LEASE_CYCLES;
                                end else begin
                                    verdict        <= GATE_HOLD;
                                    reg_u_out      <= 32'sd0;
                                    open_lease_cnt <= 8'd0;
                                end
                            end
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

`ifndef YOSYS
`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (rst_n) begin
            if (hw_fault_async || sabotage_now) begin
                assert (u_out_safe == 32'sd0);
            end
        end
    end
`endif
`endif

endmodule

`default_nettype wire
