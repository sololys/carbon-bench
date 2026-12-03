`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 153 — svingdor_gf27_hpis_spi_top.sv (v1.0)
// 360-bits SPI-innpakning på 9 fysiske Lattice iCE40UP5K-SG48-pinner (UPduino v3.1)
// med nøytral kald-POR HOLD-vektor, 2-FF CDC på ext_kill_in og 96-bits MISO-retur.
// =============================================================================

module svingdor_gf27_hpis_spi_top (
    input  wire clk_24mhz,
    input  wire por_rst_n,
    input  wire ext_kill_in,
    input  wire l01_key_raw,
    input  wire spi_sclk,
    input  wire spi_mosi,
    input  wire spi_cs_n,
    output wire spi_miso,
    output wire actuate_5v
);
    // 360-bits kald-POR hvilevektor:
    // [359:328] q_max = 1000
    // [327:296] tof_ps = 120000
    // [295:264] seed_override_val = 0xA53C9E37
    // [263:232] seq_tick = 0
    // [231:216] cand_id = 0
    // [215:200] wit_id = 0
    // [199:184] np_epoch_tag = 0x2D14
    // [183:168] lease_cycles = 4
    // [167:160] x0 = 12, [159:152] x1 = 12, [151:144] x2 = 7, [143:136] x3 = -7 (8'hF9)
    // [135:128] lam00 = 4, [127:120] lam01 = 1, [119:112] lam11 = 4
    // [111:104] sig00 = 5, [103:96] sig01 = 1, [95:88] sig11 = 5
    // [87:80] mu0 = 2, [79:72] mu1 = -2 (8'hFE)
    // [71:64] track_id = 0, [63:56] trap_lim = 2
    // [55:48] p_gf3_tr_exp = 0, [47:40] p_gf3_norm_exp = 2
    // [39:32] gf27_b0 = 8'h04, [31:24] gf27_b1 = 8'h06, [23:16] gf27_b2 = 8'h05
    // [15:0]  flags:
    //   [0]=link_lock_ok(=1), [1]=diode_reverse_leak, [2]=seed_override_en,
    //   [3]=np_claim_direct_open, [4]=p_authorize_open, [5]=p_force_illegal_open,
    //   [6]=require_orth_mu, [7]=hpis_permit, [8]=hpis_bypass_sense, [9]=wal_committed
    localparam [359:0] POR_SAFE_HOLD_FRAME = {
        32'd1000, 32'd120000, 32'hA53C_9E37, 32'd0,
        16'd0, 16'd0, 16'h2D14, 16'd4,
        8'd12, 8'd12, 8'd7, 8'hF9,
        8'd4, 8'd1, 8'd4,
        8'd5, 8'd1, 8'd5,
        8'd2, 8'hFE,
        8'd0, 8'd2, 8'd0, 8'd2,
        8'h04, 8'h06, 8'h05,
        16'h0001
    };

    reg [359:0] rx_shift;
    reg [359:0] rx_latched;
    reg [95:0]  tx_snapshot;
    reg [95:0]  tx_shift;
    reg         tx_loaded = 1'b0;
    reg         eval_pulse;
    reg [2:0]   cs_sync;
    reg         ext_kill_s0, ext_kill_sync;

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            ext_kill_s0   <= 1'b0;
            ext_kill_sync <= 1'b0;
        end else begin
            ext_kill_s0   <= ext_kill_in;
            ext_kill_sync <= ext_kill_s0;
        end
    end

    wire [7:0]  state_w, outc_w;
    wire [15:0] pi_w, scar_w, ep_w, mv_w;
    wire [31:0] quad_w;
    wire        core_actuate_5v;
    wire        immediate_fault = ext_kill_in || (!por_rst_n);

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cs_sync     <= 3'b111;
            rx_latched  <= POR_SAFE_HOLD_FRAME;
            eval_pulse  <= 1'b0;
            tx_snapshot <= {8'h3C, 8'h00, 16'd0, 16'd0, 16'h2D14, 32'd0};
        end else begin
            cs_sync    <= {cs_sync[1:0], spi_cs_n};
            eval_pulse <= 1'b0;
            if ((!cs_sync[2]) && cs_sync[1]) begin
                rx_latched <= rx_shift;
                eval_pulse <= 1'b1;
            end
            tx_snapshot <= {state_w, outc_w, mv_w, scar_w, ep_w, quad_w ^ {16'd0, pi_w}};
        end
    end

    always @(posedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            rx_shift <= POR_SAFE_HOLD_FRAME;
        end else if (!spi_cs_n) begin
            rx_shift <= {rx_shift[358:0], spi_mosi};
        end
    end

    svingdor_gf27_hpis_sluice u_core (
        .clk                  (clk_24mhz),
        .por_rst_n            (por_rst_n),
        .eval_valid           (eval_pulse),
        .ext_kill_in          (ext_kill_sync),
        .l01_key_raw          (l01_key_raw),
        .link_lock_ok         (rx_latched[0]),
        .diode_reverse_leak   (rx_latched[1]),
        .seed_override_en     (rx_latched[2]),
        .np_claim_direct_open (rx_latched[3]),
        .p_authorize_open     (rx_latched[4]),
        .p_force_illegal_open (rx_latched[5]),
        .require_orth_mu      (rx_latched[6]),
        .hpis_permit          (rx_latched[7]),
        .hpis_bypass_sense    (rx_latched[8]),
        .wal_committed        (rx_latched[9]),
        .track_id             (rx_latched[71:64]),
        .trap_lim             (rx_latched[63:56]),
        .p_gf3_tr_exp         (rx_latched[55:48]),
        .p_gf3_norm_exp       (rx_latched[47:40]),
        .gf27_b0              (rx_latched[39:32]),
        .gf27_b1              (rx_latched[31:24]),
        .gf27_b2              (rx_latched[23:16]),
        .np_epoch_tag         (rx_latched[199:184]),
        .lease_cycles         (rx_latched[183:168]),
        .x0                   ($signed(rx_latched[167:160])),
        .x1                   ($signed(rx_latched[159:152])),
        .x2                   ($signed(rx_latched[151:144])),
        .x3                   ($signed(rx_latched[143:136])),
        .lam00                ($signed(rx_latched[135:128])),
        .lam01                ($signed(rx_latched[127:120])),
        .lam11                ($signed(rx_latched[119:112])),
        .sig00                ($signed(rx_latched[111:104])),
        .sig01                ($signed(rx_latched[103:96])),
        .sig11                ($signed(rx_latched[95:88])),
        .mu0                  ($signed(rx_latched[87:80])),
        .mu1                  ($signed(rx_latched[79:72])),
        .q_max                (rx_latched[359:328]),
        .tof_ps               (rx_latched[327:296]),
        .seed_override_val    (rx_latched[295:264]),
        .seq_tick             (rx_latched[263:232]),
        .cand_id              ({16'd0, rx_latched[231:216]}),
        .wit_id               ({16'd0, rx_latched[215:200]}),
        .state_out            (state_w),
        .outcome_out          (outc_w),
        .pi_residual_out      (pi_w),
        .np_scar_mask_out     (scar_w),
        .epoch_tag_out        (ep_w),
        .quad_energy_out      (quad_w),
        .actuate_5v           (core_actuate_5v),
        .voltage_mv_out       (mv_w)
    );

    assign actuate_5v = core_actuate_5v && (!immediate_fault);

    wire spi_frame_rst = (!por_rst_n) || spi_cs_n;
    always @(negedge spi_sclk or posedge spi_frame_rst) begin
        if (spi_frame_rst) begin
            tx_loaded <= 1'b0;
        end else begin
            tx_loaded <= 1'b1;
        end
    end

    always @(negedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            tx_shift <= 96'd0;
        end else if (!spi_cs_n) begin
            tx_shift <= (!tx_loaded) ? {tx_snapshot[94:0], 1'b0} : {tx_shift[94:0], 1'b0};
        end
    end
    assign spi_miso = (!tx_loaded) ? tx_snapshot[95] : tx_shift[95];

endmodule

`default_nettype wire
