/* ============================================================================
 * CARBON 142 — tb_radial_lifo_sluice.sv
 * RTL- og Yosys gate-nettliste-testbenk via $readmemh for radial_lifo_sluice.
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_radial_lifo_sluice #(
    parameter integer NUM_VECS = 75
);
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg        [7:0]  ext_b = 8'd0, l01_b = 8'd0, op_b = 8'd0, ptag_b = 8'd0;
    reg        [31:0] l01_token = 32'd0;
    reg        [31:0] seq_tick = 32'd0;
    reg signed [63:0] theta_sample = 64'sd0;
    reg        [31:0] cand_id = 32'd0, wit_id = 32'd0;
    reg signed [63:0] c0_bound = 64'sd0, pi_tol = 64'sd0, f_min_peak = 64'sd0;

    wire       ext_kill_in  = ext_b[0];
    wire       l01_key_raw  = l01_b[0];
    wire [1:0] op_mode      = op_b[1:0];
    wire [1:0] phase_tag_in = ptag_b[1:0];

    wire       [7:0]  state_out;
    wire       [7:0]  reason_out;
    wire              actuate_5v;
    wire       [15:0] voltage_mv_out;
    wire       [7:0]  sp_out;
    wire              kill_latched_out;
    wire              trap_latched_out;
    wire       [15:0] commit_count_out;

    radial_lifo_sluice dut (
        .clk              (clk),
        .por_rst_n        (por_rst_n),
        .ext_kill_in      (ext_kill_in),
        .l01_key_raw      (l01_key_raw),
        .l01_token        (l01_token),
        .op_mode          (op_mode),
        .phase_tag_in     (phase_tag_in),
        .seq_tick         (seq_tick),
        .theta_sample     (theta_sample),
        .cand_id          (cand_id),
        .wit_id           (wit_id),
        .c0_bound         (c0_bound),
        .pi_tol           (pi_tol),
        .f_min_peak       (f_min_peak),
        .state_out        (state_out),
        .reason_out       (reason_out),
        .actuate_5v       (actuate_5v),
        .voltage_mv_out   (voltage_mv_out),
        .sp_out           (sp_out),
        .kill_latched_out (kill_latched_out),
        .trap_latched_out (trap_latched_out),
        .commit_count_out (commit_count_out)
    );

    reg [415:0] vec_mem [0:NUM_VECS-1];
    integer cyc;

    initial begin
        $readmemh("lifo_trace.hex", vec_mem);
        #1;
        por_rst_n = 1'b0;
        #10;
        por_rst_n = 1'b1;
        #5;

        for (cyc = 0; cyc < NUM_VECS; cyc = cyc + 1) begin
            {ext_b, l01_b, l01_token, op_b, ptag_b, seq_tick,
             theta_sample, cand_id, wit_id, c0_bound, pi_tol, f_min_peak} = vec_mem[cyc];
            #2;
            if ((ext_kill_in || (theta_sample == 64'sh8000_0000_0000_0000)) &&
                (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0)) begin
                $display("ERROR: LIFO immediate_fault kuttet ikke 0 mV kombinatorisk!");
                $finish(1);
            end
            if (state_out === 8'hA5 && !ext_kill_in && (theta_sample != 64'sh8000_0000_0000_0000)) begin
                theta_sample = 64'sh8000_0000_0000_0000;
                #1;
                if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
                    $display("ERROR: LIFO midt-i-syklus INT64_MIN kuttet ikke 0 mV!");
                    $finish(1);
                end
                {ext_b, l01_b, l01_token, op_b, ptag_b, seq_tick,
                 theta_sample, cand_id, wit_id, c0_bound, pi_tol, f_min_peak} = vec_mem[cyc];
                #1;
            end
            clk = 1'b1;
            #5;
            $display(
                "LCYC=%02h ST=%02h RSN=%02h ACT=%01h MV=%04h SP=%02h KL=%01h TL=%01h CNT=%04h",
                cyc[7:0], state_out, reason_out, actuate_5v, voltage_mv_out,
                sp_out, kill_latched_out, trap_latched_out, commit_count_out
            );
            clk = 1'b0;
            #3;
        end
        $finish(0);
    end
endmodule

`default_nettype wire
