`timescale 1ns / 1ps

module tb_upduino_iks_rfm_ifm_top;
    logic rst_n_pin = 1'b0;
    logic l01_key_clear_n_pin = 1'b1;
    logic async_kill_n_pin = 1'b1;
    logic spi_cs_n = 1'b1;
    logic spi_sck = 1'b0;
    logic spi_mosi = 1'b0;
    wire  spi_miso;
    wire  optocoupler_open_pin;
    wire  kill_crowbar_pin;
    wire  trap_latched_pin;
    wire  spi_err_pin;
    wire  led_rgb0_g, led_rgb1_b, led_rgb2_r;

    upduino_iks_rfm_ifm_top dut (
        .rst_n_pin(rst_n_pin),
        .l01_key_clear_n_pin(l01_key_clear_n_pin),
        .async_kill_n_pin(async_kill_n_pin),
        .spi_cs_n(spi_cs_n),
        .spi_sck(spi_sck),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso),
        .optocoupler_open_pin(optocoupler_open_pin),
        .kill_crowbar_pin(kill_crowbar_pin),
        .trap_latched_pin(trap_latched_pin),
        .spi_err_pin(spi_err_pin),
        .led_rgb0_g(led_rgb0_g),
        .led_rgb1_b(led_rgb1_b),
        .led_rgb2_r(led_rgb2_r)
    );

    function automatic [15:0] crc16_ccitt48(input [47:0] data);
        reg [15:0] crc;
        reg fb;
        integer i;
        begin
            crc = 16'hFFFF;
            for (i = 47; i >= 0; i = i - 1) begin
                fb  = crc[15] ^ data[i];
                crc = {crc[14:0], 1'b0} ^ (fb ? 16'h1021 : 16'h0000);
            end
            crc16_ccitt48 = crc;
        end
    endfunction

    task automatic send_spi64(input [47:0] payload, input [15:0] crc_in, output [63:0] miso_rx);
        reg [63:0] frame;
        integer b;
        begin
            frame = {payload, crc_in};
            spi_cs_n = 1'b0;
            #200;
            for (b = 63; b >= 0; b = b - 1) begin
                spi_mosi = frame[b];
                #200;
                spi_sck = 1'b1;
                miso_rx[b] = spi_miso;
                #200;
                spi_sck = 1'b0;
            end
            #200;
            spi_cs_n = 1'b1;
            #400;
        end
    endtask

    reg [63:0] rx;
    reg [47:0] p;

    initial begin
        #200;
        rst_n_pin = 1'b1;
        #300;

        /* T1: P=0 load -> HOLD (optocoupler == 0) */
        p = {16'd1, 16'hCAFE, 8'h01, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (optocoupler_open_pin !== 1'b0 || spi_err_pin !== 1'b0) $fatal(1, "SPI T1 fail");

        /* T2: P=1 verify & commit -> OPEN (optocoupler == 1) */
        p = {16'd2, 16'hCAFE, 8'h01, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (optocoupler_open_pin !== 1'b1 || spi_err_pin !== 1'b0) $fatal(1, "SPI T2 fail");

        /* T3: Bad CRC16 -> spi_err_pin == 1, optocoupler drops to 0 */
        p = {16'd3, 16'hCAFE, 8'h01, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p) ^ 16'h0003, rx);
        if (spi_err_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) $fatal(1, "SPI T3 CRC fail");

        /* T4: Valid P=0 + P=1 re-opens, then sub-cycle async_kill_n_pin cuts < 1 clk! */
        p = {16'd4, 16'hCAFE, 8'h02, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        p = {16'd5, 16'hCAFE, 8'h02, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (optocoupler_open_pin !== 1'b1) $fatal(1, "SPI T4 pre-cut fail");

        #5;
        async_kill_n_pin = 1'b0;
        #2;
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b1) $fatal(1, "SPI T4 sub-cycle cut fail");
        #100;
        async_kill_n_pin = 1'b1;
        #100;
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b1) $fatal(1, "SPI T4 estop latch fail");

        $display("[ALL_UPDUINO_IKS_RFM_IFM_TOP_TESTS_PASS]");
        $finish(0);
    end
endmodule
