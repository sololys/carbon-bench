// kora_uwb_cir_chain_gate.sv
//
// Sluse-revidert SystemVerilog-2012 konsekvenssluse (Rad 535, v1.1) som sveiser:
//   1. Diskret tilstandskjede x_0 -> x_1 -> x_2 -> x_3 -> x_4 = C med:
//        - 4 <= popcount32(x_i ^ x_{i-1}) <= 16 via balansert pop4-LUT4-tre
//        - Bijektiv 16-bits 3xKeccak-chi5 + Feistel lokal overgangslov i P-tid
//        - Snarveishopp x_0 -> C før siste ledd (i < 4) => direkte GATE_KILL (0x00)
//        - DW3000 15.65 ps kausaldiamant (dt_min_ticks <= uwb_dt_ticks <= dt_max_ticks)
//        - 128-syklus vakthund mellom kjedesteg i S_CHAIN (stans => GATE_TRAP 0x5A)
//   2. Fase- og skalainvariant tidsreversert UWB CIR romlås over M = 16 taps:
//        - Eksakt 37-bits signert P_re, P_im og 36-bits usignert E_h uten
//          toerkomplement-overløp selv når samtlige 16 taps er INT16_MIN (-32768)
//        - Eksakt tapsfri 80-bits kryssmultiplikasjon på 6 tidsdelte SB_MAC16
//          DSP-blokker (6 / 8 = 75 %, 0 myke LUT-multiplikatorer) med disjunkte
//          ikke-overlappende bit-skift for lukket >= 16.00 MHz iCE40UP5K-SG48 STA:
//            ((|P_re|^2 + |P_im|^2) << 8) >= p * (E_h * E_ref)
//        - Anti-Rosetta øvre Cauchy-Schwarz-vakt: hvis |P_re|^2 + |P_im|^2 > E_h * E_ref
//          er forhåndslagret E_ref korrupt/manipulert => direkte GATE_KILL (0x00)
//        - Null-energi og klippings-/spoofingvakt (E_min <= E_h <= E_max => TRAP 0x5A)
//   3. Sekvensiell MB85RS64V SPI-FRAM kvittering FØR GATE_OPEN (FRAM < RAM < OPEN):
//        - Avviser fastlåst høy wal_commit_done == 1 ved arming (=> GATE_KILL 0x00)
//          og krever fersk stigende flanke på wal_commit_done i S_WAIT_WAL
//        - 64-syklus OPEN-leietidsvakt, strengt stigende tick på arm/step/L01-reset,
//          trip-free L01-reset og 0-ns kombinatorisk kutt på hw_fault_async / wal_io_error.
//
// Epistemic boundary: INSPIRED_BY != IMPLEMENTS != PROVES.

