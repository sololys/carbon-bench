/* ============================================================================
 * carbon-bench // Cell 23 — tb_upduino_rawpacket_top.sv
 * End-to-End 4,096-Bit SPI Mode 0 Streaming + Sub-Cycle Async Copper E-Stop TB
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_upduino_rawpacket_top;

    reg  clk_24m_in        = 1'b0;
    reg  spi_sck           = 1'b0;
    reg  spi_mosi          = 1'b0;
    reg  spi_cs_n          = 1'b1;
    wire spi_miso;
    reg  l01_key_switch_in = 1'b0;
    reg  async_kill_n      = 1'b1;
    wire gate_actuate_pin;
    wire led_r, led_g, led_b;

    always #20.833 clk_24m_in = ~clk_24m_in; /* ~24.00 MHz */

    upduino_rawpacket_top dut (
        .clk_24m_in       (clk_24m_in),
        .spi_sck          (spi_sck),
        .spi_mosi         (spi_mosi),
        .spi_cs_n         (spi_cs_n),
        .spi_miso         (spi_miso),
        .l01_key_switch_in(l01_key_switch_in),
        .async_kill_n     (async_kill_n),
        .gate_actuate_pin (gate_actuate_pin),
        .led_r            (led_r),
        .led_g            (led_g),
        .led_b            (led_b)
    );

    reg [7:0]  pkt_bytes [0:511];
    reg [31:0] miso_rx;
    integer i, b;

    task automatic spi_send_byte(input [7:0] tx, output [7:0] rx);
        integer k;
        begin
            for (k = 7; k >= 0; k = k - 1) begin
                spi_mosi = tx[k];
                #200;
                spi_sck = 1'b1;
                rx[k]   = spi_miso;
                #200;
                spi_sck = 1'b0;
            end
        end
    endtask

    reg [7:0] dummy_rx;

    initial begin
        $readmemh("build_spi_genesis_open_bytes.hex", pkt_bytes);

        /* Wait for POR */
        repeat (30) @(posedge clk_24m_in);
        if (gate_actuate_pin !== 1'b0) begin
            $display("FAIL: gate_actuate_pin not 0 at boot");
            $finish(1);
        end

        /* 1. Stream 512-byte Genesis OPEN RawPacket over SPI Mode 0 */
        spi_cs_n = 1'b0;
        #200;
        for (i = 0; i < 512; i = i + 1) begin
            spi_send_byte(pkt_bytes[i], dummy_rx);
        end
        #200;
        spi_cs_n = 1'b1;

        /* Wait ~1,300 clocks for SHA-256 + BRAM forensic scan */
        repeat (1500) @(posedge clk_24m_in);
        if (gate_actuate_pin !== 1'b1) begin
            $display("FAIL: expected gate_actuate_pin == 1 after valid 512B OPEN RawPacket");
            $finish(1);
        end

        /* 2. Read back 32-bit MISO status header {8'hA5, verdict=8'hA5, faults=16'h0000} */
        spi_cs_n = 1'b0;
        #200;
        for (b = 3; b >= 0; b = b - 1) begin
            spi_send_byte(8'h00, dummy_rx);
            miso_rx[8*b +: 8] = dummy_rx;
        end
        #200;
        spi_cs_n = 1'b1;
        if (miso_rx !== 32'ha5a5_0000) begin
            $display("FAIL: unexpected MISO telemetry 0x%08x (expected 0xa5a50000)", miso_rx);
            $finish(1);
        end

        /* 3. Sub-cycle async_kill_n copper cut BETWEEN clock edges! */
        @(negedge clk_24m_in);
        #3;
        async_kill_n = 1'b0;
        #1;
        if (gate_actuate_pin !== 1'b0) begin
            $display("FAIL: async_kill_n did not cut gate_actuate_pin sub-cycle!");
            $finish(1);
        end

        /* Release async_kill_n: estop_latched must hold Pin 27 at 0.00 V AND inner MISO verdict must be 0x00 (KILL)! */
        repeat (6) @(posedge clk_24m_in);
        async_kill_n = 1'b1;
        l01_key_switch_in = 1'b1; /* Pin alone WITHOUT fresh monotonic 512B packet must NOT clear estop_latched! */
        repeat (6) @(posedge clk_24m_in);
        l01_key_switch_in = 1'b0;
        spi_cs_n = 1'b0; #200;
        for (b = 3; b >= 0; b = b - 1) begin
            spi_send_byte(8'h00, dummy_rx);
            miso_rx[8*b +: 8] = dummy_rx;
        end
        #200; spi_cs_n = 1'b1;
        if (gate_actuate_pin !== 1'b0 || miso_rx[23:16] !== 8'h00 || dut.core_verdict !== 8'h00 || led_r !== 1'b0) begin
            $display("FAIL: split-brain or unverified L01 clear! pin=%b miso=0x%08x core=0x%02x",
                     gate_actuate_pin, miso_rx, dut.core_verdict);
            $finish(1);
        end

        $display("[ALL_SPI_512B_RAWPACKET_TOP_TESTS_PASS] miso=0x%08x", miso_rx);
        $finish;
    end

endmodule

`default_nettype wire
