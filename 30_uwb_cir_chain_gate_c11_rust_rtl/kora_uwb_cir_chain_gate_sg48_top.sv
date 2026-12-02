// kora_uwb_cir_chain_gate_sg48_top.sv
//
// Sluse-revidert Lattice iCE40UP5K-SG48 toppmodul (v1.1 @ 12/16 MHz) for kora_uwb_cir_chain_gate:
//   - Eksplisitt SB_GB global klokkebuffer og ren por_rst_n uten kombinatorisk
//     LUT på asynkron reset-linje.
//   - Dedikerte 2-FF CDC-synkroniserere (fanout = 1) på SAMTLIGE asynkrone
//     inngangspinner inkludert ser_in_async og ser_shift_en_async.
//   - TOCTOU-lås på skanneregisteret: skifting samtidig med arm/step/tap/L01-puls
//     eller midt i S_CAUCHY_PIPE / S_WAIT_WAL utløser torn_scan_err -> GATE_KILL.
//   - Direkte 0-ns råkobber nød-inhibit (!hw_fault_async) på utgangspinnene.

`default_nettype none

module kora_uwb_cir_chain_gate_sg48_top (
    input  wire clk_in,
    input  wire por_rst_n,
    input  wire fram_cal_ready_async,
    input  wire chain_arm_async,
    input  wire chain_step_async,
    input  wire cir_tap_valid_async,
    input  wire wal_commit_done_async,
    input  wire wal_io_error_async,
    input  wire hw_line_active_async,
    input  wire hw_fault_async,
    input  wire l01_reset_async,
    input  wire ser_in_async,
    input  wire ser_shift_en_async,
    output wire wal_commit_req_pin,
    output wire ser_out,
    output wire uwb_actuate_5v_pin
);

    wire clk_glb;
    SB_GB u_clk_gb (
        .USER_SIGNAL_TO_GLOBAL_BUFFER (clk_in),
        .GLOBAL_BUFFER_OUTPUT         (clk_glb)
    );

    logic       cal_ff1,  cal_sync,  cal_rdy_q;
    logic       arm_ff1,  arm_sync,  arm_prev, arm_pls_q;
    logic       stp_ff1,  stp_sync,  stp_prev, stp_pls_q;
    logic       tap_ff1,  tap_sync,  tap_prev, tap_pls_q;
    logic       wal_ff1,  wal_sync,  wal_done_q;
    logic       werr_ff1, werr_sync, werr_q;
    logic       line_ff1, line_sync, line_q;
    logic       flt_ff1,  flt_sync,  flt_q;
    logic       rst_ff1,  rst_sync,  rst_q;
    logic       sin_ff1,  sin_sync,  sin_q;
    logic       sen_ff1,  sen_sync,  shift_en_q;
    logic       torn_scan_q;
    logic [1:0] cdc_cnt;

    wire         [7:0] verdict;
    wire               actuate_5v_en;
    wire        [15:0] voltage_mv_out;
    wire         [2:0] fsm_state;
    wire         [2:0] chain_idx;
    wire         [4:0] tap_idx;
    wire               wal_commit_req;
    wire               cauchy_pass;
    wire signed [36:0] p_re_out;
    wire signed [36:0] p_im_out;
    wire        [35:0] e_h_out;
    wire        [79:0] lhs_80_out;
    wire        [79:0] rhs_80_out;
    wire        [15:0] commit_epoch;
    wire         [7:0] trap_count;
    wire         [7:0] kill_count;

    wire cdc_ready        = (cdc_cnt == 2'd2);
    wire arm_pls_comb     = cdc_ready && arm_sync && (!arm_prev);
    wire stp_pls_comb     = cdc_ready && stp_sync && (!stp_prev);
    wire tap_pls_comb     = cdc_ready && tap_sync && (!tap_prev);
    wire pipe_or_wal_busy = (fsm_state == 3'd3) || (fsm_state == 3'd4);

    // Registered CDC boundary: zero LUTs between top wrapper FFs and u_core inputs
    always_ff @(posedge clk_glb or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cal_ff1     <= 1'b0; cal_sync  <= 1'b0; cal_rdy_q   <= 1'b0;
            arm_ff1     <= 1'b0; arm_sync  <= 1'b0; arm_prev    <= 1'b0; arm_pls_q <= 1'b0;
            stp_ff1     <= 1'b0; stp_sync  <= 1'b0; stp_prev    <= 1'b0; stp_pls_q <= 1'b0;
            tap_ff1     <= 1'b0; tap_sync  <= 1'b0; tap_prev    <= 1'b0; tap_pls_q <= 1'b0;
            wal_ff1     <= 1'b0; wal_sync  <= 1'b0; wal_done_q  <= 1'b0;
            werr_ff1    <= 1'b0; werr_sync <= 1'b0; werr_q      <= 1'b0;
            line_ff1    <= 1'b0; line_sync <= 1'b0; line_q      <= 1'b0;
            flt_ff1     <= 1'b0; flt_sync  <= 1'b0; flt_q       <= 1'b0;
            rst_ff1     <= 1'b0; rst_sync  <= 1'b0; rst_q       <= 1'b0;
            sin_ff1     <= 1'b0; sin_sync  <= 1'b0; sin_q       <= 1'b0;
            sen_ff1     <= 1'b0; sen_sync  <= 1'b0; shift_en_q  <= 1'b0;
            torn_scan_q <= 1'b0;
            cdc_cnt     <= 2'd0;
        end else begin
            cal_ff1   <= fram_cal_ready_async;  cal_sync  <= cal_ff1;
            arm_ff1   <= chain_arm_async;       arm_sync  <= arm_ff1; arm_prev <= arm_sync;
            stp_ff1   <= chain_step_async;      stp_sync  <= stp_ff1; stp_prev <= stp_sync;
            tap_ff1   <= cir_tap_valid_async;   tap_sync  <= tap_ff1; tap_prev <= tap_sync;
            wal_ff1   <= wal_commit_done_async; wal_sync  <= wal_ff1;
            werr_ff1  <= wal_io_error_async;    werr_sync <= werr_ff1;
            line_ff1  <= hw_line_active_async;  line_sync <= line_ff1;
            flt_ff1   <= hw_fault_async;        flt_sync  <= flt_ff1;
            rst_ff1   <= l01_reset_async;       rst_sync  <= rst_ff1;
            sin_ff1   <= ser_in_async;          sin_sync  <= sin_ff1;
            sen_ff1   <= ser_shift_en_async;    sen_sync  <= sen_ff1;
            if (!cdc_ready) begin
                cdc_cnt <= cdc_cnt + 2'd1;
            end

            cal_rdy_q   <= cdc_ready && cal_sync;
            arm_pls_q   <= arm_pls_comb;
            stp_pls_q   <= stp_pls_comb;
            tap_pls_q   <= tap_pls_comb;
            wal_done_q  <= cdc_ready && wal_sync;
            werr_q      <= (cdc_ready && werr_sync) || torn_scan_q;
            line_q      <= cdc_ready && line_sync;
            flt_q       <= cdc_ready && flt_sync;
            rst_q       <= cdc_ready && rst_sync;
            sin_q       <= sin_sync;
            shift_en_q  <= cdc_ready && sen_sync && (!pipe_or_wal_busy);
            // Audit Finding #4: Reject torn scan-chain shifts colliding with strobes or pipe/WAL commit
            torn_scan_q <= cdc_ready && sen_sync
                        && (arm_pls_comb || stp_pls_comb || tap_pls_comb || rst_sync || pipe_or_wal_busy);
        end
    end

    logic [468:0] in_shift;
    logic  [31:0] out_shift;

    kora_uwb_cir_chain_gate u_core (
        .clk             (clk_glb),
        .rst_n           (por_rst_n),
        .fram_cal_ready  (cal_rdy_q),
        .chain_arm_en    (arm_pls_q),
        .chain_step_en   (stp_pls_q),
        .cir_tap_valid   (tap_pls_q),
        .tick            (in_shift[31:0]),
        .x0_in           (in_shift[63:32]),
        .target_c_in     (in_shift[95:64]),
        .x_step_in       (in_shift[127:96]),
        .step_witness_16 (in_shift[143:128]),
        .w_ext_id_in     (in_shift[159:144]),
        .uwb_dt_ticks    (in_shift[191:160]),
        .dt_min_ticks_in (in_shift[223:192]),
        .dt_max_ticks_in (in_shift[255:224]),
        .cir_i           ($signed(in_shift[271:256])),
        .cir_q           ($signed(in_shift[287:272])),
        .ref_i           ($signed(in_shift[303:288])),
        .ref_q           ($signed(in_shift[319:304])),
        .e_ref_in        (in_shift[355:320]),
        .e_min_in        (in_shift[391:356]),
        .e_max_in        (in_shift[427:392]),
        .rho_p_in        (in_shift[436:428]),
        .wal_commit_done (wal_done_q),
        .wal_io_error    (werr_q),
        .hw_line_active  (line_q),
        .hw_fault_async  (flt_q),
        .l01_reset       (rst_q),
        .l01_token       (in_shift[468:437]),
        .verdict         (verdict),
        .actuate_5v_en   (actuate_5v_en),
        .voltage_mv_out  (voltage_mv_out),
        .fsm_state       (fsm_state),
        .chain_idx       (chain_idx),
        .tap_idx         (tap_idx),
        .wal_commit_req  (wal_commit_req),
        .cauchy_pass     (cauchy_pass),
        .p_re_out        (p_re_out),
        .p_im_out        (p_im_out),
        .e_h_out         (e_h_out),
        .lhs_80_out      (lhs_80_out),
        .rhs_80_out      (rhs_80_out),
        .commit_epoch    (commit_epoch),
        .trap_count      (trap_count),
        .kill_count      (kill_count)
    );

    wire alive_parity = (^voltage_mv_out) ^ (^p_re_out) ^ (^p_im_out) ^ (^e_h_out)
                      ^ (^lhs_80_out) ^ (^rhs_80_out) ^ (^commit_epoch);

    always_ff @(posedge clk_glb or negedge por_rst_n) begin
        if (!por_rst_n) begin
            in_shift  <= 469'd0;
            out_shift <= 32'd0;
        end else if (shift_en_q) begin
            in_shift  <= {in_shift[467:0], sin_q};
            out_shift <= {out_shift[30:0], 1'b0};
        end else begin
            out_shift <= {
                alive_parity,
                cauchy_pass,
                wal_commit_req,
                tap_idx,
                chain_idx,
                fsm_state,
                2'd0,
                kill_count,
                trap_count
            } ^ {24'd0, verdict};
        end
    end

    assign ser_out            = out_shift[31];
    assign wal_commit_req_pin = wal_commit_req && (!hw_fault_async) && (!wal_io_error_async);
    assign uwb_actuate_5v_pin = actuate_5v_en && (!hw_fault_async) && (!wal_io_error_async);

endmodule
`default_nettype wire
