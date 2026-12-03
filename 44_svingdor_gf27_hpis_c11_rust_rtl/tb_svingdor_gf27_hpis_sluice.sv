`default_nettype none
`timescale 1ns/1ps

module tb_svingdor_gf27_hpis_sluice;
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg               eval_valid = 1'b0;
    reg               ext_kill_in = 1'b0;
    reg               l01_key_raw = 1'b0;
    reg               link_lock_ok = 1'b1;
    reg               diode_reverse_leak = 1'b0;
    reg               seed_override_en = 1'b0;
    reg               np_claim_direct_open = 1'b0;
    reg               p_authorize_open = 1'b0;
    reg               p_force_illegal_open = 1'b0;
    reg               require_orth_mu = 1'b1;
    reg               hpis_permit = 1'b1;
    reg               hpis_bypass_sense = 1'b0;
    reg               wal_committed = 1'b1;
    reg        [7:0]  track_id = 8'd2;
    reg        [7:0]  trap_lim = 8'd2;
    reg        [7:0]  p_gf3_tr_exp = 8'd0;
    reg        [7:0]  p_gf3_norm_exp = 8'd2;
    reg        [7:0]  gf27_b0 = 8'h04;
    reg        [7:0]  gf27_b1 = 8'h06;
    reg        [7:0]  gf27_b2 = 8'h05;
    reg        [15:0] np_epoch_tag = 16'h2D14;
    reg        [15:0] lease_cycles = 16'd4;
    reg signed [7:0]  x0 = 8'sd12, x1 = 8'sd12, x2 = 8'sd7, x3 = -8'sd7;
    reg signed [7:0]  lam00 = 8'sd4, lam01 = 8'sd1, lam11 = 8'sd4;
    reg signed [7:0]  sig00 = 8'sd5, sig01 = 8'sd1, sig11 = 8'sd5;
    reg signed [7:0]  mu0 = 8'sd2, mu1 = -8'sd2;
    reg        [31:0] q_max = 32'd100;
    reg        [31:0] tof_ps = 32'd120000;
    reg        [31:0] seed_override_val = 32'hA53C_9E37;
    reg        [31:0] seq_tick = 32'd1;
    reg        [31:0] cand_id = 32'd21;
    reg        [31:0] wit_id = 32'd808;

    wire [7:0]  state_out, outcome_out;
    wire [15:0] pi_residual_out, np_scar_mask_out, epoch_tag_out, voltage_mv_out;
    wire [31:0] quad_energy_out;
    wire        actuate_5v;

    svingdor_gf27_hpis_sluice dut (
        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid),
        .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw),
        .link_lock_ok(link_lock_ok), .diode_reverse_leak(diode_reverse_leak),
        .seed_override_en(seed_override_en), .np_claim_direct_open(np_claim_direct_open),
        .p_authorize_open(p_authorize_open), .p_force_illegal_open(p_force_illegal_open),
        .require_orth_mu(require_orth_mu), .hpis_permit(hpis_permit),
        .hpis_bypass_sense(hpis_bypass_sense), .wal_committed(wal_committed),
        .track_id(track_id), .trap_lim(trap_lim),
        .p_gf3_tr_exp(p_gf3_tr_exp), .p_gf3_norm_exp(p_gf3_norm_exp),
        .gf27_b0(gf27_b0), .gf27_b1(gf27_b1), .gf27_b2(gf27_b2),
        .np_epoch_tag(np_epoch_tag), .lease_cycles(lease_cycles),
        .x0(x0), .x1(x1), .x2(x2), .x3(x3),
        .lam00(lam00), .lam01(lam01), .lam11(lam11),
        .sig00(sig00), .sig01(sig01), .sig11(sig11),
        .mu0(mu0), .mu1(mu1),
        .q_max(q_max), .tof_ps(tof_ps), .seed_override_val(seed_override_val),
        .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),
        .state_out(state_out), .outcome_out(outcome_out),
        .pi_residual_out(pi_residual_out), .np_scar_mask_out(np_scar_mask_out),
        .epoch_tag_out(epoch_tag_out), .quad_energy_out(quad_energy_out),
        .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)
    );

    reg  spi_sclk = 1'b0, spi_mosi = 1'b0, spi_cs_n = 1'b1;
    wire spi_miso, top_actuate_5v;
    svingdor_gf27_hpis_spi_top u_top (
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

    task spi_xfer_360(input [359:0] tx_frame, output [95:0] rx_miso);
        integer b;
        begin
            rx_miso = 96'd0;
            spi_cs_n = 1'b0;
            #2;
            for (b = 359; b >= 0; b = b - 1) begin
                spi_mosi = tx_frame[b];
                #2 spi_sclk = 1'b1;
                if (b >= 264) rx_miso[b - 264] = spi_miso;
                #2 spi_sclk = 1'b0;
            end
            step_clk(); step_clk(); step_clk();
            #2 spi_cs_n = 1'b1;
            step_clk(); step_clk(); step_clk(); step_clk(); step_clk();
        end
    endtask

    reg [95:0]  miso_word;
    reg [359:0] spi_f1, spi_f2, spi_probe;

    initial begin
        #1 por_rst_n = 1'b0;
        #1;
        if (state_out !== 8'h3C || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
            $fatal(1, "Reset safety failed at por_rst_n=0: got %h", state_out);
        end
        step_clk();
        #4 por_rst_n = 1'b1;
        step_clk(); step_clk();

        // 1. Kalibreringsramme over 360-bits SPI-topp (starter i kald 0x3C HOLD)
        spi_f1 = {
            32'd100, 32'd120000, 32'hA53C_9E37, 32'd70001,
            16'd21, 16'd808, 16'h2D14, 16'd8,
            8'd12, 8'd12, 8'd7, 8'hF9,
            8'd4, 8'd1, 8'd4,
            8'd5, 8'd1, 8'd5,
            8'd2, 8'hFE,
            8'd0, 8'd2, 8'd0, 8'd2,
            8'h04, 8'h06, 8'h05,
            16'b0000_0010_1100_0001
        };
        spi_xfer_360(spi_f1, miso_word);
        if (miso_word[95:88] !== 8'h3C || top_actuate_5v !== 1'b0) begin
            $fatal(1, "SPI cold-POR HOLD failed: got %h", miso_word[95:88]);
        end

        // Steg dut eksakt 1 gang (eval_valid=1 kun 1 klokke) for å rulle frem til samme neste epoketag som u_top:
        np_epoch_tag = 16'h2D14;
        seq_tick = 32'd1;
        eval_valid = 1'b1;
        step_clk();
        eval_valid = 1'b0;

        // 2. Ramme 2 over SPI med oppdatert epoch_tag (0xBC5F) + p_authorize_open=1 + hpis_permit=1 -> REALIZED!
        spi_f2 = {
            32'd100, 32'd120000, 32'hA53C_9E37, 32'd70002,
            16'd21, 16'd808, epoch_tag_out, 16'd8,
            8'd12, 8'd12, 8'd7, 8'hF9,
            8'd4, 8'd1, 8'd4,
            8'd5, 8'd1, 8'd5,
            8'd2, 8'hFE,
            8'd0, 8'd2, 8'd0, 8'd2,
            8'h04, 8'h06, 8'h05,
            16'b0000_0010_1101_0001
        };
        spi_xfer_360(spi_f2, miso_word);
        if (top_actuate_5v !== 1'b1) $fatal(1, "SPI 360-bit REALIZED OPEN failed!");

        // 3. Sub-syklus (< 1 clk) kombinatorisk kutt på diode_reverse_leak / ext_kill_in uten klokkeflanke!
        #1 ext_kill_in = 1'b1;
        #1;
        if (top_actuate_5v !== 1'b0 || state_out !== 8'h00) begin
            $fatal(1, "Sub-cycle ext_kill_in cut failed!");
        end

        $display("[TB C153 PASS] Core + 360-bit SPI top verified.");
        $finish;
    end
endmodule

`default_nettype wire
