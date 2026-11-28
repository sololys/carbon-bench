`timescale 1ns / 1ps
`default_nettype none

module moreau_nash_upduino_top (
    input  wire       clk_12m,
    input  wire       rst_l01_btn_n,
    input  wire       spi_cs_n,
    input  wire       spi_sck,
    input  wire       spi_mosi,
    output wire       spi_miso,
    output wire       gate_open_pin,
    output wire       led_g_n,
    output wire       led_b_n,
    output wire       led_r_n
);

    // 2-FF SPI pin synchronizers (eliminates async-to-clk_12m bleed into sluice)
    reg [2:0] cs_sync;
    reg [2:0] sck_sync;
    reg [1:0] mosi_sync;

    reg [163:0] rx_sh;
    reg [163:0] cmd_q;
    reg [63:0]  tx_sh;
    reg         cs_rise_q;
    reg         step_pulse_q;
    reg         gate_open_q;
    reg [7:0]   verdict_q;

    wire cs_act   = !cs_sync[2];
    wire cs_rise  = (cs_sync[2:1] == 2'b01);
    wire sck_rise = (sck_sync[2:1] == 2'b01);
    wire sck_fall = (sck_sync[2:1] == 2'b10);

    always @(posedge clk_12m or negedge rst_l01_btn_n) begin
        if (!rst_l01_btn_n) begin
            cs_sync      <= 3'b111;
            sck_sync     <= 3'b000;
            mosi_sync    <= 2'b00;
            cs_rise_q    <= 1'b0;
            step_pulse_q <= 1'b0;
        end else begin
            cs_sync      <= {cs_sync[1:0], spi_cs_n};
            sck_sync     <= {sck_sync[1:0], spi_sck};
            mosi_sync    <= {mosi_sync[0], spi_mosi};
            cs_rise_q    <= cs_rise;
            step_pulse_q <= cs_rise_q;
        end
    end

    wire [7:0]         port_verdict;
    wire               gate_open;
    wire signed [31:0] x_ut_x, x_ut_y, x_ut_z;
    wire [31:0]        klokke_syklus;
    wire               kill_laas, trap_laas;

    always @(posedge clk_12m or negedge rst_l01_btn_n) begin
        if (!rst_l01_btn_n) begin
            rx_sh       <= 164'd0;
            cmd_q       <= 164'd0;
            tx_sh       <= 64'd0;
            gate_open_q <= 1'b0;
            verdict_q   <= 8'h3C;
        end else begin
            if (cs_act && sck_rise) begin
                rx_sh <= {rx_sh[162:0], mosi_sync[1]};
            end
            if (cs_rise) begin
                cmd_q <= rx_sh;
            end
            if (step_pulse_q) begin
                gate_open_q <= gate_open;
                verdict_q   <= port_verdict;
                tx_sh       <= {port_verdict, gate_open, kill_laas, trap_laas, 5'd0, x_ut_x[15:0], klokke_syklus};
            end else if (cs_act && sck_fall) begin
                tx_sh <= {tx_sh[62:0], 1'b0};
            end
        end
    end

    assign spi_miso      = cs_act ? tx_sh[63] : 1'b0;
    assign gate_open_pin = gate_open_q && !kill_laas && !trap_laas;

    moreau_nash_mirror_sluice u_sluice (
        .clk            (clk_12m),
        .rst_n          (rst_l01_btn_n),
        .step_en        (step_pulse_q),
        .l01_kill_reset (cmd_q[0]),
        .l01_trap_clear (cmd_q[1]),
        .min_x          (-32'sd100),
        .min_y          (-32'sd100),
        .min_z          (-32'sd100),
        .max_x          ( 32'sd100),
        .max_y          ( 32'sd100),
        .max_z          ( 32'sd100),
        .x_naa_x        ({{16{cmd_q[17]}}, cmd_q[17:2]}),
        .x_naa_y        ({{16{cmd_q[33]}}, cmd_q[33:18]}),
        .x_naa_z        ({{16{cmd_q[49]}}, cmd_q[49:34]}),
        .kraft_fx       ({{16{cmd_q[65]}}, cmd_q[65:50]}),
        .kraft_fy       ({{16{cmd_q[81]}}, cmd_q[81:66]}),
        .kraft_fz       ({{16{cmd_q[97]}}, cmd_q[97:82]}),
        .speil_kandidat (cmd_q[129:98]),
        .pakke_syklus   (cmd_q[161:130]),
        .speil_puls_ok  (cmd_q[162]),
        .w_ext_ok       (cmd_q[163]),
        .port_verdict   (port_verdict),
        .gate_open      (gate_open),
        .x_ut_x         (x_ut_x),
        .x_ut_y         (x_ut_y),
        .x_ut_z         (x_ut_z),
        .klokke_syklus  (klokke_syklus),
        .kill_laas      (kill_laas),
        .trap_laas      (trap_laas)
    );

    assign led_g_n = !(verdict_q == 8'hA5);
    assign led_b_n = !(verdict_q == 8'h3C);
    assign led_r_n = !(kill_laas || trap_laas);

endmodule

`default_nettype wire
