/* ============================================================================
 * carbon-bench // Cell 28 — tb_upduino_h2_vesta_top.sv
 * 192-Bit SPI Mode 0 + Full [-60,+60] Channels + Explicit Witness/L01 + E-Stop
 * ============================================================================ */

`timescale 1ns / 1ps

module tb_upduino_h2_vesta_top;
    reg sim_clk_24mhz = 1'b0;
    always #20.833 sim_clk_24mhz = ~sim_clk_24mhz;

    reg rst_n_pin           = 1'b0;
    reg l01_key_clear_n_pin = 1'b1;
    reg async_kill_n_pin    = 1'b1;
    reg spi_cs_n            = 1'b1;
    reg spi_sck             = 1'b0;
    reg spi_mosi            = 1'b0;

    wire spi_miso;
    wire optocoupler_open_pin, kill_crowbar_pin, trap_latched_pin, spi_err_pin;
    wire led_rgb0_g, led_rgb1_b, led_rgb2_r;

    upduino_h2_vesta_top #(
        .LEASE_CYCLES(18'd30)
    ) dut (
        .sim_clk_24mhz       (sim_clk_24mhz),
        .rst_n_pin           (rst_n_pin),
        .l01_key_clear_n_pin (l01_key_clear_n_pin),
        .async_kill_n_pin    (async_kill_n_pin),
        .spi_cs_n            (spi_cs_n),
        .spi_sck             (spi_sck),
        .spi_mosi            (spi_mosi),
        .spi_miso            (spi_miso),
        .optocoupler_open_pin(optocoupler_open_pin),
        .kill_crowbar_pin    (kill_crowbar_pin),
        .trap_latched_pin    (trap_latched_pin),
        .spi_err_pin         (spi_err_pin),
        .led_rgb0_g          (led_rgb0_g),
        .led_rgb1_b          (led_rgb1_b),
        .led_rgb2_r          (led_rgb2_r)
    );

    function automatic [15:0] crc16_ccitt_176(input [175:0] data);
        integer i;
        reg [15:0] crc;
        reg fb;
        begin
            crc = 16'hFFFF;
            for (i = 175; i >= 0; i = i - 1) begin
                fb  = crc[15] ^ data[i];
                crc = {crc[14:0], 1'b0} ^ (fb ? 16'h1021 : 16'h0000);
            end
            crc16_ccitt_176 = crc;
        end
    endfunction

    task automatic send_spi192(input [175:0] payload, input corrupt_crc);
        reg [191:0] frame;
        integer b;
        begin
            frame = {payload, crc16_ccitt_176(payload) ^ (corrupt_crc ? 16'h0001 : 16'h0000)};
            repeat (4) @(posedge sim_clk_24mhz);
            spi_cs_n = 1'b0;
            repeat (4) @(posedge sim_clk_24mhz);
            for (b = 191; b >= 0; b = b - 1) begin
                spi_mosi = frame[b];
                repeat (3) @(posedge sim_clk_24mhz);
                spi_sck = 1'b1;
                repeat (3) @(posedge sim_clk_24mhz);
                spi_sck = 1'b0;
            end
            repeat (4) @(posedge sim_clk_24mhz);
            spi_cs_n = 1'b1;
            repeat (128) @(posedge sim_clk_24mhz);
        end
    endtask

    function automatic [175:0] pack_soec(
        input [31:0] n,
        input [15:0] q_th,
        input signed [7:0] c0, input signed [7:0] c1, input signed [7:0] c2,
        input signed [7:0] c3, input signed [7:0] c4, input signed [7:0] c5,
        input signed [7:0] c6, input signed [7:0] c7, input signed [7:0] c8,
        input [15:0] wit_tag,
        input [31:0] l01_tok,
        input        commit_req,
        input        ext_wit_ok,
        input        l01_stb,
        input [1:0]  env_m
    );
        begin
            pack_soec = {n, q_th, c0, c1, c2, c3, c4, c5, c6, c7, c8, wit_tag, l01_tok, commit_req, ext_wit_ok, l01_stb, env_m, 3'b000};
        end
    endfunction

    initial begin
        repeat (12) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);

        /* T1: Cold boot rests in HOLD (0.00 V) */
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0) $fatal(1, "T1 boot");

        /* T2: Nominal 9-channel SOEC + Q_thermal=780 >= 750 + explicit wit_tag=0x0909 -> OPEN (5.00 V) */
        send_spi192(pack_soec(32'd10, 16'd780, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 16'h0909, 32'd0, 1'b1, 1'b1, 1'b0, 2'b00), 1'b0);
        if (optocoupler_open_pin !== 1'b1) $fatal(1, "T2 expected OPEN");

        /* T3: Lease expires automatically to HOLD (0.00 V) */
        repeat (40) @(posedge sim_clk_24mhz);
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0) $fatal(1, "T3 lease expiry");

        /* T4: Re-open, then 8 ns sub-cycle Pin 28 copper wire cut -> <1 ns 0.00 V + 2-FF inner KILL */
        send_spi192(pack_soec(32'd20, 16'd780, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 16'h0909, 32'd0, 1'b1, 1'b1, 1'b0, 2'b00), 1'b0);
        if (optocoupler_open_pin !== 1'b1) $fatal(1, "T4 re-open");
        @(negedge sim_clk_24mhz);
        #3; async_kill_n_pin = 1'b0;
        #1;
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b1) $fatal(1, "T4 subcycle cut");
        #7; async_kill_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);
        if (kill_crowbar_pin !== 1'b1 || dut.core_kill_l !== 1'b1) $fatal(1, "T4 kill latched");

        /* T5: Physical Level 01 key + explicit 0x5249534F token + rising n = 30 -> recovers to HOLD */
        l01_key_clear_n_pin = 1'b0;
        repeat (6) @(posedge sim_clk_24mhz);
        send_spi192(pack_soec(32'd30, 16'd780, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 16'h0000, 32'h5249_534F, 1'b0, 1'b0, 1'b1, 2'b00), 1'b0);
        l01_key_clear_n_pin = 1'b1;
        if (kill_crowbar_pin !== 1'b0 || optocoupler_open_pin !== 1'b0) $fatal(1, "T5 L01 recovery");

        /* T6: Sensor decoupling with |r_EKF|=45 (>31, proving full 8-bit [-60,+60] SPI range!) -> TRAP latched */
        send_spi192(pack_soec(32'd40, 16'd780, 8'sd2, 8'sd1, 8'sd0, 8'sd0, 8'sd2, 8'sd1, 8'sd45, 8'sd0, 8'sd1, 16'h0909, 32'd0, 1'b1, 1'b1, 1'b0, 2'b00), 1'b0);
        if (trap_latched_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) $fatal(1, "T6 TRAP expected");

        /* T7: Full-range channel bound breach z5 = -65 over SPI -> escalates TRAP to sticky KILL */
        send_spi192(pack_soec(32'd50, 16'd780, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, -8'sd65, 8'sd1, 8'sd1, 8'sd1, 16'h0909, 32'd0, 1'b1, 1'b1, 1'b0, 2'b00), 1'b0);
        if (kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) $fatal(1, "T7 OOB channel KILL");

        $display("[ALL_7_UPDUINO_H2_VESTA_TOP_TESTS_PASS]");
        $finish(0);
    end
endmodule
