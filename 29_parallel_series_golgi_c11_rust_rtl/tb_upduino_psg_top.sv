/* ============================================================================
 * Cell 29 — tb_upduino_psg_top.sv
 * 10 Physical Board-Level Tests for UPduino v3.1:
 *   T1:  4-frame mandatory cognitive airlock dwell (25*4 = 100 -> OPEN)
 *   T2:  Immediate cycle-1 0 mV drop on isometric stall right after OPEN
 *   T3:  Warm rst_n_pin (Pin 10) attack preserves kill_latched & last_n
 *   T4:  L01 reset rejected without physical l01_key_clear_n_pin (Pin 25)
 *   T5:  L01 reset with physical key + rising n recovers to HOLD
 *   T6:  Cycle lease auto-expires OPEN back to 0.00 V HOLD
 *   T7:  Hexagonal defect -> TRAP, and warm rst_n_pin preserves trap_latched
 *   T8:  Mid-core_busy SPI CRC/frame collision aborts S_MUL to 1-cycle KILL
 *   T9:  Authenticated L01 clears frame_err + KILL back to HOLD
 *   T10: Sub-cycle 3 ns copper E-stop via 2-FF sync + bad CRC-16 lock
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
        .LEASE_CYCLES(18'd4000)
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

    task automatic spi_send_192_nowait(input [191:0] frame);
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
        end
    endtask

    task automatic spi_send_192(input [191:0] frame);
        begin
            spi_send_192_nowait(frame);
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

    task automatic check(input cond, input [511:0] msg);
        begin
            if (!cond) begin
                $display("[FAIL] %0s", msg);
                $finish(1);
            end
        end
    endtask

    reg [191:0] bad_frame;
    integer k;

    initial begin
        repeat (16) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (12) @(posedge sim_clk_24mhz);

        /* T1: 4-frame mandatory dwell (frames 1..3 stay 0.00V HOLD, frame 4 opens) */
        spi_send_192(build_frame(32'd10, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(optocoupler_open_pin == 1'b0 && kill_crowbar_pin == 1'b0, "T1a dwell frame 1 stays HOLD");
        spi_send_192(build_frame(32'd11, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(optocoupler_open_pin == 1'b0 && kill_crowbar_pin == 1'b0, "T1b dwell frame 2 stays HOLD");
        spi_send_192(build_frame(32'd12, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(optocoupler_open_pin == 1'b0 && kill_crowbar_pin == 1'b0, "T1c dwell frame 3 stays HOLD");
        spi_send_192(build_frame(32'd13, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(optocoupler_open_pin == 1'b1 && kill_crowbar_pin == 1'b0, "T1d dwell frame 4 authorized OPEN");

        /* T2: Deliverable (b) — Isometric stall right after OPEN drops 0 mV BEFORE S_MUL finishes */
        spi_send_192_nowait(build_frame(32'd14, 16'sd20, -16'sd10, -16'sd10, 32'd1200, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        repeat (5) @(posedge sim_clk_24mhz); /* Inside S_PREP / S_MUL */
        check(dut.core_busy == 1'b1 && optocoupler_open_pin == 1'b0, "T2a OPEN quenched on cycle 1 of S_MUL");
        for (k = 0; k < 75; k = k + 1) begin
            @(posedge sim_clk_24mhz);
            check(optocoupler_open_pin == 1'b0, "T2b zero OPEN hang across S_MUL");
        end
        check(kill_crowbar_pin == 1'b1, "T2c isometric stall Golgi KILL latched");

        /* T3: Deliverable (a) — Warm rst_n_pin (Pin 10) pulse CANNOT wipe kill_latched or last_n */
        rst_n_pin = 1'b0;
        repeat (8) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);
        check(kill_crowbar_pin == 1'b1 && optocoupler_open_pin == 1'b0, "T3a warm rst_n_pin preserves KILL");
        /* Attempt replay L01 with n=14 <= last_n=14 EVEN WITH physical key low -> rejected */
        l01_key_clear_n_pin = 1'b0;
        repeat (6) @(posedge sim_clk_24mhz);
        spi_send_192(build_frame(32'd14, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0000, 32'h4C30_3152, 8'sd20, 8'b0000_1000));
        l01_key_clear_n_pin = 1'b1;
        check(kill_crowbar_pin == 1'b1, "T3b last_n preserved across warm rst_n_pin");

        /* T4: L01 reset WITHOUT physical key pin low -> rejected */
        spi_send_192(build_frame(32'd30, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0000, 32'h4C30_3152, 8'sd20, 8'b0000_1000));
        check(kill_crowbar_pin == 1'b1, "T4 L01 rejected without physical key pin");

        /* T5: L01 reset WITH physical key pin low + rising n=40 -> clears KILL to HOLD */
        l01_key_clear_n_pin = 1'b0;
        repeat (6) @(posedge sim_clk_24mhz);
        spi_send_192(build_frame(32'd40, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0000, 32'h4C30_3152, 8'sd20, 8'b0000_1000));
        l01_key_clear_n_pin = 1'b1;
        check(kill_crowbar_pin == 1'b0 && optocoupler_open_pin == 1'b0, "T5 L01 key recovery to HOLD");

        /* T6: 4 dwell frames reach OPEN, then lease expires automatically back to 0.00 V */
        spi_send_192(build_frame(32'd41, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        spi_send_192(build_frame(32'd42, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        spi_send_192(build_frame(32'd43, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        spi_send_192(build_frame(32'd44, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(optocoupler_open_pin == 1'b1, "T6a re-authorized OPEN");
        repeat (4100) @(posedge sim_clk_24mhz);
        check(optocoupler_open_pin == 1'b0, "T6b lease auto-expire to HOLD");

        /* T7: Hexagonal defect -> TRAP, and warm rst_n_pin preserves trap_latched */
        spi_send_192(build_frame(32'd50, 16'sd40, -16'sd20, -16'sd15, 32'd200, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        check(trap_latched_pin == 1'b1 && optocoupler_open_pin == 1'b0 && kill_crowbar_pin == 1'b0, "T7a channel TRAP latched");
        rst_n_pin = 1'b0;
        repeat (8) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);
        check(trap_latched_pin == 1'b1, "T7b warm rst_n_pin preserves TRAP");

        /* Recover TRAP -> HOLD before T8 */
        l01_key_clear_n_pin = 1'b0;
        repeat (6) @(posedge sim_clk_24mhz);
        spi_send_192(build_frame(32'd60, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0000, 32'h4C30_3152, 8'sd20, 8'b0000_1000));
        l01_key_clear_n_pin = 1'b1;
        check(trap_latched_pin == 1'b0 && kill_crowbar_pin == 1'b0, "T7c L01 clears TRAP");

        /* T8: Deliverable (c) — Corrupt/truncated SPI frame arriving WHILE core_busy == 1
         * must set kill_latched == 1 and abort core_busy -> 0 immediately (not wait 50 cycles) */
        spi_send_192_nowait(build_frame(32'd65, 16'sd20, -16'sd10, -16'sd10, 32'd300, 16'h0909, 32'd0, 8'sd30, 8'b0011_0000));
        repeat (6) @(posedge sim_clk_24mhz);
        check(dut.core_busy == 1'b1, "T8a core_busy active inside S_MUL");
        spi_cs_n = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        spi_sck  = 1'b1;
        repeat (4) @(posedge sim_clk_24mhz);
        spi_sck  = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        spi_cs_n = 1'b1; /* Truncated/corrupt frame rises CS while core_busy == 1! */
        repeat (5) @(posedge sim_clk_24mhz); /* Just 2 clocks after 2-FF cs_rise! */
        check(spi_err_pin == 1'b1 && kill_crowbar_pin == 1'b1 && dut.core_kill_l == 1'b1 && dut.core_busy == 1'b0,
              "T8b mid-core_busy SPI CRC error latched KILL and aborted FSM to S_IDLE");

        /* T9: Valid L01 recovery clears frame_err + KILL */
        l01_key_clear_n_pin = 1'b0;
        repeat (6) @(posedge sim_clk_24mhz);
        spi_send_192(build_frame(32'd70, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0000, 32'h4C30_3152, 8'sd20, 8'b0000_1000));
        l01_key_clear_n_pin = 1'b1;
        check(spi_err_pin == 1'b0 && kill_crowbar_pin == 1'b0, "T9 L01 clears SPI error + KILL");

        /* T10: Sub-cycle 3ns async copper E-stop pulse via clean 2-FF sync + bad CRC16 */
        #3 async_kill_n_pin = 1'b0;
        #3 async_kill_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);
        check(kill_crowbar_pin == 1'b1 && optocoupler_open_pin == 1'b0, "T10a sub-cycle copper E-stop caught via 2-FF");

        bad_frame = build_frame(32'd80, 16'sd0, 16'sd0, 16'sd0, 32'd0, 16'h0909, 32'd0, 8'sd20, 8'b0011_0000) ^ 192'h0001;
        spi_send_192(bad_frame);
        check(spi_err_pin == 1'b1 && kill_crowbar_pin == 1'b1, "T10b bad CRC16 latched");

        $display("[ALL_10_UPDUINO_PSG_TOP_TESTS_PASS]");
        $finish(0);
    end
endmodule
