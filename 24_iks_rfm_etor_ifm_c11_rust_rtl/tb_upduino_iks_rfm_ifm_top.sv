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

    /* Short 64-cycle lease in TB to prove automatic 0.00 V drop on SPI freeze */
    upduino_iks_rfm_ifm_top #(
        .LEASE_CYCLES(18'd64)
    ) dut (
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
            #250;
        end
    endtask

    reg [63:0] rx;
    reg [47:0] p;

    initial begin
        #500;
        rst_n_pin = 1'b1;
        #400;

        /* T1: P=0 load -> HOLD (optocoupler == 0) */
        p = {16'd1, 16'hCAFE, 8'h01, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (optocoupler_open_pin !== 1'b0 || spi_err_pin !== 1'b0) $fatal(1, "SPI T1 fail");

        /* T2: P=1 verify & commit -> OPEN within lease window (optocoupler == 1) */
        p = {16'd2, 16'hCAFE, 8'h01, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (optocoupler_open_pin !== 1'b1 || spi_err_pin !== 1'b0) $fatal(1, "SPI T2 fail");

        /* T2b: SPI host freezes -> lease expires after 64 cycles -> optocoupler drops to 0.00 V! */
        #4000;
        if (optocoupler_open_pin !== 1'b0) $fatal(1, "SPI T2b lease timeout fail");

        /* T3: Bad CRC16 -> spi_err_pin == 1 AND inner core killed (requires L01 recovery!) */
        p = {16'd3, 16'hCAFE, 8'h01, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p) ^ 16'h0003, rx);
        if (spi_err_pin !== 1'b1 || kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0)
            $fatal(1, "SPI T3 CRC fail");

        /* T3a: Unprivileged valid-CRC frame MUST NOT clear spi_err_pin (frame_err stays sticky)! */
        p = {16'd3, 16'hCAFE, 8'h00, 8'b0000_0000};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (spi_err_pin !== 1'b1 || kill_crowbar_pin !== 1'b1)
            $fatal(1, "SPI T3a unauthenticated frame cleared spi_err_pin!");

        /* T3b: L01 recovery with fresh tick=3 clears CRC kill & spi_err_pin to HOLD */
        l01_key_clear_n_pin = 1'b0;
        p = {16'd3, 16'hCAFE, 8'h00, 8'b0001_0000};
        send_spi64(p, crc16_ccitt48(p), rx);
        l01_key_clear_n_pin = 1'b1;
        if (kill_crowbar_pin !== 1'b0 || spi_err_pin !== 1'b0 || optocoupler_open_pin !== 1'b0) $fatal(1, "SPI T3b L01 fail");

        /* T4: Valid P=0 + P=1 re-opens (burning IFM 0x0003), then sub-cycle async_kill_n_pin cuts < 1 clk! */
        p = {16'd4, 16'hCAFE, 8'h02, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        p = {16'd5, 16'hCAFE, 8'h02, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (optocoupler_open_pin !== 1'b1) $fatal(1, "SPI T4 pre-cut fail");

        #5;
        async_kill_n_pin = 1'b0;
        #2;
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b1 || led_rgb2_r !== 1'b0)
            $fatal(1, "SPI T4 sub-cycle cut fail");

        /* T4b: While async_kill_n_pin == 0, SPI commands MUST NOT burn new IFM bit 0x0080 or report 0xA5 on MISO! */
        p = {16'd6, 16'hCAFE, 8'h80, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        p = {16'd7, 16'hCAFE, 8'h80, 8'b1000_0010};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (rx[63:56] !== 8'h00 || rx[47:32] !== 16'h0003)
            $fatal(1, "SPI T4b split-brain burned IFM or leaked OPEN during active E-stop!");

        #100;
        async_kill_n_pin = 1'b1;
        #100;

        /* T5: General rst_n_pin pulse & stale-tick (tick=2 <= 5) L01 replay CANNOT clear estop_latched! */
        rst_n_pin = 1'b0;
        #200;
        rst_n_pin = 1'b1;
        #400;
        l01_key_clear_n_pin = 1'b0;
        p = {16'd2, 16'hCAFE, 8'h00, 8'b0001_0000};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0)
            $fatal(1, "SPI T5 rst_n_pin or L01 replay bypassed estop_latched!");

        /* T6: Authenticated physical L01 key switch + fresh tick=8 clears estop_latched, IFM 0x0003 intact */
        p = {16'd8, 16'hCAFE, 8'h00, 8'b0001_0000};
        send_spi64(p, crc16_ccitt48(p), rx);
        l01_key_clear_n_pin = 1'b1;
        if (kill_crowbar_pin !== 1'b0) $fatal(1, "SPI T6 L01 key clear fail");

        /* Read back MISO telemetry on next CS fall to verify IFM scar 0x0003 survived rst_n_pin! */
        p = {16'd9, 16'hCAFE, 8'h00, 8'b0000_0000};
        send_spi64(p, crc16_ccitt48(p), rx);
        if (rx[47:32] !== 16'h0003) $fatal(1, "SPI T6 IFM scar erased or corrupted!");

        $display("[ALL_UPDUINO_IKS_RFM_IFM_TOP_TESTS_PASS]");
        $finish(0);
    end
endmodule
