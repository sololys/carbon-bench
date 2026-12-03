`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 151 — antiparallel_p_np_spi_top.sv (v1.0)
// 408-bits SPI-innpakning på 9 fysiske Lattice iCE40UP5K-SG48-pinner (UPduino v3.1)
// med kald-POR nøytral HOLD-vektor (ingen falsk oppstarts-KILL!), 2-FF CDC på
// ext_kill_in, kombinatorisk immediate_fault på actuate_5v og 96-bits MISO-retur.
// =============================================================================

module antiparallel_p_np_spi_top (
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
    // 408-bits kald-POR hvilevektor:
    // [407:376] np_w_pre = 0
    // [375:344] np_step = 0
    // [343:312] np_w_post = 0
    // [311:280] p_state_anchor = 0
    // [279:248] p_target_syndrome = 0
    // [247:216] p_mirror_stamp = 0
    // [215:184] p_tof_ps = 50000
    // [183:152] p_max_tof_ps = 133425
    // [151:120] p_hard_kill_tof_ps = 266850
    // [119:88]  seq_tick = 0
    // [87:72]   cand_id = 0
    // [71:56]   wit_id = 0
    // [55:40]   lease_cycles = 4
    // [39:32]   np_slot_id = 0
    // [31:24]   np_trap_lim = 3
    // [23:16]   min_step_pop = 2
    // [15:8]    max_step_pop = 12
    // [7:0]     flags: [6]=wal, [5]=p_force, [4]=np_direct, [3]=diode_leak,
    //                  [2]=p_valid, [1]=np_valid, [0]=p_link_lock_ok (=1)
    localparam [407:0] POR_SAFE_HOLD_FRAME = {
        32'd0, 32'd0, 32'd0,
        32'd0, 32'd0, 32'd0,
        32'd50000, 32'd133425, 32'd266850,
        32'd0,
        16'd0, 16'd0, 16'd4,
        8'd0, 8'd3, 8'd2, 8'd12,
        8'b0000_0001
    };

    reg [407:0] rx_shift;
    reg [407:0] rx_latched;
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

    wire [7:0]  state_w, dir_w;
    wire [31:0] pi_w;
    wire [15:0] scar_w, mv_w;
    wire        core_actuate_5v;
    wire        immediate_fault = ext_kill_in || (!por_rst_n);

    always @(posedge clk_24mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            cs_sync     <= 3'b111;
            rx_latched  <= POR_SAFE_HOLD_FRAME;
            eval_pulse  <= 1'b0;
            tx_snapshot <= {8'h3C, 88'd0};
        end else begin
            cs_sync    <= {cs_sync[1:0], spi_cs_n};
            eval_pulse <= 1'b0;
            if ((!cs_sync[2]) && cs_sync[1]) begin
                rx_latched <= rx_shift;
                eval_pulse <= 1'b1;
            end
            tx_snapshot <= {state_w, dir_w, mv_w, scar_w, 16'd0, pi_w};
        end
    end

    always @(posedge spi_sclk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            rx_shift <= POR_SAFE_HOLD_FRAME;
        end else if (!spi_cs_n) begin
            rx_shift <= {rx_shift[406:0], spi_mosi};
        end
    end

    antiparallel_p_np_sluice u_core (
        .clk                  (clk_24mhz),
        .por_rst_n            (por_rst_n),
        .eval_valid           (eval_pulse),
        .ext_kill_in          (ext_kill_sync),
        .l01_key_raw          (l01_key_raw),
        .diode_reverse_leak   (rx_latched[3]),
        .p_link_lock_ok       (rx_latched[0]),
        .np_valid             (rx_latched[1]),
        .p_valid              (rx_latched[2]),
        .np_claim_direct_open (rx_latched[4]),
        .p_force_open_claim   (rx_latched[5]),
        .wal_committed        (rx_latched[6]),
        .np_slot_id           (rx_latched[39:32]),
        .np_trap_lim          (rx_latched[31:24]),
        .min_step_pop         (rx_latched[23:16]),
        .max_step_pop         (rx_latched[15:8]),
        .lease_cycles         (rx_latched[55:40]),
        .np_w_pre             (rx_latched[407:376]),
        .np_step              (rx_latched[375:344]),
        .np_w_post            (rx_latched[343:312]),
        .p_state_anchor       (rx_latched[311:280]),
        .p_target_syndrome    (rx_latched[279:248]),
        .p_mirror_stamp       (rx_latched[247:216]),
        .p_tof_ps             (rx_latched[215:184]),
        .p_max_tof_ps         (rx_latched[183:152]),
        .p_hard_kill_tof_ps   (rx_latched[151:120]),
        .seq_tick             (rx_latched[119:88]),
        .cand_id              ({16'd0, rx_latched[87:72]}),
        .wit_id               ({16'd0, rx_latched[71:56]}),
        .state_out            (state_w),
        .pnp_dir_out          (dir_w),
        .pi_residual_out      (pi_w),
        .np_scar_mask_out     (scar_w),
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
