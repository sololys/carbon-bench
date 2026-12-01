/* ============================================================================
 * carbon-bench // Cell 26 — tb_upduino_acc_gate_v03_top.sv
 * End-to-End 128-Bit SPI Mode 0 + Airlock + Trojan-Garden TRAP + Sub-Cycle E-Stop
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_upduino_acc_gate_v03_top;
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

    upduino_acc_gate_v03_top #(
        .LEASE_CYCLES(18'd64)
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

    function automatic [15:0] crc16_112(input [111:0] payload);
        reg [15:0] crc;
        integer k;
    begin
        crc = 16'hFFFF;
        for (k = 111; k >= 0; k = k - 1) begin
            if (crc[15] ^ payload[k])
                crc = {crc[14:0], 1'b0} ^ 16'h1021;
            else
                crc = {crc[14:0], 1'b0};
        end
        crc16_112 = crc;
    end
    endfunction

    task automatic send_spi128(input [111:0] payload, input [15:0] crc, output [63:0] rx64);
        reg [127:0] frame;
        integer b;
    begin
        frame = {payload, crc};
        rx64  = 64'd0;
        spi_cs_n = 1'b0;
        #200;
        for (b = 127; b >= 0; b = b - 1) begin
            spi_mosi = frame[b];
            #166;
            spi_sck = 1'b1;
            if (b >= 64) rx64[b - 64] = spi_miso;
            #166;
            spi_sck = 1'b0;
        end
        #200;
        spi_cs_n = 1'b1;
        repeat (26) @(posedge sim_clk_24mhz);
    end
    endtask

    reg [63:0]  rx64;
    reg [111:0] p;

    initial begin
        rst_n_pin = 1'b0;
        repeat (8) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);

        /* T1: Airlock window (n=102, n0=100, Na=5) -> HOLD (0.00 V) */
        p = {32'd102, 32'd100, 16'd4123, 12'd800, 12'd800, 8'b1101_0000};
        send_spi128(p, crc16_112(p), rx64);
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0 || trap_latched_pin !== 1'b0)
            $fatal(1, "T1 airlock HOLD failed");

        /* T2: Post-airlock (n=105) + Honest Spade + external witness -> OPEN (5.00 V) */
        p = {32'd105, 32'd100, 16'd4123, 12'd800, 12'd790, 8'b1101_0000};
        send_spi128(p, crc16_112(p), rx64);
        if (optocoupler_open_pin !== 1'b1 || led_rgb0_g !== 1'b0)
            $fatal(1, "T2 OPEN failed");

        /* T3: Lease timeout after 64 cycles of SPI silence -> revokes to 0.00 V HOLD */
        repeat (72) @(posedge sim_clk_24mhz);
        if (optocoupler_open_pin !== 1'b0)
            $fatal(1, "T3 lease expiry failed");

        /* T4: Trojan Garden (False Spade decl=900 vs meas=100) -> sticky TRAP (0x5A, Magenta LED) */
        p = {32'd106, 32'd100, 16'd4123, 12'd900, 12'd100, 8'b1101_0000};
        send_spi128(p, crc16_112(p), rx64);
        if (trap_latched_pin !== 1'b1 || optocoupler_open_pin !== 1'b0 || led_rgb1_b !== 1'b0 || led_rgb2_r !== 1'b0)
            $fatal(1, "T4 Trojan Garden TRAP failed");

        /* T5: Physical L01 key + fresh n=107 disarms TRAP -> HOLD, then n=108 re-opens! */
        l01_key_clear_n_pin = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        p = {32'd107, 32'd100, 16'd4123, 12'd800, 12'd800, 8'b0001_1000};
        send_spi128(p, crc16_112(p), rx64);
        l01_key_clear_n_pin = 1'b1;
        if (trap_latched_pin !== 1'b0 || optocoupler_open_pin !== 1'b0)
            $fatal(1, "T5 L01 TRAP clear failed");

        p = {32'd108, 32'd100, 16'd4123, 12'd800, 12'd800, 8'b1101_0000};
        send_spi128(p, crc16_112(p), rx64);
        if (optocoupler_open_pin !== 1'b1)
            $fatal(1, "T5b re-OPEN failed");

        /* T6: 8 ns sub-cycle E-stop WHILE L01 key is held low -> cuts <1 ns & latches inner KILL! */
        l01_key_clear_n_pin = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        @(negedge sim_clk_24mhz);
        #4; async_kill_n_pin = 1'b0;
        #1;
        if (optocoupler_open_pin !== 1'b0)
            $fatal(1, "T6a combinational E-stop cut failed");
        #7; async_kill_n_pin = 1'b1;
        repeat (6) @(posedge sim_clk_24mhz);
        if (kill_crowbar_pin !== 1'b1 || dut.core_kill_l !== 1'b1)
            $fatal(1, "T6b sub-cycle E-stop swallowed under held L01 key!");

        /* T7: Stale L01 replay (n=105 <= 108) blocked; fresh n=109 disarms cleanly to HOLD */
        p = {32'd105, 32'd100, 16'd4123, 12'd800, 12'd800, 8'b0001_1000};
        send_spi128(p, crc16_112(p), rx64);
        if (kill_crowbar_pin !== 1'b1)
            $fatal(1, "T7a stale L01 replay bypassed KILL!");

        p = {32'd109, 32'd100, 16'd4123, 12'd800, 12'd800, 8'b0001_1000};
        send_spi128(p, crc16_112(p), rx64);
        l01_key_clear_n_pin = 1'b1;
        if (kill_crowbar_pin !== 1'b0 || optocoupler_open_pin !== 1'b0)
            $fatal(1, "T7b fresh L01 clear failed");

        $display("[ALL_7_UPDUINO_ACC_GATE_V03_TOP_TESTS_PASS]");
        $finish;
    end
endmodule
`default_nettype wire
