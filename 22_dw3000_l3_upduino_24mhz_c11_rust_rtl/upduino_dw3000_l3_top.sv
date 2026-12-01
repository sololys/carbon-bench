/* ============================================================================
 * carbon-bench // Cell 22 — upduino_dw3000_l3_top.sv
 * Physical UPduino v3.1 (Lattice iCE40UP5K-SG48) Top-Level @ 24.00 MHz
 *
 * Connects:
 *   1. On-chip 24.00 MHz SB_HFOSC (CLKHF_DIV="0b01", zero solder-jumper needed)
 *   2. 2-FF reset & Level 01 key synchronizers + sub-cycle SB_DFFES E-stop
 *   3. dw3000_spi_rx_framer (22-byte Big-Endian Mode 0 SPI + CRC-16-CCITT + MISO)
 *   4. dw3000_l3_gate (40-bit 63.8976 GHz ToF sluice, 8525-tick 20.00 m radius)
 *   5. Galvanic primary optocoupler gate output + SB_RGBA_DRV onboard RGB LED
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module upduino_dw3000_l3_top #(
    parameter logic [39:0] MIN_FLIGHT_TICKS     = 40'd1,
    parameter logic [39:0] MAX_FLIGHT_TICKS     = 40'd8525,
    parameter logic [39:0] T_TURNAROUND_TICKS   = 40'd19169280,
    parameter logic [23:0] LEASE_TIMEOUT_CYCLES = 24'd2400000
) (
`ifdef SIM
    input  wire sim_clk_24mhz,
`endif
    // Physical active-low inputs (internal pull-up enabled in .pcf)
    input  wire rst_n_pin,           // Pin 10: Bench / POR reset (active-low)
    input  wire l01_key_clear_n_pin, // Pin 25: Level 01 physical key-switch (active-low)
    input  wire async_kill_n_pin,    // Pin 28: Level 01 copper E-stop (active-low)

    // Clean Bank 2 SPI Mode 0 Slave (Pins 2, 3, 4, 6 — zero Flash 14..17 clash!)
    input  wire spi_cs_n,            // Pin 2
    input  wire spi_sck,             // Pin 3
    input  wire spi_mosi,            // Pin 4
    output wire spi_miso,            // Pin 6

    // Primary-side galvanic optocoupler & oscilloscope trigger outputs (Primary GND)
    output wire optocoupler_open_pin,// Pin 27: Primary 5V/3.3V opto drive (Osc CH3)
    output wire kill_crowbar_pin,    // Pin 31: Active-high KILL/TRAP snubber indicator
    output wire trap_latched_pin,    // Pin 32: Active-high permanent TRAP scope trigger
    output wire spi_err_pin,         // Pin 34: Active-high sticky SPI CRC/frame error

    // Dedicated iCE40UP5K-SG48 open-drain RGB sink pins via SB_RGBA_DRV
    output wire led_rgb0_g,          // Pin 39: Green = OPEN (0xA5)
    output wire led_rgb1_b,          // Pin 40: Blue  = HOLD (0x3C)
    output wire led_rgb2_r           // Pin 41: Red   = KILL (0x00) / TRAP (0x5A)
);

    // 1. 24.00 MHz System Clock (48 MHz SB_HFOSC / 2)
    wire clk_24mhz;
`ifdef SIM
    assign clk_24mhz = sim_clk_24mhz;
`else
    SB_HFOSC #(
        .CLKHF_DIV("0b01")
    ) u_hfosc_24mhz (
        .CLKHFPU (1'b1),
        .CLKHFEN (1'b1),
        .CLKHF   (clk_24mhz)
    );
`endif

    // 2. Cold POR (never re-triggered by rst_n_pin) + series 2-FF rst_pin_sync
    logic [2:0] por_cnt = 3'b000;
    wire        por_rst_n = &por_cnt;
    always_ff @(posedge clk_24mhz) begin
        if (!por_rst_n)
            por_cnt <= por_cnt + 3'd1;
    end

    logic [1:0] rst_pin_sync = 2'b00;
    always_ff @(posedge clk_24mhz) begin
        if (!por_rst_n)
            rst_pin_sync <= 2'b00;
        else
            rst_pin_sync <= {rst_pin_sync[0], rst_n_pin};
    end
    wire rst_n = por_rst_n && rst_pin_sync[1];

    // 3. Synchronize physical Level 01 inputs (cold POR only so rst_n_pin never masks E-stop)
    logic [1:0] key_clear_n_sync  = 2'b11;
    logic [1:0] async_kill_n_sync = 2'b11;
    always_ff @(posedge clk_24mhz) begin
        if (!por_rst_n) begin
            key_clear_n_sync  <= 2'b11;
            async_kill_n_sync <= 2'b11;
        end else begin
            key_clear_n_sync  <= {key_clear_n_sync[0],  l01_key_clear_n_pin};
            async_kill_n_sync <= {async_kill_n_sync[0], async_kill_n_pin};
        end
    end
    wire l01_hw_key_clear = !key_clear_n_sync[1];

    // 4. Interconnect wires between SPI Framer and L3 Sluice Core
    wire        measurement_valid_w;
    wire        key_clear_req_w;
    wire [39:0] t_tx_ticks_w;
    wire [39:0] t_rx_ticks_w;
    wire        sts_auth_ok_w;
    wire        phase_b_sig_ok_w;
    wire [47:0] epoch_in_w;
    wire [7:0]  w_ext_tag_w;
    wire        spi_frame_err_w;
    wire        spi_err_sticky_w;

    wire        open_w;
    wire        kill_w;
    wire        trap_w;
    wire [7:0]  verdict_w;
    wire [39:0] net_flight_ticks_w;
    wire [47:0] last_epoch_w;
    wire [31:0] valid_frame_cnt_w;

    // Sub-cycle E-stop FF (pure SB_DFFES; forces u_l3_gate into TRAP even if L01 key is held low,
    // and hands off ONLY after trap_w is latched inside u_l3_gate & 2-FF release is clean!)
    logic subcycle_kill_q = 1'b0;
    always_ff @(posedge clk_24mhz or negedge async_kill_n_pin) begin
        if (!async_kill_n_pin)
            subcycle_kill_q <= 1'b1;
        else if (trap_w && async_kill_n_sync[1])
            subcycle_kill_q <= 1'b0;
    end
    wire gate_async_kill_n = async_kill_n_sync[1] && (!subcycle_kill_q);

    dw3000_spi_rx_framer u_spi_framer (
        .clk_24mhz           (clk_24mhz),
        .rst_n               (rst_n),
        .spi_cs_n            (spi_cs_n),
        .spi_sck             (spi_sck),
        .spi_mosi            (spi_mosi),
        .spi_miso            (spi_miso),
        .open_in             (open_w),
        .kill_in             (kill_w),
        .trap_in             (trap_w),
        .verdict_in          (verdict_w),
        .net_flight_ticks_in (net_flight_ticks_w),
        .last_epoch_in       (last_epoch_w),
        .valid_frame_cnt_in  (valid_frame_cnt_w),
        .measurement_valid   (measurement_valid_w),
        .key_clear_req       (key_clear_req_w),
        .t_tx_ticks          (t_tx_ticks_w),
        .t_rx_ticks          (t_rx_ticks_w),
        .sts_auth_ok         (sts_auth_ok_w),
        .phase_b_sig_ok      (phase_b_sig_ok_w),
        .epoch_in            (epoch_in_w),
        .w_ext_tag           (w_ext_tag_w),
        .spi_frame_err       (spi_frame_err_w),
        .spi_err_sticky      (spi_err_sticky_w)
    );

    dw3000_l3_gate #(
        .MIN_FLIGHT_TICKS     (MIN_FLIGHT_TICKS),
        .MAX_FLIGHT_TICKS     (MAX_FLIGHT_TICKS),
        .T_TURNAROUND_TICKS   (T_TURNAROUND_TICKS),
        .LEASE_TIMEOUT_CYCLES (LEASE_TIMEOUT_CYCLES)
    ) u_l3_gate (
        .clk_24mhz            (clk_24mhz),
        .rst_n                (por_rst_n),
        .measurement_valid    (measurement_valid_w),
        .spi_frame_err        (spi_frame_err_w),
        .async_kill_n         (gate_async_kill_n),
        .l01_hw_key_clear     (l01_hw_key_clear),
        .key_clear_req        (key_clear_req_w),
        .t_tx_ticks           (t_tx_ticks_w),
        .t_rx_ticks           (t_rx_ticks_w),
        .sts_auth_ok          (sts_auth_ok_w),
        .phase_b_sig_ok       (phase_b_sig_ok_w),
        .epoch_in             (epoch_in_w),
        .w_ext_tag            (w_ext_tag_w),
        .open_out             (open_w),
        .kill_active_out      (kill_w),
        .trap_latched_out     (trap_w),
        .verdict_out          (verdict_w),
        .net_flight_ticks_out (net_flight_ticks_w),
        .last_epoch_out       (last_epoch_w),
        .valid_frame_cnt_out  (valid_frame_cnt_w)
    );

    // 5. Primary-side physical pins (combinational async_kill_n_pin clamp for <10 ns cut!)
    assign optocoupler_open_pin = open_w && async_kill_n_pin && (!subcycle_kill_q);
    assign kill_crowbar_pin     = kill_w || (!async_kill_n_pin) || subcycle_kill_q;
    assign trap_latched_pin     = trap_w || subcycle_kill_q;
    assign spi_err_pin          = spi_err_sticky_w;

    // 6. Onboard RGB LED via hard IP constant-current driver (pins 39, 40, 41)
    wire rgb_green_en = optocoupler_open_pin && (verdict_w == 8'hA5);
    wire rgb_red_en   = kill_crowbar_pin || trap_latched_pin;
    wire rgb_blue_en  = (!rgb_green_en) && (!rgb_red_en);

`ifdef SIM
    assign led_rgb0_g = ~rgb_green_en;
    assign led_rgb1_b = ~rgb_blue_en;
    assign led_rgb2_r = ~rgb_red_en;
`else
    SB_RGBA_DRV #(
        .CURRENT_MODE ("0b1"),
        .RGB0_CURRENT ("0b000001"),
        .RGB1_CURRENT ("0b000001"),
        .RGB2_CURRENT ("0b000001")
    ) u_rgba_drv (
        .CURREN   (1'b1),
        .RGBLEDEN (1'b1),
        .RGB0PWM  (rgb_green_en),
        .RGB1PWM  (rgb_blue_en),
        .RGB2PWM  (rgb_red_en),
        .RGB0     (led_rgb0_g),
        .RGB1     (led_rgb1_b),
        .RGB2     (led_rgb2_r)
    );
`endif

endmodule
`default_nettype wire
