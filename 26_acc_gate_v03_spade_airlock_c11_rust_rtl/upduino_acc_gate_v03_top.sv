/* ============================================================================
 * carbon-bench // Cell 26 — upduino_acc_gate_v03_top.sv
 * Physical UPduino v3.1 (Lattice iCE40UP5K-SG48) Top-Level @ 24.00 MHz
 *
 * 192-bit (24-Byte) Zero-Free-Witness SPI Mode 0 Capsule + CRC-16-CCITT:
 *   [191:160] n         (32b monotonic cycle)
 *   [159:128] n0        (32b airlock start cycle)
 *   [127:112] val16     (16b signed candidate value -> sign-extended to 32b)
 *   [111:100] decl_c    (12b promille)
 *   [99:88]   meas_c    (12b promille)
 *   [87:72]   subj_tag  (16b explicit subject identifier; 0 => missing)
 *   [71:56]   wit_tag   (16b explicit external witness ID; 0 => unwitnessed)
 *   [55:24]   l01_token (32b explicit L01 token; gated by physical l01_key_clear_n_pin)
 *   [23:16]   flags     {id_chain_valid, commit_req, ext_wit_ok, l01_stb, breach_kill, drift_bad, gain_hi, 1'b0}
 *   [15:0]    crc16     (CRC-16-CCITT poly=0x1021, init=0xFFFF, residue==0x0000)
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module upduino_acc_gate_v03_top #(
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

    /* Single series 2-FF synchronizers on all physical inputs */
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

    /* Sub-cycle E-stop glitch catcher -> dedicated 2-FF synchronizer before sync fanout */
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
    wire cs_fall   = (cs_sync[2:1]  == 2'b10);
    wire cs_rise   = (cs_sync[2:1]  == 2'b01);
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
    wire [7:0]  core_gate, core_qn, core_rsn;
    wire [15:0] core_ccnt, core_l1;
    wire signed [31:0] core_sbar;
    wire [31:0] core_last_n, core_wal;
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
                    /* Zero-clock CS bounce only; any clocked partial frame cuts to KILL */
                end else if ((bit_cnt == 8'd192) && (crc_reg == 16'h0000) && (!core_busy) && (!sync_copper_kill)) begin
                    cmd_latched  <= rx_payload;
                    eval_start_q <= 1'b1;
                end else begin
                    frame_err       <= 1'b1;
                    core_ext_kill_q <= 1'b1;
                end
            end
        end
    end

    assign spi_miso = cs_active ? tx_shreg[63] : 1'b0;

    wire [31:0] u_n         = cmd_latched[175:144];
    wire [31:0] u_n0        = cmd_latched[143:112];
    wire signed [31:0] u_v  = {{16{cmd_latched[111]}}, cmd_latched[111:96]};
    wire signed [15:0] u_dc = {4'd0, cmd_latched[95:84]};
    wire signed [15:0] u_mc = {4'd0, cmd_latched[83:72]};
    wire [15:0] u_subj      = cmd_latched[71:56];
    wire [15:0] u_wit       = cmd_latched[55:40];
    wire [31:0] u_l01_tok   = cmd_latched[39:8];
    wire        f_id_valid  = cmd_latched[7];
    wire        f_commit    = cmd_latched[6];
    wire        f_ext_wit   = cmd_latched[5];
    wire        f_l01_stb   = cmd_latched[4];
    wire        f_br_kill   = cmd_latched[3];
    wire        f_drift_bad = cmd_latched[2];
    wire        f_gain_hi   = cmd_latched[1];

    acc_gate_v03_sluice u_sluice (
        .clk             (clk_24m),
        .rst_n           (por_rst_n),
        .logic_rst_n     (logic_rst_n),
        .eval_start      (eval_start_q),
        .ext_kill_in     (core_ext_kill_q),
        .id_chain_valid  (f_id_valid),
        .ext_wit_prefix  (f_ext_wit),
        .commit_req      (f_commit),
        .breach_action   (f_br_kill ? 8'h00 : 8'h3C),
        .cand_tag        (16'h0101),
        .subj_tag        (u_subj),
        .wit_tag         (u_wit),
        .val             (u_v),
        .n               (u_n),
        .n0              (u_n0),
        .na              (16'd5),
        .dt              (16'd1),
        .dt_min          (16'd1),
        .dt_max          (16'd4),
        .limit           (32'sd30000),
        .mrn_shift       (8'd2),
        .drift_num       (f_drift_bad ? 16'd120 : 16'd66),
        .drift_den       (16'd10000),
        .gain_num        (f_gain_hi   ? 16'd500 : 16'd6),
        .gain_den        (16'd1),
        .noise_num       (16'd6),
        .noise_den       (16'd1000),
        .tau_num         (16'd10),
        .tau_den         (16'd1000),
        .decl_c          (u_dc),
        .decl_a          (u_dc),
        .decl_e          (u_dc),
        .meas_c          (u_mc),
        .meas_a          (u_mc),
        .meas_e          (u_mc),
        .tol_k           (16'sd150),
        .l01_reset_stb   (f_l01_stb),
        .l01_token       (l01_hw_key ? u_l01_tok : 32'd0),
        .busy            (core_busy),
        .eval_done       (core_done),
        .gate_out        (core_gate),
        .q_n_out         (core_qn),
        .reason_out      (core_rsn),
        .commit_out      (core_commit),
        .kill_latched_out(core_kill_l),
        .trap_latched_out(core_trap_l),
        .commit_count_out(core_ccnt),
        .s_bar_out       (core_sbar),
        .profile_l1_out  (core_l1),
        .last_n_out      (core_last_n),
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
        end else if (sync_copper_kill || frame_err || core_kill_l || core_trap_l || (core_done && !core_commit)) begin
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

    wire kill_any  = core_kill_l || frame_err || sync_copper_kill || kill_catch_async_q || (!async_kill_n_pin);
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
