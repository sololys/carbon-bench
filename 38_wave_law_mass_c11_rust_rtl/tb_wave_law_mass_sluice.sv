`default_nettype none
`timescale 1ns / 1ps

module tb_wave_law_mass_sluice;
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b0;
    reg               eval_valid = 1'b0;
    reg               ext_kill_in = 1'b0;
    reg               l01_key_raw = 1'b0;
    reg signed [31:0] m0 = 32'sd0, m1 = 32'sd0, m2 = 32'sd0, m3 = 32'sd0;
    reg signed [31:0] cut_1 = 32'sd0, cut_2 = 32'sd0, cut_3 = 32'sd0, cut_4 = 32'sd0;
    reg [1:0]         belnap_t = 2'd1, belnap_f = 2'd0;
    reg [31:0]        seq_tick = 32'd0, cand_id = 32'd10, wit_id = 32'd101;
    reg [15:0]        cut_trap_lim = 16'd2;

    wire [7:0]  state_out;
    wire [1:0]  m2_sign_out;
    wire [63:0] m2_mag_out;
    wire        actuate_5v;
    wire [15:0] voltage_mv_out;

    always #10 clk = ~clk; // 50 MHz klokke (20 ns periode)

    wave_law_mass_sluice dut (
        .clk            (clk),
        .por_rst_n      (por_rst_n),
        .eval_valid     (eval_valid),
        .ext_kill_in    (ext_kill_in),
        .l01_key_raw    (l01_key_raw),
        .m0             (m0),
        .m1             (m1),
        .m2             (m2),
        .m3             (m3),
        .cut_1          (cut_1),
        .cut_2          (cut_2),
        .cut_3          (cut_3),
        .cut_4          (cut_4),
        .belnap_t       (belnap_t),
        .belnap_f       (belnap_f),
        .seq_tick       (seq_tick),
        .cand_id        (cand_id),
        .wit_id         (wit_id),
        .cut_trap_lim   (cut_trap_lim),
        .state_out      (state_out),
        .m2_sign_out    (m2_sign_out),
        .m2_mag_out     (m2_mag_out),
        .actuate_5v     (actuate_5v),
        .voltage_mv_out (voltage_mv_out)
    );

    initial begin
        por_rst_n = 1'b1;
        #1 por_rst_n = 1'b0;
        #4 por_rst_n = 1'b1;
        // 1. Oppstarts-HOLD på første gyldige ramme
        @(negedge clk);
        eval_valid = 1'b1; m0 = 32'sd5; m1 = 32'sd6; seq_tick = 32'd1;
        @(posedge clk); #1;
        if (state_out !== 8'h3C || actuate_5v !== 1'b0) $fatal(1, "Feil i boot HOLD");

        // 2. Andre gyldige ramme -> OPEN (5000 mV)
        @(negedge clk);
        seq_tick = 32'd2;
        @(posedge clk); #1;
        if (state_out !== 8'hA5 || actuate_5v !== 1'b1 || voltage_mv_out !== 16'd5000)
            $fatal(1, "Feil i OPEN");

        // 3. Midt i klokkesyklusen (før neste posedge clk!): injiser INT32_MIN-gift ved eval_valid=0
        #2;
        eval_valid = 1'b0;
        m2 = -32'sd2147483648;
        #1; // Kun 1 ns etter feil — 16 ns før neste klokkeflanke!
        if (state_out !== 8'h00 || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0 || m2_mag_out !== 64'd0)
            $fatal(1, "Sub-syklus (<1 clk) kombinatorisk kutt sviktet!");

        $display("SUBCYCLE_COMB_CUT_PASS");
        $finish;
    end
endmodule
