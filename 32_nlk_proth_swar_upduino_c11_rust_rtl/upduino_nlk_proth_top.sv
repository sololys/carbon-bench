/* ============================================================================
 * CARBON 140 — upduino_nlk_proth_top.sv
 * Physical UPduino v3.1 (Lattice iCE40UP5K-SG48) Top-Level @ 24.00 MHz
 *
 * Compact single-stage rx_payload -> u_sluice latch handoff (zero duplicate
 * 240-bit command buffer) + 256-bit programmable SWAR sieve register bank.
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module upduino_nlk_proth_top #(
    parameter [17:0] LEASE_CYCLES = 18'd240000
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

    localparam [63:0] PRIMES_W0 = 64'h2820_8A20_A08A_28AC;
    localparam [63:0] PRIMES_W1 = 64'h8002_28A2_0208_8288;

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

    reg  [2:0] por_cnt = 3'b000;
    wire       por_rst_n = &por_cnt;
    always @(posedge clk_24m) begin
        if (!por_rst_n) begin
            por_cnt <= por_cnt + 3'd1;
        end
    end

    reg [1:0] rst_pin_sync = 2'b00;
    reg [1:0] key_sync     = 2'b11;
    reg [1:0] kill_sync    = 2'b11;
    always @(posedge clk_24m) begin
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

    /* Sub-cycle E-stop:
     *   1. kill_catch_async_q has strict fanout == 1 into 2-FF kill_catch_sync (zero metastable fanout)
     *   2. out_clamp_async_q clamps ONLY the final output pins during the 2-FF sync window (zero bounce)
     */
    wire       core_kill_l;
    (* keep *) reg kill_catch_async_q = 1'b0;
    reg        out_clamp_async_q      = 1'b0;
    reg  [1:0] kill_catch_sync        = 2'b00;
    always @(posedge clk_24m or negedge async_kill_n_pin) begin
        if (!async_kill_n_pin) begin
            kill_catch_async_q <= 1'b1;
            out_clamp_async_q  <= 1'b1;
        end else if (core_kill_l && kill_sync[1] && kill_catch_sync[1]) begin
            kill_catch_async_q <= 1'b0;
            out_clamp_async_q  <= 1'b0;
        end
    end
    always @(posedge clk_24m) begin
        if (!por_rst_n) begin
            kill_catch_sync <= 2'b00;
        end else begin
            kill_catch_sync <= {kill_catch_sync[0], kill_catch_async_q};
        end
    end
    wire sync_copper_kill = (!kill_sync[1]) || kill_catch_sync[1];

    reg [2:0] cs_sync, sck_sync;
    reg [1:0] mosi_sync;
    always @(posedge clk_24m) begin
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

    reg  [239:0] rx_payload;
    reg  [63:0]  tx_shreg;
    reg  [8:0]   bit_cnt;
    reg  [15:0]  crc_reg;
    reg          frame_err;
    reg          eval_start_q;
    reg          swar_cfg_quench_q;
    reg          core_ext_kill_q;

    /* 256-bit programmable SWAR sieve register bank */
    reg  [63:0]  swar_w0, swar_w1, swar_w2, swar_w3;

    wire         core_busy, core_done, core_trap_l, core_mon, core_act_en, core_boot_ok;
    wire [7:0]   core_gate, core_rsn;
    wire [15:0]  core_umv, core_ccnt, core_repoch;
    wire [31:0]  core_y, core_bf_u, core_bf_v, core_seq_prev, core_wal;
    wire [63:0]  core_parity;

    wire        crc_fb   = crc_reg[15] ^ mosi_sync[1];
    wire [15:0] crc_next = {crc_reg[14:0], 1'b0} ^ (crc_fb ? 16'h1021 : 16'h0000);

    always @(posedge clk_24m) begin
        if (!por_rst_n) begin
            rx_payload      <= 240'd0;
            tx_shreg        <= 64'd0;
            bit_cnt         <= 9'd0;
            crc_reg         <= 16'hFFFF;
            frame_err         <= 1'b0;
            eval_start_q      <= 1'b0;
            swar_cfg_quench_q <= 1'b0;
            core_ext_kill_q   <= 1'b0;
            swar_w0           <= PRIMES_W0;
            swar_w1           <= PRIMES_W1;
            swar_w2           <= 64'd0;
            swar_w3           <= 64'd0;
        end else if (!logic_rst_n) begin
            bit_cnt           <= 9'd0;
            crc_reg           <= 16'hFFFF;
            eval_start_q      <= 1'b0;
            swar_cfg_quench_q <= 1'b1;
            core_ext_kill_q   <= sync_copper_kill;
        end else begin
            eval_start_q      <= 1'b0;
            swar_cfg_quench_q <= 1'b0;
            core_ext_kill_q   <= sync_copper_kill;

            if (core_done && (core_rsn == 8'h02) && l01_hw_key && (!sync_copper_kill)) begin
                frame_err <= 1'b0;
            end

            if (cs_fall) begin
                bit_cnt  <= 9'd0;
                crc_reg  <= 16'hFFFF;
                tx_shreg <= core_parity;
            end else if (sck_rise) begin
                if (bit_cnt < 9'd240) begin
                    rx_payload <= {rx_payload[238:0], mosi_sync[1]};
                end
                if (bit_cnt < 9'd256) begin
                    crc_reg <= crc_next;
                end
                if (bit_cnt < 9'd258) begin
                    bit_cnt <= bit_cnt + 9'd1;
                end
            end else if (sck_fall) begin
                tx_shreg <= {tx_shreg[62:0], 1'b0};
            end else if (cs_rise) begin
                if (bit_cnt == 9'd0) begin
                    /* Zero-clock CS bounce */
                end else if ((bit_cnt == 9'd256) && (crc_reg == 16'h0000) &&
                             (!core_busy) && (!sync_copper_kill) && (rx_payload[239:238] != 2'b00)) begin
                    if (rx_payload[239:238] == 2'b01) begin
                        /* Mutating SWAR sieve immediately quenches any active OPEN lease to HOLD */
                        swar_cfg_quench_q <= 1'b1;
                        case (rx_payload[236:235])
                            2'd0: swar_w0 <= rx_payload[63:0];
                            2'd1: swar_w1 <= rx_payload[63:0];
                            2'd2: swar_w2 <= rx_payload[63:0];
                            default: swar_w3 <= rx_payload[63:0];
                        endcase
                    end else begin
                        /* rx_payload is frozen while spi_cs_n==1; u_sluice latches on eval_start_q */
                        eval_start_q <= 1'b1;
                    end
                end else begin
                    frame_err       <= 1'b1;
                    core_ext_kill_q <= 1'b1;
                end
            end
        end
    end

    assign spi_miso = cs_active ? tx_shreg[63] : 1'b0;

    wire        cmd_is_l01    = (rx_payload[239:238] == 2'b11);
    wire        u_gap_mode    = rx_payload[236];
    wire [29:0] u_bf_u        = rx_payload[235:206];
    wire [29:0] u_bf_v        = rx_payload[205:176];
    wire [29:0] u_bf_w        = rx_payload[175:146];
    wire [29:0] u_cand_u      = rx_payload[145:116];
    wire [29:0] u_cand_v      = rx_payload[115:86];
    wire [7:0]  u_probe_idx   = rx_payload[85:78];
    wire [9:0]  u_conv10      = rx_payload[77:68];
    wire [31:0] u_seq_num     = rx_payload[67:36];
    wire [15:0] u_wit_tag     = rx_payload[35:20];
    wire [7:0]  u_erased8     = rx_payload[19:12];
    wire [7:0]  u_e_err8      = rx_payload[11:4];
    wire        f_crash       = rx_payload[3];
    wire        f_stale       = rx_payload[2];
    wire        f_land_short  = rx_payload[1];
    wire        f_par_tamper  = rx_payload[0];

    wire [31:0] u_l01_token   = (cmd_is_l01 && l01_hw_key) ? rx_payload[205:174] : 32'd0;
    wire        u_selftest_ok = cmd_is_l01 && rx_payload[0];
    wire [29:0] u_ntt_conv    = {20'd0, u_conv10} ^ {29'd0, f_par_tamper};
    wire [63:0] u_q_diss      = f_land_short ? 64'd0 : 64'd700_000_000;

    nlk_proth_swar_sluice u_sluice (
        .clk                 (clk_24m),
        .rst_n               (por_rst_n),
        .logic_rst_n         (logic_rst_n),
        .eval_start          (eval_start_q),
        .ext_kill_in         (core_ext_kill_q),
        .l01_reset_stb       (cmd_is_l01),
        .l01_token           (u_l01_token),
        .selftest_ok         (u_selftest_ok),
        .gap_mode            (u_gap_mode),
        .bf_u_in             (u_bf_u),
        .bf_v_in             (u_bf_v),
        .bf_w_in             (u_bf_w),
        .cand_bf_u           (u_cand_u),
        .cand_bf_v           (u_cand_v),
        .a_bits              ({swar_w3, swar_w2, swar_w1, swar_w0}),
        .b_bits              ({swar_w3, swar_w2, swar_w1, swar_w0}),
        .probe_idx           (u_probe_idx),
        .ntt_conv_val        (u_ntt_conv),
        .y_cand_conv         ({20'd0, u_conv10}),
        .seq_num             (u_seq_num),
        .meas_en             (1'b1),
        .meas_stale          (f_stale),
        .e_err               ({24'd0, u_e_err8}),
        .sigma_ref           (32'd10),
        .bits_erased         ({24'd0, u_erased8}),
        .q_diss_rj           (u_q_diss),
        .hash_valid          (1'b1),
        .wal_ready           (1'b1),
        .crash_inject        (f_crash),
        .l2_profile          (1'b1),
        .hw_verified         (1'b1),
        .ext_wit_ok          (1'b1),
        .cand_tag            (16'h0140),
        .wit_tag             (u_wit_tag),
        .busy                (core_busy),
        .eval_done           (core_done),
        .gate_out            (core_gate),
        .reason_out          (core_rsn),
        .u_act_mv_out        (core_umv),
        .kill_latched_out    (core_kill_l),
        .trap_latched_out    (core_trap_l),
        .monitor_coupled_out (core_mon),
        .actuator_v_en_out   (core_act_en),
        .boot_verified_out   (core_boot_ok),
        .commit_count_out    (core_ccnt),
        .reset_epoch_out     (core_repoch),
        .y_out               (core_y),
        .bf_u_out            (core_bf_u),
        .bf_v_out            (core_bf_v),
        .seq_prev_out        (core_seq_prev),
        .wal_tag_out         (core_wal),
        .parity_word_out     (core_parity)
    );

    wire core_open_commit = (core_gate == 8'hA5) && core_act_en && (core_umv == 16'd5000);
    reg [17:0] lease_cnt;
    reg        lease_alive_q;
    always @(posedge clk_24m) begin
        if (!logic_rst_n) begin
            lease_cnt     <= 18'd0;
            lease_alive_q <= 1'b0;
        end else if (sync_copper_kill || frame_err || core_kill_l || core_trap_l ||
                     core_busy || swar_cfg_quench_q || (core_done && !core_open_commit)) begin
            lease_cnt     <= 18'd0;
            lease_alive_q <= 1'b0;
        end else if (core_done && core_open_commit) begin
            lease_cnt     <= LEASE_CYCLES;
            lease_alive_q <= 1'b1;
        end else if (lease_cnt != 18'd0) begin
            lease_cnt     <= lease_cnt - 18'd1;
            lease_alive_q <= (lease_cnt != 18'd1);
        end
    end

    /* Internal logic uses strictly 2-FF synchronized signals; raw pin + out_clamp_async_q gate ONLY final output LUTs */
    wire kill_sync_any = core_kill_l || frame_err || sync_copper_kill;
    wire safe_sync     = core_open_commit && lease_alive_q && (!kill_sync_any) && (!core_trap_l) && core_mon && core_boot_ok;
    wire out_inhibit   = (!async_kill_n_pin) || out_clamp_async_q;
    wire safe_open     = safe_sync && (!out_inhibit);
    wire kill_any      = kill_sync_any || out_inhibit;
    wire trap_only     = core_trap_l && (!kill_any);
    wire hold_only     = (!safe_open) && (!kill_any) && (!trap_only);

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
