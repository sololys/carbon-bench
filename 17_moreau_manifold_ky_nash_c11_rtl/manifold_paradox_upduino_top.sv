`timescale 1ns / 1ps
`default_nettype none

module manifold_paradox_upduino_top (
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

    // 2-FF SPI synchronizers & byte-aligned 200-bit (25B) command / 96-bit (12B) telemetry
    reg [2:0]   cs_sync;
    reg [2:0]   sck_sync;
    reg [1:0]   mosi_sync;
    reg [199:0] rx_sh;
    reg [84:0]  telem_q;
    reg [95:0]  tx_sh;
    reg         step_pulse_q;
    reg         load_tx_q;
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
            step_pulse_q <= 1'b0;
            load_tx_q    <= 1'b0;
        end else begin
            cs_sync      <= {cs_sync[1:0], spi_cs_n};
            sck_sync     <= {sck_sync[1:0], spi_sck};
            mosi_sync    <= {mosi_sync[0], spi_mosi};
            step_pulse_q <= cs_rise;
            load_tx_q    <= step_pulse_q;
        end
    end

    wire [7:0]         port_verdict, kart_id_ut;
    wire               gate_open, kill_laas, trap_laas;
    wire signed [31:0] u_ut_1, u_ut_2, u_ut_3;
    wire [31:0]        g_ut, aktiv_g;
    wire [63:0]        pi_rosetta, pi_godel;
    wire signed [63:0] pi_loschmidt;

    always @(posedge clk_12m or negedge rst_l01_btn_n) begin
        if (!rst_l01_btn_n) begin
            rx_sh       <= 200'd0;
            telem_q     <= 85'd0;
            tx_sh       <= 96'd0;
            gate_open_q <= 1'b0;
            verdict_q   <= 8'h3C;
        end else begin
            if (cs_act && sck_rise) begin
                rx_sh <= {rx_sh[198:0], mosi_sync[1]};
            end
            // Sample combinatorial sluice outputs unconditionally; load_tx_q captures right after step_pulse_q
            telem_q <= {kart_id_ut, u_ut_1[12:0], g_ut,
                        pi_rosetta[9:0], pi_loschmidt[11:0], pi_godel[9:0]};
            if (step_pulse_q) begin
                gate_open_q <= gate_open;
                verdict_q   <= port_verdict;
            end
            if (load_tx_q) begin
                tx_sh <= {verdict_q, telem_q[84:77], gate_open_q, kill_laas, trap_laas, telem_q[76:0]};
            end else if (cs_act && sck_fall) begin
                tx_sh <= {tx_sh[94:0], 1'b0};
            end
        end
    end

    assign spi_miso      = cs_act ? tx_sh[95] : 1'b0;
    assign gate_open_pin = gate_open_q && !kill_laas && !trap_laas;

    manifold_paradox_sluice u_sluice (
        .clk                  (clk_12m),
        .rst_n                (rst_l01_btn_n),
        .step_en              (step_pulse_q),
        .l01_kill_reset       (rx_sh[0]),
        .l01_trap_clear       (rx_sh[1]),
        .min_u1               (-32'sd100),
        .min_u2               (-32'sd100),
        .min_u3               (-32'sd100),
        .max_u1               ( 32'sd100),
        .max_u2               ( 32'sd100),
        .max_u3               ( 32'sd100),
        .kart_id_inn          ({6'd0, rx_sh[3:2]}),
        .u_inn_1              ({{20{rx_sh[15]}},  rx_sh[15:4]}),
        .u_inn_2              ({{20{rx_sh[27]}},  rx_sh[27:16]}),
        .u_inn_3              ({{20{rx_sh[39]}},  rx_sh[39:28]}),
        .g_inn                (rx_sh[71:40]),
        .kraft_f1             ({{20{rx_sh[83]}},  rx_sh[83:72]}),
        .kraft_f2             ({{20{rx_sh[95]}},  rx_sh[95:84]}),
        .kraft_f3             ({{20{rx_sh[107]}}, rx_sh[107:96]}),
        .overlap_aktiv        (rx_sh[108]),
        .u_nabo_1             ({{20{rx_sh[120]}}, rx_sh[120:109]}),
        .u_nabo_2             ({{20{rx_sh[132]}}, rx_sh[132:121]}),
        .u_nabo_3             ({{20{rx_sh[144]}}, rx_sh[144:133]}),
        .intervensjon_dekning ({26'd0, rx_sh[150:145]}),
        .speil_billett        (rx_sh[182:151]),
        .speil_puls_ok        (rx_sh[183]),
        .arbeid_w             ({{27{rx_sh[188]}}, rx_sh[188:184]}),
        .fri_energi_df        ({{27{rx_sh[193]}}, rx_sh[193:189]}),
        .slettede_biter       ({29'd0, rx_sh[196:194]}),
        .commit_kutt_tillatt  (rx_sh[197]),
        .indre_paastand_open  (rx_sh[198]),
        .w_ext_ok             (rx_sh[199]),
        .port_verdict         (port_verdict),
        .gate_open            (gate_open),
        .kart_id_ut           (kart_id_ut),
        .u_ut_1               (u_ut_1),
        .u_ut_2               (u_ut_2),
        .u_ut_3               (u_ut_3),
        .g_ut                 (g_ut),
        .pi_rosetta           (pi_rosetta),
        .pi_loschmidt         (pi_loschmidt),
        .pi_godel             (pi_godel),
        .aktiv_g              (aktiv_g),
        .kill_laas            (kill_laas),
        .trap_laas            (trap_laas)
    );

    assign led_g_n = !(verdict_q == 8'hA5);
    assign led_b_n = !(verdict_q == 8'h3C);
    assign led_r_n = !(kill_laas || trap_laas);

endmodule

`default_nettype wire
