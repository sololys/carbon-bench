`timescale 1ns/1ps
`default_nettype none

module tb_josephson_squid_meissner_sluice;

    reg         clk = 1'b0;
    always #5 clk = ~clk;

    reg         rst_n = 1'b0;
    reg         ext_kill_in = 1'b0;
    reg         step_en = 1'b0;
    reg  [31:0] seq_tick_in = 32'd0;
    reg  signed [31:0] temp_uk_in = 32'sd10000;
    reg  [23:0] freq_khz_in = 24'd10000000;
    reg  [25:0] shapiro_pv_in = 26'd20678338;
    reg  [9:0]  loop_ph_in = 10'd400;
    reg  [11:0] ic_na_in = 12'd1200;
    reg  signed [15:0] bias_na_in = 16'sd300;
    reg  signed [15:0] dphi_awb_ns_in = 16'sd20;
    reg  [2:0]  shapiro_n_in = 3'd1;
    reg  [7:0]  flags_in = 8'h05;

    wire [7:0]  state_out;
    wire [15:0] voltage_mv_out;
    wire        actuate_5v;
    wire        crowbar_out;
    wire [15:0] pi_comb_out;
    wire [7:0]  scar_mask_out;
    wire [7:0]  fault_code_out;
    wire [21:0] beta_prod_out;

    josephson_squid_meissner_sluice dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .ext_kill_in    (ext_kill_in),
        .step_en        (step_en),
        .seq_tick_in    (seq_tick_in),
        .temp_uk_in     (temp_uk_in),
        .freq_khz_in    (freq_khz_in),
        .shapiro_pv_in  (shapiro_pv_in),
        .loop_ph_in     (loop_ph_in),
        .ic_na_in       (ic_na_in),
        .bias_na_in     (bias_na_in),
        .dphi_awb_ns_in (dphi_awb_ns_in),
        .shapiro_n_in   (shapiro_n_in),
        .flags_in       (flags_in),
        .state_out      (state_out),
        .voltage_mv_out (voltage_mv_out),
        .actuate_5v     (actuate_5v),
        .crowbar_out    (crowbar_out),
        .pi_comb_out    (pi_comb_out),
        .scar_mask_out  (scar_mask_out),
        .fault_code_out (fault_code_out),
        .beta_prod_out  (beta_prod_out)
    );

    task pulse_step;
        begin
            @(negedge clk);
            step_en = 1'b1;
            @(posedge clk);
            #1;
            @(negedge clk);
            step_en = 1'b0;
        end
    endtask

    initial begin
        rst_n = 1'b0;
        #20;
        rst_n = 1'b1;
        #10;
        if (state_out !== 8'h3C || voltage_mv_out !== 16'd0) $fatal(1, "Boot HOLD failed");

        /* Step 1: Witnessed OPEN */
        seq_tick_in = 32'd1;
        flags_in = 8'h3D; /* ZFC | RDUMP | CLAIM | W_EXT | HPIS */
        pulse_step();
        if (state_out !== 8'hA5 || voltage_mv_out !== 16'd5000 || pi_comb_out !== 16'h0000)
            $fatal(1, "Witnessed OPEN failed: state=%h pi=%h", state_out, pi_comb_out);

        /* Combinational < 1 clk ext_kill_in cut check */
        ext_kill_in = 1'b1;
        #1;
        if (actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0 || state_out !== 8'h00)
            $fatal(1, "Combinational ext_kill_in mask failed");
        @(posedge clk);
        #1;
        ext_kill_in = 1'b0;

        /* Trip-free rising-edge L01 reset back to HOLD (0 mV) */
        seq_tick_in = 32'd2;
        flags_in = 8'h85; /* ZFC | RDUMP | L01_RESET */
        pulse_step();
        if (state_out !== 8'h3C || voltage_mv_out !== 16'd0)
            $fatal(1, "L01 reset to HOLD failed: state=%h", state_out);

        $display("[PASS] Cell 46 RTL self-checking testbench passed.");
        $finish;
    end

endmodule

`default_nettype wire
