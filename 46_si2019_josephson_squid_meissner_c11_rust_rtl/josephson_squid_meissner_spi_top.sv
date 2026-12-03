`timescale 1ns/1ps
`default_nettype none

/*
 * Cell 46 — Physical iCE40UP5K-SG48 SPI & Optical PoF Top Wrapper (192-bit frame)
 */

module josephson_squid_meissner_spi_top (
    input  wire clk_12mhz,
    input  wire rst_n,
    input  wire ext_kill_n,
    input  wire spi_cs_n,
    input  wire spi_sck,
    input  wire spi_mosi,
    output wire spi_miso,
    output wire gate_5v_en,
    output wire crowbar_dump_en,
    output wire led_hold,
    output wire led_trap
);

    reg [2:0] sck_sync;
    reg [2:0] csn_sync;
    reg [1:0] mosi_sync;

    always @(posedge clk_12mhz or negedge rst_n) begin
        if (!rst_n) begin
            sck_sync  <= 3'b000;
            csn_sync  <= 3'b111;
            mosi_sync <= 2'b00;
        end else begin
            sck_sync  <= {sck_sync[1:0], spi_sck};
            csn_sync  <= {csn_sync[1:0], spi_cs_n};
            mosi_sync <= {mosi_sync[0], spi_mosi};
        end
    end

    wire sck_rise = (sck_sync[2:1] == 2'b01);
    wire sck_fall = (sck_sync[2:1] == 2'b10);
    wire csn_fall = (csn_sync[2:1] == 2'b10);
    wire csn_rise = (csn_sync[2:1] == 2'b01);
    wire csn_low  = ~csn_sync[1];

    reg [191:0] rx_shreg;
    reg [63:0]  tx_shreg;
    reg [7:0]   bit_cnt;
    reg         step_pulse;

    wire [7:0]  core_state;
    wire [15:0] core_mv;
    wire        core_actuate;
    wire        core_crowbar;
    wire [15:0] core_pi;
    wire [7:0]  core_scar;
    wire [7:0]  core_fault;
    wire [21:0] core_beta;

    always @(posedge clk_12mhz or negedge rst_n) begin
        if (!rst_n) begin
            rx_shreg   <= 192'd0;
            tx_shreg   <= 64'd0;
            bit_cnt    <= 8'd0;
            step_pulse <= 1'b0;
        end else begin
            step_pulse <= 1'b0;
            if (csn_fall) begin
                bit_cnt  <= 8'd0;
                tx_shreg <= {core_state, core_scar, core_fault, core_beta[7:0], core_pi, core_mv};
            end else if (csn_low && sck_rise) begin
                rx_shreg <= {rx_shreg[190:0], mosi_sync[1]};
                bit_cnt  <= bit_cnt + 8'd1;
            end else if (csn_low && sck_fall) begin
                tx_shreg <= {tx_shreg[62:0], 1'b0};
            end else if (csn_rise && (bit_cnt == 8'd192)) begin
                step_pulse <= 1'b1;
            end
        end
    end

    josephson_squid_meissner_sluice u_core (
        .clk            (clk_12mhz),
        .rst_n          (rst_n),
        .ext_kill_in    (~ext_kill_n),
        .step_en        (step_pulse),
        .seq_tick_in    (rx_shreg[191:160]),
        .temp_uk_in     ($signed(rx_shreg[159:128])),
        .freq_khz_in    (rx_shreg[119:96]),
        .shapiro_pv_in  (rx_shreg[93:68]),
        .loop_ph_in     (rx_shreg[67:58]),
        .ic_na_in       (rx_shreg[57:46]),
        .bias_na_in     ($signed(rx_shreg[45:30])),
        .dphi_awb_ns_in ($signed(rx_shreg[29:14])),
        .shapiro_n_in   (rx_shreg[10:8]),
        .flags_in       (rx_shreg[7:0]),
        .state_out      (core_state),
        .voltage_mv_out (core_mv),
        .actuate_5v     (core_actuate),
        .crowbar_out    (core_crowbar),
        .pi_comb_out    (core_pi),
        .scar_mask_out  (core_scar),
        .fault_code_out (core_fault),
        .beta_prod_out  (core_beta)
    );

    assign spi_miso        = csn_low ? tx_shreg[63] : 1'b0;
    assign gate_5v_en      = core_actuate;
    assign crowbar_dump_en = core_crowbar;
    assign led_hold        = (core_state == 8'h3C);
    assign led_trap        = (core_state == 8'h5A);

endmodule

`default_nettype wire
