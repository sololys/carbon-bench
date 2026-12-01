/* ============================================================================
 * carbon-bench // Cell 23 — upduino_rawpacket_top.sv
 * UPduino v3.1 (iCE40UP5K-SG48) Top-Level Wrapper for 512B RawPacket Sluice
 *
 * Pinout & Safety Architecture:
 *   - Internal 24.00 MHz SB_HFOSC (CLKHF_DIV = "0b01"), or clk_24m_in in SIM
 *   - Slave SPI Mode 0 on Bank 2 (Pins 2/3/4/6 — avoids NOR Flash 14..17):
 *     streams 512 bytes (4,096 bits) directly into pkt_bram[0..255], triggers
 *     audit_start on exact bit_count == 4096 at CS_N rising edge, and shifts
 *     out 32-bit telemetry {8'hA5, verdict[7:0], fault_mask[15:0]} on MISO.
 *   - Pin 25: Physical Level 01 key-switch recovery (two-step -> HOLD 0x3C)
 *   - Pin 28: Sub-cycle async copper E-stop (async_kill_n == 0 cuts Pin 27
 *     combinatorially to 0.00 V within ~8 ns and latches hardware kill)
 *   - Pin 27: Optocoupler / safety relay driver (OPEN 0xA5 && !estop -> HIGH)
 *   - Pins 39/40/41: SB_RGBA_DRV status LEDs
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module upduino_rawpacket_top (
`ifdef SIM
    input  wire clk_24m_in,
`endif
    input  wire spi_sck,
    input  wire spi_mosi,
    input  wire spi_cs_n,
    output wire spi_miso,

    input  wire l01_key_switch_in,
    input  wire async_kill_n,

    output wire gate_actuate_pin,
    output wire led_r,
    output wire led_g,
    output wire led_b
);

    wire clk;
`ifdef SIM
    assign clk = clk_24m_in;
`else
    SB_HFOSC #(
        .CLKHF_DIV("0b01") /* 24.00 MHz */
    ) u_hfosc (
        .CLKHFPU(1'b1),
        .CLKHFEN(1'b1),
        .CLKHF(clk)
    );
`endif

    /* Power-on reset (16 cycles) */
    reg [3:0] por_cnt = 4'd0;
    wire      rst_n   = &por_cnt;
    always_ff @(posedge clk) begin
        if (!rst_n) por_cnt <= por_cnt + 4'd1;
    end

    /* 2-FF synchronizers for SPI, Level 01 key switch, and async E-stop latch */
    reg [2:0] sck_sync, cs_sync;
    reg [1:0] mosi_sync, l01_sync, kill_sync;
    reg       estop_latched;
    reg       frame_err;
    reg [15:0] lease_cnt;
    reg       lease_alive_q;

    wire sck_rise = (sck_sync[2:1] == 2'b01);
    wire sck_fall = (sck_sync[2:1] == 2'b10);
    wire cs_fall  = (cs_sync[2:1]  == 2'b10);
    wire cs_rise  = (cs_sync[2:1]  == 2'b01);
    wire cs_active = !cs_sync[1];

    /* 512-byte (4,096-bit) SPI Mode 0 packet streamer into pkt_bram[0..255] */
    reg [12:0] bit_cnt;
    reg [7:0]  byte_sr;
    reg [7:0]  even_byte;
    reg        pkt_wr_en;
    reg [7:0]  pkt_wr_addr;
    reg [15:0] pkt_wr_data;
    reg        audit_start;
    reg [31:0] miso_sr;

    wire        core_busy;
    wire        core_done;
    wire [7:0]  core_verdict;
    wire [15:0] core_faults;
    wire        core_kill_latched;
    wire        core_trap_latched;

    wire [7:0] next_byte = {byte_sr[6:0], mosi_sync[1]};

    /* Pure SB_DFFES sub-cycle E-stop capture (zero $aldff mix; hands off once estop_latched & 2-FF clear) */
    reg subcycle_kill_q = 1'b0;
    always_ff @(posedge clk or negedge async_kill_n) begin
        if (!async_kill_n)
            subcycle_kill_q <= 1'b1;
        else if (estop_latched && kill_sync[1])
            subcycle_kill_q <= 1'b0;
    end

    /* Synchronous domain reads ONLY 2-FF synchronized kill_sync[1] & subcycle_kill_q (zero raw pin fanout!) */
    wire sync_copper_kill = (!kill_sync[1]) || subcycle_kill_q;
    wire l01_recovery_en  = l01_sync[1] && (!sync_copper_kill);
    wire ext_kill_active  = sync_copper_kill || estop_latched || frame_err;
    wire [7:0] eff_verdict = ext_kill_active ? 8'h00 : core_verdict;
    wire runt_err_pulse   = cs_rise && (!sync_copper_kill) && (
                                core_busy
                                    ? (bit_cnt != 13'd0 && bit_cnt != 13'd32)
                                    : (bit_cnt != 13'd0 && bit_cnt != 13'd32 && bit_cnt != 13'd4096)
                            );
    reg  core_ext_kill_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sck_sync      <= 3'b000;
            cs_sync       <= 3'b111;
            mosi_sync     <= 2'b00;
            l01_sync      <= 2'b00;
            kill_sync     <= 2'b11;
            estop_latched <= 1'b0;
            frame_err     <= 1'b0;
            core_ext_kill_q <= 1'b0;
            lease_cnt     <= 16'd0;
            lease_alive_q <= 1'b0;
            bit_cnt       <= 13'd0;
            byte_sr       <= 8'd0;
            even_byte     <= 8'd0;
            pkt_wr_en     <= 1'b0;
            pkt_wr_addr   <= 8'd0;
            pkt_wr_data   <= 16'd0;
            audit_start   <= 1'b0;
            miso_sr       <= 32'hA53C_0000;
        end else begin
            sck_sync    <= {sck_sync[1:0],  spi_sck};
            cs_sync     <= {cs_sync[1:0],   spi_cs_n};
            mosi_sync   <= {mosi_sync[0],   spi_mosi};
            l01_sync    <= {l01_sync[0],    l01_key_switch_in};
            kill_sync   <= {kill_sync[0],   async_kill_n};
            pkt_wr_en       <= 1'b0;
            audit_start     <= 1'b0;
            core_ext_kill_q <= sync_copper_kill || runt_err_pulse;

            if (sync_copper_kill) begin
                estop_latched <= 1'b1;
            end else if (core_done && (core_verdict == 8'h3C) && l01_recovery_en) begin
                /* Clears ONLY after verified monotonic 512B SHA-256 packet under physical L01 key! */
                estop_latched <= 1'b0;
                frame_err     <= 1'b0;
            end

            if (runt_err_pulse) begin
                frame_err <= 1'b1;
            end

            if (cs_fall) begin
                bit_cnt <= 13'd0;
                miso_sr <= {8'hA5, eff_verdict, core_faults};
            end else if (cs_active && sck_rise) begin
                byte_sr <= next_byte;
                if (bit_cnt < 13'd4097) begin
                    bit_cnt <= bit_cnt + 13'd1;
                end
                if (!core_busy && !audit_start && bit_cnt[2:0] == 3'd7 && bit_cnt < 13'd4096) begin
                    if (bit_cnt[3] == 1'b0) begin
                        even_byte <= next_byte;
                    end else begin
                        pkt_wr_en   <= 1'b1;
                        pkt_wr_addr <= bit_cnt[11:4];
                        pkt_wr_data <= {next_byte, even_byte};
                    end
                end
            end else if (cs_active && sck_fall) begin
                miso_sr <= {miso_sr[30:0], 1'b0};
            end else if (cs_rise) begin
                if (bit_cnt == 13'd4096 && !core_busy && (!ext_kill_active || l01_recovery_en)) begin
                    audit_start <= 1'b1;
                end
            end

            if (ext_kill_active || core_kill_latched || core_trap_latched) begin
                lease_cnt     <= 16'd0;
                lease_alive_q <= 1'b0;
            end else if (core_done && (core_verdict == 8'hA5)) begin
                lease_cnt     <= 16'hFFFF;
                lease_alive_q <= 1'b1;
            end else if (lease_cnt != 16'd0) begin
                lease_cnt     <= lease_cnt - 16'd1;
                lease_alive_q <= (lease_cnt != 16'd1);
            end
        end
    end

    assign spi_miso = cs_active ? miso_sr[31] : 1'b0;

    etor_rawpacket_bram_sluice u_sluice (
        .clk               (clk),
        .rst_n             (rst_n),
        .pkt_wr_en         (pkt_wr_en),
        .pkt_wr_addr       (pkt_wr_addr),
        .pkt_wr_data       (pkt_wr_data),
        .audit_start       (audit_start),
        .ext_kill_in       (core_ext_kill_q),
        .l01_physical_reset(l01_sync[1]),
        .busy              (core_busy),
        .audit_done        (core_done),
        .verdict_out       (core_verdict),
        .fault_mask_out    (core_faults),
        .kill_latched_out  (core_kill_latched),
        .trap_latched_out  (core_trap_latched)
    );

    /* Sub-cycle combinational async_kill_n cut (~8 ns copper path to Pin 27) */
    wire open_authorized = (core_verdict == 8'hA5) && lease_alive_q &&
                           !core_kill_latched && !core_trap_latched && !ext_kill_active;
    assign gate_actuate_pin = open_authorized && async_kill_n && (!subcycle_kill_q);

    wire st_kill = (core_verdict == 8'h00) || core_kill_latched || ext_kill_active || !async_kill_n;
    wire st_open = gate_actuate_pin;
    wire st_hold = !st_kill && !st_open;

`ifdef SIM
    assign led_r = !st_kill;
    assign led_g = !st_open;
    assign led_b = !st_hold;
`else
    SB_RGBA_DRV #(
        .CURRENT_MODE("0b1"),
        .RGB0_CURRENT("0b000001"),
        .RGB1_CURRENT("0b000001"),
        .RGB2_CURRENT("0b000001")
    ) u_rgba (
        .CURREN  (1'b1),
        .RGBLEDEN(1'b1),
        .RGB0PWM (st_open),
        .RGB1PWM (st_hold),
        .RGB2PWM (st_kill),
        .RGB0    (led_g),
        .RGB1    (led_b),
        .RGB2    (led_r)
    );
`endif

endmodule

`default_nettype wire
