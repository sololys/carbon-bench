`timescale 1ns / 1ps

module upduino_punkt_bane_top #(
    parameter logic [8:0]  FRISCH_DIV   = 9'd300,   /* 300 clk @ 24.00 MHz == 12.500 us exact */
    parameter logic [17:0] LEASE_CYCLES = 18'd240000 /* 10.00 ms @ 24.00 MHz */
) (
    input  wire rst_n_pin,
    input  wire l01_key_clear_n_pin,
    input  wire async_kill_n_pin,

    input  wire spi_cs_n,
    input  wire spi_sck,
    input  wire spi_mosi,
    output wire spi_miso,

    output wire optocoupler_open_pin,
    output wire kill_crowbar_pin,
    output wire causal_hold_pin,
    output wire spi_err_pin,

    output wire led_rgb0_g,
    output wire led_rgb1_b,
    output wire led_rgb2_r
);
    wire clk_24m;
`ifdef SIM
    reg sim_clk = 1'b0;
    always #20.833 sim_clk = ~sim_clk;
    assign clk_24m = sim_clk;
`else
    SB_HFOSC #(
        .CLKHF_DIV("0b01")
    ) u_hfosc (
        .CLKHFPU(1'b1),
        .CLKHFEN(1'b1),
        .CLKHF(clk_24m)
    );
`endif

    logic [2:0] por_cnt = 3'b000;
    wire        por_rst_n = &por_cnt;
    always_ff @(posedge clk_24m) begin
        if (!por_rst_n) begin
            por_cnt <= por_cnt + 3'd1;
        end
    end

    logic [1:0] rst_pin_sync = 2'b00;
    always_ff @(posedge clk_24m) begin
        if (!por_rst_n) begin
            rst_pin_sync <= 2'b00;
        end else begin
            rst_pin_sync <= {rst_pin_sync[0], rst_n_pin};
        end
    end
    wire logic_rst_n = por_rst_n && rst_pin_sync[1];

    logic [2:0] cs_sync, sck_sync;
    logic [1:0] mosi_sync, key_sync;
    always_ff @(posedge clk_24m) begin
        if (!logic_rst_n) begin
            cs_sync   <= 3'b111;
            sck_sync  <= 3'b000;
            mosi_sync <= 2'b00;
            key_sync  <= 2'b11;
        end else begin
            cs_sync   <= {cs_sync[1:0], spi_cs_n};
            sck_sync  <= {sck_sync[1:0], spi_sck};
            mosi_sync <= {mosi_sync[0], spi_mosi};
            key_sync  <= {key_sync[0], l01_key_clear_n_pin};
        end
    end

    wire cs_rise  = (cs_sync[2:1] == 2'b01);
    wire cs_fall  = (cs_sync[2:1] == 2'b10);
    wire sck_rise = (!cs_sync[1]) && (sck_sync[2:1] == 2'b01);
    wire sck_fall = (!cs_sync[1]) && (sck_sync[2:1] == 2'b10);

    /* 64-bit SPI Mode 0 frame: [tick:16][x1:8][x3:8][op_flags:8][heat_diss:8][crc16:16] */
    logic [63:0] rx_shreg;
    logic [63:0] tx_shreg;
    logic [6:0]  bit_cnt;
    logic [15:0] crc_reg;
    logic        frame_err;
    logic        spi_cmd_stb;
    logic [47:0] cmd_latched;

    wire        [7:0]  gate_state_w;
    wire               actuate_5v_w;
    wire signed [15:0] anchor_x_w;
    wire       [15:0]  seal_cnt_w;
    wire               cand_armed_w;
    wire               kill_latched_w;
    wire       [15:0]  epoch_w;
    wire       [15:0]  core_last_tick_w;
    wire       [31:0]  wal_tag_w;

    wire crc_fb = crc_reg[15] ^ mosi_sync[1];
    wire [15:0] crc_next = {crc_reg[14:0], 1'b0} ^ (crc_fb ? 16'h1021 : 16'h0000);

    always_ff @(posedge clk_24m) begin
        if (!logic_rst_n) begin
            rx_shreg    <= 64'd0;
            tx_shreg    <= 64'd0;
            bit_cnt     <= 7'd0;
            crc_reg     <= 16'hFFFF;
            frame_err   <= 1'b0;
            spi_cmd_stb <= 1'b0;
            cmd_latched <= 48'd0;
        end else begin
            spi_cmd_stb <= 1'b0;
            if (cs_fall) begin
                bit_cnt  <= 7'd0;
                crc_reg  <= 16'hFFFF;
                tx_shreg <= {gate_state_w, 5'd0, cand_armed_w, actuate_5v_w, kill_latched_w, seal_cnt_w, wal_tag_w};
            end else if (sck_rise) begin
                rx_shreg <= {rx_shreg[62:0], mosi_sync[1]};
                crc_reg  <= crc_next;
                if (bit_cnt < 7'd65) begin
                    bit_cnt <= bit_cnt + 7'd1;
                end
            end else if (sck_fall) begin
                tx_shreg <= {tx_shreg[62:0], 1'b0};
            end else if (cs_rise) begin
                if ((bit_cnt == 7'd64) && (crc_reg == 16'h0000)) begin
                    cmd_latched <= rx_shreg[63:16];
                    spi_cmd_stb <= 1'b1;
                    frame_err   <= 1'b0;
                end else begin
                    frame_err   <= 1'b1;
                end
            end
        end
    end

    assign spi_miso = (!cs_sync[1]) ? tx_shreg[63] : 1'b0;

    wire       [15:0]  tick_w     = cmd_latched[47:32];
    wire signed [15:0] x1_w       = {{8{cmd_latched[31]}}, cmd_latched[31:24]};
    wire signed [15:0] x3_w       = {{8{cmd_latched[23]}}, cmd_latched[23:16]};
    wire        [1:0]  cmd_op_w   = cmd_latched[15:14];
    wire               fsync_en   = cmd_latched[13];
    wire               w_ext_en   = cmd_latched[12];
    wire               ghost_en   = cmd_latched[11];
    wire               raw_req_en = cmd_latched[10];
    wire               undo_en    = cmd_latched[9];
    wire               l01_req_en = cmd_latched[8] && (!key_sync[1]);
    wire       [15:0]  heat_w     = {4'd0, cmd_latched[7:4]} << 11;
    wire       [15:0]  diss_w     = {4'd0, cmd_latched[3:0]} << 8;

    logic estop_latched = 1'b0;
    wire  fresh_spi_tick = (tick_w > core_last_tick_w);
    wire  live_hazard    = (!async_kill_n_pin) || frame_err;
    wire  l01_clear_ok   = spi_cmd_stb && l01_req_en && (cmd_op_w == 2'd2) &&
                           fresh_spi_tick && (!live_hazard) && (!ghost_en) &&
                           (!raw_req_en) && (!undo_en);
    wire  core_hazard    = live_hazard || (estop_latched && (!l01_clear_ok));

    always_ff @(posedge clk_24m or negedge async_kill_n_pin) begin
        if (!async_kill_n_pin) begin
            estop_latched <= 1'b1;
        end else if (!por_rst_n) begin
            estop_latched <= 1'b0;
        end else if (l01_clear_ok) begin
            estop_latched <= 1'b0;
        end
    end

    /* Hardware 12.5 us Frisch divider gated off immediately on any external hazard/E-stop */
    logic [8:0] frisch_div_cnt = 9'd0;
    wire        frisch_auto_stb = cand_armed_w && (!spi_cmd_stb) && (!core_hazard) && (frisch_div_cnt == (FRISCH_DIV - 9'd1));
    always_ff @(posedge clk_24m) begin
        if (!logic_rst_n || spi_cmd_stb || core_hazard || (!cand_armed_w)) begin
            frisch_div_cnt <= 9'd0;
        end else if (frisch_div_cnt == (FRISCH_DIV - 9'd1)) begin
            frisch_div_cnt <= 9'd0;
        end else begin
            frisch_div_cnt <= frisch_div_cnt + 9'd1;
        end
    end

    wire       hazard_kill_stb = core_hazard && (!kill_latched_w);
    wire       core_step_en    = spi_cmd_stb || frisch_auto_stb || hazard_kill_stb;
    wire [1:0] core_op_mode    = spi_cmd_stb ? (l01_req_en ? 2'd2 : cmd_op_w) : 2'd1;

    punkt_og_bane_sluice u_core (
        .clk(clk_24m),
        .rst_n(por_rst_n),
        .logic_rst_n(logic_rst_n),
        .step_en(core_step_en),
        .op_mode(core_op_mode),
        .tick_in(tick_w),
        .x0(anchor_x_w),
        .x1(x1_w),
        .x2(x3_w),
        .x3(x3_w),
        .box_limit(16'd100),
        .q_cool_max(16'd2000),
        .t0_shift(2'd1),
        .delta_axes_3b(3'b001),
        .stiefel_mask_3b(3'b111),
        .wave_omega(ghost_en ? -16'sd8 : 16'sd8),
        .wave_k(16'sd8),
        .force_n(16'sd4),
        .paid_diss(diss_w),
        .tau_shift(2'd1),
        .pruned_mask(8'h03),
        .paid_heat_krj(heat_w),
        .w_ext_id(w_ext_en ? 16'h2026 : 16'h0000),
        .wal_fsync_ack(fsync_en),
        .hazard_in(core_hazard),
        .req_raw_readout(raw_req_en),
        .claim_zero_work(1'b0),
        .claim_work_at_rest(1'b0),
        .req_d2_undo(undo_en),
        .ky2_upper_leak(8'd0),
        .l01_token(l01_req_en ? 32'h5249534F : 32'd0),
        .gate_state_out(gate_state_w),
        .actuate_5v_out(actuate_5v_w),
        .anchor_x_out(anchor_x_w),
        .seal_cnt_out(seal_cnt_w),
        .cand_armed_out(cand_armed_w),
        .kill_latched_out(kill_latched_w),
        .epoch_out(epoch_w),
        .last_tick_out(core_last_tick_w),
        .wal_tag_out(wal_tag_w)
    );

    logic [17:0] lease_cnt = 18'd0;
    logic        actuate_5v_d = 1'b0;
    wire         lease_alive = (lease_cnt != 18'd0);
    wire         open_rising_edge = (!actuate_5v_d) && actuate_5v_w;
    wire         valid_lease_hb   = spi_cmd_stb && actuate_5v_w && (cmd_op_w == 2'd1) &&
                                    (!l01_req_en) && fresh_spi_tick && (!core_hazard) &&
                                    (!ghost_en) && (!raw_req_en) && (!undo_en);
    always_ff @(posedge clk_24m) begin
        if (!logic_rst_n) begin
            lease_cnt    <= 18'd0;
            actuate_5v_d <= 1'b0;
        end else begin
            actuate_5v_d <= actuate_5v_w;
            if (core_hazard || kill_latched_w || (!actuate_5v_w)) begin
                lease_cnt <= 18'd0;
            end else if (open_rising_edge || valid_lease_hb) begin
                lease_cnt <= LEASE_CYCLES;
            end else if (lease_alive) begin
                lease_cnt <= lease_cnt - 18'd1;
            end
        end
    end

    wire kill_any  = kill_latched_w || estop_latched || (!async_kill_n_pin);
    wire safe_open = actuate_5v_w && lease_alive && (!kill_any) && (!frame_err);
    wire hold_only = (!kill_any) && (!safe_open);

    assign optocoupler_open_pin = safe_open;
    assign kill_crowbar_pin     = kill_any;
    assign causal_hold_pin      = cand_armed_w && (!kill_any);
    assign spi_err_pin          = frame_err;

    wire led_g_en = safe_open;
    wire led_b_en = hold_only;
    wire led_r_en = kill_any;

`ifdef SIM
    assign led_rgb0_g = ~led_g_en;
    assign led_rgb1_b = ~led_b_en;
    assign led_rgb2_r = ~led_r_en;
`else
    SB_RGBA_DRV #(
        .CURRENT_MODE("0b1"),
        .RGB0_CURRENT("0b000001"),
        .RGB1_CURRENT("0b000001"),
        .RGB2_CURRENT("0b000001")
    ) u_rgba (
        .CURREN(1'b1),
        .RGBLEDEN(1'b1),
        .RGB0PWM(led_g_en),
        .RGB1PWM(led_b_en),
        .RGB2PWM(led_r_en),
        .RGB0(led_rgb0_g),
        .RGB1(led_rgb1_b),
        .RGB2(led_rgb2_r)
    );
`endif
endmodule