`default_nettype none

module kora_uwb_cir_chain_gate (
    input  wire                clk,
    input  wire                rst_n,
    input  wire                fram_cal_ready,
    input  wire                chain_arm_en,
    input  wire                chain_step_en,
    input  wire                cir_tap_valid,
    input  wire         [31:0] tick,
    input  wire         [31:0] x0_in,
    input  wire         [31:0] target_c_in,
    input  wire         [31:0] x_step_in,
    input  wire         [15:0] step_witness_16,
    input  wire         [15:0] w_ext_id_in,
    input  wire         [31:0] uwb_dt_ticks,
    input  wire         [31:0] dt_min_ticks_in,
    input  wire         [31:0] dt_max_ticks_in,
    input  wire  signed [15:0] cir_i,
    input  wire  signed [15:0] cir_q,
    input  wire  signed [15:0] ref_i,
    input  wire  signed [15:0] ref_q,
    input  wire         [35:0] e_ref_in,
    input  wire         [35:0] e_min_in,
    input  wire         [35:0] e_max_in,
    input  wire          [8:0] rho_p_in,
    input  wire                wal_commit_done,
    input  wire                wal_io_error,
    input  wire                hw_line_active,
    input  wire                hw_fault_async,
    input  wire                l01_reset,
    input  wire         [31:0] l01_token,
    output logic         [7:0] verdict,
    output wire                actuate_5v_en,
    output wire         [15:0] voltage_mv_out,
    output logic         [2:0] fsm_state,
    output logic         [2:0] chain_idx,
    output logic         [4:0] tap_idx,
    output logic               wal_commit_req,
    output logic               cauchy_pass,
    output logic signed [36:0] p_re_out,
    output logic signed [36:0] p_im_out,
    output logic        [35:0] e_h_out,
    output logic        [79:0] lhs_80_out,
    output logic        [79:0] rhs_80_out,
    output logic        [15:0] commit_epoch,
    output logic         [7:0] trap_count,
    output logic         [7:0] kill_count
);

    localparam logic [7:0]  GATE_KILL = 8'h00;
    localparam logic [7:0]  GATE_HOLD = 8'h3C;
    localparam logic [7:0]  GATE_TRAP = 8'h5A;
    localparam logic [7:0]  GATE_OPEN = 8'hA5;

    localparam logic [2:0]  S_IDLE         = 3'd0;
    localparam logic [2:0]  S_CHAIN        = 3'd1;
    localparam logic [2:0]  S_CIR_TAPS     = 3'd2;
    localparam logic [2:0]  S_CAUCHY_PIPE  = 3'd3;
    localparam logic [2:0]  S_WAIT_WAL     = 3'd4;
    localparam logic [2:0]  S_OPEN_ACTIVE  = 3'd5;
    localparam logic [2:0]  S_TRAP_LATCHED = 3'd6;
    localparam logic [2:0]  S_KILL_LATCHED = 3'd7;

    localparam logic [31:0] L01_MAGIC             = 32'h5249534F;
    localparam logic [7:0]  MAX_CHAIN_WAIT_CYCLES = 8'd128;
    localparam logic [7:0]  MAX_TAP_WAIT_CYCLES   = 8'd64;
    localparam logic [7:0]  MAX_WAL_WAIT_CYCLES   = 8'd240;
    localparam logic [7:0]  MAX_OPEN_LEASE_CYCLES = 8'd64;

    // -------------------------------------------------------------------------
    // Pure integer helper functions (0 float, single-carry-chain staged)
    // -------------------------------------------------------------------------
    function automatic [4:0] chi5_lane (input [4:0] v);
        begin
            chi5_lane[0] = v[0] ^ ((~v[1]) & v[2]);
            chi5_lane[1] = v[1] ^ ((~v[2]) & v[3]);
            chi5_lane[2] = v[2] ^ ((~v[3]) & v[4]);
            chi5_lane[3] = v[3] ^ ((~v[4]) & v[0]);
            chi5_lane[4] = v[4] ^ ((~v[0]) & v[1]);
        end
    endfunction

    function automatic [15:0] chi16_bij (input [15:0] u);
        logic [4:0] l0, l1, l2;
        begin
            l0 = chi5_lane(u[4:0]);
            l1 = chi5_lane(u[9:5]);
            l2 = chi5_lane(u[14:10]);
            chi16_bij = {u[15] ^ ((~l0[0]) & l1[0]), l2, l1, l0};
        end
    endfunction

    function automatic [2:0] pop4 (input [3:0] b);
        begin
            case (b)
                4'h0:                               pop4 = 3'd0;
                4'h1, 4'h2, 4'h4, 4'h8:             pop4 = 3'd1;
                4'h3, 4'h5, 4'h6, 4'h9, 4'hA, 4'hC: pop4 = 3'd2;
                4'h7, 4'hB, 4'hD, 4'hE:             pop4 = 3'd3;
                default:                            pop4 = 3'd4;
            endcase
        end
    endfunction

    function automatic [5:0] popcount32 (input [31:0] d);
        logic [3:0] s0, s1, s2, s3;
        logic [4:0] h0, h1;
        begin
            s0 = {1'b0, pop4(d[3:0])}   + {1'b0, pop4(d[7:4])};
            s1 = {1'b0, pop4(d[11:8])}  + {1'b0, pop4(d[15:12])};
            s2 = {1'b0, pop4(d[19:16])} + {1'b0, pop4(d[23:20])};
            s3 = {1'b0, pop4(d[27:24])} + {1'b0, pop4(d[31:28])};
            h0 = {1'b0, s0} + {1'b0, s1};
            h1 = {1'b0, s2} + {1'b0, s3};
            popcount32 = {1'b0, h0} + {1'b0, h1};
        end
    endfunction

    function automatic signed [36:0] sext32_to_37 (input signed [31:0] x);
        begin
            sext32_to_37 = $signed({{5{x[31]}}, x});
        end
    endfunction

    // Disjoint even/odd 20-bit limb packing: only ONE 80-bit adder total!
    // Each limb product m_j * rho_p <= 4095 * 256 = 1_048_320 < 2^20 (20 bits).
    function automatic [79:0] scale80_disjoint (
        input signed [31:0] p0,
        input signed [31:0] p1,
        input signed [31:0] p2,
        input signed [31:0] p3,
        input signed [31:0] p4,
        input signed [31:0] p5
    );
        logic [79:0] even_cat, odd_cat;
        begin
            even_cat = {12'd0, p4[19:0], 4'd0, p2[19:0], 4'd0, p0[19:0]};
            odd_cat  = {p5[19:0], 4'd0, p3[19:0], 4'd0, p1[19:0], 12'd0};
            scale80_disjoint = even_cat + odd_cat;
        end
    endfunction

    // -------------------------------------------------------------------------
    // Internal state & TOCTOU-frozen challenge registers
    // -------------------------------------------------------------------------
    logic        [31:0] last_tick;
    logic               tick_seen;
    logic               prev_l01_reset;
    logic               prev_wal_done;

    logic        [31:0] x_prev;
    logic        [31:0] w_target_c;
    logic        [31:0] w_dt_min;
    logic        [31:0] w_dt_max;
    logic        [35:0] w_e_ref;
    logic        [35:0] w_e_min;
    logic        [35:0] w_e_max;
    logic         [8:0] w_rho_p;

    logic signed [15:0] w_ci, w_cq, w_ri, w_rq;
    logic               tap_d1, tap_d2;
    logic         [4:0] acc_cnt;
    logic         [3:0] pipe_step;
    logic         [7:0] wait_cnt;
    logic         [7:0] open_lease_cnt;

    logic        [71:0] sq_even_72;
    logic        [71:0] sq_odd_72;
    logic        [71:0] sum_sq_72;
    logic        [71:0] eh_eref_72;
    logic        [24:0] cross_mid_25;
    logic        [24:0] cross_hi_25;
    logic        [23:0] cross_top_24;
    logic               super_unitary_q;
    logic               energy_ok_q;

    // -------------------------------------------------------------------------
    // Exactly 6 shared signed 16x16 -> 32 SB_MAC16 DSP channels (6 / 8 = 75 %)
    // -------------------------------------------------------------------------
    logic signed [15:0] dsp_a0, dsp_a1, dsp_a2, dsp_a3, dsp_a4, dsp_a5;
    logic signed [15:0] dsp_b0, dsp_b1, dsp_b2, dsp_b3, dsp_b4, dsp_b5;

    wire  signed [31:0] dsp_p0 = dsp_a0 * dsp_b0;
    wire  signed [31:0] dsp_p1 = dsp_a1 * dsp_b1;
    wire  signed [31:0] dsp_p2 = dsp_a2 * dsp_b2;
    wire  signed [31:0] dsp_p3 = dsp_a3 * dsp_b3;
    wire  signed [31:0] dsp_p4 = dsp_a4 * dsp_b4;
    wire  signed [31:0] dsp_p5 = dsp_a5 * dsp_b5;

    logic signed [31:0] r_p0, r_p1, r_p2, r_p3, r_p4, r_p5;

    // Registered |P_re|, |P_im| at S_CIR_TAPS -> S_CAUCHY_PIPE transition (breaks 37-bit abs -> DSP path!)
    logic [35:0] abs_pre_q;
    logic [35:0] abs_pim_q;

    wire [11:0] pre_0 = abs_pre_q[11:0], pre_1 = abs_pre_q[23:12], pre_2 = abs_pre_q[35:24];
    wire [11:0] pim_0 = abs_pim_q[11:0], pim_1 = abs_pim_q[23:12], pim_2 = abs_pim_q[35:24];
    wire [11:0] eh_0  = e_h_out[11:0],   eh_1  = e_h_out[23:12],   eh_2  = e_h_out[35:24];
    wire [11:0] er_0  = w_e_ref[11:0],   er_1  = w_e_ref[23:12],   er_2  = w_e_ref[35:24];

    always_comb begin
        dsp_a0 = 16'sd0; dsp_b0 = 16'sd0;
        dsp_a1 = 16'sd0; dsp_b1 = 16'sd0;
        dsp_a2 = 16'sd0; dsp_b2 = 16'sd0;
        dsp_a3 = 16'sd0; dsp_b3 = 16'sd0;
        dsp_a4 = 16'sd0; dsp_b4 = 16'sd0;
        dsp_a5 = 16'sd0; dsp_b5 = 16'sd0;

        if (fsm_state == S_CIR_TAPS) begin
            dsp_a0 = w_ci; dsp_b0 = w_ri;
            dsp_a1 = w_cq; dsp_b1 = w_rq;
            dsp_a2 = w_cq; dsp_b2 = w_ri;
            dsp_a3 = w_ci; dsp_b3 = w_rq;
            dsp_a4 = w_ci; dsp_b4 = w_ci;
            dsp_a5 = w_cq; dsp_b5 = w_cq;
        end else if (fsm_state == S_CAUCHY_PIPE) begin
            case (pipe_step)
                4'd1: begin
                    dsp_a0 = $signed({4'd0, pre_0}); dsp_b0 = $signed({4'd0, pre_0});
                    dsp_a1 = $signed({4'd0, pre_0}); dsp_b1 = $signed({4'd0, pre_1});
                    dsp_a2 = $signed({4'd0, pre_1}); dsp_b2 = $signed({4'd0, pre_1});
                    dsp_a3 = $signed({4'd0, pre_0}); dsp_b3 = $signed({4'd0, pre_2});
                    dsp_a4 = $signed({4'd0, pre_1}); dsp_b4 = $signed({4'd0, pre_2});
                    dsp_a5 = $signed({4'd0, pre_2}); dsp_b5 = $signed({4'd0, pre_2});
                end
                4'd2: begin
                    dsp_a0 = $signed({4'd0, pim_0}); dsp_b0 = $signed({4'd0, pim_0});
                    dsp_a1 = $signed({4'd0, pim_0}); dsp_b1 = $signed({4'd0, pim_1});
                    dsp_a2 = $signed({4'd0, pim_1}); dsp_b2 = $signed({4'd0, pim_1});
                    dsp_a3 = $signed({4'd0, pim_0}); dsp_b3 = $signed({4'd0, pim_2});
                    dsp_a4 = $signed({4'd0, pim_1}); dsp_b4 = $signed({4'd0, pim_2});
                    dsp_a5 = $signed({4'd0, pim_2}); dsp_b5 = $signed({4'd0, pim_2});
                end
                4'd3: begin
                    dsp_a0 = $signed({4'd0, eh_0}); dsp_b0 = $signed({4'd0, er_0});
                    dsp_a1 = $signed({4'd0, eh_0}); dsp_b1 = $signed({4'd0, er_1});
                    dsp_a2 = $signed({4'd0, eh_1}); dsp_b2 = $signed({4'd0, er_0});
                    dsp_a3 = $signed({4'd0, eh_0}); dsp_b3 = $signed({4'd0, er_2});
                    dsp_a4 = $signed({4'd0, eh_1}); dsp_b4 = $signed({4'd0, er_1});
                    dsp_a5 = $signed({4'd0, eh_2}); dsp_b5 = $signed({4'd0, er_0});
                end
                4'd4: begin
                    dsp_a0 = $signed({4'd0, eh_1}); dsp_b0 = $signed({4'd0, er_2});
                    dsp_a1 = $signed({4'd0, eh_2}); dsp_b1 = $signed({4'd0, er_1});
                    dsp_a2 = $signed({4'd0, eh_2}); dsp_b2 = $signed({4'd0, er_2});
                end
                4'd7: begin
                    dsp_a0 = $signed({4'd0, eh_eref_72[11:0]});  dsp_b0 = $signed({7'd0, w_rho_p});
                    dsp_a1 = $signed({4'd0, eh_eref_72[23:12]}); dsp_b1 = $signed({7'd0, w_rho_p});
                    dsp_a2 = $signed({4'd0, eh_eref_72[35:24]}); dsp_b2 = $signed({7'd0, w_rho_p});
                    dsp_a3 = $signed({4'd0, eh_eref_72[47:36]}); dsp_b3 = $signed({7'd0, w_rho_p});
                    dsp_a4 = $signed({4'd0, eh_eref_72[59:48]}); dsp_b4 = $signed({7'd0, w_rho_p});
                    dsp_a5 = $signed({4'd0, eh_eref_72[71:60]}); dsp_b5 = $signed({7'd0, w_rho_p});
                end
                default: begin
                    dsp_a0 = 16'sd0; dsp_b0 = 16'sd0;
                end
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Combinational P-time checks & raw-copper emergency clamp
    // -------------------------------------------------------------------------
    wire tick_ok         = (!tick_seen) || (tick > last_tick);
    wire rising_l01      = l01_reset && (!prev_l01_reset);
    wire rising_wal_done = wal_commit_done && (!prev_wal_done);
    wire welded_relay    = (verdict != GATE_OPEN) && hw_line_active;
    wire active_hw_flt   = hw_fault_async || welded_relay || wal_io_error;

    // Audit Finding #1: wal_commit_done stuck HIGH at arming is rejected straight to KILL
    wire bad_arm_params = (w_ext_id_in == 16'd0)
                       || (wal_commit_done == 1'b1)
                       || (x0_in == target_c_in)
                       || (e_ref_in == 36'd0)
                       || (e_min_in == 36'd0)
                       || (e_max_in < e_min_in)
                       || (rho_p_in == 9'd0)
                       || (rho_p_in > 9'd256)
                       || (dt_min_ticks_in == 32'd0)
                       || (dt_max_ticks_in < dt_min_ticks_in);

    wire [5:0]  step_hamming = popcount32(x_step_in ^ x_prev);
    wire [15:0] step_expect  = chi16_bij(x_prev[15:0] ^ x_prev[31:16] ^ step_witness_16);
    wire        hamming_ok   = (step_hamming >= 6'd4) && (step_hamming <= 6'd16);
    wire        local_law_ok = (step_witness_16 != 16'd0) && (x_step_in[15:0] == step_expect);
    wire        causal_dt_ok = (uwb_dt_ticks >= w_dt_min) && (uwb_dt_ticks <= w_dt_max);
    wire        shortcut_err = (chain_idx < 3'd3) && (x_step_in == w_target_c);
    wire        final_c_err  = (chain_idx == 3'd3) && (x_step_in != w_target_c);
    wire        step_all_ok  = tick_ok && hamming_ok && local_law_ok && causal_dt_ok
                            && (!shortcut_err) && (!final_c_err);

    // Audit Finding #4: Combinational 0-ns clamp on BOTH hw_fault_async AND wal_io_error
    assign actuate_5v_en  = (verdict == GATE_OPEN) && (!hw_fault_async) && (!wal_io_error);
    assign voltage_mv_out = actuate_5v_en ? 16'd5000 : 16'd0;

    // Helper wires for pipe_step == 0 magnitude registration & disjoint adders
    wire [36:0] abs_pre_w = p_re_out[36] ? (37'd0 - $unsigned(p_re_out)) : $unsigned(p_re_out);
    wire [36:0] abs_pim_w = p_im_out[36] ? (37'd0 - $unsigned(p_im_out)) : $unsigned(p_im_out);
    wire [25:0] c24_sum3  = ({2'd0, r_p3[23:0]} + {2'd0, r_p4[23:0]}) + {2'd0, r_p5[23:0]};

    // -------------------------------------------------------------------------
    // Scratchpad & DSP datapath (single carry-chain per stage for >= 24 MHz STA)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        r_p0 <= dsp_p0;
        r_p1 <= dsp_p1;
        r_p2 <= dsp_p2;
        r_p3 <= dsp_p3;
        r_p4 <= dsp_p4;
        r_p5 <= dsp_p5;

        if (chain_arm_en && fram_cal_ready && (!active_hw_flt)
            && ((fsm_state == S_IDLE) || (fsm_state == S_OPEN_ACTIVE))
            && tick_ok && (!bad_arm_params)) begin
            w_target_c <= target_c_in;
            w_dt_min   <= dt_min_ticks_in;
            w_dt_max   <= dt_max_ticks_in;
            w_e_ref    <= e_ref_in;
            w_e_min    <= e_min_in;
            w_e_max    <= e_max_in;
            w_rho_p    <= rho_p_in;
        end

        if ((fsm_state == S_CIR_TAPS) && cir_tap_valid && (tap_idx < 5'd16)) begin
            w_ci <= cir_i;
            w_cq <= cir_q;
            w_ri <= ref_i;
            w_rq <= ref_q;
        end

        if (fsm_state == S_CAUCHY_PIPE) begin
            case (pipe_step)
                4'd0: begin
                    abs_pre_q <= abs_pre_w[35:0];
                    abs_pim_q <= abs_pim_w[35:0];
                end
                4'd2: begin
                    // r_p0..5 hold |P_re| limb products: 0-LUT even cat + 1x 48-bit odd add
                    sq_even_72 <= {r_p5[23:0], r_p2[23:0], r_p0[23:0]};
                    sq_odd_72  <= {11'd0, r_p4[23:0], r_p1[23:0], 13'd0}
                                + {23'd0, r_p3[23:0], 25'd0};
                end
                4'd3: begin
                    sum_sq_72  <= sq_even_72 + sq_odd_72;
                    // r_p0..5 hold |P_im| limb products
                    sq_even_72 <= {r_p5[23:0], r_p2[23:0], r_p0[23:0]};
                    sq_odd_72  <= {11'd0, r_p4[23:0], r_p1[23:0], 13'd0}
                                + {23'd0, r_p3[23:0], 25'd0};
                end
                4'd4: begin
                    sum_sq_72    <= sum_sq_72 + sq_even_72;
                    // r_p0..5 hold E_h * E_ref low/mid limbs
                    eh_eref_72   <= {22'd0, c24_sum3, r_p0[23:0]};
                    cross_mid_25 <= {1'b0, r_p1[23:0]} + {1'b0, r_p2[23:0]};
                end
                4'd5: begin
                    sum_sq_72    <= sum_sq_72 + sq_odd_72;
                    eh_eref_72   <= eh_eref_72 + {35'd0, cross_mid_25, 12'd0};
                    // r_p0..2 hold E_h * E_ref upper limbs
                    cross_hi_25  <= {1'b0, r_p0[23:0]} + {1'b0, r_p1[23:0]};
                    cross_top_24 <= r_p2[23:0];
                end
                4'd6: begin
                    eh_eref_72 <= eh_eref_72
                                + ({cross_top_24, 48'd0} + {11'd0, cross_hi_25, 36'd0});
                end
                4'd7: begin
                    // Audit Finding #2: Anti-Rosetta Cauchy-Schwarz upper-bound check
                    super_unitary_q <= (sum_sq_72 > eh_eref_72);
                    energy_ok_q     <= (e_h_out >= w_e_min) && (e_h_out <= w_e_max);
                end
                default: ;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Fail-closed Consequence FSM (KILL > TRAP > HOLD > OPEN)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            verdict        <= GATE_HOLD;
            fsm_state      <= S_IDLE;
            chain_idx      <= 3'd0;
            tap_idx        <= 5'd0;
            wal_commit_req <= 1'b0;
            cauchy_pass    <= 1'b0;
            p_re_out       <= 37'sd0;
            p_im_out       <= 37'sd0;
            e_h_out        <= 36'd0;
            lhs_80_out     <= 80'd0;
            rhs_80_out     <= 80'd0;
            commit_epoch   <= 16'd0;
            trap_count     <= 8'd0;
            kill_count     <= 8'd0;
            last_tick      <= 32'd0;
            tick_seen      <= 1'b0;
            prev_l01_reset <= 1'b0;
            prev_wal_done  <= 1'b0;
            x_prev         <= 32'd0;
            tap_d1         <= 1'b0;
            tap_d2         <= 1'b0;
            acc_cnt        <= 5'd0;
            pipe_step      <= 4'd0;
            wait_cnt       <= 8'd0;
            open_lease_cnt <= 8'd0;
        end else begin
            prev_l01_reset <= l01_reset;
            prev_wal_done  <= wal_commit_done;

            // Priority 1: Hard copper / welded-relay / FRAM-IO fault -> 1-cycle KILL
            if (active_hw_flt) begin
                verdict        <= GATE_KILL;
                fsm_state      <= S_KILL_LATCHED;
                wal_commit_req <= 1'b0;
                cauchy_pass    <= 1'b0;
                tap_d1         <= 1'b0;
                tap_d2         <= 1'b0;
                open_lease_cnt <= 8'd0;
                if (fsm_state != S_KILL_LATCHED) begin
                    kill_count <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                end
            end else if (rising_l01) begin
                // Priority 2: Trip-free L01 reset (requires L01_MAGIC + monotonic tick)
                wal_commit_req <= 1'b0;
                cauchy_pass    <= 1'b0;
                tap_d1         <= 1'b0;
                tap_d2         <= 1'b0;
                open_lease_cnt <= 8'd0;
                if ((l01_token == L01_MAGIC) && tick_ok) begin
                    last_tick <= tick;
                    tick_seen <= 1'b1;
                    verdict   <= GATE_HOLD;
                    fsm_state <= S_IDLE;
                    chain_idx <= 3'd0;
                    tap_idx   <= 5'd0;
                    wait_cnt  <= 8'd0;
                end else begin
                    verdict   <= GATE_KILL;
                    fsm_state <= S_KILL_LATCHED;
                    if (fsm_state != S_KILL_LATCHED) begin
                        kill_count <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                    end
                end
            end else begin
                case (fsm_state)
                    S_KILL_LATCHED: begin
                        verdict        <= GATE_KILL;
                        wal_commit_req <= 1'b0;
                        open_lease_cnt <= 8'd0;
                    end

                    S_TRAP_LATCHED: begin
                        verdict        <= GATE_TRAP;
                        wal_commit_req <= 1'b0;
                        open_lease_cnt <= 8'd0;
                        if (chain_arm_en || chain_step_en || cir_tap_valid) begin
                            verdict    <= GATE_KILL;
                            fsm_state  <= S_KILL_LATCHED;
                            kill_count <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                        end
                    end

                    S_IDLE, S_OPEN_ACTIVE: begin
                        if (fsm_state == S_OPEN_ACTIVE) begin
                            if (open_lease_cnt <= 8'd1) begin
                                verdict        <= GATE_HOLD;
                                fsm_state      <= S_IDLE;
                                open_lease_cnt <= 8'd0;
                            end else begin
                                open_lease_cnt <= open_lease_cnt - 8'd1;
                            end
                        end

                        if (chain_step_en || cir_tap_valid) begin
                            verdict        <= GATE_KILL;
                            fsm_state      <= S_KILL_LATCHED;
                            open_lease_cnt <= 8'd0;
                            kill_count     <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                        end else if (chain_arm_en) begin
                            verdict        <= GATE_HOLD;
                            open_lease_cnt <= 8'd0;
                            cauchy_pass    <= 1'b0;
                            wal_commit_req <= 1'b0;
                            if (!fram_cal_ready) begin
                                fsm_state <= S_IDLE;
                            end else if ((!tick_ok) || bad_arm_params) begin
                                verdict    <= GATE_KILL;
                                fsm_state  <= S_KILL_LATCHED;
                                kill_count <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                            end else begin
                                last_tick  <= tick;
                                tick_seen  <= 1'b1;
                                x_prev     <= x0_in;
                                chain_idx  <= 3'd0;
                                tap_idx    <= 5'd0;
                                acc_cnt    <= 5'd0;
                                tap_d1     <= 1'b0;
                                tap_d2     <= 1'b0;
                                p_re_out   <= 37'sd0;
                                p_im_out   <= 37'sd0;
                                e_h_out    <= 36'd0;
                                lhs_80_out <= 80'd0;
                                rhs_80_out <= 80'd0;
                                wait_cnt   <= 8'd0;
                                fsm_state  <= S_CHAIN;
                            end
                        end
                    end

                    S_CHAIN: begin
                        verdict <= GATE_HOLD;
                        if (chain_arm_en || cir_tap_valid) begin
                            verdict    <= GATE_KILL;
                            fsm_state  <= S_KILL_LATCHED;
                            kill_count <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                        end else if (chain_step_en) begin
                            if (step_all_ok) begin
                                last_tick <= tick;
                                tick_seen <= 1'b1;
                                x_prev    <= x_step_in;
                                chain_idx <= chain_idx + 3'd1;
                                wait_cnt  <= 8'd0;
                                if (chain_idx == 3'd3) begin
                                    fsm_state <= S_CIR_TAPS;
                                    tap_idx   <= 5'd0;
                                    acc_cnt   <= 5'd0;
                                    tap_d1    <= 1'b0;
                                    tap_d2    <= 1'b0;
                                end
                            end else begin
                                verdict    <= GATE_KILL;
                                fsm_state  <= S_KILL_LATCHED;
                                kill_count <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                            end
                        end else begin
                            // Audit Finding #3: Bounded inter-step watchdog in S_CHAIN
                            if (wait_cnt >= MAX_CHAIN_WAIT_CYCLES) begin
                                verdict    <= GATE_TRAP;
                                fsm_state  <= S_TRAP_LATCHED;
                                trap_count <= (trap_count == 8'hFF) ? 8'hFF : (trap_count + 8'd1);
                            end else begin
                                wait_cnt <= wait_cnt + 8'd1;
                            end
                        end
                    end

                    S_CIR_TAPS: begin
                        verdict <= GATE_HOLD;
                        if (chain_arm_en || chain_step_en || (cir_tap_valid && (tap_idx >= 5'd16))) begin
                            verdict    <= GATE_KILL;
                            fsm_state  <= S_KILL_LATCHED;
                            tap_d1     <= 1'b0;
                            tap_d2     <= 1'b0;
                            kill_count <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                        end else begin
                            tap_d2 <= tap_d1;
                            if (cir_tap_valid) begin
                                tap_d1   <= 1'b1;
                                tap_idx  <= tap_idx + 5'd1;
                                wait_cnt <= 8'd0;
                            end else begin
                                tap_d1 <= 1'b0;
                                if (tap_idx < 5'd16) begin
                                    if (wait_cnt >= MAX_TAP_WAIT_CYCLES) begin
                                        verdict    <= GATE_TRAP;
                                        fsm_state  <= S_TRAP_LATCHED;
                                        trap_count <= (trap_count == 8'hFF) ? 8'hFF : (trap_count + 8'd1);
                                    end else begin
                                        wait_cnt <= wait_cnt + 8'd1;
                                    end
                                end
                            end

                            if (tap_d2) begin
                                p_re_out <= p_re_out + sext32_to_37(r_p0) + sext32_to_37(r_p1);
                                p_im_out <= p_im_out + sext32_to_37(r_p2) - sext32_to_37(r_p3);
                                e_h_out  <= e_h_out  + {5'd0, r_p4[30:0]} + {5'd0, r_p5[30:0]};
                                acc_cnt  <= acc_cnt + 5'd1;
                                if (acc_cnt == 5'd15) begin
                                    fsm_state <= S_CAUCHY_PIPE;
                                    pipe_step <= 4'd0;
                                    tap_d1    <= 1'b0;
                                    tap_d2    <= 1'b0;
                                end
                            end
                        end
                    end

                    S_CAUCHY_PIPE: begin
                        verdict <= GATE_HOLD;
                        if (chain_arm_en || chain_step_en || cir_tap_valid) begin
                            verdict    <= GATE_KILL;
                            fsm_state  <= S_KILL_LATCHED;
                            kill_count <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                        end else begin
                            if (pipe_step == 4'd8) begin
                                lhs_80_out <= {sum_sq_72, 8'd0};
                                rhs_80_out <= scale80_disjoint(r_p0, r_p1, r_p2, r_p3, r_p4, r_p5);
                                pipe_step  <= 4'd9;
                            end else if (pipe_step == 4'd9) begin
                                if (super_unitary_q) begin
                                    // Forged/corrupted E_ref (< true template energy) -> KILL
                                    cauchy_pass <= 1'b0;
                                    verdict     <= GATE_KILL;
                                    fsm_state   <= S_KILL_LATCHED;
                                    kill_count  <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                                end else if (energy_ok_q && (lhs_80_out >= rhs_80_out)) begin
                                    cauchy_pass    <= 1'b1;
                                    wal_commit_req <= 1'b1;
                                    wait_cnt       <= 8'd0;
                                    fsm_state      <= S_WAIT_WAL;
                                end else begin
                                    cauchy_pass <= 1'b0;
                                    verdict     <= GATE_TRAP;
                                    fsm_state   <= S_TRAP_LATCHED;
                                    trap_count  <= (trap_count == 8'hFF) ? 8'hFF : (trap_count + 8'd1);
                                end
                            end else begin
                                pipe_step <= pipe_step + 4'd1;
                            end
                        end
                    end

                    S_WAIT_WAL: begin
                        // Hold GATE_HOLD (0x3C, 0 mV) until rising edge on wal_commit_done
                        verdict <= GATE_HOLD;
                        if (chain_arm_en || chain_step_en || cir_tap_valid) begin
                            wal_commit_req <= 1'b0;
                            verdict        <= GATE_KILL;
                            fsm_state      <= S_KILL_LATCHED;
                            kill_count     <= (kill_count == 8'hFF) ? 8'hFF : (kill_count + 8'd1);
                        end else if (rising_wal_done) begin
                            wal_commit_req <= 1'b0;
                            verdict        <= GATE_OPEN;
                            fsm_state      <= S_OPEN_ACTIVE;
                            open_lease_cnt <= MAX_OPEN_LEASE_CYCLES;
                            commit_epoch   <= (commit_epoch == 16'hFFFF) ? 16'hFFFF : (commit_epoch + 16'd1);
                        end else if (wait_cnt >= MAX_WAL_WAIT_CYCLES) begin
                            wal_commit_req <= 1'b0;
                            verdict        <= GATE_TRAP;
                            fsm_state      <= S_TRAP_LATCHED;
                            trap_count     <= (trap_count == 8'hFF) ? 8'hFF : (trap_count + 8'd1);
                        end else begin
                            wait_cnt <= wait_cnt + 8'd1;
                        end
                    end

                    default: begin
                        verdict        <= GATE_KILL;
                        fsm_state      <= S_KILL_LATCHED;
                        wal_commit_req <= 1'b0;
                    end
                endcase
            end
        end
    end

`ifndef YOSYS
`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (rst_n) begin
            if ((hw_fault_async || wal_io_error) && (actuate_5v_en !== 1'b0 || voltage_mv_out !== 16'd0)) begin
                $error("FATAL SVA: Raw copper / WAL-IO fault failed 0-ns clamp!");
                $fatal;
            end
            if ((verdict != GATE_OPEN) && (actuate_5v_en !== 1'b0)) begin
                $error("FATAL SVA: 5V actuation active outside GATE_OPEN!");
                $fatal;
            end
            if ((fsm_state == S_WAIT_WAL) && (verdict != GATE_HOLD)) begin
                $error("FATAL SVA: S_WAIT_WAL violated GATE_HOLD before FRAM commit!");
                $fatal;
            end
        end
    end
`endif
`endif

endmodule
`default_nettype wire
