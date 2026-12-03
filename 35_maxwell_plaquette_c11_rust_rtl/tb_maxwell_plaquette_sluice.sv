/* ============================================================================
 * CARBON 144 — tb_maxwell_plaquette_sluice.sv
 * RTL- og Yosys gate-nettliste-testbenk via $readmemh for maxwell_plaquette_sluice.
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_maxwell_plaquette_sluice #(
    parameter integer NUM_VECS = 28
);
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg        [7:0]  ext_b = 8'd0, l01_b = 8'd0, ev_b = 8'd0;
    reg        [31:0] l01_token = 32'd0, seq_tick = 32'd0;
    reg signed [31:0] x1 = 32'sd0, x2 = 32'sd0, y1 = 32'sd0, y2 = 32'sd0;
    reg signed [31:0] dx = 32'sd10, dy = 32'sd10;
    reg        [31:0] cand_id = 32'd0, wit_id = 32'd0;
    reg signed [31:0] dx_min = 32'sd5, dy_min = 32'sd5, f_min_active = 32'sd100;
    reg signed [63:0] tau_int = 64'sd0;
    reg        [7:0]  curl_trap_limit = 8'd2;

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
    wire       [7:0]  curl_streak_out;
    wire       [15:0] commit_count_out;

    maxwell_plaquette_sluice dut (
        .clk               (clk),
        .por_rst_n         (por_rst_n),
        .ext_kill_in       (ext_kill_in),
        .l01_key_raw       (l01_key_raw),
        .l01_token         (l01_token),
        .eval_valid        (eval_valid),
        .seq_tick          (seq_tick),
        .x1                (x1),
        .x2                (x2),
        .y1                (y1),
        .y2                (y2),
        .dx                (dx),
        .dy                (dy),
        .cand_id           (cand_id),
        .wit_id            (wit_id),
        .dx_min            (dx_min),
        .dy_min            (dy_min),
        .f_min_active      (f_min_active),
        .tau_int           (tau_int),
        .curl_trap_limit   (curl_trap_limit),
        .state_out         (state_out),
        .reason_out        (reason_out),
        .actuate_5v        (actuate_5v),
        .voltage_mv_out    (voltage_mv_out),
        .kill_latched_out  (kill_latched_out),
        .trap_latched_out  (trap_latched_out),
        .boot_verified_out (boot_verified_out),
        .curl_streak_out   (curl_streak_out),
        .commit_count_out  (commit_count_out)
    );

    // 8+8+32+8+32 + 6*32 + 2*32 + 3*32 + 64 + 8 = 512 biter eksakt (128 hex-tegn)!
    reg [511:0] vec_mem [0:NUM_VECS-1];
    integer cyc;

    initial begin
        $readmemh("maxwell_trace.hex", vec_mem);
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
            {ext_b, l01_b, l01_token, ev_b, seq_tick,
             x1, x2, y1, y2, dx, dy, cand_id, wit_id,
             dx_min, dy_min, f_min_active, tau_int, curl_trap_limit} = vec_mem[cyc];
            #2;
            if ((ext_kill_in || (x1 == 32'sh8000_0000) || (dx < dx_min)) &&
                (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0)) begin
                $display("ERROR: immediate_fault kuttet ikke 0 mV kombinatorisk!");
                $finish(1);
            end
            if (state_out === 8'hA5 && !ext_kill_in && (dx >= dx_min) && (x1 != 32'sh8000_0000)) begin
                dx = 32'sd0;
                #1;
                if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
                    $display("ERROR: Midt-i-syklus dx=0 kuttet ikke 0 mV kombinatorisk!");
                    $finish(1);
                end
                x1 = 32'sh8000_0000;
                dx = 32'sd37;
                #1;
                if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
                    $display("ERROR: Midt-i-syklus INT32_MIN kuttet ikke 0 mV kombinatorisk!");
                    $finish(1);
                end
                {ext_b, l01_b, l01_token, ev_b, seq_tick,
                 x1, x2, y1, y2, dx, dy, cand_id, wit_id,
                 dx_min, dy_min, f_min_active, tau_int, curl_trap_limit} = vec_mem[cyc];
                #1;
            end
            clk = 1'b1;
            #5;
            $display(
                "MCYC=%02h ST=%02h RSN=%02h ACT=%01h MV=%04h KL=%01h TL=%01h BV=%01h STR=%02h CNT=%04h",
                cyc[7:0], state_out, reason_out, actuate_5v, voltage_mv_out,
                kill_latched_out, trap_latched_out, boot_verified_out,
                curl_streak_out, commit_count_out
            );
            clk = 1'b0;
            #3;
        end
        $finish(0);
    end
endmodule

`default_nettype wire
