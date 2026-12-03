`default_nettype none
`timescale 1ns / 1ps

module tb_omega_rm13_hexad_arbiter;
    reg        clk = 1'b0;
    reg        por_rst_n = 1'b1;
    reg        eval_valid = 1'b0;
    reg        ext_kill_in = 1'b0;
    reg        l01_key_raw = 1'b0;
    reg        wit_valid = 1'b1;
    reg [7:0]  ch0 = 8'hA5, ch1 = 8'hA5, ch2 = 8'hA5, ch3 = 8'hA5, ch4 = 8'hA5, ch5 = 8'hA5;
    reg [31:0] seq_tick = 32'd0;

    wire [7:0]  state_out;
    wire [7:0]  fault_mask_out;
    wire        actuate_5v;
    wire [15:0] voltage_mv_out;

    always #10 clk = ~clk;

    omega_rm13_hexad_arbiter dut (
        .clk            (clk),
        .por_rst_n      (por_rst_n),
        .eval_valid     (eval_valid),
        .ext_kill_in    (ext_kill_in),
        .l01_key_raw    (l01_key_raw),
        .wit_valid      (wit_valid),
        .ch_142_state   (ch0),
        .ch_143_state   (ch1),
        .ch_144_state   (ch2),
        .ch_145_state   (ch3),
        .ch_146_state   (ch4),
        .ch_147_state   (ch5),
        .seq_tick       (seq_tick),
        .state_out      (state_out),
        .fault_mask_out (fault_mask_out),
        .actuate_5v     (actuate_5v),
        .voltage_mv_out (voltage_mv_out)
    );

    initial begin
        #1 por_rst_n = 1'b0;
        #4 por_rst_n = 1'b1;

        // 1. Oppstarts-HOLD
        @(negedge clk);
        eval_valid = 1'b1; seq_tick = 32'd1;
        @(posedge clk); #1;
        if (state_out !== 8'h3C || actuate_5v !== 1'b0) $fatal(1, "Feil i oppstarts-HOLD");

        // 2. Enstemmig 6x 0xA5 -> OPEN (5000 mV)
        @(negedge clk);
        seq_tick = 32'd2;
        @(posedge clk); #1;
        if (state_out !== 8'hA5 || actuate_5v !== 1'b1 || voltage_mv_out !== 16'd5000)
            $fatal(1, "Feil i OPEN");

        // 3. Sub-syklus (<1 clk) enkeltbit-SEU flipp 0xA5 -> 0xA4 på ch2 ved eval_valid=0!
        #2;
        eval_valid = 1'b0;
        ch2 = 8'hA4;
        #1;
        if (state_out !== 8'h00 || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0 || fault_mask_out !== 8'h44)
            $fatal(1, "Sub-syklus RM(1,3) enkeltbit-flipp ble ikke kuttet til KILL!");

        // Latch KILL på klokkeflanke, fjern deretter 0xA4 og sett ch3 = TRAP (0x5A):
        // KILL_LATCHED MÅ fortsatt overstyre any_ch_trap (KILL > TRAP)!
        @(posedge clk); #1;
        ch2 = 8'hA5;
        ch3 = 8'h5A;
        #1;
        if (state_out !== 8'h00 || actuate_5v !== 1'b0)
            $fatal(1, "Brudd pa KILL > TRAP nar kill_latched er satt!");

        $display("SUBCYCLE_RM13_CUT_PASS");
        $finish;
    end
endmodule
