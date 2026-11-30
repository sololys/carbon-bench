/* ============================================================================
 * carbon-bench // Cell 22 — tb_dw3000_l3_gate.sv
 * Cycle-Exact 18-Vector Testbench (D01..D18) for RTL & Yosys Gate-Level Synth
 * Produces line-for-line identical stdout to C11 & Rust (`diff -u == 0`).
 * ============================================================================ */

`timescale 1ns / 1ps

module tb_dw3000_l3_gate;

    reg         clk_24mhz        = 1'b0;
    reg         rst_n            = 1'b0;
    reg         measurement_valid= 1'b0;
    reg         spi_frame_err    = 1'b0;
    reg         async_kill_n     = 1'b1;
    reg         l01_hw_key_clear = 1'b0;
    reg         key_clear_req    = 1'b0;
    reg  [39:0] t_tx_ticks       = 40'd0;
    reg  [39:0] t_rx_ticks       = 40'd0;
    reg         sts_auth_ok      = 1'b0;
    reg         phase_b_sig_ok   = 1'b0;
    reg  [47:0] epoch_in         = 48'd0;
    reg  [7:0]  w_ext_tag        = 8'd0;

    wire        open_out;
    wire        kill_active_out;
    wire        trap_latched_out;
    wire [7:0]  verdict_out;
    wire [39:0] net_flight_ticks_out;
    wire [47:0] last_epoch_out;
    wire [31:0] valid_frame_cnt_out;

    always #20 clk_24mhz = ~clk_24mhz;

    dw3000_l3_gate `ifndef POST_SYNTH #(
        .LEASE_TIMEOUT_CYCLES(24'd2)
    ) `endif dut (
        .clk_24mhz            (clk_24mhz),
        .rst_n                (rst_n),
        .measurement_valid    (measurement_valid),
        .spi_frame_err        (spi_frame_err),
        .async_kill_n         (async_kill_n),
        .l01_hw_key_clear     (l01_hw_key_clear),
        .key_clear_req        (key_clear_req),
        .t_tx_ticks           (t_tx_ticks),
        .t_rx_ticks           (t_rx_ticks),
        .sts_auth_ok          (sts_auth_ok),
        .phase_b_sig_ok       (phase_b_sig_ok),
        .epoch_in             (epoch_in),
        .w_ext_tag            (w_ext_tag),
        .open_out             (open_out),
        .kill_active_out      (kill_active_out),
        .trap_latched_out     (trap_latched_out),
        .verdict_out          (verdict_out),
        .net_flight_ticks_out (net_flight_ticks_out),
        .last_epoch_out       (last_epoch_out),
        .valid_frame_cnt_out  (valid_frame_cnt_out)
    );

    localparam [39:0] TURN    = 40'd19169280;
    localparam [39:0] WRAP_TX = 40'hFF_FFFF_F000;
    localparam [39:0] WRAP_RX = (WRAP_TX + TURN + 40'd426) & 40'hFF_FFFF_FFFF;

    reg [31:0] xor_acc = 32'd0;

    task run_vec(
        input [23:0] name_str,
        input        mv,
        input        ferr,
        input        ak_n,
        input        hw_clr,
        input        req_clr,
        input [39:0] tx,
        input [39:0] rx,
        input        sts,
        input        sig,
        input [47:0] ep,
        input [7:0]  wtag,
        input [7:0]  exp_v,
        input [2:0]  exp_m,
        input [39:0] exp_t,
        input [47:0] exp_ep,
        input [31:0] exp_c
    );
        reg [2:0]  got_m;
        reg [31:0] diff;
        begin
            @(negedge clk_24mhz);
            measurement_valid = mv;
            spi_frame_err     = ferr;
            async_kill_n      = ak_n;
            l01_hw_key_clear  = hw_clr;
            key_clear_req     = req_clr;
            t_tx_ticks        = tx;
            t_rx_ticks        = rx;
            sts_auth_ok       = sts;
            phase_b_sig_ok    = sig;
            epoch_in          = ep;
            w_ext_tag         = wtag;

            @(posedge clk_24mhz);
            #2;
            got_m = {trap_latched_out, kill_active_out, open_out};
            diff  = {24'd0, verdict_out ^ exp_v} | ({29'd0, got_m ^ exp_m} << 8);
            if (net_flight_ticks_out !== exp_t)  diff = diff | (32'd1 << 16);
            if (last_epoch_out       !== exp_ep) diff = diff | (32'd1 << 17);
            if (valid_frame_cnt_out  !== exp_c)  diff = diff | (32'd1 << 18);
            xor_acc = xor_acc | diff;

            $display("%s verdict=0x%02X mask=0x%0X ticks=%0d ep=%0d cnt=%0d xor=0x%0X",
                     name_str, verdict_out, got_m, net_flight_ticks_out,
                     last_epoch_out, valid_frame_cnt_out, diff);
        end
    endtask

    initial begin
        rst_n = 1'b0;
        repeat (3) @(posedge clk_24mhz);
        @(negedge clk_24mhz);
        rst_n = 1'b1;

        run_vec("D01", 1, 0, 1, 0, 0, 40'd1000, 40'd1000 + TURN + 40'd426,  1, 1, 48'd1, 8'hA5, 8'hA5, 3'h1, 40'd426,  48'd1, 32'd1);
        run_vec("D02", 1, 0, 1, 0, 0, 40'd5000, 40'd5000 + TURN + 40'd8525, 1, 1, 48'd2, 8'hA5, 8'hA5, 3'h1, 40'd8525, 48'd2, 32'd2);
        run_vec("D03", 1, 0, 1, 0, 0, WRAP_TX,  WRAP_RX,                    1, 1, 48'd3, 8'hA5, 8'hA5, 3'h1, 40'd426,  48'd3, 32'd3);
        run_vec("D04", 1, 0, 1, 0, 0, 40'd9000, 40'd9000 + TURN + 40'd426,  1, 1, 48'd3, 8'hA5, 8'h3C, 3'h0, 40'd426,  48'd3, 32'd4);
        run_vec("D05", 1, 0, 1, 0, 0, 40'd9000, 40'd9000 + TURN + 40'd426,  1, 1, 48'd4, 8'h00, 8'h3C, 3'h0, 40'd426,  48'd3, 32'd5);
        run_vec("D06", 1, 0, 1, 0, 0, 40'd9000, 40'd9000 + TURN + 40'd426,  1, 1, 48'd4, 8'hA5, 8'hA5, 3'h1, 40'd426,  48'd4, 32'd6);
        run_vec("D07", 0, 1, 1, 0, 0, 40'd0,    40'd0,                      0, 0, 48'd0, 8'h00, 8'h3C, 3'h0, 40'd426,  48'd4, 32'd6);
        run_vec("D08", 1, 0, 1, 0, 0, 40'd9000, 40'd9000 + TURN + 40'd426,  1, 1, 48'd5, 8'hA5, 8'hA5, 3'h1, 40'd426,  48'd5, 32'd7);
        run_vec("D09", 0, 0, 1, 0, 0, 40'd0,    40'd0,                      0, 0, 48'd0, 8'h00, 8'hA5, 3'h1, 40'd426,  48'd5, 32'd7);
        run_vec("D10", 0, 0, 1, 0, 0, 40'd0,    40'd0,                      0, 0, 48'd0, 8'h00, 8'h3C, 3'h0, 40'd426,  48'd5, 32'd7);
        run_vec("D11", 1, 0, 1, 0, 0, 40'd9000, 40'd9000 + TURN + 40'd8526, 1, 1, 48'd6, 8'hA5, 8'h00, 3'h6, 40'd8526, 48'd5, 32'd8);
        run_vec("D12", 1, 0, 1, 0, 1, 40'd9000, 40'd9000 + TURN + 40'd426,  1, 1, 48'd7, 8'hA5, 8'h5A, 3'h6, 40'd426,  48'd5, 32'd9);
        run_vec("D13", 1, 0, 1, 1, 1, 40'd9000, 40'd9000 + TURN + 40'd426,  1, 1, 48'd7, 8'hA5, 8'h3C, 3'h0, 40'd426,  48'd5, 32'd10);
        run_vec("D14", 1, 0, 1, 0, 0, 40'd9000, 40'd9000 + TURN + 40'd426,  1, 1, 48'd7, 8'hA5, 8'hA5, 3'h1, 40'd426,  48'd7, 32'd11);
        run_vec("D15", 1, 0, 1, 0, 0, 40'd9000, 40'd9000 + TURN + 40'd0,    1, 1, 48'd8, 8'hA5, 8'h00, 3'h6, 40'd0,    48'd7, 32'd12);
        run_vec("D16", 1, 0, 1, 1, 1, 40'd9000, 40'd9000 + TURN + 40'd426,  1, 1, 48'd8, 8'hA5, 8'h3C, 3'h0, 40'd426,  48'd7, 32'd13);
        run_vec("D17", 1, 0, 1, 0, 0, 40'd9000, 40'd9000 + TURN - 40'd1,    1, 1, 48'd8, 8'hA5, 8'h00, 3'h6, 40'd0,    48'd7, 32'd14);
        run_vec("D18", 0, 0, 0, 1, 1, 40'd0,    40'd0,                      0, 0, 48'd0, 8'h00, 8'h00, 3'h6, 40'd0,    48'd7, 32'd14);

        if (xor_acc !== 32'd0) begin
            $display("FAIL: RTL xor_acc = 0x%0X", xor_acc);
            $fatal(1);
        end
        $finish;
    end

endmodule
