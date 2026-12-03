`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 154 — ddb_gibbs_duhem_mxene_spi_top.sv (v1.0)
// 344-bits SPI-innpakning på 9 fysiske Lattice iCE40UP5K-SG48-pinner (UPduino v3.1)
// med nøytral kald-POR HOLD-vektor, 2-FF CDC på ext_kill_in og 96-bits MISO-retur.
// =============================================================================

module ddb_gibbs_duhem_mxene_spi_top (
    input  wire clk_24mhz,
    input  wire por_rst_n,
    input  wire ext_kill_in,
    input  wire l01_key_raw,
    input  wire spi_sclk,
    input  wire spi_mosi,
    input  wire spi_cs_n,
    output wire spi_miso,
    output wire actuate_5v
);
    // 344-bits kald-POR hvilevektor:
    // [343:312] temp_mk = 298150, [311:280] seq_tick = 0
    // [279:264] cand_id = 0, [263:248] wit_id = 0
    // [247:232] na2so4_mmol_kg = 200, [231:216] phi_a_pm = 793, [215:200] phi_b_pm = 753
    // [199:184] gd_tol = 80, [183:168] p_n2_kpa = 200, [167:152] c_n2_min_umol = 800
    // [151:136] ph_centi = 700, [135:120] lease_cycles = 4
    // [119:104] ln_gam_a_milli = -807 (16'hFCD9), [103:88] ln_gam_b_milli = -981 (16'hFC2B)
    // [87:72]   mxene_pot_mv_agcl = -300 (16'hFED4)
    // [71:64] channel_id = 0, [63:56] trap_lim = 2, [55:48] m_a_deci = 1, [47:40] m_b_deci = 2
    // [39:32] m_salt_deci = 2, [31:24] free_fluoride_ppm = 0, [23:16] gde_overpressure_kpa = 15
    // [15:0]  flags = 16'h0005 (anaerobic_ok=1, nh3_scrubber_ok=1)
    localparam [343:0] POR_SAFE_HOLD_FRAME = {
        32'd298150, 32'd0,
        16'd0, 16'd0,
        16'd200, 16'd793, 16'd753,
        16'd80, 16'd200, 16'd800,
        16'd700, 16'd4,
        16'hFCD9, 16'hFC2B,
        16'hFED4,
        8'd0, 8'd2, 8'd1, 8'd2,
        8'd2, 8'd0, 8'd15,
        16'h0005
    };

    reg [343:0] rx_shift;
    reg [343:0] rx_latched;
    reg [95:0]  tx_snapshot;
    reg [95:0]  tx_shift;
    reg         tx_loaded = 1'b0;
    reg         eval_pulse;
    reg [2:0]   cs_sync;
    reg         ext_kill_s0, ext_kill_sync;

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            ext_kill_s0   <= 1'b0;
            ext_kill_sync <= 1'b0;
        end else begin
            ext_kill_s0   <= ext_kill_in;
            ext_kill_sync <= ext_kill_s0;
        end
    end

    wire [7:0]  state_w, outc_w;
    wire [15:0] pi_w, scar_w, msat_w, mv_w;
    wire [31:0] gd_w, n2_w;
    wire        core_actuate_5v;
    wire        immediate_fault = ext_kill_in || (!por_rst_n);

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cs_sync     <= 3'b111;
            rx_latched  <= POR_SAFE_HOLD_FRAME;
            eval_pulse  <= 1'b0;
            tx_snapshot <= {8'h3C, 8'h00, 16'd0, 16'd0, 16'd0, 32'd0};
        end else begin
            cs_sync    <= {cs_sync[1:0], spi_cs_n};
            eval_pulse <= 1'b0;
            if ((!cs_sync[2]) && cs_sync[1]) begin
                rx_latched <= rx_shift;
                eval_pulse <= 1'b1;
            end
            tx_snapshot <= {state_w, outc_w, mv_w, scar_w, msat_w ^ pi_w, gd_w ^ n2_w};
        end
    end

    always @(posedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            rx_shift <= POR_SAFE_HOLD_FRAME;
        end else if (!spi_cs_n) begin
            rx_shift <= {rx_shift[342:0], spi_mosi};
        end
    end

    ddb_gibbs_duhem_mxene_sluice u_core (
        .clk                      (clk_24mhz),
        .por_rst_n                (por_rst_n),
        .eval_valid               (eval_pulse),
        .ext_kill_in              (ext_kill_sync),
        .l01_key_raw              (l01_key_raw),
        .anaerobic_ok             (rx_latched[0]),
        .gde_meniscus_ok          (rx_latched[1]),
        .nh3_scrubber_ok          (rx_latched[2]),
        .claim_dc_mag_shield      (rx_latched[3]),
        .has_mumetal_or_zfc_liner (rx_latched[4]),
        .claim_direct_open        (rx_latched[5]),
        .authorize_open           (rx_latched[6]),
        .force_illegal_open       (rx_latched[7]),
        .hpis_permit              (rx_latched[8]),
        .wal_committed            (rx_latched[9]),
        .channel_id               (rx_latched[71:64]),
        .trap_lim                 (rx_latched[63:56]),
        .m_a_deci                 (rx_latched[55:48]),
        .m_b_deci                 (rx_latched[47:40]),
        .m_salt_deci              (rx_latched[39:32]),
        .free_fluoride_ppm        (rx_latched[31:24]),
        .gde_overpressure_kpa     (rx_latched[23:16]),
        .na2so4_mmol_kg           (rx_latched[247:232]),
        .phi_a_pm                 (rx_latched[231:216]),
        .phi_b_pm                 (rx_latched[215:200]),
        .gd_tol                   (rx_latched[199:184]),
        .p_n2_kpa                 (rx_latched[183:168]),
        .c_n2_min_umol            (rx_latched[167:152]),
        .ph_centi                 (rx_latched[151:136]),
        .lease_cycles             (rx_latched[135:120]),
        .ln_gam_a_milli           ($signed(rx_latched[119:104])),
        .ln_gam_b_milli           ($signed(rx_latched[103:88])),
        .mxene_pot_mv_agcl         ($signed(rx_latched[87:72])),
        .temp_mk                  (rx_latched[343:312]),
        .seq_tick                 (rx_latched[311:280]),
        .cand_id                  ({16'd0, rx_latched[279:264]}),
        .wit_id                   ({16'd0, rx_latched[263:248]}),
        .state_out                (state_w),
        .outcome_out              (outc_w),
        .pi_residual_out          (pi_w),
        .chem_scar_mask_out       (scar_w),
        .m_sat_mmol_out           (msat_w),
        .gd_residual_out          (gd_w),
        .n2_scaled_lhs_out        (n2_w),
        .actuate_5v               (core_actuate_5v),
        .voltage_mv_out           (mv_w)
    );

    assign actuate_5v = core_actuate_5v && (!immediate_fault);

    wire spi_frame_rst = (!por_rst_n) || spi_cs_n;
    always @(negedge spi_sclk or posedge spi_frame_rst) begin
        if (spi_frame_rst) begin
            tx_loaded <= 1'b0;
        end else begin
            tx_loaded <= 1'b1;
        end
    end

    always @(negedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            tx_shift <= 96'd0;
        end else if (!spi_cs_n) begin
            tx_shift <= (!tx_loaded) ? {tx_snapshot[94:0], 1'b0} : {tx_shift[94:0], 1'b0};
        end
    end
    assign spi_miso = (!tx_loaded) ? tx_snapshot[95] : tx_shift[95];

endmodule

`default_nettype wire
