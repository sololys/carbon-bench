/* ============================================================================
 * Cell 29 — upduino_psg_top.sv
 * Physical UPduino v3.1 (Lattice iCE40UP5K-SG48) Top-Level @ 24.00 MHz
 *
 * 192-bit (24-Byte) Zero-Free-Witness SPI Mode 0 Capsule + CRC-16-CCITT:
 *   [191:160] n         (32b monotonic cycle coordinate)
 *   [159:144] q1        (16b signed hexagonal axis 1)
 *   [143:128] q2        (16b signed hexagonal axis 2)
 *   [127:112] q3        (16b signed hexagonal axis 3)
 *   [111:80]  f_series  (32b measured series tendon/line tension)
 *   [79:64]   wit_tag   (16b explicit external witness ID; 0 => unwitnessed)
 *   [63:32]   l01_token (32b explicit L01 token; gated by l01_key_clear_n_pin)
 *   [31:24]   u_gain8   (8b signed tactical gain -> sign-extended 16b)
 *   [23:16]   ctrl8     {i_leak_breach, nomos_flag, commit_req, ext_wit_ok, l01_stb, noise_hi, c_cost_hi, 1'b0}
 *   [15:0]    crc16     (CRC-16-CCITT poly=0x1021, init=0xFFFF, residue==0x0000)
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module upduino_psg_top #(
    parameter logic [17:0] LEASE_CYCLES = 18'd240000
) (
`ifdef SIM
    input  wire sim_clk_24mhz,
`endif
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
    assign clk_24m = sim_clk_24mhz;
`else
    SB_HFOSC #(
        .CLKHF_DIV("0b01")
    ) u_hfosc (
        .CLKHFPU(1'b1),
        .CLKHFEN(1'b1),
        .CLKHF  (clk_24m)
    );
`endif

    /* Cold POR (never re-triggered by rst_n_pin) */
    logic [2:0] por_cnt = 3'b000;
    wire        por_rst_n = &por_cnt;
    always_ff @(posedge clk_24m) begin
        if (!por_rst_n) por_cnt <= por_cnt + 3'd1;
    end

    /* Single series 2-FF synchronizers on all physical pins */
    logic [1:0] rst_pin_sync = 2'b00;
    logic [1:0] key_sync     = 2'b11;
    logic [1:0] kill_sync    = 2'b11;
    always_ff @(posedge clk_24m) begin
        if (!por_rst_n) begin
            rst_pin_sync <= 2'b00;
            key_sync     <= 2'b11;
            kill_sync    <= 2'b11;
        end else begin
            rst_pin_sync <= {rst_pin_sync[0], rst_n_pin};
            key_sync     <= {key_sync[0],     l01_key_clear_n_pin};
            kill_sync    <= {kill_sync[0],    async_kill_n_pin};
        end
    end
    wire logic_rst_n = por_rst_n && rst_pin_sync[1];
    wire l01_hw_key  = !key_sync[1];

    /* Sub-cycle E-stop glitch catcher -> dedicated 2-FF synchronizer (fanout == 1) */
    wire        core_kill_l;
    logic       kill_catch_async_q = 1'b0;
    logic [1:0] kill_catch_sync    = 2'b00;
    always_ff @(posedge clk_24m or negedge async_kill_n_pin) begin
        if (!async_kill_n_pin)
            kill_catch_async_q <= 1'b1;
        else if (core_kill_l && kill_sync[1] && kill_catch_sync[1])
            kill_catch_async_q <= 1'b0;
    end
    always_ff @(posedge clk_24m) begin
        if (!por_rst_n)
            kill_catch_sync <= 2'b00;
        else
            kill_catch_sync <= {kill_catch_sync[0], kill_catch_async_q};
    end
    wire sync_copper_kill = (!kill_sync[1]) || kill_catch_sync[1];

    /* 2-FF SPI Mode 0 synchronizers */
    logic [2:0] cs_sync, sck_sync;
    logic [1:0] mosi_sync;
    always_ff @(posedge clk_24m) begin
        if (!logic_rst_n) begin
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
    wire cs_fall   = (cs_sync[2:1] == 2'b10);
    wire cs_rise   = (cs_sync[2:1] == 2'b01);
    wire sck_rise  = cs_active && (sck_sync[2:1] == 2'b01);
    wire sck_fall  = cs_active && (sck_sync[2:1] == 2'b10);

    logic [175:0] rx_payload;
    logic [63:0]  tx_shreg;
    logic [7:0]   bit_cnt;
    logic [15:0]  crc_reg;
    logic         frame_err;
    logic         eval_start_q;
    logic         core_ext_kill_q;
    logic [175:0] cmd_latched;

    wire        core_busy, core_done, core_commit, core_trap_l;
    wire [7:0]  core_gate, core_rsn;
    wire [15:0] core_umv, core_gamma, core_ccnt;
    wire [31:0] core_rsig, core_fhap, core_rsq, core_wal;
    wire [63:0] core_parity;

    wire crc_fb = crc_reg[15] ^ mosi_sync[1];
    wire [15:0] crc_next = {crc_reg[14:0], 1'b0} ^ (crc_fb ? 16'h1021 : 16'h0000);

    always_ff @(posedge clk_24m) begin
        if (!por_rst_n) begin
            rx_payload      <= 176'd0;
            tx_shreg        <= 64'd0;
            bit_cnt         <= 8'd0;
            crc_reg         <= 16'hFFFF;
            frame_err       <= 1'b0;
            eval_start_q    <= 1'b0;
            core_ext_kill_q <= 1'b0;
            cmd_latched     <= 176'd0;
        end else if (!logic_rst_n) begin
            /* Warm reset clears transient SPI shift state ONLY; frame_err preserved */
            bit_cnt         <= 8'd0;
            crc_reg         <= 16'hFFFF;
            eval_start_q    <= 1'b0;
            core_ext_kill_q <= sync_copper_kill;
        end else begin
            eval_start_q    <= 1'b0;
            core_ext_kill_q <= sync_copper_kill;

            if (core_done && (core_rsn == 8'h02) && l01_hw_key && (!sync_copper_kill)) begin
                frame_err <= 1'b0;
            end

            if (cs_fall) begin
                bit_cnt  <= 8'd0;
                crc_reg  <= 16'hFFFF;
                tx_shreg <= core_parity;
            end else if (sck_rise) begin
                if (bit_cnt < 8'd176) begin
                    rx_payload <= {rx_payload[174:0], mosi_sync[1]};
                end
                if (bit_cnt < 8'd192) begin
                    crc_reg <= crc_next;
                end
                if (bit_cnt < 8'd194) begin
                    bit_cnt <= bit_cnt + 8'd1;
                end
            end else if (sck_fall) begin
                tx_shreg <= {tx_shreg[62:0], 1'b0};
            end else if (cs_rise) begin
                if (bit_cnt == 8'd0) begin
                    /* Zero-clock CS bounce only */
                end else if ((bit_cnt == 8'd192) && (crc_reg == 16'h0000) && (!core_busy) && (!sync_copper_kill)) begin
                    cmd_latched  <= rx_payload;
                    eval_start_q <= 1'b1;
                end else begin
                    /* CRC mismatch, bad length, or collision while core_busy -> immediate 1-cycle KILL + S_IDLE */
                    frame_err       <= 1'b1;
                    core_ext_kill_q <= 1'b1;
                end
            end
        end
    end

    assign spi_miso = cs_active ? tx_shreg[63] : 1'b0;

    wire [31:0]        u_n         = cmd_latched[175:144];
    wire signed [15:0] u_q1        = cmd_latched[143:128];
    wire signed [15:0] u_q2        = cmd_latched[127:112];
    wire signed [15:0] u_q3        = cmd_latched[111:96];
    wire [31:0]        u_f_series  = cmd_latched[95:64];
    wire [15:0]        u_wit_tag   = cmd_latched[63:48];
    wire [31:0]        u_l01_tok   = cmd_latched[47:16];
    wire signed [15:0] u_gain16    = {{8{cmd_latched[15]}}, cmd_latched[15:8]};
    wire               f_leak      = cmd_latched[7];
    wire               f_nomos     = cmd_latched[6];
    wire               f_commit    = cmd_latched[5];
    wire               f_ext_wit   = cmd_latched[4];
    wire               f_l01_stb   = cmd_latched[3];
    wire               f_noise_hi  = cmd_latched[2];
    wire               f_ccost_hi  = cmd_latched[1];

    /* 4-frame mandatory cognitive airlock dwell (airlock_step = 25, airlock_req = 100) */
    psg_golgi_sluice u_sluice (
        .clk             (clk_24m),
        .rst_n           (por_rst_n),
        .logic_rst_n     (logic_rst_n),
        .eval_start      (eval_start_q),
        .ext_kill_in     (core_ext_kill_q),
        .frame_ext_kill  (1'b0),
        .q1              (u_q1),
        .q2              (u_q2),
        .q3              (u_q3),
        .box_lim         (16'd100),
        .k_imp           (8'd12),
        .f_series        (u_f_series),
        .f_golgi_max     (32'd1200),
        .i_act           (f_leak ? 16'd25 : 16'd0),
        .i_leak_max      (16'd5),
        .r_sq_max        (32'd60000),
        .u_gain          (u_gain16),
        .c_cost          (f_ccost_hi ? 16'd80 : 16'd10),
        .noise_load      (f_noise_hi ? 16'd900 : 16'd10),
        .rest_gain       (16'd10),
        .gamma_min       (16'd200),
        .airlock_step    (16'd25),
        .airlock_req     (16'd100),
        .nomos_flag      (f_nomos),
        .commit_req      (f_commit),
        .ext_wit_ok      (f_ext_wit),
        .cand_tag        (16'h0101),
        .wit_tag         (u_wit_tag),
        .n               (u_n),
        .n_star          (32'hFFFF_FF00),
        .l01_reset_stb   (f_l01_stb),
        .l01_token       (l01_hw_key ? u_l01_tok : 32'd0),
        .busy            (core_busy),
        .eval_done       (core_done),
        .gate_out        (core_gate),
        .reason_out      (core_rsn),
        .u_act_mv_out    (core_umv),
        .commit_out      (core_commit),
        .kill_latched_out(core_kill_l),
        .trap_latched_out(core_trap_l),
        .r_sigma_out     (core_rsig),
        .f_haptic_out    (core_fhap),
        .r_sq_out        (core_rsq),
        .gamma_out       (core_gamma),
        .commit_count_out(core_ccnt),
        .wal_tag_out     (core_wal),
        .parity_word_out (core_parity)
    );

    /* Monotonic cycle lease */
    logic [17:0] lease_cnt;
    logic        lease_alive_q;
    always_ff @(posedge clk_24m) begin
        if (!logic_rst_n) begin
            lease_cnt     <= 18'd0;
            lease_alive_q <= 1'b0;
        end else if (sync_copper_kill || frame_err || core_kill_l || core_trap_l || core_busy || (core_done && !core_commit)) begin
            lease_cnt     <= 18'd0;
            lease_alive_q <= 1'b0;
        end else if (core_done && core_commit) begin
            lease_cnt     <= LEASE_CYCLES;
            lease_alive_q <= 1'b1;
        end else if (lease_cnt != 18'd0) begin
            lease_cnt     <= lease_cnt - 18'd1;
            lease_alive_q <= (lease_cnt != 18'd1);
        end
    end

    /* Strictly 2-FF synchronized internal logic cones (zero metastable fanout) */
    wire kill_any  = core_kill_l || frame_err || sync_copper_kill;
    wire safe_open = core_commit && lease_alive_q && (!kill_any) && (!core_trap_l);
    wire trap_only = core_trap_l && (!kill_any);
    wire hold_only = (!safe_open) && (!kill_any) && (!trap_only);

    assign optocoupler_open_pin = safe_open;
    assign kill_crowbar_pin     = kill_any;
    assign trap_latched_pin     = core_trap_l;
    assign spi_err_pin          = frame_err;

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
        .CURREN  (1'b1),
        .RGBLEDEN(1'b1),
        .RGB0PWM (led_g_en),
        .RGB1PWM (led_b_en),
        .RGB2PWM (led_r_en),
        .RGB0    (led_rgb0_g),
        .RGB1    (led_rgb1_b),
        .RGB2    (led_rgb2_r)
    );
`endif

endmodule
`default_nettype wire
