`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 150 — dw3000_tdd_guard_spi_top.sv (Revidert v1.1)
// 288-bits SPI-innpakning med full 32-bits seq_tick, 16-bits lease_cycles,
// nøytral kald-POR HOLD-vektor (ingen falsk oppstarts-KILL!), 2-FF CDC på
// ext_kill_in, kombinatorisk immediate_fault på actuate_5v og 1-bits tx_loaded.
// =============================================================================

module dw3000_tdd_guard_spi_top (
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
    // Kald-POR hvilevektor (288 bit): GUARD_G (phase=1), lock=1, sts=1, aclr=50,
    // guard=12000, tr_sw=1000, min=426, max=8525, hard=17050, lease=4, lim=2 -> hviler i HOLD (0x3C)!
    localparam [287:0] POR_SAFE_HOLD_FRAME = {
        40'd0, 40'd0,
        32'd12000, 16'd1000,
        16'd426, 16'd8525, 16'd17050, 16'd4,
        8'd50, 8'd2,
        32'd0, 16'd0, 16'd0,
        10'd0, 2'd1, 1'b0, 1'b0, 1'b1, 1'b1
    };

    reg [287:0] rx_shift;
    reg [287:0] rx_latched;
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
    wire [31:0]        net_w;
    wire signed [63:0] r_w;
    wire [15:0]        mv_w;
    wire               core_actuate_5v;
    wire               immediate_fault = ext_kill_in || !por_rst_n;

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cs_sync     <= 3'b111;
            rx_latched  <= POR_SAFE_HOLD_FRAME;
            eval_pulse  <= 1'b0;
            tx_snapshot <= {8'h3C, 88'd0};
        end else begin
            cs_sync     <= {cs_sync[1:0], spi_cs_n};
            eval_pulse  <= 1'b0;
            if (!cs_sync[2] && cs_sync[1]) begin
                rx_latched <= rx_shift;
                eval_pulse <= 1'b1;
            end
            tx_snapshot <= {state_w, dir_w, mv_w, net_w, r_w[31:0]};
        end
    end

    always @(posedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            rx_shift <= POR_SAFE_HOLD_FRAME;
        end else if (!spi_cs_n) begin
            rx_shift <= {rx_shift[286:0], spi_mosi};
        end
    end

    dw3000_tdd_guard_sluice u_core (
        .clk                    (clk_24mhz),
        .por_rst_n              (por_rst_n),
        .eval_valid             (eval_pulse),
        .ext_kill_in            (ext_kill_sync),
        .l01_key_raw            (l01_key_raw),
        .t_tx_ticks             (rx_latched[287:248]),
        .t_rx_ticks             (rx_latched[247:208]),
        .tdd_guard_ticks        (rx_latched[207:176]),
        .tr_switch_ticks        (rx_latched[175:160]),
        .min_standoff_ticks     ({16'd0, rx_latched[159:144]}),
        .max_flight_ticks       ({16'd0, rx_latched[143:128]}),
        .hard_kill_flight_ticks ({16'd0, rx_latched[127:112]}),
        .lease_cycles           (rx_latched[111:96]),
        .aclr_db                (rx_latched[95:88]),
        .guard_trap_lim         (rx_latched[87:80]),
        .seq_tick               (rx_latched[79:48]),
        .cand_id                ({16'd0, rx_latched[47:32]}),
        .wit_id                 ({16'd0, rx_latched[31:16]}),
        .tdd_phase              (rx_latched[5:4]),
        .pa_tx_en               (rx_latched[3]),
        .lna_rx_en              (rx_latched[2]),
        .carrier_lock_ok        (rx_latched[1]),
        .sts_quality_ok         (rx_latched[0]),
        .state_out              (state_w),
        .tdd_dir_out            (dir_w),
        .net_flight_out         (net_w),
        .r_ticks_out            (r_w),
        .actuate_5v             (core_actuate_5v),
        .voltage_mv_out         (mv_w)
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
