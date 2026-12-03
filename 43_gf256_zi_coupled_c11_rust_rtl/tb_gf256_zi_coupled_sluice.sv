`default_nettype none
`timescale 1ns/1ps

module tb_gf256_zi_coupled_sluice;
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg               eval_valid = 1'b1;
    reg               ext_kill_in = 1'b0;
    reg               l01_key_raw = 1'b0;
    reg               link_lock_ok = 1'b1;
    reg               rfm_beat = 1'b0;
    reg               claim_open = 1'b0;
    reg               wal_committed = 1'b1;
    reg               xor_a = 1'b1;
    reg               xor_b = 1'b0;
    reg               np_xor_prop = 1'b1;
    reg        [7:0]  np_gf_cand = 8'h53;
    reg        [7:0]  p_gf_inv_key = 8'hCA;
    reg        [7:0]  trap_lim = 8'd2;
    reg        [15:0] zi_min_l1 = 16'd50;
    reg        [15:0] return_mask = 16'h5A5A;
    reg        [15:0] lease_cycles = 16'd4;
    reg signed [15:0] z_tx_re = 16'sd120;
    reg signed [15:0] z_tx_im = -16'sd45;
    reg signed [15:0] z_rx_re = -16'sd120;
    reg signed [15:0] z_rx_im = 16'sd45;
    reg signed [31:0] cand_state = 32'sd256;
    reg        [31:0] j_coupling = 32'd16;
    reg        [31:0] delta_omega = 32'd85;
    reg        [31:0] seq_tick = 32'd0;
    reg        [31:0] cand_id = 32'd21;
    reg        [31:0] wit_id = 32'd808;

    wire [7:0]  state_out, dir_code_out, gf_product_out;
    wire [15:0] pi_residual_out, voltage_mv_out;
    wire        actuate_5v;

    gf256_zi_coupled_sluice dut (
        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid),
        .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw), .link_lock_ok(link_lock_ok),
        .rfm_beat(rfm_beat), .claim_open(claim_open), .wal_committed(wal_committed),
        .xor_a(xor_a), .xor_b(xor_b), .np_xor_prop(np_xor_prop),
        .np_gf_cand(np_gf_cand), .p_gf_inv_key(p_gf_inv_key), .trap_lim(trap_lim),
        .zi_min_l1(zi_min_l1), .return_mask(return_mask), .lease_cycles(lease_cycles),
        .z_tx_re(z_tx_re), .z_tx_im(z_tx_im), .z_rx_re(z_rx_re), .z_rx_im(z_rx_im),
        .cand_state(cand_state), .j_coupling(j_coupling), .delta_omega(delta_omega),
        .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),
        .state_out(state_out), .dir_code_out(dir_code_out), .gf_product_out(gf_product_out),
        .pi_residual_out(pi_residual_out), .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)
    );

    reg  spi_sclk = 1'b0, spi_mosi = 1'b0, spi_cs_n = 1'b1;
    wire spi_miso, top_actuate_5v;
    gf256_zi_coupled_spi_top u_top (
        .clk_24mhz(clk), .por_rst_n(por_rst_n), .ext_kill_in(ext_kill_in),
        .l01_key_raw(l01_key_raw), .spi_sclk(spi_sclk), .spi_mosi(spi_mosi),
        .spi_cs_n(spi_cs_n), .spi_miso(spi_miso), .actuate_5v(top_actuate_5v)
    );

    task step_clk;
        begin
            #5 clk = 1'b1;
            #5 clk = 1'b0;
        end
    endtask

    task spi_xfer_304(input [303:0] tx_frame, output [63:0] rx_miso);
        integer b;
        begin
            rx_miso = 64'd0;
            spi_cs_n = 1'b0;
            #2;
            for (b = 303; b >= 0; b = b - 1) begin
                spi_mosi = tx_frame[b];
                #2 spi_sclk = 1'b1;
                if (b >= 240) rx_miso[b - 240] = spi_miso;
                #2 spi_sclk = 1'b0;
            end
            step_clk(); step_clk(); step_clk();
            #2 spi_cs_n = 1'b1;
            step_clk(); step_clk(); step_clk(); step_clk(); step_clk();
        end
    endtask

    reg [63:0] miso_word;
    wire [303:0] spi_b0_cal = {
        32'd256, 32'd16, 32'd85, 32'd70001,
        16'd120, 16'hFFD3, 16'hFF88, 16'd45,
        16'd50, 16'h5A5A, 16'd8, 16'd21, 16'd808,
        8'h53, 8'hCA, 8'd2,
        8'b0100_1011
    };
    wire [303:0] spi_b1_cal = {
        32'd256, 32'd16, 32'd85, 32'd70002,
        16'd120, 16'hFFD3, 16'hFF88, 16'd45,
        16'd50, 16'h5A5A, 16'd8, 16'd21, 16'd808,
        8'h53, 8'hCA, 8'd2,
        8'b0101_1011
    };
    wire [303:0] spi_b0_open = {
        32'd256, 32'd16, 32'd85, 32'd70003,
        16'd120, 16'hFFD3, 16'hFF88, 16'd45,
        16'd50, 16'h5A5A, 16'd8, 16'd21, 16'd808,
        8'h53, 8'hCA, 8'd2,
        8'b0100_1011
    };
    wire [303:0] spi_b1_open = {
        32'd256, 32'd16, 32'd85, 32'd70004,
        16'd120, 16'hFFD3, 16'hFF88, 16'd45,
        16'd50, 16'h5A5A, 16'd8, 16'd21, 16'd808,
        8'h53, 8'hCA, 8'd2,
        8'b0111_1011
    };

    initial begin
        // A. Brudd #3 sveiset: Under aktiv por_rst_n=0 med gyldige data er state_out eksakt 0x3C HOLD (aldri 0xXX eller 0xA5!)
        #1 por_rst_n = 1'b0;
        #1;
        if (state_out !== 8'h3C || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
            $fatal(1, "Reset safety failed at por_rst_n=0: got %h", state_out);
        end
        step_clk();
        if (state_out !== 8'h3C || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
            $fatal(1, "Clocked reset safety failed at por_rst_n=0: got %h", state_out);
        end

        #4 por_rst_n = 1'b1;

        // B. 304-bit SPI-topp: Kald HOLD -> kalibreringspar -> OPEN!
        step_clk(); step_clk();
        spi_xfer_304(spi_b0_cal, miso_word);
        if (miso_word[63:56] !== 8'h3C || top_actuate_5v !== 1'b0) begin
            $fatal(1, "SPI cold-POR HOLD failed: got %h", miso_word[63:56]);
        end
        spi_xfer_304(spi_b1_cal, miso_word);
        if (top_actuate_5v !== 1'b0) $fatal(1, "SPI boot calibration jumped to OPEN!");

        spi_xfer_304(spi_b0_open, miso_word);
        spi_xfer_304(spi_b1_open, miso_word);
        if (top_actuate_5v !== 1'b1) $fatal(1, "SPI 304-bit OPEN failed!");

        // C. Sub-syklus (< 1 clk) kutt på ext_kill_in uten klokkeflanke!
        #1 ext_kill_in = 1'b1;
        #1;
        if (top_actuate_5v !== 1'b0 || state_out !== 8'h00) begin
            $fatal(1, "Sub-cycle ext_kill_in cut failed!");
        end

        $display("[TB C152 PASS] Core + 304-bit SPI top verified.");
        $finish;
    end
endmodule

`default_nettype wire
