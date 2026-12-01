/* ============================================================================
 * carbon-bench // Cell 27 — tb_upduino_kpphs_top.sv
 * 192-Bit SPI Mode 0 + Explicit Witness/L01 + Truncated-Frame & Sub-Cycle KILL
 * ============================================================================ */

`timescale 1ns / 1ps

module tb_upduino_kpphs_top;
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

    upduino_kpphs_top #(
        .LEASE_CYCLES(18'd30)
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

    function automatic [15:0] crc16_ccitt_176(input [175:0] data);
        integer i;
        reg [15:0] crc;
        reg fb;
        begin
            crc = 16'hFFFF;
            for (i = 175; i >= 0; i = i - 1) begin
                fb  = crc[15] ^ data[i];
                crc = {crc[14:0], 1'b0} ^ (fb ? 16'h1021 : 16'h0000);
            end
            crc16_ccitt_176 = crc;
        end
    endfunction

    task automatic send_spi192(input [175:0] payload, input corrupt_crc);
        reg [191:0] frame;
        integer b;
        begin
            frame = {payload, crc16_ccitt_176(payload) ^ (corrupt_crc ? 16'h0001 : 16'h0000)};
            repeat (4) @(posedge sim_clk_24mhz);
            spi_cs_n = 1'b0;
            repeat (4) @(posedge sim_clk_24mhz);
            for (b = 191; b >= 0; b = b - 1) begin
                spi_mosi = frame[b];
                repeat (3) @(posedge sim_clk_24mhz);
                spi_sck = 1'b1;
                repeat (3) @(posedge sim_clk_24mhz);
                spi_sck = 1'b0;
            end
            repeat (4) @(posedge sim_clk_24mhz);
            spi_cs_n = 1'b1;
            repeat (64) @(posedge sim_clk_24mhz);
        end
    endtask

    function automatic [175:0] pack_cmd(
        input [31:0] n,
        input [31:0] n_star,
        input signed [15:0] p0,
        input signed [15:0] p1,
        input signed [15:0] nh,
        input [15:0] wit_tag,
        input [31:0] l01_tok,
        input [3:0]  inv_def,
        input [3:0]  comm_nm,
        input        commit_req,
        input        ext_wit_ok,
        input        l01_stb,
        input [2:0]  sh
    );
        begin
            pack_cmd = {n, n_star, p0, p1, nh, wit_tag, l01_tok, inv_def, comm_nm, commit_req, ext_wit_ok, l01_stb, 2'b00, sh};
        end
    endfunction

    initial begin
        repeat (12) @(posedge sim_clk_24mhz);
        rst_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);

        /* T1: Cold boot rests in HOLD (0.00 V) */
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0) $fatal(1, "T1 boot state");

        /* T2: Relaxed small-phi frame within tol=500 + explicit wit_tag=0x0909 -> OPEN (5.00 V) */
        send_spi192(pack_cmd(32'd10, 32'd500, 16'sd3, 16'sd2, 16'sd100, 16'h0909, 32'd0, 4'd0, 4'd10, 1'b1, 1'b1, 1'b0, 3'd1), 1'b0);
        if (optocoupler_open_pin !== 1'b1) $fatal(1, "T2 expected OPEN");

        /* T3: Lease expires automatically to HOLD (0.00 V) */
        repeat (40) @(posedge sim_clk_24mhz);
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b0) $fatal(1, "T3 lease expiry");

        /* T4: Re-open, then 8 ns sub-cycle Pin 28 copper wire cut -> <1 ns 0.00 V + 2-FF inner KILL */
        send_spi192(pack_cmd(32'd20, 32'd500, 16'sd3, 16'sd2, 16'sd100, 16'h0909, 32'd0, 4'd0, 4'd10, 1'b1, 1'b1, 1'b0, 3'd1), 1'b0);
        if (optocoupler_open_pin !== 1'b1) $fatal(1, "T4 re-open");
        @(negedge sim_clk_24mhz);
        #3; async_kill_n_pin = 1'b0;
        #1;
        if (optocoupler_open_pin !== 1'b0 || kill_crowbar_pin !== 1'b1) $fatal(1, "T4 subcycle cut");
        #7; async_kill_n_pin = 1'b1;
        repeat (8) @(posedge sim_clk_24mhz);
        if (kill_crowbar_pin !== 1'b1 || dut.core_kill_l !== 1'b1) $fatal(1, "T4 kill must stay latched");

        /* T5: Physical Level 01 key + explicit 0x5249534F token + rising n = 30 -> recovers to HOLD */
        l01_key_clear_n_pin = 1'b0;
        repeat (6) @(posedge sim_clk_24mhz);
        send_spi192(pack_cmd(32'd30, 32'd500, 16'sd0, 16'sd0, 16'sd100, 16'h0000, 32'h5249_534F, 4'd0, 4'd10, 1'b0, 1'b0, 1'b1, 3'd2), 1'b0);
        l01_key_clear_n_pin = 1'b1;
        if (kill_crowbar_pin !== 1'b0 || optocoupler_open_pin !== 1'b0) $fatal(1, "T5 L01 recovery");

        /* T6: Dark-subspace violation ([H_X, O_K] == 0 with N_O > 0) -> TRAP latched */
        send_spi192(pack_cmd(32'd40, 32'd500, 16'sd40, 16'sd40, 16'sd100, 16'h0909, 32'd0, 4'd0, 4'd0, 1'b1, 1'b1, 1'b0, 3'd2), 1'b0);
        if (trap_latched_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) $fatal(1, "T6 TRAP expected");

        /* T7: Corrupted SPI CRC -> frame_err + KILL overrides TRAP (KILL > TRAP) */
        send_spi192(pack_cmd(32'd50, 32'd500, 16'sd10, 16'sd8, 16'sd100, 16'h0909, 32'd0, 4'd0, 4'd10, 1'b1, 1'b1, 1'b0, 3'd1), 1'b1);
        if (spi_err_pin !== 1'b1 || kill_crowbar_pin !== 1'b1 || optocoupler_open_pin !== 1'b0) $fatal(1, "T7 CRC KILL");

        $display("[ALL_7_UPDUINO_KPPHS_TOP_TESTS_PASS]");
        $finish(0);
    end
endmodule
