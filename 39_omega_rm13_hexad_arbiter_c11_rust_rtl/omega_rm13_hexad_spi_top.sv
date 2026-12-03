`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 148 — omega_rm13_hexad_spi_top.sv
// 9-pinners SPI-innpakning med 2-FF CDC på ext_kill_in før FSM (fanout=1),
// kombinatorisk immediate_fault på actuate_5v, og 1-bits tx_loaded uten SB_GB-tap.
// =============================================================================

module omega_rm13_hexad_spi_top (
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
    reg [87:0] rx_shift;
    reg [87:0] rx_latched;
    reg [31:0] tx_snapshot;
    reg [31:0] tx_shift;
    reg        tx_loaded = 1'b0;
    reg        eval_pulse;
    reg [2:0]  cs_sync;
    reg        ext_kill_s0, ext_kill_sync;

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            ext_kill_s0   <= 1'b0;
            ext_kill_sync <= 1'b0;
        end else begin
            ext_kill_s0   <= ext_kill_in;
            ext_kill_sync <= ext_kill_s0;
        end
    end

    wire [7:0]  state_w;
    wire [7:0]  fmask_w;
    wire [15:0] mv_w;
    wire        core_actuate_5v;
    wire        immediate_fault = ext_kill_in || !por_rst_n;

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cs_sync     <= 3'b111;
            rx_latched  <= {{6{8'h3C}}, 32'd0, 8'd0};
            eval_pulse  <= 1'b0;
            tx_snapshot <= {8'h3C, 24'd0};
        end else begin
            cs_sync     <= {cs_sync[1:0], spi_cs_n};
            eval_pulse  <= 1'b0;
            if (!cs_sync[2] && cs_sync[1]) begin
                rx_latched <= rx_shift;
                eval_pulse <= 1'b1;
            end
            tx_snapshot <= immediate_fault ? {8'h00, 8'h80, 16'd0} : {state_w, fmask_w, mv_w};
        end
    end

    always @(posedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            rx_shift <= {{6{8'h3C}}, 32'd0, 8'd0};
        end else if (!spi_cs_n) begin
            rx_shift <= {rx_shift[86:0], spi_mosi};
        end
    end

    omega_rm13_hexad_arbiter u_core (
        .clk            (clk_24mhz),
        .por_rst_n      (por_rst_n),
        .eval_valid     (eval_pulse),
        .ext_kill_in    (ext_kill_sync),
        .l01_key_raw    (l01_key_raw),
        .wit_valid      (rx_latched[0]),
        .seq_tick       (rx_latched[39:8]),
        .ch_147_state   (rx_latched[47:40]),
        .ch_146_state   (rx_latched[55:48]),
        .ch_145_state   (rx_latched[63:56]),
        .ch_144_state   (rx_latched[71:64]),
        .ch_143_state   (rx_latched[79:72]),
        .ch_142_state   (rx_latched[87:80]),
        .state_out      (state_w),
        .fault_mask_out (fmask_w),
        .actuate_5v     (core_actuate_5v),
        .voltage_mv_out (mv_w)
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
            tx_shift <= 32'd0;
        end else if (!spi_cs_n) begin
            tx_shift <= (!tx_loaded) ? {tx_snapshot[30:0], 1'b0} : {tx_shift[30:0], 1'b0};
        end
    end
    assign spi_miso = (!tx_loaded) ? tx_snapshot[31] : tx_shift[31];

endmodule
`default_nettype wire
