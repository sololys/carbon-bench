/* ============================================================================
 * carbon-bench // Cell 22 — dw3000_spi_rx_framer.sv
 * Synthesizable 22-Byte (176-Bit) SPI Mode 0 Slave Framer & MISO Telemetry
 * Single 24.00 MHz Clock Domain with 2-FF Synchronizers & Bit-Serial CRC-16-CCITT
 *
 * Big-Endian 22-Byte MOSI Frame (176 bits, CPOL=0, CPHA=0, MSB-first):
 *   Bytes  0..1  (16b) : MAGIC == 16'h4B59 ("KY")
 *   Byte   2     ( 8b) : FLAGS {5'b00000, key_clear_req, phase_b_sig_ok, sts_auth_ok}
 *                        (non-zero reserved bits 7..3 rejected as spi_frame_err!)
 *   Bytes  3..7  (40b) : t_tx_ticks[39:0]
 *   Bytes  8..12 (40b) : t_rx_ticks[39:0]
 *   Bytes 13..18 (48b) : epoch_in[47:0]
 *   Byte  19     ( 8b) : w_ext_tag[7:0] (0x00 = absent W_ext -> HOLD)
 *   Bytes 20..21 (16b) : CRC-16-CCITT (poly=0x1021, init=0xFFFF, residue==0x0000)
 *
 * Big-Endian 22-Byte MISO Telemetry Snapshot (latched on CS_N falling edge):
 *   Bytes  0..1  (16b) : 16'h4B59 ("KY")
 *   Byte   2     ( 8b) : verdict_in[7:0] (0x3C HOLD, 0xA5 OPEN, 0x5A TRAP, 0x00 KILL)
 *   Byte   3     ( 8b) : {4'b0000, spi_err_sticky, trap_in, kill_in, open_in}
 *   Bytes  4..8  (40b) : net_flight_ticks_in[39:0]
 *   Bytes  9..14 (48b) : last_epoch_in[47:0]
 *   Bytes 15..18 (32b) : valid_frame_cnt_in[31:0]
 *   Bytes 19..21 (24b) : 24'hA5_5A_3C framing tail
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module dw3000_spi_rx_framer (
    input  wire         clk_24mhz,
    input  wire         rst_n,

    // External SPI Mode 0 pins (SCK <= 4 MHz against 24 MHz oversampling clock)
    input  wire         spi_cs_n,
    input  wire         spi_sck,
    input  wire         spi_mosi,
    output logic        spi_miso,

    // Telemetry inputs from dw3000_l3_gate for MISO readback
    input  wire         open_in,
    input  wire         kill_in,
    input  wire         trap_in,
    input  wire [7:0]   verdict_in,
    input  wire [39:0]  net_flight_ticks_in,
    input  wire [47:0]  last_epoch_in,
    input  wire [31:0]  valid_frame_cnt_in,

    // Validated outputs to dw3000_l3_gate
    output logic        measurement_valid,
    output logic        key_clear_req,
    output logic [39:0] t_tx_ticks,
    output logic [39:0] t_rx_ticks,
    output logic        sts_auth_ok,
    output logic        phase_b_sig_ok,
    output logic [47:0] epoch_in,
    output logic [7:0]  w_ext_tag,
    output logic        spi_frame_err,
    output logic        spi_err_sticky
);

    // 2-stage synchronizers + 3rd edge-detect FF in 24 MHz domain
    logic [2:0] cs_sync, sck_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk_24mhz or negedge rst_n) begin
        if (!rst_n) begin
            cs_sync   <= 3'b111;
            sck_sync  <= 3'b000;
            mosi_sync <= 2'b00;
        end else begin
            cs_sync   <= {cs_sync[1:0], spi_cs_n};
            sck_sync  <= {sck_sync[1:0], spi_sck};
            mosi_sync <= {mosi_sync[0],  spi_mosi};
        end
    end

    wire cs_active = !cs_sync[1];
    wire cs_fall   = cs_sync[2] && (!cs_sync[1]);
    wire cs_rise   = (!cs_sync[2]) && cs_sync[1];
    wire sck_rise  = (!sck_sync[2]) && sck_sync[1];
    wire sck_fall  = sck_sync[2] && (!sck_sync[1]);
    wire mosi_bit  = mosi_sync[1];

    // Payload shift register holds first 160 bits (Bytes 0..19); CRC16 covers all 176 bits
    logic [159:0] payload_reg;
    logic [175:0] miso_shift;
    logic [15:0]  crc16_reg;
    logic [8:0]   bit_cnt;

    wire crc_inv = crc16_reg[15] ^ mosi_bit;

    wire [175:0] miso_snapshot = {
        16'h4B59,
        verdict_in,
        {4'b0000, spi_err_sticky, trap_in, kill_in, open_in},
        net_flight_ticks_in,
        last_epoch_in,
        valid_frame_cnt_in,
        24'hA5_5A_3C
    };

    always_ff @(posedge clk_24mhz or negedge rst_n) begin
        if (!rst_n) begin
            payload_reg       <= 160'd0;
            miso_shift        <= 176'd0;
            crc16_reg         <= 16'hFFFF;
            bit_cnt           <= 9'd0;
            spi_miso          <= 1'b0;
            measurement_valid <= 1'b0;
            key_clear_req     <= 1'b0;
            t_tx_ticks        <= 40'd0;
            t_rx_ticks        <= 40'd0;
            sts_auth_ok       <= 1'b0;
            phase_b_sig_ok    <= 1'b0;
            epoch_in          <= 48'd0;
            w_ext_tag         <= 8'd0;
            spi_frame_err     <= 1'b0;
            spi_err_sticky    <= 1'b0;
        end else begin
            measurement_valid <= 1'b0;
            key_clear_req     <= 1'b0;
            spi_frame_err     <= 1'b0;

            if (cs_fall) begin
                bit_cnt    <= 9'd0;
                crc16_reg  <= 16'hFFFF;
                miso_shift <= {miso_snapshot[174:0], 1'b0};
                spi_miso   <= miso_snapshot[175];
            end else if (cs_active) begin
                if (sck_rise) begin
                    if (bit_cnt < 9'd160) begin
                        payload_reg <= {payload_reg[158:0], mosi_bit};
                    end
                    if (bit_cnt < 9'd176) begin
                        crc16_reg <= {crc16_reg[14:0], 1'b0} ^ (crc_inv ? 16'h1021 : 16'h0000);
                    end
                    bit_cnt <= (bit_cnt == 9'd511) ? 9'd511 : (bit_cnt + 9'd1);
                end
                if (sck_fall) begin
                    spi_miso   <= miso_shift[175];
                    miso_shift <= {miso_shift[174:0], 1'b0};
                end
            end else if (cs_rise) begin
                spi_miso <= 1'b0;
                // Read-only poll option: 0 clock pulses keeps state untouched
                if (bit_cnt == 9'd0) begin
                    // No-op empty CS pulse
                end else if ((bit_cnt == 9'd176) &&
                             (payload_reg[159:144] == 16'h4B59) &&
                             (payload_reg[143:139] == 5'b00000) &&
                             (crc16_reg == 16'h0000)) begin
                    sts_auth_ok       <= payload_reg[136];
                    phase_b_sig_ok    <= payload_reg[137];
                    key_clear_req     <= payload_reg[138];
                    t_tx_ticks        <= payload_reg[135:96];
                    t_rx_ticks        <= payload_reg[95:56];
                    epoch_in          <= payload_reg[55:8];
                    w_ext_tag         <= payload_reg[7:0];
                    measurement_valid <= 1'b1;
                    spi_err_sticky    <= 1'b0;
                end else begin
                    key_clear_req  <= 1'b0;
                    spi_frame_err  <= 1'b1;
                    spi_err_sticky <= 1'b1;
                end
            end else begin
                spi_miso <= 1'b0;
            end
        end
    end

endmodule
`default_nettype wire
