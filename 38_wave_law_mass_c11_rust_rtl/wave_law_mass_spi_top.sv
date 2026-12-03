`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 147 — wave_law_mass_spi_top.sv
// 9-pinners SPI-innpakning med 2-FF CDC på ext_kill_in før FSM (fanout=1),
// kombinatorisk immediate_fault på actuate_5v, og 1-bits tx_loaded uten SB_GB-tap.
// =============================================================================

module wave_law_mass_spi_top (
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
    reg [319:0] rx_shift;
    reg [319:0] rx_latched;
    reg [95:0]  tx_snapshot;
    reg [95:0]  tx_shift;
    reg         tx_loaded;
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

    wire [7:0]  state_w;
    wire [1:0]  sign_w;
    wire [63:0] mag_w;
    wire [15:0] mv_w;
    wire        core_actuate_5v;
    wire        immediate_fault = ext_kill_in || !por_rst_n;

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cs_sync     <= 3'b111;
            rx_latched  <= {260'd0, 16'd1, 44'd0}; // cut_trap_lim = 1 -> kald oppstarts-HOLD!
            eval_pulse  <= 1'b0;
            tx_snapshot <= {8'h3C, 88'd0};
        end else begin
            cs_sync     <= {cs_sync[1:0], spi_cs_n};
            eval_pulse  <= 1'b0;
            if (!cs_sync[2] && cs_sync[1]) begin
                rx_latched <= rx_shift;
                eval_pulse <= 1'b1;
            end
            tx_snapshot <= {state_w, 6'd0, sign_w, mv_w, mag_w};
        end
    end

    always @(posedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            rx_shift <= {260'd0, 16'd1, 44'd0};
        end else if (!spi_cs_n) begin
            rx_shift <= {rx_shift[318:0], spi_mosi};
        end
    end

    wave_law_mass_sluice u_core (
        .clk            (clk_24mhz),
        .por_rst_n      (por_rst_n),
        .eval_valid     (eval_pulse),
        .ext_kill_in    (ext_kill_sync),
        .l01_key_raw    (l01_key_raw),
        .m0             (rx_latched[319:288]),
        .m1             (rx_latched[287:256]),
        .m2             (rx_latched[255:224]),
        .m3             (rx_latched[223:192]),
        .cut_1          (rx_latched[191:160]),
        .cut_2          (rx_latched[159:128]),
        .cut_3          (rx_latched[127:96]),
        .cut_4          (rx_latched[95:64]),
        .belnap_t       (rx_latched[63:62]),
        .belnap_f       (rx_latched[61:60]),
        .cut_trap_lim   (rx_latched[59:44]),
        .seq_tick       ({12'd0, rx_latched[43:24]}),
        .cand_id        ({20'd0, rx_latched[23:12]}),
        .wit_id         ({20'd0, rx_latched[11:0]}),
        .state_out      (state_w),
        .m2_sign_out    (sign_w),
        .m2_mag_out     (mag_w),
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
            tx_shift <= 96'd0;
        end else if (!spi_cs_n) begin
            tx_shift <= (!tx_loaded) ? {tx_snapshot[94:0], 1'b0} : {tx_shift[94:0], 1'b0};
        end
    end
    assign spi_miso = (!tx_loaded) ? tx_snapshot[95] : tx_shift[95];

endmodule
`default_nettype wire
