/* ============================================================================
 * CARBON 140 — tb_upduino_nlk_proth_top.sv
 * 11/11 Physical UPduino v3.1 Board-Level SPI Mode 0 CRC-16-CCITT Tests
 * (@ 24.00 MHz, sub-cycle 3 ns copper E-stop, lease expiry, SWAR word load)
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_upduino_nlk_proth_top;

    localparam [29:0] NLK_PROTH_P         = 30'd998244353;
    localparam [29:0] NLK_PROTH_W8        = 30'd372528824;
    localparam [31:0] NLK_L01_TOKEN_MAGIC = 32'h5249_534F;
    localparam [63:0] PRIMES_W2           = 64'h8028_2088_20A0_0A08;
    localparam [63:0] PRIMES_W3           = 64'h0802_8228_8008_00A2;

    reg  sim_clk_24mhz       = 1'b0;
    reg  rst_n_pin           = 1'b0;
    reg  l01_key_clear_n_pin = 1'b1;
    reg  async_kill_n_pin    = 1'b1;

    reg  spi_cs_n            = 1'b1;
    reg  spi_sck             = 1'b0;
    reg  spi_mosi            = 1'b0;
    wire spi_miso;

    wire optocoupler_open_pin;
    wire kill_crowbar_pin;
    wire trap_latched_pin;
    wire spi_err_pin;
    wire led_rgb0_g, led_rgb1_b, led_rgb2_r;

    upduino_nlk_proth_top #(
        .LEASE_CYCLES(18'd2600)
    ) dut (
        .sim_clk_24mhz        (sim_clk_24mhz),
        .rst_n_pin            (rst_n_pin),
        .l01_key_clear_n_pin  (l01_key_clear_n_pin),
        .async_kill_n_pin     (async_kill_n_pin),
        .spi_cs_n             (spi_cs_n),
        .spi_sck              (spi_sck),
        .spi_mosi             (spi_mosi),
        .spi_miso             (spi_miso),
        .optocoupler_open_pin (optocoupler_open_pin),
        .kill_crowbar_pin     (kill_crowbar_pin),
        .trap_latched_pin     (trap_latched_pin),
        .spi_err_pin          (spi_err_pin),
        .led_rgb0_g           (led_rgb0_g),
        .led_rgb1_b           (led_rgb1_b),
        .led_rgb2_r           (led_rgb2_r)
    );

    /* 24 MHz clock (~20.833 ns half-period -> 20 ns in sim) */
    always #20 sim_clk_24mhz = ~sim_clk_24mhz;

    function automatic [15:0] crc16_ccitt_240(input [239:0] payload);
        integer i;
        reg [15:0] crc;
        reg        fb;
        begin
            crc = 16'hFFFF;
            for (i = 239; i >= 0; i = i - 1) begin
                fb  = crc[15] ^ payload[i];
                crc = {crc[14:0], 1'b0} ^ (fb ? 16'h1021 : 16'h0000);
            end
            crc16_ccitt_240 = crc;
        end
    endfunction

    function automatic [239:0] pack_eval(
        input        gmode,
        input [29:0] u,
        input [29:0] v,
        input [29:0] w,
        input [29:0] cu,
        input [29:0] cv,
        input [7:0]  p_idx,
        input [9:0]  conv10,
        input [31:0] s_num,
        input [15:0] w_tag,
        input [7:0]  erased8,
        input [7:0]  e_err8,
        input [3:0]  flags4
    );
        begin
            pack_eval = {
                2'b10, 1'b0, gmode,
                u, v, w, cu, cv,
                p_idx, conv10, s_num, w_tag,
                erased8, e_err8, flags4
            };
        end
    endfunction

    function automatic [239:0] pack_load_swar(
        input        sel_b,
        input [1:0]  w_idx,
        input [63:0] word64
    );
        begin
            pack_load_swar = {2'b01, sel_b, w_idx, 171'd0, word64};
        end
    endfunction

    function automatic [239:0] pack_l01(
        input [31:0] tok,
        input [31:0] s_num,
        input        st_ok
    );
        begin
            pack_l01 = {2'b11, 32'd0, tok, 106'd0, s_num, 35'd0, st_ok};
        end
    endfunction

    reg [63:0] last_miso_word;

    task spi_xfer_256(input [239:0] payload, input corrupt_crc);
        reg [255:0] frame;
        reg [15:0]  crc;
        integer     b;
        begin
            crc   = crc16_ccitt_240(payload) ^ (corrupt_crc ? 16'h0001 : 16'h0000);
            frame = {payload, crc};
            last_miso_word = 64'd0;

            spi_cs_n = 1'b0;
            #200;
            for (b = 255; b >= 0; b = b - 1) begin
                spi_mosi = frame[b];
                #160;
                if (b >= 192) begin
                    last_miso_word = {last_miso_word[62:0], spi_miso};
                end
                spi_sck = 1'b1;
                #160;
                spi_sck = 1'b0;
            end
            #200;
            spi_cs_n = 1'b1;
            #1000;
        end
    endtask

    initial begin
        rst_n_pin = 1'b0;
        #400;
        rst_n_pin = 1'b1;
        #400;

        /* T01: Mandatory startup calibration HOLD (seq=1 -> optocoupler stays 0, blue LED active) */
        spi_xfer_256(pack_eval(1'b0, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd30, 10'd6,
                               32'd1, 16'hBEEF, 8'd0, 8'd2, 4'b0000), 1'b0);
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0 || led_rgb1_b !== 1'b0) begin
            $fatal(1, "T01 failed: expected startup calibration HOLD!");
        end
        $display("[PASS] T01 startup calibration HOLD");

        /* T02: Verified Goldbach 30 + Proth butterfly (seq=2 -> OPEN, green LED) */
        spi_xfer_256(pack_eval(1'b0, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd30, 10'd6,
                               32'd2, 16'hBEEF, 8'd3, 8'd2, 4'b0000), 1'b0);
        if (optocoupler_open_pin !== 1'b1 || kill_crowbar_pin !== 1'b0 || led_rgb0_g !== 1'b0) begin
            $fatal(1, "T02 failed: expected optocoupler OPEN!");
        end
        $display("[PASS] T02 SPI verified OPEN + green LED");

        /* T03: Monotonic 2600-cycle lease expiry returns optocoupler to 0 without KILL */
        #110000;
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0) begin
            $fatal(1, "T03 failed: lease did not expire cleanly to HOLD!");
        end
        $display("[PASS] T03 2600-cycle OPEN lease expiry + MISO parity=0x%016X", last_miso_word);

        /* T04: Load upper prime words (W2, W3) via CMD_LOAD_SWAR and verify Prime-Gap d=6 (29 sexy pairs <256) */
        spi_xfer_256(pack_load_swar(1'b0, 2'd2, PRIMES_W2), 1'b0);
        spi_xfer_256(pack_load_swar(1'b0, 2'd3, PRIMES_W3), 1'b0);
        spi_xfer_256(pack_eval(1'b1, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd6, 10'd29,
                               32'd3, 16'hBEEF, 8'd0, 8'd2, 4'b0000), 1'b0);
        if (optocoupler_open_pin !== 1'b1 || kill_crowbar_pin !== 1'b0) begin
            $fatal(1, "T04 failed: expected Prime-Gap d=6 OPEN!");
        end
        $display("[PASS] T04 CMD_LOAD_SWAR + Prime-Gap d=6 OPEN");

        /* T05: Crash window injection -> TRAP (0x5A) bulkhead quarantine */
        spi_xfer_256(pack_eval(1'b1, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd6, 10'd29,
                               32'd4, 16'hBEEF, 8'd0, 8'd2, 4'b1000), 1'b0);
        if (trap_latched_pin !== 1'b1 || optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0) begin
            $fatal(1, "T05 failed: expected TRAP quarantine!");
        end
        $display("[PASS] T05 crash_inject -> TRAP bulkhead");

        /* T06: Warm Pin-10 reset attack does NOT clear sticky TRAP */
        rst_n_pin = 1'b0; #200; rst_n_pin = 1'b1; #200;
        if (trap_latched_pin !== 1'b1) begin
            $fatal(1, "T06 failed: warm Pin-10 reset cleared TRAP!");
        end
        $display("[PASS] T06 warm Pin-10 reset preserves TRAP");

        /* T07: Bad CRC-16 SPI packet -> immediate spi_err_pin + kill_crowbar_pin */
        spi_xfer_256(pack_eval(1'b1, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd6, 10'd29,
                               32'd5, 16'hBEEF, 8'd0, 8'd2, 4'b0000), 1'b1);
        if (spi_err_pin !== 1'b1 || kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) begin
            $fatal(1, "T07 failed: corrupt CRC did not trigger KILL!");
        end
        $display("[PASS] T07 bad SPI CRC-16 -> sticky KILL");

        /* T08: L01 reset without physical Pin-25 key-switch is rejected */
        spi_xfer_256(pack_l01(NLK_L01_TOKEN_MAGIC, 32'd6, 1'b1), 1'b0);
        if (kill_crowbar_pin !== 1'b1) begin
            $fatal(1, "T08 failed: L01 reset succeeded without physical key!");
        end
        $display("[PASS] T08 L01 reset without physical key rejected");

        /* T09: Re-arm strobe via eval frame, assert physical Pin-25 key, valid L01 reset -> clears KILL & TRAP */
        spi_xfer_256(pack_eval(1'b1, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd6, 10'd29,
                               32'd6, 16'hBEEF, 8'd0, 8'd2, 4'b0000), 1'b0);
        l01_key_clear_n_pin = 1'b0;
        #200;
        spi_xfer_256(pack_l01(NLK_L01_TOKEN_MAGIC, 32'd7, 1'b1), 1'b0);
        l01_key_clear_n_pin = 1'b1;
        #200;
        if (kill_crowbar_pin !== 1'b0 || trap_latched_pin !== 1'b0 || spi_err_pin !== 1'b0) begin
            $fatal(1, "T09 failed: valid L01 reset with physical key did not clear KILL!");
        end
        $display("[PASS] T09 physical key + rising-edge L01 reset cleared KILL/TRAP");

        /* T10: Calibrate (seq=8), OPEN (seq=9), verify CMD_LOAD_SWAR quenches live OPEN before 2600-cycle lease expires! */
        spi_xfer_256(pack_eval(1'b1, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd6, 10'd29,
                               32'd8, 16'hBEEF, 8'd0, 8'd2, 4'b0000), 1'b0);
        spi_xfer_256(pack_eval(1'b1, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd6, 10'd29,
                               32'd9, 16'hBEEF, 8'd0, 8'd2, 4'b0000), 1'b0);
        if (optocoupler_open_pin !== 1'b1) $fatal(1, "T10 setup failed: not OPEN!");
        spi_xfer_256(pack_load_swar(1'b0, 2'd2, PRIMES_W2), 1'b0);
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0) begin
            $fatal(1, "T10 failed: CMD_LOAD_SWAR did not quench live OPEN lease!");
        end
        $display("[PASS] T10 CMD_LOAD_SWAR immediately quenched live OPEN lease");

        /* T11: Re-OPEN (seq=10), then 3 ns sub-cycle copper E-stop glitch on Pin 28! */
        spi_xfer_256(pack_eval(1'b1, 30'd10, 30'd20, NLK_PROTH_W8,
                               30'd462866019, 30'd535378354, 8'd6, 10'd29,
                               32'd10, 16'hBEEF, 8'd0, 8'd2, 4'b0000), 1'b0);
        if (optocoupler_open_pin !== 1'b1) $fatal(1, "T11 setup failed: not OPEN!");
        #7;
        async_kill_n_pin = 1'b0;
        #1;
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b1) begin
            $fatal(1, "T11 failed: 0-ns combinational copper clamp did not sever OPEN!");
        end
        #2;
        async_kill_n_pin = 1'b1; /* Total pulse = 3 ns (< 41.67 ns clock period!) */
        #250;
        if (kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) begin
            $fatal(1, "T11 failed: 3 ns sub-cycle glitch did not latch permanent KILL!");
        end
        $display("[PASS] T11 3 ns sub-cycle copper E-stop severed OPEN & latched KILL");

        $display("UPDUINO_NLK_PROTH_TOP 11/11 PASS");
        $finish;
    end

endmodule
`default_nettype wire
