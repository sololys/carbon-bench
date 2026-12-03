/* ============================================================================
 * CARBON 145 — tb_henry_mutual_inductance_sluice.sv
 * RTL- og Yosys gate-nettliste-testbenk via $readmemh for Henry-broen.
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_henry_mutual_inductance_sluice #(
    parameter integer NUM_VECS = 30
);
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg        [7:0]  ext_b = 8'd0, l01_b = 8'd0, ev_b = 8'd0;
    reg        [31:0] l01_token = 32'd0, seq_tick = 32'd0;
    reg signed [31:0] i1_ma = 32'sd0, i2_ma = 32'sd0;
    reg signed [31:0] di1_ma = 32'sd0, di2_ma = 32'sd0;
    reg signed [31:0] dphi11_nwb = 32'sd0, dphi21_nwb = 32'sd0, dphi12_nwb = 32'sd0;
    reg        [31:0] cand_id = 32'd0, wit_id = 32'd0;
    reg signed [31:0] i_sat_max_ma = 32'sd5000, i_bleed_max_ma = 32'sd50;
    reg signed [31:0] di_min_ma = 32'sd20, l_kill_uh = 32'sd25;
    reg signed [31:0] l_warn_uh = 32'sd80, m_min_uh = 32'sd40;
    reg signed [63:0] tau_rec = 64'sd0;
    reg        [7:0]  asym_trap_limit = 8'd2;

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

    henry_mutual_inductance_sluice dut (
        .clk               (clk),
        .por_rst_n         (por_rst_n),
        .ext_kill_in       (ext_kill_in),
        .l01_key_raw       (l01_key_raw),
        .l01_token         (l01_token),
        .eval_valid        (eval_valid),
        .seq_tick          (seq_tick),
        .i1_ma             (i1_ma),
        .i2_ma             (i2_ma),
        .di1_ma            (di1_ma),
        .di2_ma            (di2_ma),
        .dphi11_nwb        (dphi11_nwb),
        .dphi21_nwb        (dphi21_nwb),
        .dphi12_nwb        (dphi12_nwb),
        .cand_id           (cand_id),
        .wit_id            (wit_id),
        .i_sat_max_ma      (i_sat_max_ma),
        .i_bleed_max_ma    (i_bleed_max_ma),
        .di_min_ma         (di_min_ma),
        .l_kill_uh         (l_kill_uh),
        .l_warn_uh         (l_warn_uh),
        .m_min_uh          (m_min_uh),
        .tau_rec           (tau_rec),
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

    // 8+8+32+8+32 + 7*32 + 2*32 + 6*32 + 64 + 8 = 640 biter eksakt (160 hex-tegn)!
    reg [639:0] vec_mem [0:NUM_VECS-1];
    integer cyc;

    initial begin
        $readmemh("henry_trace.hex", vec_mem);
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
             i1_ma, i2_ma, di1_ma, di2_ma, dphi11_nwb, dphi21_nwb, dphi12_nwb,
             cand_id, wit_id, i_sat_max_ma, i_bleed_max_ma, di_min_ma,
             l_kill_uh, l_warn_uh, m_min_uh, tau_rec, asym_trap_limit} = vec_mem[cyc];
            #2;
            if ((ext_kill_in || (i1_ma == 32'sh8000_0000)) &&
                (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0)) begin
                $display("ERROR: immediate_fault kuttet ikke 0 mV kombinatorisk!");
                $finish(1);
            end
            if (state_out === 8'hA5 && !ext_kill_in && (i1_ma != 32'sh8000_0000)) begin
                i1_ma = 32'sd6000;
                #1;
                if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
                    $display("ERROR: Midt-i-syklus overstrom kuttet ikke 0 mV kombinatorisk!");
                    $finish(1);
                end
                i1_ma = 32'sh8000_0000;
                #1;
                if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
                    $display("ERROR: Midt-i-syklus INT32_MIN kuttet ikke 0 mV kombinatorisk!");
                    $finish(1);
                end
                {ext_b, l01_b, l01_token, ev_b, seq_tick,
                 i1_ma, i2_ma, di1_ma, di2_ma, dphi11_nwb, dphi21_nwb, dphi12_nwb,
                 cand_id, wit_id, i_sat_max_ma, i_bleed_max_ma, di_min_ma,
                 l_kill_uh, l_warn_uh, m_min_uh, tau_rec, asym_trap_limit} = vec_mem[cyc];
                #1;
            end
            clk = 1'b1;
            #5;
            $display(
                "HCYC=%02h ST=%02h RSN=%02h ACT=%01h MV=%04h KL=%01h TL=%01h BV=%01h STR=%02h CNT=%04h",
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
