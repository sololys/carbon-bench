/* ============================================================================
 * carbon-bench // Cell 26 — tb_upduino_acc_gate_v03_top.sv
 * End-to-End 192-Bit SPI Mode 0 + Explicit Witness/L01 + Truncated-Frame KILL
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

    function automatic [15:0] crc16_176(input [175:0] payload);
        reg [15:0] crc;
        integer k;
    begin
        crc = 16'hFFFF;
        for (k = 175; k >= 0; k = k - 1) begin
            if (crc[15] ^ payload[k])
                crc = {crc[14:0], 1'b0} ^ 16'h1021;
            else
                crc = {crc[14:0], 1'b0};
        end
        crc16_176 = crc;
    end
    endfunction

    function automatic [175:0] pack_acc(
        input [31:0] n,
        input [31:0] n0,
        input signed [15:0] v16,
        input [11:0] dc,
        input [11:0] mc,
        input [15:0] subj,
        input [15:0] wit,
        input [31:0] l01_tok,
        input [7:0]  flags
    );
    begin
        pack_acc = {n, n0, v16, dc, mc, subj, wit, l01_tok, flags};
    end
    endfunction

    task automatic send_spi192(input [175:0] payload, input [15:0] crc, output [63:0] rx64);
        reg [191:0] frame;
        integer b;
    begin
        frame = {payload, crc};
        rx64  = 64'd0;
        spi_cs_n = 1'b0;
        #200;
        for (b = 191; b >= 0; b = b - 1) begin
            spi_mosi = frame[b];
            #166;
            spi_sck = 1'b1;
            if (b >= 128) rx64[b - 128] = spi_miso;
            #166;
            spi_sck = 1'b0;
        end
        #200;
        spi_cs_n = 1'b1;
        repeat (28) @(posedge sim_clk_24mhz);
    end
    endtask

    task automatic send_truncated64(input [63:0] raw64);
        integer b;
    begin
        spi_cs_n = 1'b0;
        #200;
        for (b = 63; b >= 0; b = b - 1) begin
            spi_mosi = raw64[b];
            #166; spi_sck = 1'b1;
            #166; spi_sck = 1'b0;
        end
        #200;
        spi_cs_n = 1'b1;
        repeat (10) @(posedge sim_clk_24mhz);
    end
    endtask

    reg [63:0]  rx64;
    reg [175:0] p;

    initial begin
        rst_n_pin = 1'b0;
        repeat (8) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);

        /* T1: Airlock window (n=102, n0=100, Na=5) -> HOLD (0.00 V) */
        p = pack_acc(32'd102, 32'd100, 16'sd4123, 12'd800, 12'd800, 16'h0202, 16'h0909, 32'd0, 8'b1110_0000);
        send_spi192(p, crc16_176(p), rx64);
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0 || trap_latched_pin !== 1'b0)
            $fatal(1, "T1 airlock HOLD failed");

        /* T2: Post-airlock (n=105) + explicit wit_tag=0x0909 -> OPEN (5.00 V) */
        p = pack_acc(32'd105, 32'd100, 16'sd4123, 12'd800, 12'd790, 16'h0202, 16'h0909, 32'd0, 8'b1110_0000);
        send_spi192(p, crc16_176(p), rx64);
        if (optocoupler_open_pin !== 1'b1 || led_rgb0_g !== 1'b0)
            $fatal(1, "T2 OPEN failed");

        /* T3: Lease timeout after 64 cycles of SPI silence -> revokes to 0.00 V HOLD */
        repeat (72) @(posedge sim_clk_24mhz);
        if (optocoupler_open_pin !== 1'b0)
            $fatal(1, "T3 lease expiry failed");

        /* T4: Trojan Garden (False Spade decl=900 vs meas=100) -> sticky TRAP (0x5A) */
        p = pack_acc(32'd106, 32'd100, 16'sd4123, 12'd900, 12'd100, 16'h0202, 16'h0909, 32'd0, 8'b1110_0000);
        send_spi192(p, crc16_176(p), rx64);
        if (trap_latched_pin !== 1'b1 || optocoupler_open_pin !== 1'b0)
            $fatal(1, "T4 Trojan Garden TRAP failed");

        /* T5: Physical L01 key + explicit 0x5249534F token + fresh n=107 disarms TRAP -> HOLD, then n=108 re-opens */
        l01_key_clear_n_pin = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        p = pack_acc(32'd107, 32'd100, 16'sd4123, 12'd800, 12'd800, 16'h0202, 16'h0000, 32'h5249_534F, 8'b1001_0000);
        send_spi192(p, crc16_176(p), rx64);
        l01_key_clear_n_pin = 1'b1;
        if (trap_latched_pin !== 1'b0 || optocoupler_open_pin !== 1'b0)
            $fatal(1, "T5 L01 TRAP clear failed");

        p = pack_acc(32'd108, 32'd100, 16'sd4123, 12'd800, 12'd800, 16'h0202, 16'h0909, 32'd0, 8'b1110_0000);
        send_spi192(p, crc16_176(p), rx64);
        if (optocoupler_open_pin !== 1'b1)
            $fatal(1, "T5b re-OPEN failed");

        /* T6: Truncated 64-bit SPI frame cuts active OPEN lease immediately to KILL! */
        send_truncated64(64'hCAFE_BABE_DEAD_BEEF);
        if (spi_err_pin !== 1'b1 || kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0 || dut.core_kill_l !== 1'b1)
            $fatal(1, "T6 truncated 64-bit SPI frame failed to cut core to KILL!");

        /* Recover via L01 at n=109, re-open at n=110, then test 8 ns sub-cycle E-stop */
        l01_key_clear_n_pin = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        p = pack_acc(32'd109, 32'd100, 16'sd4123, 12'd800, 12'd800, 16'h0202, 16'h0000, 32'h5249_534F, 8'b1001_0000);
        send_spi192(p, crc16_176(p), rx64);
        l01_key_clear_n_pin = 1'b1;
        if (spi_err_pin !== 1'b0 || kill_crowbar_pin !== 1'b0)
            $fatal(1, "T6b L01 recovery failed");

        p = pack_acc(32'd110, 32'd100, 16'sd4123, 12'd800, 12'd800, 16'h0202, 16'h0909, 32'd0, 8'b1110_0000);
        send_spi192(p, crc16_176(p), rx64);
        if (optocoupler_open_pin !== 1'b1)
            $fatal(1, "T6c re-OPEN failed");

        /* T7: 8 ns sub-cycle E-stop WHILE L01 key is held low -> <1 ns pad cut + 2-FF inner KILL latch */
        l01_key_clear_n_pin = 1'b0;
        repeat (4) @(posedge sim_clk_24mhz);
        @(negedge sim_clk_24mhz);
        #4; async_kill_n_pin = 1'b0;
        #1;
        if (optocoupler_open_pin !== 1'b0)
            $fatal(1, "T7a combinational E-stop cut failed");
        #7; async_kill_n_pin = 1'b1;
        repeat (6) @(posedge sim_clk_24mhz);
        if (kill_crowbar_pin !== 1'b1 || dut.core_kill_l !== 1'b1)
            $fatal(1, "T7b sub-cycle E-stop swallowed!");

        /* Stale L01 replay (n=105 <= 110) stays KILL; fresh n=111 recovers to HOLD */
        p = pack_acc(32'd105, 32'd100, 16'sd4123, 12'd800, 12'd800, 16'h0202, 16'h0000, 32'h5249_534F, 8'b1001_0000);
        send_spi192(p, crc16_176(p), rx64);
        if (kill_crowbar_pin !== 1'b1)
            $fatal(1, "T7c stale L01 replay bypassed KILL!");

        p = pack_acc(32'd111, 32'd100, 16'sd4123, 12'd800, 12'd800, 16'h0202, 16'h0000, 32'h5249_534F, 8'b1001_0000);
        send_spi192(p, crc16_176(p), rx64);
        l01_key_clear_n_pin = 1'b1;
        if (kill_crowbar_pin !== 1'b0 || optocoupler_open_pin !== 1'b0)
            $fatal(1, "T7d fresh L01 clear failed");

        $display("[ALL_7_UPDUINO_ACC_GATE_V03_TOP_TESTS_PASS]");
        $finish;
    end
endmodule
`default_nettype wire
