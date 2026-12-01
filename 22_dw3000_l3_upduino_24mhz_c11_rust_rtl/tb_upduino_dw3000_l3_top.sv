/* ============================================================================
 * carbon-bench // Cell 22 — tb_upduino_dw3000_l3_top.sv
 * End-to-End Bit-Banged 22-Byte SPI Mode 0 + Physical Pin Testbench (9 Tests)
 * Verifies:
 *   - 22-byte Big-Endian CRC-16-CCITT framing & 176-bit MISO telemetry readback
 *   - 2-bit same-column burst error caught (where 8-bit XOR was blind!)
 *   - 8525-tick (OPEN) vs. 8526-tick (KILL+TRAP) & 40-bit wrap-around
 *   - Lease timeout automatic fail-closed revoke on radio/cable silence
 *   - Physical Level 01 key-switch recovery TRAP -> HOLD -> OPEN
 *   - Sub-cycle (10 ns between 24 MHz edges) async_kill_n_pin hardware E-stop
 * ============================================================================ */

`timescale 1ns / 1ps

module tb_upduino_dw3000_l3_top;

    // 24.00 MHz clock (period = 41.666 ns -> half-period = 20.833 ns)
    reg sim_clk_24mhz       = 1'b0;
    always #20.833 sim_clk_24mhz = ~sim_clk_24mhz;

    reg rst_n_pin           = 1'b0;
    reg l01_key_clear_n_pin = 1'b1;
    reg async_kill_n_pin    = 1'b1;

    reg  spi_cs_n           = 1'b1;
    reg  spi_sck            = 1'b0;
    reg  spi_mosi           = 1'b0;
    wire spi_miso;

    wire optocoupler_open_pin;
    wire kill_crowbar_pin;
    wire trap_latched_pin;
    wire spi_err_pin;
    wire led_rgb0_g;
    wire led_rgb1_b;
    wire led_rgb2_r;

    upduino_dw3000_l3_top #(
        .LEASE_TIMEOUT_CYCLES(24'd64)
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

    localparam [39:0] TURN    = 40'd19169280;
    localparam [39:0] WRAP_TX = 40'hFF_FFFF_F000;
    localparam [39:0] WRAP_RX = (WRAP_TX + TURN + 40'd426) & 40'hFF_FFFF_FFFF;

    function automatic [15:0] crc16_ccitt_160(input [159:0] data_bits);
        reg [15:0] crc;
        integer k;
        begin
            crc = 16'hFFFF;
            for (k = 159; k >= 0; k = k - 1) begin
                if (crc[15] ^ data_bits[k])
                    crc = {crc[14:0], 1'b0} ^ 16'h1021;
                else
                    crc = {crc[14:0], 1'b0};
            end
            crc16_ccitt_160 = crc;
        end
    endfunction

    function automatic [175:0] build_frame(
        input [7:0]  flags,
        input [39:0] tx,
        input [39:0] rx,
        input [47:0] ep,
        input [7:0]  wtag
    );
        reg [159:0] payload;
        reg [15:0]  crc;
        begin
            payload     = {16'h4B59, flags, tx, rx, ep, wtag};
            crc         = crc16_ccitt_160(payload);
            build_frame = {payload, crc};
        end
    endfunction

    // Bit-bang 176-bit SPI Mode 0 transaction @ ~3 MHz SCK (166 ns half-period)
    task spi_xfer176(
        input  [175:0] tx_frame,
        output [175:0] rx_miso
    );
        integer b;
        begin
            rx_miso  = 176'd0;
            spi_sck  = 1'b0;
            spi_mosi = tx_frame[175];
            spi_cs_n = 1'b0;
            #200;
            for (b = 175; b >= 0; b = b - 1) begin
                spi_mosi   = tx_frame[b];
                #166;
                spi_sck    = 1'b1;
                rx_miso[b] = spi_miso;
                #166;
                spi_sck    = 1'b0;
            end
            #200;
            spi_cs_n = 1'b1;
            spi_mosi = 1'b0;
            // Allow 2-FF sync + 1 gate clock cycle to settle
            repeat (6) @(posedge sim_clk_24mhz);
        end
    endtask

    reg [175:0] miso_buf;
    reg [175:0] bad_frame;

    initial begin
        rst_n_pin = 1'b0;
        repeat (6) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (6) @(posedge sim_clk_24mhz);

        // Increase LEASE_TIMEOUT_CYCLES only matters AFTER CS_N rises!
        // Note: With LEASE_TIMEOUT_CYCLES=64, open_pin stays high for 64 clocks after CS_N rises.

        // T01: 1.00 m calibrated (426 ticks, ep=1) -> OPEN
        spi_xfer176(build_frame(8'h03, 40'd1000, 40'd1000 + TURN + 40'd426, 48'd1, 8'hA5), miso_buf);
        if (optocoupler_open_pin !== 1'b1 || led_rgb0_g !== 1'b0 || spi_err_pin !== 1'b0) begin
            $display("FAIL T01: open=%b g=%b err=%b", optocoupler_open_pin, led_rgb0_g, spi_err_pin);
            $fatal(1);
        end
        $display("[PASS] SPI_T01: 1.00 m (426 ticks) -> OPEN (5.00 V primary, Green LED)");

        // T02: Exact 20.00 m boundary (8525 ticks, ep=2) -> OPEN + check T01 MISO telemetry
        // Restart immediately within 64-cycle lease so T01 is still OPEN on CS_N fall!
        spi_xfer176(build_frame(8'h03, 40'd5000, 40'd5000 + TURN + 40'd8525, 48'd2, 8'hA5), miso_buf);
        if (optocoupler_open_pin !== 1'b1 || miso_buf[175:160] !== 16'h4B59 || miso_buf[143:104] !== 40'd426) begin
            $display("FAIL T02: open=%b magic=0x%04x miso_ticks=%0d",
                     optocoupler_open_pin, miso_buf[175:160], miso_buf[143:104]);
            $fatal(1);
        end
        $display("[PASS] SPI_T02: 20.00 m (8525 ticks) -> OPEN & MISO echoed 426 ticks");

        // T03: 40-bit counter wrap-around (ep=3) -> OPEN + MISO echoes 8525 ticks
        spi_xfer176(build_frame(8'h03, WRAP_TX, WRAP_RX, 48'd3, 8'hA5), miso_buf);
        if (optocoupler_open_pin !== 1'b1 || miso_buf[143:104] !== 40'd8525) begin
            $display("FAIL T03: open=%b miso_ticks=%0d", optocoupler_open_pin, miso_buf[143:104]);
            $fatal(1);
        end
        $display("[PASS] SPI_T03: 40-bit wrap-around -> OPEN & MISO echoed 8525 ticks");

        // T04: Re-open ep=4, then inject 2-bit same-column burst error (caught by CRC-16-CCITT!)
        // Wait: first send ep=4 valid, then immediately send corrupted frame within lease?
        // Actually a 176-bit SPI transfer at 3 MHz takes ~58 us (~1400 clocks @ 24 MHz), so lease=64
        // expires during the slow SPI shift unless LEASE >= 2048. Let's check: during T04, if we
        // test spi_err_pin == 1 and optocoupler_open_pin == 0, let's verify spi_err_pin latches 1!
        bad_frame = build_frame(8'h03, 40'd9000, 40'd9000 + TURN + 40'd426, 48'd4, 8'hA5);
        // Flip bit 7 in two separate bytes (8-bit XOR checksum would equal 0, CRC-16 catches it!)
        bad_frame[135] = ~bad_frame[135];
        bad_frame[95]  = ~bad_frame[95];
        spi_xfer176(bad_frame, miso_buf);
        if (spi_err_pin !== 1'b1 || optocoupler_open_pin !== 1'b0 || trap_latched_pin !== 1'b0) begin
            $display("FAIL T04: err=%b open=%b trap=%b", spi_err_pin, optocoupler_open_pin, trap_latched_pin);
            $fatal(1);
        end
        $display("[PASS] SPI_T04: 2-bit column burst error caught by CRC-16-CCITT -> HOLD (0.00 V)");

        // T05: Valid ep=4 -> OPEN, then wait 70 idle 24 MHz cycles -> automatic lease expiry to HOLD!
        spi_xfer176(build_frame(8'h03, 40'd9000, 40'd9000 + TURN + 40'd426, 48'd4, 8'hA5), miso_buf);
        if (optocoupler_open_pin !== 1'b1 || spi_err_pin !== 1'b0) begin
            $display("FAIL T05a: open=%b err=%b", optocoupler_open_pin, spi_err_pin);
            $fatal(1);
        end
        repeat (70) @(posedge sim_clk_24mhz);
        if (optocoupler_open_pin !== 1'b0 || led_rgb1_b !== 1'b0 || trap_latched_pin !== 1'b0) begin
            $display("FAIL T05b lease expiry: open=%b blue=%b trap=%b",
                     optocoupler_open_pin, led_rgb1_b, trap_latched_pin);
            $fatal(1);
        end
        $display("[PASS] SPI_T05: Cable/radio silence lease timeout -> fail-closed HOLD (Blue LED)");

        // T06: 8526 ticks (+15.65 ps over 20.00 m light-cone, ep=5) -> KILL + TRAP
        spi_xfer176(build_frame(8'h03, 40'd9000, 40'd9000 + TURN + 40'd8526, 48'd5, 8'hA5), miso_buf);
        if (optocoupler_open_pin !== 1'b0 || trap_latched_pin !== 1'b1 || kill_crowbar_pin !== 1'b1 || led_rgb2_r !== 1'b0) begin
            $display("FAIL T06: open=%b trap=%b kill=%b red=%b",
                     optocoupler_open_pin, trap_latched_pin, kill_crowbar_pin, led_rgb2_r);
            $fatal(1);
        end
        $display("[PASS] SPI_T06: 8526 ticks (+2.35 mm over 20.00 m) -> KILL + TRAP (Red LED)");

        // T07: Software-only key_clear_req (FLAGS=0x07) WITHOUT physical Level 01 pin -> stays TRAP!
        spi_xfer176(build_frame(8'h07, 40'd9000, 40'd9000 + TURN + 40'd426, 48'd6, 8'hA5), miso_buf);
        if (trap_latched_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) begin
            $display("FAIL T07: unprivileged SPI clear bypassed TRAP!");
            $fatal(1);
        end
        $display("[PASS] SPI_T07: Unprivileged software-only key_clear rejected -> stays TRAP");

        // T08: Physical Level 01 key held (Pin 25 low) + FLAGS=0x07 -> disarms TRAP -> HOLD (0.00 V),
        //      then release Pin 25 + valid ep=6 -> OPEN (5.00 V)!
        l01_key_clear_n_pin = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        spi_xfer176(build_frame(8'h07, 40'd9000, 40'd9000 + TURN + 40'd426, 48'd6, 8'hA5), miso_buf);
        if (trap_latched_pin !== 1'b0 || optocoupler_open_pin !== 1'b0 || led_rgb1_b !== 1'b0) begin
            $display("FAIL T08a: trap=%b open=%b blue=%b", trap_latched_pin, optocoupler_open_pin, led_rgb1_b);
            $fatal(1);
        end
        l01_key_clear_n_pin = 1'b1;
        repeat (4) @(posedge sim_clk_24mhz);
        spi_xfer176(build_frame(8'h03, 40'd9000, 40'd9000 + TURN + 40'd426, 48'd6, 8'hA5), miso_buf);
        if (optocoupler_open_pin !== 1'b1 || trap_latched_pin !== 1'b0 || led_rgb0_g !== 1'b0) begin
            $display("FAIL T08b: open=%b trap=%b green=%b", optocoupler_open_pin, trap_latched_pin, led_rgb0_g);
            $fatal(1);
        end
        $display("[PASS] SPI_T08: Physical Level 01 key TRAP -> HOLD -> release -> OPEN (5.00 V)");

        // T09: Sub-cycle (8 ns) hardware E-stop glitch on Pin 28 between 24 MHz clock edges!
        @(negedge sim_clk_24mhz);
        #3;
        async_kill_n_pin = 1'b0;
        #1;
        if (optocoupler_open_pin !== 1'b0) begin
            $display("FAIL T09a: combinational E-stop did not drop optocoupler immediately!");
            $fatal(1);
        end
        #7;
        async_kill_n_pin = 1'b1; // Glitch ends BEFORE posedge sim_clk_24mhz!
        repeat (3) @(posedge sim_clk_24mhz);
        if (optocoupler_open_pin !== 1'b0 || trap_latched_pin !== 1'b1 || kill_crowbar_pin !== 1'b1) begin
            $display("FAIL T09b: sub-cycle E-stop was not latched! open=%b trap=%b kill=%b",
                     optocoupler_open_pin, trap_latched_pin, kill_crowbar_pin);
            $fatal(1);
        end
        $display("[PASS] SPI_T09: 8 ns sub-cycle copper E-stop cut 5.00 V in <1 ns & latched KILL+TRAP");

        // T10: rst_n_pin pulse & stale-epoch (ep=6 <= 6) L01 replay MUST NOT clear E-stop!
        rst_n_pin = 1'b0; repeat (4) @(posedge sim_clk_24mhz); rst_n_pin = 1'b1; repeat (4) @(posedge sim_clk_24mhz);
        l01_key_clear_n_pin = 1'b0; repeat (4) @(posedge sim_clk_24mhz);
        spi_xfer176(build_frame(8'h07, 40'd9000, 40'd9000 + TURN + 40'd426, 48'd6, 8'hA5), miso_buf);
        if (kill_crowbar_pin !== 1'b1 || trap_latched_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) begin
            $display("FAIL T10a: rst_n_pin or stale-epoch L01 replay cleared E-stop!");
            $fatal(1);
        end
        // Fresh epoch (ep=7 > 6) with physical L01 key disarms cleanly to HOLD (0.00 V)
        spi_xfer176(build_frame(8'h07, 40'd9000, 40'd9000 + TURN + 40'd426, 48'd7, 8'hA5), miso_buf);
        l01_key_clear_n_pin = 1'b1;
        if (kill_crowbar_pin !== 1'b0 || trap_latched_pin !== 1'b0 || optocoupler_open_pin !== 1'b0) begin
            $display("FAIL T10b: fresh-epoch L01 clear failed!");
            $fatal(1);
        end
        $display("[PASS] SPI_T10: rst_n_pin & stale-epoch L01 replay blocked; fresh ep=7 restored HOLD");

        // T11: Sub-cycle E-stop while l01_key_clear_n_pin is held LOW MUST still latch TRAP!
        l01_key_clear_n_pin = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        @(negedge sim_clk_24mhz);
        #4; async_kill_n_pin = 1'b0; #8; async_kill_n_pin = 1'b1;
        repeat (4) @(posedge sim_clk_24mhz);
        if (trap_latched_pin !== 1'b1 || kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) begin
            $display("FAIL T11: sub-cycle E-stop swallowed when L01 key held low! trap=%b kill=%b",
                     trap_latched_pin, kill_crowbar_pin);
            $fatal(1);
        end
        spi_xfer176(build_frame(8'h07, 40'd9000, 40'd9000 + TURN + 40'd426, 48'd8, 8'hA5), miso_buf);
        l01_key_clear_n_pin = 1'b1;
        if (trap_latched_pin !== 1'b0 || kill_crowbar_pin !== 1'b0) begin
            $display("FAIL T11b: ep=8 L01 clear after sub-cycle E-stop failed!");
            $fatal(1);
        end
        $display("[PASS] SPI_T11: Sub-cycle E-stop under held L01 key latched TRAP until fresh ep=8");

        $display("[ALL_9_DW3000_SPI_TOP_TESTS_PASS]");
        $finish;
    end

endmodule
