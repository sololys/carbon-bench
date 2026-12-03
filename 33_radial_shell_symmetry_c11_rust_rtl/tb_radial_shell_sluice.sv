/* ============================================================================
 * CARBON 142 — tb_radial_shell_sluice.sv
 * Felles RTL- og Yosys gate-nettliste-testbenk via $readmemh (inkl. <1 clk 0 mV).
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_radial_shell_sluice #(
    parameter integer NUM_VECS = 39
);
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg        [7:0]  ext_b = 8'd0, l01_b = 8'd0, ev_b = 8'd0;
    reg        [31:0] l01_token = 32'd0;
    reg        [31:0] seq_tick = 32'd0;
    reg signed [63:0] xi = 64'sd0;
    reg signed [63:0] f_pos_0 = 64'sd0, f_pos_1 = 64'sd0, f_pos_2 = 64'sd0;
    reg signed [63:0] f_neg_0 = 64'sd0, f_neg_1 = 64'sd0, f_neg_2 = 64'sd0;
    reg        [31:0] cand_id = 32'd0, wit_id = 32'd0;
    reg signed [63:0] xi_min = 64'sd10, xi_max = 64'sd100000;
    reg signed [63:0] pi_tol = 64'sd50, f_min_active = 64'sd500;
    reg        [7:0]  radial_shift_k = 8'd0, asym_trap_limit = 8'd2;

    wire ext_kill_in = ext_b[0];
    wire l01_key_raw = l01_b[0];
    wire eval_valid  = ev_b[0];

    wire       [7:0]  state_out;
    wire       [7:0]  reason_out;
    wire              actuate_5v;
    wire       [15:0] voltage_mv_out;
    wire              kill_latched_out;
    wire              trap_latched_out;
    wire              boot_verified_out;
    wire       [7:0]  asym_streak_out;
    wire       [15:0] commit_count_out;

    radial_shell_sluice dut (
        .clk               (clk),
        .por_rst_n         (por_rst_n),
        .ext_kill_in       (ext_kill_in),
        .l01_key_raw       (l01_key_raw),
        .l01_token         (l01_token),
        .eval_valid        (eval_valid),
        .seq_tick          (seq_tick),
        .xi                (xi),
        .f_pos_0           (f_pos_0),
        .f_pos_1           (f_pos_1),
        .f_pos_2           (f_pos_2),
        .f_neg_0           (f_neg_0),
        .f_neg_1           (f_neg_1),
        .f_neg_2           (f_neg_2),
        .cand_id           (cand_id),
        .wit_id            (wit_id),
        .xi_min            (xi_min),
        .xi_max            (xi_max),
        .pi_tol            (pi_tol),
        .f_min_active      (f_min_active),
        .radial_shift_k    (radial_shift_k),
        .asym_trap_limit   (asym_trap_limit),
        .state_out         (state_out),
        .reason_out        (reason_out),
        .actuate_5v        (actuate_5v),
        .voltage_mv_out    (voltage_mv_out),
        .kill_latched_out  (kill_latched_out),
        .trap_latched_out  (trap_latched_out),
        .boot_verified_out (boot_verified_out),
        .asym_streak_out   (asym_streak_out),
        .commit_count_out  (commit_count_out)
    );

    reg [871:0] vec_mem [0:NUM_VECS-1];
    integer cyc;

    initial begin
        $readmemh("shell_trace.hex", vec_mem);
        #1;
        por_rst_n = 1'b0;
        #10;
        if (state_out !== 8'h3C || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
            $display("ERROR: POR startet ikke i HOLD 0 mV!");
            $finish(1);
        end
        por_rst_n = 1'b1;
        #5;

        for (cyc = 0; cyc < NUM_VECS; cyc = cyc + 1) begin
            {ext_b, l01_b, l01_token, ev_b, seq_tick, xi,
             f_pos_0, f_pos_1, f_pos_2, f_neg_0, f_neg_1, f_neg_2,
             cand_id, wit_id, xi_min, xi_max, pi_tol, f_min_active,
             radial_shift_k, asym_trap_limit} = vec_mem[cyc];
            #2;
            if ((ext_kill_in || (xi == 64'sh8000_0000_0000_0000) || (xi < xi_min)) &&
                (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0)) begin
                $display("ERROR: immediate_fault kuttet ikke 0 mV kombinatorisk ved cyc=%0d!", cyc);
                $finish(1);
            end
            // Ekstra midt-i-syklus (<1 clk) kombinatorisk gift- og gulvprove mens state_out == OPEN!
            if (state_out === 8'hA5 && !ext_kill_in && (xi >= xi_min) && (xi <= xi_max) &&
                (f_pos_0 != 64'sh8000_0000_0000_0000)) begin
                f_pos_0 = 64'sh8000_0000_0000_0000;
                #1;
                if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
                    $display("ERROR: Midt-i-syklus INT64_MIN kuttet ikke 0 mV kombinatorisk!");
                    $finish(1);
                end
                {ext_b, l01_b, l01_token, ev_b, seq_tick, xi,
                 f_pos_0, f_pos_1, f_pos_2, f_neg_0, f_neg_1, f_neg_2,
                 cand_id, wit_id, xi_min, xi_max, pi_tol, f_min_active,
                 radial_shift_k, asym_trap_limit} = vec_mem[cyc];
                #1;
            end
            clk = 1'b1;
            #5;
            $display(
                "CYC=%02h ST=%02h RSN=%02h ACT=%01h MV=%04h KL=%01h TL=%01h BV=%01h STR=%02h CNT=%04h",
                cyc[7:0], state_out, reason_out, actuate_5v, voltage_mv_out,
                kill_latched_out, trap_latched_out, boot_verified_out,
                asym_streak_out, commit_count_out
            );
            clk = 1'b0;
            #3;
        end
        $finish(0);
    end
endmodule

`default_nettype wire
