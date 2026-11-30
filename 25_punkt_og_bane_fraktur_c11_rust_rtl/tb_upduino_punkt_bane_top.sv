`timescale 1ns / 1ps

module tb_upduino_punkt_bane_top;
    reg  rst_n_pin           = 1'b1;
    reg  l01_key_clear_n_pin = 1'b1;
    reg  async_kill_n_pin    = 1'b1;
    reg  spi_cs_n            = 1'b1;
    reg  spi_sck             = 1'b0;
    reg  spi_mosi            = 1'b0;
    wire spi_miso;

    wire optocoupler_open_pin;
    wire kill_crowbar_pin;
    wire causal_hold_pin;
    wire spi_err_pin;
    wire led_rgb0_g, led_rgb1_b, led_rgb2_r;

    upduino_punkt_bane_top #(
        .FRISCH_DIV(9'd2),
        .LEASE_CYCLES(18'd2000)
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
        .causal_hold_pin(causal_hold_pin),
        .spi_err_pin(spi_err_pin),
        .led_rgb0_g(led_rgb0_g),
        .led_rgb1_b(led_rgb1_b),
        .led_rgb2_r(led_rgb2_r)
    );

    function automatic [15:0] crc16_ccitt48(input [47:0] payload);
        reg [15:0] c;
        reg        fb;
        integer    i;
        begin
            c = 16'hFFFF;
            for (i = 47; i >= 0; i = i - 1) begin
                fb = c[15] ^ payload[i];
                c  = {c[14:0], 1'b0} ^ (fb ? 16'h1021 : 16'h0000);
            end
            crc16_ccitt48 = c;
        end
    endfunction

    task spi_send48(input [47:0] payload, input [15:0] xor_crc, output [63:0] rx);
        reg [63:0] frame;
        integer    b;
        begin
            frame    = {payload, crc16_ccitt48(payload) ^ xor_crc};
            spi_cs_n = 1'b0;
            #200;
            for (b = 63; b >= 0; b = b - 1) begin
                spi_mosi = frame[b];
                #160 spi_sck = 1'b1;
                rx[b] = spi_miso;
                #160 spi_sck = 1'b0;
            end
            #200 spi_cs_n = 1'b1;
            #300;
        end
    endtask

    reg [63:0] resp;
    initial begin
        rst_n_pin = 1'b0;
        #400 rst_n_pin = 1'b1;
        #600;

        /* 1. Arm valid transition 0 -> 10 -> 20 with fsync_en=1, w_ext=1, heat=8*2048=16384, diss=8*256=2048 */
        spi_send48({16'd1, 8'sd10, 8'sd20, 2'd0, 1'b1, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 4'h8, 4'h8}, 16'h0000, resp);
        if (optocoupler_open_pin !== 1'b0 || causal_hold_pin !== 1'b1) begin
            $display("[FAIL] Expected CAUSAL_HOLD before 400 Frisch cycles");
            $fatal(1);
        end

        /* Wait 400 * 2 = 800 clocks (~34 us) for hardware Frisch countdown to complete */
        #40000;
        if (optocoupler_open_pin !== 1'b1 || causal_hold_pin !== 1'b0) begin
            $display("[FAIL] Expected OPEN after 400 Frisch cycles");
            $fatal(1);
        end

        /* 2. Replayed SPI heartbeat (same tick=1) MUST NOT extend 2000-clock lease! */
        #30000;
        spi_send48({16'd1, 8'sd20, 8'sd20, 2'd1, 1'b1, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 4'h0, 4'h0}, 16'h0000, resp);
        #70000;
        if (optocoupler_open_pin !== 1'b0) begin
            $display("[FAIL] Replayed SPI frame extended actuation lease indefinitely");
            $fatal(1);
        end

        /* 3. Fresh SPI heartbeat (tick=2 > 1) MUST renew actuation lease cleanly */
        spi_send48({16'd2, 8'sd20, 8'sd20, 2'd1, 1'b1, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 4'h0, 4'h0}, 16'h0000, resp);
        #200;
        if (optocoupler_open_pin !== 1'b1) begin
            $display("[FAIL] Fresh SPI heartbeat did not renew actuation lease");
            $fatal(1);
        end

        /* 4. Sub-cycle copper E-stop on async_kill_n_pin -> kills both outer pin AND inner u_core */
        async_kill_n_pin = 1'b0;
        #2;
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b1) begin
            $display("[FAIL] Sub-cycle E-stop failed");
            $fatal(1);
        end
        #300 async_kill_n_pin = 1'b1;

        /* Verify rst_n_pin alone CANNOT clear estop_latched */
        rst_n_pin = 1'b0; #300 rst_n_pin = 1'b1; #400;
        if (kill_crowbar_pin !== 1'b1) begin
            $display("[FAIL] Logic reset cleared safety E-stop");
            $fatal(1);
        end

        /* 5. Replayed L01 frame (stale tick=2 <= 2) MUST be rejected even with physical key held! */
        l01_key_clear_n_pin = 1'b0;
        spi_send48({16'd2, 8'sd20, 8'sd20, 2'd2, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b1, 4'h0, 4'h0}, 16'h0000, resp);
        if (kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) begin
            $display("[FAIL] Replayed L01 recovery frame cleared KILL");
            $fatal(1);
        end

        /* 6. Fresh L01 recovery (tick=3 > 2) -> HOLD (0 V) */
        spi_send48({16'd3, 8'sd20, 8'sd20, 2'd2, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b1, 4'h0, 4'h0}, 16'h0000, resp);
        l01_key_clear_n_pin = 1'b1;
        if (kill_crowbar_pin !== 1'b0 || optocoupler_open_pin !== 1'b0) begin
            $display("[FAIL] Fresh L01 recovery to HOLD failed");
            $fatal(1);
        end

        /* 7. Mid-seal E-stop split-brain test: arm 20 -> 30 -> 40 at tick=4, pull E-stop mid-countdown! */
        spi_send48({16'd4, 8'sd30, 8'sd40, 2'd0, 1'b1, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 4'h8, 4'h8}, 16'h0000, resp);
        #5000;
        async_kill_n_pin = 1'b0;
        #200 async_kill_n_pin = 1'b1;
        /* Wait past 400 Frisch cycles: u_core MUST NOT seal OPEN in the background! */
        #45000;
        l01_key_clear_n_pin = 1'b0;
        spi_send48({16'd5, 8'sd20, 8'sd20, 2'd2, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b1, 4'h0, 4'h0}, 16'h0000, resp);
        l01_key_clear_n_pin = 1'b1;
        /* Read out MISO status via harmless rest query at anchor=20 (proving anchor did NOT mutate to 40!) */
        spi_send48({16'd6, 8'sd20, 8'sd20, 2'd0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 4'h0, 4'h0}, 16'h0000, resp);
        if (kill_crowbar_pin !== 1'b0 || optocoupler_open_pin !== 1'b0 || resp[63:56] !== 8'h3c) begin
            $display("[FAIL] Mid-seal E-stop caused split-brain anchor mutation or false OPEN: resp=0x%016x", resp);
            $fatal(1);
        end

        /* 8. Inject 1st-order ghost wave (ghost_en=1) -> immediate sticky KILL */
        spi_send48({16'd7, 8'sd25, 8'sd30, 2'd0, 1'b1, 1'b1, 1'b1, 1'b0, 1'b0, 1'b0, 4'h8, 4'h8}, 16'h0000, resp);
        if (kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) begin
            $display("[FAIL] Ghost wave was not cut to KILL");
            $fatal(1);
        end

        $display("[ALL_UPDUINO_PUNKT_BANE_TOP_TESTS_PASS]");
        $finish;
    end
endmodule
