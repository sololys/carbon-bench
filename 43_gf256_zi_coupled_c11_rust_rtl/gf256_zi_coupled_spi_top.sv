`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 152 — gf256_zi_coupled_spi_top.sv (v1.0)
// 304-bits SPI-innpakning på 9 fysiske Lattice iCE40UP5K-SG48-pinner (UPduino v3.1)
// med nøytral kald-POR HOLD-vektor, 2-FF CDC på ext_kill_in, kombinatorisk
// immediate_fault på actuate_5v og 64-bits MISO-retur.
// =============================================================================

module gf256_zi_coupled_spi_top (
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
    // 304-bits kald-POR hvilevektor:
    // [303:272] cand_state = 256 (0x0100)
    // [271:240] j_coupling = 16
    // [239:208] delta_omega = 85
    // [207:176] seq_tick = 0
    // [175:160] z_tx_re = 100
    // [159:144] z_tx_im = 0
    // [143:128] z_rx_re = -100 (16'hFF9C)
    // [127:112] z_rx_im = 0
    // [111:96]  zi_min_l1 = 50
    // [95:80]   return_mask = 16'h5A5A
    // [79:64]   lease_cycles = 4
    // [63:48]   cand_id = 0
    // [47:32]   wit_id = 0
    // [31:24]   np_gf_cand = 8'h53
    // [23:16]   p_gf_inv_key = 8'hCA
    // [15:8]    trap_lim = 8'd2
    // [7:0]     flags: [6]=wal, [5]=claim_open, [4]=rfm_beat, [3]=np_xor,
    //                  [2]=xor_b, [1]=xor_a, [0]=link_lock_ok (=1)
    localparam [303:0] POR_SAFE_HOLD_FRAME = {
        32'd256, 32'd16, 32'd85, 32'd0,
        16'd100, 16'd0, 16'hFF9C, 16'd0,
        16'd50, 16'h5A5A, 16'd4, 16'd0, 16'd0,
        8'h53, 8'hCA, 8'd2,
        8'b0000_0001
    };

    reg [303:0] rx_shift;
    reg [303:0] rx_latched;
    reg [63:0]  tx_snapshot;
    reg [63:0]  tx_shift;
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

    wire [7:0]  state_w, dir_w, prod_w;
    wire [15:0] pi_w, mv_w;
    wire        core_actuate_5v;
    wire        immediate_fault = ext_kill_in || (!por_rst_n);

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cs_sync     <= 3'b111;
            rx_latched  <= POR_SAFE_HOLD_FRAME;
            eval_pulse  <= 1'b0;
            tx_snapshot <= {8'h3C, 56'd0};
        end else begin
            cs_sync    <= {cs_sync[1:0], spi_cs_n};
            eval_pulse <= 1'b0;
            if ((!cs_sync[2]) && cs_sync[1]) begin
                rx_latched <= rx_shift;
                eval_pulse <= 1'b1;
            end
            tx_snapshot <= {state_w, dir_w, prod_w, 8'd0, mv_w, pi_w};
        end
    end

    always @(posedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            rx_shift <= POR_SAFE_HOLD_FRAME;
        end else if (!spi_cs_n) begin
            rx_shift <= {rx_shift[302:0], spi_mosi};
        end
    end

    gf256_zi_coupled_sluice u_core (
        .clk             (clk_24mhz),
        .por_rst_n       (por_rst_n),
        .eval_valid      (eval_pulse),
        .ext_kill_in     (ext_kill_sync),
        .l01_key_raw     (l01_key_raw),
        .link_lock_ok    (rx_latched[0]),
        .rfm_beat        (rx_latched[4]),
        .claim_open      (rx_latched[5]),
        .wal_committed   (rx_latched[6]),
        .xor_a           (rx_latched[1]),
        .xor_b           (rx_latched[2]),
        .np_xor_prop     (rx_latched[3]),
        .np_gf_cand      (rx_latched[31:24]),
        .p_gf_inv_key    (rx_latched[23:16]),
        .trap_lim        (rx_latched[15:8]),
        .zi_min_l1       (rx_latched[111:96]),
        .return_mask     (rx_latched[95:80]),
        .lease_cycles    (rx_latched[79:64]),
        .z_tx_re         ($signed(rx_latched[175:160])),
        .z_tx_im         ($signed(rx_latched[159:144])),
        .z_rx_re         ($signed(rx_latched[143:128])),
        .z_rx_im         ($signed(rx_latched[127:112])),
        .cand_state      ($signed(rx_latched[303:272])),
        .j_coupling      (rx_latched[271:240]),
        .delta_omega     (rx_latched[239:208]),
        .seq_tick        (rx_latched[207:176]),
        .cand_id         ({16'd0, rx_latched[63:48]}),
        .wit_id          ({16'd0, rx_latched[47:32]}),
        .state_out       (state_w),
        .dir_code_out    (dir_w),
        .gf_product_out  (prod_w),
        .pi_residual_out (pi_w),
        .actuate_5v      (core_actuate_5v),
        .voltage_mv_out  (mv_w)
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
            tx_shift <= 64'd0;
        end else if (!spi_cs_n) begin
            tx_shift <= (!tx_loaded) ? {tx_snapshot[62:0], 1'b0} : {tx_shift[62:0], 1'b0};
        end
    end
    assign spi_miso = (!tx_loaded) ? tx_snapshot[63] : tx_shift[63];

endmodule

`default_nettype wire
