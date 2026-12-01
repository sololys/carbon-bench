/* ============================================================================
 * Cell 29 — tb_upduino_psg_top.sv
 * 7 Physical Board-Level Tests for UPduino v3.1 (SPI CRC16, Isometric Stall,
 * Sub-Cycle Copper E-Stop, L01 Key Hardware Gate, and Lease Expiration)
 * ============================================================================ */

`timescale 1ns / 1ps

module tb_upduino_psg_top;
    reg  sim_clk_24mhz = 1'b0;
    reg  rst_n_pin = 1'b0;
    reg  l01_key_clear_n_pin = 1'b1;
    reg  async_kill_n_pin = 1'b1;
    reg  spi_cs_n = 1'b1;
    reg  spi_sck = 1'b0;
    reg  spi_mosi = 1'b0;

    wire spi_miso;
    wire optocoupler_open_pin;
    wire kill_crowbar_pin;
    wire trap_latched_pin;
    wire spi_err_pin;
    wire led_rgb0_g, led_rgb1_b, led_rgb2_r;

    always #20.833 sim_clk_24mhz = ~sim_clk_24mhz;

    upduino_psg_top #(
        .LEASE_CYCLES(18'd60)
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

    function automatic [15:0] crc16_ccitt(input [175:0] payload);
        integer i;
        reg [15:0] crc;
        reg fb;
        begin
            crc = 16'hFFFF;
            for (i = 175; i >= 0; i = i - 1) begin
                fb  = crc[15] ^ payload[i];
                crc = {crc[14:0], 1'b0} ^ (fb ? 16'h1021 : 16'h0000);
            end
            crc16_ccitt = crc;
        end
    endfunction

    task automatic spi_send_192(input [191:0] frame);
        integer b;
        begin
            repeat (6) @(posedge sim_clk_24mhz);
            spi_cs_n = 1'b0;
            repeat (6) @(posedge sim_clk_24mhz);
            for (b = 191; b >= 0; b = b - 1) begin
                spi_mosi = frame[b];
                repeat (4) @(posedge sim_clk_24mhz);
                spi_sck = 1'b1;
                repeat (4) @(posedge sim_clk_24mhz);
                spi_sck = 1'b0;
            end
            repeat (6) @(posedge sim_clk_24mhz);
            spi_cs_n = 1'b1;
            repeat (80) @(posedge sim_clk_24mhz);
        end
    endtask

    function automatic [191:0] build_frame(
        input [31:0] n_cyc,
        input signed [15:0] q1, input signed [15:0] q2, input signed [15:0] q3,
        input [31:0] f_ser,
        input [15:0] wtag,
        input [31:0] l01_tok,
        input signed [7:0] u_g8,
        input [7:0] ctrl8
    );
        reg [175:0] pay;
        begin
            pay = {n_cyc, q1, q2, q3, f_ser, wtag, l01_tok, u_g8, ctrl8};
            build_frame = {pay, crc16_ccitt(pay)};
        end
    endfunction

    task automatic check(input cond, input [255:0] msg);
        begin
            if (!cond) begin
                $display("[FAIL] %0s", msg);
                $finish(1);
            end
        end
    endtask

    reg [191:0] bad_frame;

    initial begin
        repeat (16) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (12) @(posedge sim_clk_24mhz);

        /* 1. Authorized inside-box frame -> optocoupler_open_pin = 1 */
        spi_send_192(build_frame(32'd10, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(optocoupler_open_pin == 1'b1 && kill_crowbar_pin == 1'b0, "T1 authorized OPEN");

        /* 2. Lease expires automatically back to 0.00V without fresh witness */
        repeat (80) @(posedge sim_clk_24mhz);
        check(optocoupler_open_pin == 1'b0, "T2 lease auto-expire to HOLD");

        /* 3. Isometric stall (inside box q=(20,-10,-10), f_series=1200) -> KILL crowbar */
        spi_send_192(build_frame(32'd20, 16'sd20, -16'sd10, -16'sd10, 32'd1200, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(optocoupler_open_pin == 1'b0 && kill_crowbar_pin == 1'b1, "T3 isometric stall Golgi KILL");

        /* 4. L01 reset WITHOUT physical key pin low -> rejected */
        spi_send_192(build_frame(32'd30, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0000, 32'h4C30_3152, 8'sd20, 8'b0000_1000));
        check(kill_crowbar_pin == 1'b1, "T4 L01 rejected without physical key pin");

        /* 5. L01 reset WITH physical key pin low + rising n=40 -> clears KILL to HOLD */
        l01_key_clear_n_pin = 1'b0;
        repeat (6) @(posedge sim_clk_24mhz);
        spi_send_192(build_frame(32'd40, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0000, 32'h4C30_3152, 8'sd20, 8'b0000_1000));
        l01_key_clear_n_pin = 1'b1;
        check(kill_crowbar_pin == 1'b0 && optocoupler_open_pin == 1'b0, "T5 L01 key recovery to HOLD");

        /* 6. Hexagonal defect (40,-20,-15 => +5 != 0) -> TRAP pin latched */
        spi_send_192(build_frame(32'd50, 16'sd40, -16'sd20, -16'sd15, 32'd200, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(trap_latched_pin == 1'b1 && optocoupler_open_pin == 1'b0 && kill_crowbar_pin == 1'b0, "T6 channel TRAP latched");

        /* 7. Sub-cycle 3ns async copper E-stop pulse -> immediate kill_crowbar_pin + bad CRC lock */
        #3 async_kill_n_pin = 1'b0;
        #3 async_kill_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);
        check(kill_crowbar_pin == 1'b1 && optocoupler_open_pin == 1'b0, "T7 sub-cycle copper E-stop caught");

        bad_frame = build_frame(32'd60, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0909, 32'd0, 8'sd20, 8'b0011_0000) ^ 192'h0001;
        spi_send_192(bad_frame);
        check(spi_err_pin == 1'b1 && kill_crowbar_pin == 1'b1, "T7b bad CRC16 latched");

        $display("[ALL_7_UPDUINO_PSG_TOP_TESTS_PASS]");
        $finish(0);
    end
endmodule
