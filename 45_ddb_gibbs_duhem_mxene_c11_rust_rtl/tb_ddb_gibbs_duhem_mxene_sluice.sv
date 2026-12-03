`default_nettype none
`timescale 1ns/1ps

module tb_ddb_gibbs_duhem_mxene_sluice;
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg               eval_valid = 1'b0;
    reg               ext_kill_in = 1'b0;
    reg               l01_key_raw = 1'b0;
    reg               anaerobic_ok = 1'b1;
    reg               gde_meniscus_ok = 1'b0;
    reg               nh3_scrubber_ok = 1'b1;
    reg               claim_dc_mag_shield = 1'b0;
    reg               has_mumetal_or_zfc_liner = 1'b0;
    reg               claim_direct_open = 1'b0;
    reg               authorize_open = 1'b0;
    reg               force_illegal_open = 1'b0;
    reg               hpis_permit = 1'b1;
    reg               wal_committed = 1'b1;
    reg        [7:0]  channel_id = 8'd2;
    reg        [7:0]  trap_lim = 8'd2;
    reg        [7:0]  m_a_deci = 8'd1;
    reg        [7:0]  m_b_deci = 8'd2;
    reg        [7:0]  m_salt_deci = 8'd1;
    reg        [7:0]  free_fluoride_ppm = 8'd0;
    reg        [7:0]  gde_overpressure_kpa = 8'd15;
    reg        [15:0] na2so4_mmol_kg = 16'd150;
    reg        [15:0] phi_a_pm = 16'd793;
    reg        [15:0] phi_b_pm = 16'd753;
    reg        [15:0] gd_tol = 16'd80;
    reg        [15:0] p_n2_kpa = 16'd200;
    reg        [15:0] c_n2_min_umol = 16'd800;
    reg        [15:0] ph_centi = 16'd700;
    reg        [15:0] lease_cycles = 16'd4;
    reg signed [15:0] ln_gam_a_milli = -16'sd807;
    reg signed [15:0] ln_gam_b_milli = -16'sd981;
    reg signed [15:0] mxene_pot_mv_agcl = -16'sd300;
    reg        [31:0] temp_mk = 32'd298150;
    reg        [31:0] seq_tick = 32'd1;
    reg        [31:0] cand_id = 32'd21;
    reg        [31:0] wit_id = 32'd808;

    wire [7:0]  state_out, outcome_out;
    wire [15:0] pi_residual_out, chem_scar_mask_out, m_sat_mmol_out, voltage_mv_out;
    wire [31:0] gd_residual_out, n2_scaled_lhs_out;
    wire        actuate_5v;

    ddb_gibbs_duhem_mxene_sluice dut (
        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid),
        .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw),
        .anaerobic_ok(anaerobic_ok), .gde_meniscus_ok(gde_meniscus_ok),
        .nh3_scrubber_ok(nh3_scrubber_ok), .claim_dc_mag_shield(claim_dc_mag_shield),
        .has_mumetal_or_zfc_liner(has_mumetal_or_zfc_liner),
        .claim_direct_open(claim_direct_open), .authorize_open(authorize_open),
        .force_illegal_open(force_illegal_open), .hpis_permit(hpis_permit),
        .wal_committed(wal_committed),
        .channel_id(channel_id), .trap_lim(trap_lim),
        .m_a_deci(m_a_deci), .m_b_deci(m_b_deci), .m_salt_deci(m_salt_deci),
        .free_fluoride_ppm(free_fluoride_ppm), .gde_overpressure_kpa(gde_overpressure_kpa),
        .na2so4_mmol_kg(na2so4_mmol_kg), .phi_a_pm(phi_a_pm), .phi_b_pm(phi_b_pm),
        .gd_tol(gd_tol), .p_n2_kpa(p_n2_kpa), .c_n2_min_umol(c_n2_min_umol),
        .ph_centi(ph_centi), .lease_cycles(lease_cycles),
        .ln_gam_a_milli(ln_gam_a_milli), .ln_gam_b_milli(ln_gam_b_milli),
        .mxene_pot_mv_agcl(mxene_pot_mv_agcl),
        .temp_mk(temp_mk), .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),
        .state_out(state_out), .outcome_out(outcome_out),
        .pi_residual_out(pi_residual_out), .chem_scar_mask_out(chem_scar_mask_out),
        .m_sat_mmol_out(m_sat_mmol_out), .gd_residual_out(gd_residual_out),
        .n2_scaled_lhs_out(n2_scaled_lhs_out), .actuate_5v(actuate_5v),
        .voltage_mv_out(voltage_mv_out)
    );

    reg  spi_sclk = 1'b0, spi_mosi = 1'b0, spi_cs_n = 1'b1;
    wire spi_miso, top_actuate_5v;
    ddb_gibbs_duhem_mxene_spi_top u_top (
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

    task spi_xfer_344(input [343:0] tx_frame, output [95:0] rx_miso);
        integer b;
        begin
            rx_miso = 96'd0;
            spi_cs_n = 1'b0;
            #2;
            for (b = 343; b >= 0; b = b - 1) begin
                spi_mosi = tx_frame[b];
                #2 spi_sclk = 1'b1;
                if (b >= 248) rx_miso[b - 248] = spi_miso;
                #2 spi_sclk = 1'b0;
            end
            step_clk(); step_clk(); step_clk();
            #2 spi_cs_n = 1'b1;
            step_clk(); step_clk(); step_clk(); step_clk(); step_clk();
        end
    endtask

    reg [95:0]  miso_word;
    reg [343:0] spi_f1, spi_f2;

    initial begin
        #1 por_rst_n = 1'b0;
        #1;
        if (state_out !== 8'h3C || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
            $fatal(1, "Reset safety failed at por_rst_n=0: got %h", state_out);
        end
        step_clk();
        #4 por_rst_n = 1'b1;
        step_clk(); step_clk();

        // 1. Kalibreringsramme over 344-bits SPI-topp -> starter i 0x3C HOLD
        spi_f1 = {
            32'd298150, 32'd50001,
            16'd21, 16'd808,
            16'd150, 16'd793, 16'd753,
            16'd80, 16'd200, 16'd800,
            16'd700, 16'd8,
            16'hFCD9, 16'hFC2B,
            16'hFED4,
            8'd0, 8'd2, 8'd1, 8'd2,
            8'd1, 8'd0, 8'd15,
            16'b0000_0011_0100_0101
        };
        spi_xfer_344(spi_f1, miso_word);
        if (miso_word[95:88] !== 8'h3C || top_actuate_5v !== 1'b0) begin
            $fatal(1, "SPI cold-POR HOLD failed: got %h", miso_word[95:88]);
        end

        // 2. Ramme 2 over SPI med authorize_open=1 + hpis_permit=1 + wal_committed=1 -> REALIZED OPEN (5V)!
        spi_f2 = {
            32'd298150, 32'd50002,
            16'd21, 16'd808,
            16'd150, 16'd793, 16'd753,
            16'd80, 16'd200, 16'd800,
            16'd700, 16'd8,
            16'hFCD9, 16'hFC2B,
            16'hFED4,
            8'd0, 8'd2, 8'd1, 8'd2,
            8'd1, 8'd0, 8'd15,
            16'b0000_0011_0100_0101
        };
        spi_xfer_344(spi_f2, miso_word);
        if (top_actuate_5v !== 1'b1) $fatal(1, "SPI 344-bit REALIZED OPEN failed!");

        // 3. Sub-syklus (< 1 clk) kombinatorisk kutt på ext_kill_in uten klokkeflanke!
        #1 ext_kill_in = 1'b1;
        #1;
        if (top_actuate_5v !== 1'b0 || state_out !== 8'h00) begin
            $fatal(1, "Sub-cycle ext_kill_in cut failed!");
        end

        $display("[TB C154 PASS] Core + 344-bit SPI top verified.");
        $finish;
    end
endmodule

`default_nettype wire
