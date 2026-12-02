// tb_kora_uwb_cir_chain_gate.sv
//
// Deterministisk SystemVerilog-2012 testbenk for både RTL og Yosys synth_ice40
// gate-nettliste av kora_uwb_cir_chain_gate (Rad 535):
//   - Leser syklus-for-syklus stimulus fra +STIM=<fil> og logger eksakt samme
//     18-felts heksadesimale spor som kora_uwb_cir_chain_gate_ref.c til +OUT=<fil>.
//   - Verifiserer sub-syklus (0-ns kombinatorisk) råkobber-kutt midt i aktiv
//     GATE_OPEN (0xA5): actuate_5v_en og voltage_mv_out faller til 0 før neste
//     klokkeflanke idet hw_fault_async går høy.

`timescale 1ns / 1ps
`default_nettype none

module tb_kora_uwb_cir_chain_gate;

    reg                clk = 1'b0;
    always #25 clk = ~clk; // 20.0 MHz simuleringsklokke (50 ns periode)

    reg                rst_n           = 1'b0;
    reg                fram_cal_ready  = 1'b0;
    reg                chain_arm_en    = 1'b0;
    reg                chain_step_en   = 1'b0;
    reg                cir_tap_valid   = 1'b0;
    reg         [31:0] tick            = 32'd0;
    reg         [31:0] x0_in           = 32'd0;
    reg         [31:0] target_c_in     = 32'd0;
    reg         [31:0] x_step_in       = 32'd0;
    reg         [15:0] step_witness_16 = 16'd0;
    reg         [15:0] w_ext_id_in     = 16'd0;
    reg         [31:0] uwb_dt_ticks    = 32'd0;
    reg         [31:0] dt_min_ticks_in = 32'd0;
    reg         [31:0] dt_max_ticks_in = 32'd0;
    reg  signed [15:0] cir_i           = 16'sd0;
    reg  signed [15:0] cir_q           = 16'sd0;
    reg  signed [15:0] ref_i           = 16'sd0;
    reg  signed [15:0] ref_q           = 16'sd0;
    reg         [35:0] e_ref_in        = 36'd0;
    reg         [35:0] e_min_in        = 36'd0;
    reg         [35:0] e_max_in        = 36'd0;
    reg          [8:0] rho_p_in        = 9'd0;
    reg                wal_commit_done = 1'b0;
    reg                wal_io_error    = 1'b0;
    reg                hw_line_active  = 1'b0;
    reg                hw_fault_async  = 1'b0;
    reg                l01_reset       = 1'b0;
    reg         [31:0] l01_token       = 32'd0;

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

    kora_uwb_cir_chain_gate dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .fram_cal_ready  (fram_cal_ready),
        .chain_arm_en    (chain_arm_en),
        .chain_step_en   (chain_step_en),
        .cir_tap_valid   (cir_tap_valid),
        .tick            (tick),
        .x0_in           (x0_in),
        .target_c_in     (target_c_in),
        .x_step_in       (x_step_in),
        .step_witness_16 (step_witness_16),
        .w_ext_id_in     (w_ext_id_in),
        .uwb_dt_ticks    (uwb_dt_ticks),
        .dt_min_ticks_in (dt_min_ticks_in),
        .dt_max_ticks_in (dt_max_ticks_in),
        .cir_i           (cir_i),
        .cir_q           (cir_q),
        .ref_i           (ref_i),
        .ref_q           (ref_q),
        .e_ref_in        (e_ref_in),
        .e_min_in        (e_min_in),
        .e_max_in        (e_max_in),
        .rho_p_in        (rho_p_in),
        .wal_commit_done (wal_commit_done),
        .wal_io_error    (wal_io_error),
        .hw_line_active  (hw_line_active),
        .hw_fault_async  (hw_fault_async),
        .l01_reset       (l01_reset),
        .l01_token       (l01_token),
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

    string stim_path;
    string out_path;
    integer fd_in, fd_out, n_read;
    integer cyc;

    integer r_rst_n, r_cal, r_arm, r_step, r_tap;
    integer r_ci, r_cq, r_ri, r_rq;
    integer r_rho, r_wal_done, r_wal_err, r_line, r_flt, r_l01_rst;
    reg [31:0] r_tick, r_x0, r_tc, r_xs, r_dt, r_dtmin, r_dtmax, r_tok;
    reg [15:0] r_sw16, r_wext16;
    reg [63:0] r_eref, r_emin, r_emax;

    wire [39:0] pre_hex40 = {3'd0, p_re_out[36:0]};
    wire [39:0] pim_hex40 = {3'd0, p_im_out[36:0]};

    initial begin
        if (!$value$plusargs("STIM=%s", stim_path)) begin
            $display("ERROR: Missing +STIM=<path>");
            $finish(2);
        end
        if (!$value$plusargs("OUT=%s", out_path)) begin
            $display("ERROR: Missing +OUT=<path>");
            $finish(2);
        end

        fd_in = $fopen(stim_path, "r");
        if (fd_in == 0) begin
            $display("ERROR: Cannot open %s", stim_path);
            $finish(2);
        end
        fd_out = $fopen(out_path, "w");
        if (fd_out == 0) begin
            $display("ERROR: Cannot open %s", out_path);
            $finish(2);
        end

        cyc = 0;
        while (!$feof(fd_in)) begin
            n_read = $fscanf(
                fd_in,
                "%d %d %d %d %d %d %h %h %h %h %h %d %d %d %d %d %d %d %h %h %h %d %d %d %d %d %d %h\n",
                r_rst_n, r_cal, r_arm, r_step, r_tap,
                r_tick, r_x0, r_tc, r_xs,
                r_sw16, r_wext16, r_dt, r_dtmin, r_dtmax,
                r_ci, r_cq, r_ri, r_rq,
                r_eref, r_emin, r_emax, r_rho,
                r_wal_done, r_wal_err, r_line, r_flt, r_l01_rst, r_tok
            );
            if (n_read == 28) begin
                @(negedge clk);
                rst_n           = (r_rst_n != 0);
                fram_cal_ready  = (r_cal != 0);
                chain_arm_en    = (r_arm != 0);
                chain_step_en   = (r_step != 0);
                cir_tap_valid   = (r_tap != 0);
                tick            = r_tick;
                x0_in           = r_x0;
                target_c_in     = r_tc;
                x_step_in       = r_xs;
                step_witness_16 = r_sw16;
                w_ext_id_in     = r_wext16;
                uwb_dt_ticks    = r_dt;
                dt_min_ticks_in = r_dtmin;
                dt_max_ticks_in = r_dtmax;
                cir_i           = r_ci[15:0];
                cir_q           = r_cq[15:0];
                ref_i           = r_ri[15:0];
                ref_q           = r_rq[15:0];
                e_ref_in        = r_eref[35:0];
                e_min_in        = r_emin[35:0];
                e_max_in        = r_emax[35:0];
                rho_p_in        = r_rho[8:0];
                wal_commit_done = (r_wal_done != 0);
                wal_io_error    = (r_wal_err != 0);
                hw_line_active  = (r_line != 0);
                hw_fault_async  = (r_flt != 0);
                l01_reset       = (r_l01_rst != 0);
                l01_token       = r_tok;

                // Sub-cycle 0-ns raw-copper & WAL-IO inhibit verification BEFORE posedge clk!
                #2;
                if ((hw_fault_async || wal_io_error) && (actuate_5v_en !== 1'b0 || voltage_mv_out !== 16'd0)) begin
                    $display("FATAL_0NS_COPPER_CUT_FAIL at cyc=%0d", cyc);
                    $finish(1);
                end

                @(posedge clk);
                #5;
                $fwrite(
                    fd_out,
                    "%0d %02X %0d %0d %0d %0d %0d %0d %0d %010X %010X %09X %020X %020X %04X %02X %02X\n",
                    cyc,
                    verdict,
                    actuate_5v_en,
                    voltage_mv_out,
                    fsm_state,
                    chain_idx,
                    tap_idx,
                    wal_commit_req,
                    cauchy_pass,
                    pre_hex40,
                    pim_hex40,
                    e_h_out,
                    lhs_80_out,
                    rhs_80_out,
                    commit_epoch,
                    trap_count,
                    kill_count
                );
                cyc = cyc + 1;
            end
        end

        $fclose(fd_in);
        $fclose(fd_out);
        $finish(0);
    end

endmodule
`default_nettype wire
