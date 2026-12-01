`timescale 1ns / 1ps

module upduino_iks_rfm_ifm_top #(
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
    output wire trap_latched_pin,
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

    /* Cold power-on reset (POR) generator — runs once at bitstream boot, never re-triggered by rst_n_pin */
    logic [2:0] por_cnt = 3'b000;
    wire        por_rst_n = &por_cnt;
    always_ff @(posedge clk_24m) begin
        if (!por_rst_n) begin
            por_cnt <= por_cnt + 3'd1;
        end
    end

    /* Series 2-FF synchronizer on rst_n_pin (only first FF touches raw pad) */
    logic [1:0] rst_pin_sync = 2'b00;
    always_ff @(posedge clk_24m) begin
        if (!por_rst_n) begin
            rst_pin_sync <= 2'b00;
        end else begin
            rst_pin_sync <= {rst_pin_sync[0], rst_n_pin};
        end
    end
    wire logic_rst_n = por_rst_n && rst_pin_sync[1];

    /* Cold-POR 2-FF synchronizer on async_kill_n_pin (rst_n_pin never masks live E-stop!) */
    logic [1:0] kill_sync = 2'b11;
    always_ff @(posedge clk_24m) begin
        if (!por_rst_n) begin
            kill_sync <= 2'b11;
        end else begin
            kill_sync <= {kill_sync[0], async_kill_n_pin};
        end
    end

    /* 2-FF synchronizers on SPI lines & L01 physical key switch */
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

    /* 64-bit compact command frame: [tick:16][s_a:16][cand_ifm:8][flags_heat:8][crc16:16] */
    logic [63:0] rx_shreg;
    logic [63:0] tx_shreg;
    logic [6:0]  bit_cnt;
    logic [15:0] crc_reg;
    logic        frame_err;
    logic        step_pulse;
    logic [47:0] cmd_latched;
    logic        fresh_spi_tick_q;

    wire [7:0]  gate_state_w;
    wire        actuate_5v_w;
    wire        rfm_p_w;
    wire [15:0] ifm_fuse_w;
    wire        kill_latched_w;
    wire        trap_latched_w;
    wire [15:0] commit_count_w;
    wire [15:0] core_last_tick_w;
    wire [31:0] wal_tag_w;

    wire crc_fb = crc_reg[15] ^ mosi_sync[1];
    wire [15:0] crc_next = {crc_reg[14:0], 1'b0} ^ (crc_fb ? 16'h1021 : 16'h0000);
    wire rx_fresh_tick = (rx_shreg[63:48] > core_last_tick_w) ||
                         ((core_last_tick_w == 16'hFFFF) && (rx_shreg[63:48] == 16'd1));
    wire rx_l01_auth   = rx_shreg[20] && (!key_sync[1]) && rx_fresh_tick &&
                         (!rx_shreg[22]) && (!rx_shreg[21]) && kill_sync[1];

    always_ff @(posedge clk_24m) begin
        if (!logic_rst_n) begin
            rx_shreg    <= 64'd0;
            tx_shreg    <= 64'd0;
            bit_cnt     <= 7'd0;
            crc_reg     <= 16'hFFFF;
            frame_err   <= 1'b0;
            step_pulse  <= 1'b0;
            cmd_latched      <= 48'd0;
            fresh_spi_tick_q <= 1'b0;
        end else begin
            step_pulse <= 1'b0;
            if (cs_fall) begin
                bit_cnt  <= 7'd0;
                crc_reg  <= 16'hFFFF;
                tx_shreg <= {gate_state_w, 5'd0, rfm_p_w, trap_latched_w, kill_latched_w, ifm_fuse_w, wal_tag_w};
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
                    cmd_latched      <= rx_shreg[63:16];
                    fresh_spi_tick_q <= rx_fresh_tick;
                    step_pulse       <= 1'b1;
                    if (rx_l01_auth) begin
                        frame_err    <= 1'b0;
                    end
                end else begin
                    frame_err   <= 1'b1;
                end
            end
        end
    end

    assign spi_miso = (!cs_sync[1]) ? tx_shreg[63] : 1'b0;

    /* Unpack compact 48-bit verified payload into elementary sluice */
    wire [15:0] tick_w       = cmd_latched[47:32];
    wire [15:0] sa_w         = cmd_latched[31:16];
    wire [15:0] cand_ifm_w   = {8'd0, cmd_latched[15:8]};
    wire        w_ext_en     = cmd_latched[7];
    wire        raw_req_en   = cmd_latched[6];
    wire        ifm_clr_en   = cmd_latched[5];
    wire        l01_stb_en   = cmd_latched[4] && (!key_sync[1]);
    wire [15:0] paid_heat_w  = {4'd0, cmd_latched[3:0]} << 11;

    /* Sub-cycle copper E-stop latch (pure SB_DFFES) + 2-FF synchronized hazard domain */
    logic estop_latched = 1'b0;
    wire  fresh_spi_tick = fresh_spi_tick_q;
    wire  sync_hazard    = (!kill_sync[1]) || frame_err;
    wire  l01_clear_ok   = step_pulse && l01_stb_en && fresh_spi_tick &&
                           (!sync_hazard) && (!raw_req_en) && (!ifm_clr_en);
    wire  core_hazard    = sync_hazard || (estop_latched && (!l01_clear_ok));
    wire  core_step_en   = step_pulse || (core_hazard && (!kill_latched_w));

    always_ff @(posedge clk_24m or negedge async_kill_n_pin) begin
        if (!async_kill_n_pin) begin
            estop_latched <= 1'b1;
        end else if (l01_clear_ok) begin
            estop_latched <= 1'b0;
        end
    end

    iks_rfm_etor_ifm_sluice u_core (
        .clk(clk_24m),
        .rst_n(por_rst_n),
        .logic_rst_n(logic_rst_n),
        .step_en(core_step_en),
        .tick_in(tick_w),
        .s_a(sa_w),
        .s_b(sa_w ^ 16'h5A5A),
        .m_ab(16'hFFFF),
        .m_ba(16'hFFFF),
        .rfm_fault_xor(32'd0),
        .tag_sym(16'hA55A),
        .tag_ctl(16'hA55A),
        .tag_hw(16'hA55A),
        .cand_ifm_mask(cand_ifm_w),
        .ifm_clear_mask(ifm_clr_en ? 16'h0001 : 16'h0000),
        .g_barrier(-16'sd50),
        .pi_risk(16'd120),
        .tau_limit(16'd500),
        .latency_ticks(16'd12000),
        .paid_heat_krj(paid_heat_w),
        .w_ext_id(w_ext_en ? 16'h1001 : 16'h0000),
        .claim_d2_reversible(1'b0),
        .req_raw_export(raw_req_en),
        .ext_hazard_in(core_hazard),
        .l01_reset_stb(l01_stb_en),
        .l01_token(l01_stb_en ? 32'h5249534F : 32'd0),
        .gate_state_out(gate_state_w),
        .actuate_5v_out(actuate_5v_w),
        .rfm_p_out(rfm_p_w),
        .ifm_fuse_out(ifm_fuse_w),
        .kill_latched_out(kill_latched_w),
        .trap_latched_out(trap_latched_w),
        .commit_count_out(commit_count_w),
        .last_tick_out(core_last_tick_w),
        .wal_tag_out(wal_tag_w)
    );

    /* Monotonic cycle-bounded actuation lease: reloads ONLY on verified fresh-tick OPEN commit */
    logic [17:0] lease_cnt;
    logic        valid_step_d;
    wire         lease_alive = (lease_cnt != 18'd0);
    wire         valid_open_step = step_pulse && fresh_spi_tick && (!core_hazard) && (!l01_stb_en);

    always_ff @(posedge clk_24m) begin
        if (!logic_rst_n) begin
            lease_cnt    <= 18'd0;
            valid_step_d <= 1'b0;
        end else begin
            valid_step_d <= valid_open_step;
            if (core_hazard || kill_latched_w || trap_latched_w || (!actuate_5v_w && !step_pulse)) begin
                lease_cnt <= 18'd0;
            end else if (valid_step_d && actuate_5v_w) begin
                lease_cnt <= LEASE_CYCLES;
            end else if (lease_alive) begin
                lease_cnt <= lease_cnt - 18'd1;
            end
        end
    end

    wire kill_any  = kill_latched_w || estop_latched || (!async_kill_n_pin);
    wire safe_open = actuate_5v_w && lease_alive && (!kill_any) && (!frame_err);
    wire trap_only = trap_latched_w && (!kill_any);
    wire hold_only = (gate_state_w == 8'h3C) && (!kill_any) && (!trap_only);

    assign optocoupler_open_pin = safe_open;
    assign kill_crowbar_pin     = kill_any;
    assign trap_latched_pin     = trap_latched_w;
    assign spi_err_pin          = frame_err;

    /* Distinct optical signatures: OPEN=Green, HOLD=Blue, TRAP=Magenta(Blue+Red), KILL=Red */
    wire led_g_en = safe_open;
    wire led_b_en = hold_only || trap_only;
    wire led_r_en = kill_any  || trap_only;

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
