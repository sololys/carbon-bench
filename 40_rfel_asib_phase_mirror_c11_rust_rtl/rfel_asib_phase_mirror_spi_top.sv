`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 149 — rfel_asib_phase_mirror_spi_top.sv
// 9-pinners SPI-innpakning for fysisk 48-pinners iCE40UP5K-SG48 P&R + STA (0 DSP)
// med 2-FF CDC på ext_kill_in før FSM (fanout=1), kombinatorisk immediate_fault
// på actuate_5v, og 1-bits tx_loaded uten SB_GB-tap.
// =============================================================================

module rfel_asib_phase_mirror_spi_top (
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
    reg [255:0] rx_shift;
    reg [255:0] rx_latched;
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

    wire [7:0]         state_w, dir_w;
    wire signed [31:0] pt_w, pv_w;
    wire signed [63:0] rt_w, rv_w;
    wire [15:0]        mv_w;
    wire               core_actuate_5v;
    wire               immediate_fault = ext_kill_in || !por_rst_n;

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cs_sync     <= 3'b111;
            rx_latched  <= {16'd1441, 16'd1441, 32'd50000, 8'd34, 8'd1, 16'd0, 16'd0, 32'd293150, 32'd293150, 16'd1400, 16'd1400, 40'd0, 8'b01100000};
            eval_pulse  <= 1'b0;
            tx_snapshot <= {8'h3C, 88'd0};
        end else begin
            cs_sync     <= {cs_sync[1:0], spi_cs_n};
            eval_pulse  <= 1'b0;
            if (!cs_sync[2] && cs_sync[1]) begin
                rx_latched <= rx_shift;
                eval_pulse <= 1'b1;
            end
            tx_snapshot <= {state_w, dir_w, mv_w, pt_w[15:0], rt_w[15:0], pv_w[15:0], rv_w[15:0]};
        end
    end

    always @(posedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            rx_shift <= {16'd1441, 16'd1441, 32'd50000, 8'd34, 8'd1, 16'd0, 16'd0, 32'd293150, 32'd293150, 16'd1400, 16'd1400, 40'd0, 8'b01100000};
        end else if (!spi_cs_n) begin
            rx_shift <= {rx_shift[254:0], spi_mosi};
        end
    end

    rfel_asib_phase_mirror_sluice u_core (
        .clk                (clk_24mhz),
        .por_rst_n          (por_rst_n),
        .eval_valid         (eval_pulse),
        .ext_kill_in        (ext_kill_sync),
        .l01_key_raw        (l01_key_raw),
        .bom_mass_sum_kg    (rx_latched[255:240]),
        .declared_mass_kg   (rx_latched[239:224]),
        .rated_energy_wh    (rx_latched[223:192]),
        .claimed_wh_per_kg  (rx_latched[191:184]),
        .collar_trap_lim    (rx_latched[183:176]),
        .pressure_kpag      (rx_latched[175:160]),
        .bus_measured_mv    (rx_latched[159:144]),
        .temp_min_mk        (rx_latched[143:112]),
        .temp_max_mk        (rx_latched[111:80]),
        .v_cell_min_mv      ({{16{rx_latched[79]}}, rx_latched[79:64]}),
        .v_cell_max_mv      ({{16{rx_latched[63]}}, rx_latched[63:48]}),
        .seq_tick           ({16'd0, rx_latched[47:32]}),
        .cand_id            ({20'd0, rx_latched[31:20]}),
        .wit_id             ({20'd0, rx_latched[19:8]}),
        .spill_tray_wet     (rx_latched[7]),
        .drain_valve_closed (rx_latched[6]),
        .lid_bolts_torqued  (rx_latched[5]),
        .service_lockout_sw (rx_latched[4]),
        .contactor_prev     (rx_latched[3]),
        .precharge_ready    (rx_latched[2]),
        .wal_synced         (rx_latched[1]),
        .state_out          (state_w),
        .bms_dir_out        (dir_w),
        .p_temp_mk_out      (pt_w),
        .r_temp_mk_out      (rt_w),
        .p_volt_mv_out      (pv_w),
        .r_volt_mv_out      (rv_w),
        .actuate_5v         (core_actuate_5v),
        .voltage_mv_out     (mv_w)
    );

    assign actuate_5v = core_actuate_5v && !immediate_fault;

    wire spi_frame_rst = !por_rst_n || spi_cs_n;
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
