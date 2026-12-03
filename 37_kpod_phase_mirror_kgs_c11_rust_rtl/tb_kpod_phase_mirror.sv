/* ============================================================================
 * CARBON 146 — tb_kpod_phase_mirror.sv
 * RTL- og Yosys gate-nettliste-testbenk via $readmemh (0 SB_MAC16 DSP).
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_kpod_phase_mirror #(
    parameter integer NUM_VECS = 28
);
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg        [7:0]  ext_b = 8'd0, l01_b = 8'd0, ev_b = 8'd0, hpis_b = 8'd0, wsync_b = 8'd0;
    reg        [31:0] l01_token = 32'd0, seq_tick = 32'd0, capsule_anchor = 32'h783D_988B;
    reg signed [31:0] o2_ppb = 32'sd100, h2o_ppb = 32'sd100;
    reg signed [31:0] delta_um_s = 32'sd450, deq_um_s = 32'sd2100;
    reg        [31:0] cand_id = 32'd0, wit_id = 32'd0;
    reg        [7:0]  mb_trap_limit = 8'd2;

    wire ext_kill_in = ext_b[0];
    wire l01_key_raw = l01_b[0];
    wire eval_valid  = ev_b[0];
    wire hpis_ok     = hpis_b[0];
    wire wal_synced  = wsync_b[0];

    wire        [7:0]  state_out;
    wire        [7:0]  reason_out;
    wire        [7:0]  kgs_dir_out;
    wire               actuate_5v;
    wire        [15:0] voltage_mv_out;
    wire signed [31:0] p_delta_out;
    wire signed [63:0] r_delta_out;
    wire signed [31:0] p_deq_out;
    wire signed [63:0] r_deq_out;
    wire               kill_latched_out;
    wire               trap_latched_out;
    wire               boot_verified_out;
    wire        [7:0]  mb_streak_out;
    wire        [15:0] commit_count_out;

    kpod_phase_mirror dut (
        .clk               (clk),
        .por_rst_n         (por_rst_n),
        .ext_kill_in       (ext_kill_in),
        .l01_key_raw       (l01_key_raw),
        .l01_token         (l01_token),
        .eval_valid        (eval_valid),
        .seq_tick          (seq_tick),
        .capsule_anchor    (capsule_anchor),
        .o2_ppb            (o2_ppb),
        .h2o_ppb           (h2o_ppb),
        .delta_um_s        (delta_um_s),
        .deq_um_s          (deq_um_s),
        .hpis_ok           (hpis_ok),
        .wal_synced        (wal_synced),
        .cand_id           (cand_id),
        .wit_id            (wit_id),
        .mb_trap_limit     (mb_trap_limit),
        .state_out         (state_out),
        .reason_out        (reason_out),
        .kgs_dir_out       (kgs_dir_out),
        .actuate_5v        (actuate_5v),
        .voltage_mv_out    (voltage_mv_out),
        .p_delta_out       (p_delta_out),
        .r_delta_out       (r_delta_out),
        .p_deq_out         (p_deq_out),
        .r_deq_out         (r_deq_out),
        .kill_latched_out  (kill_latched_out),
        .trap_latched_out  (trap_latched_out),
        .boot_verified_out (boot_verified_out),
        .mb_streak_out     (mb_streak_out),
        .commit_count_out  (commit_count_out)
    );

    // 8+8+32+8+32+32 + 4*32 + 8+8 + 2*32 + 8 = 336 biter eksakt (84 hex-tegn)!
    reg [335:0] vec_mem [0:NUM_VECS-1];
    integer cyc;

    initial begin
        $readmemh("kpod_trace.hex", vec_mem);
        #1;
        por_rst_n = 1'b0;
        #10;
        if (state_out !== 8'h3C || actuate_5v !== 1'b0 || kgs_dir_out !== 8'h00) begin
            $display("ERROR: POR startet ikke i HOLD 0 mV / KGS_NONE!");
            $finish(1);
        end
        por_rst_n = 1'b1;
        #5;

        for (cyc = 0; cyc < NUM_VECS; cyc = cyc + 1) begin
            {ext_b, l01_b, l01_token, ev_b, seq_tick, capsule_anchor,
             o2_ppb, h2o_ppb, delta_um_s, deq_um_s,
             hpis_b, wsync_b, cand_id, wit_id, mb_trap_limit} = vec_mem[cyc];
            #2;
            if ((ext_kill_in || (o2_ppb == 32'sh8000_0000) || (o2_ppb > 32'sd1000) ||
                 (capsule_anchor != 32'h783D_988B)) &&
                (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0 || kgs_dir_out !== 8'h00)) begin
                $display("ERROR: immediate_fault tomte ikke 0 mV og KGS_NONE kombinatorisk!");
                $finish(1);
            end
            // Midt-i-syklus (<1 clk) kombinatorisk kutt av BADE 5000 mV OG KGS_1..4 mutasjonsbuss!
            if ((state_out === 8'hA5 || kgs_dir_out !== 8'h00) && !ext_kill_in &&
                (o2_ppb >= 32'sd0) && (o2_ppb <= 32'sd1000) && (capsule_anchor == 32'h783D_988B) &&
                (delta_um_s != 32'sh8000_0000)) begin
                o2_ppb = 32'sd1500;
                #1;
                if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0 || kgs_dir_out !== 8'h00) begin
                    $display("ERROR: Midt-i-syklus O2-feil tomte ikke 0 mV og KGS_NONE!");
                    $finish(1);
                end
                o2_ppb = 32'sh8000_0000;
                #1;
                if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0 || kgs_dir_out !== 8'h00) begin
                    $display("ERROR: Midt-i-syklus INT32_MIN tomte ikke 0 mV og KGS_NONE!");
                    $finish(1);
                end
                {ext_b, l01_b, l01_token, ev_b, seq_tick, capsule_anchor,
                 o2_ppb, h2o_ppb, delta_um_s, deq_um_s,
                 hpis_b, wsync_b, cand_id, wit_id, mb_trap_limit} = vec_mem[cyc];
                #1;
            end
            clk = 1'b1;
            #5;
            $display(
                "KCYC=%02h ST=%02h RSN=%02h KGS=%02h ACT=%01h MV=%04h PD=%08h RD=%016h PQ=%08h RQ=%016h KL=%01h TL=%01h CNT=%04h",
                cyc[7:0], state_out, reason_out, kgs_dir_out, actuate_5v, voltage_mv_out,
                p_delta_out, r_delta_out, p_deq_out, r_deq_out,
                kill_latched_out, trap_latched_out, commit_count_out
            );
            clk = 1'b0;
            #3;
        end
        $finish(0);
    end
endmodule

`default_nettype wire
