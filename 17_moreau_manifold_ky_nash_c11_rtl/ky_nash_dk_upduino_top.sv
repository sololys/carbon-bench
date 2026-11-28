/* ============================================================================
 * ky_nash_dk_upduino_top.sv
 * Lattice iCE40UP5K-SG48 (UPduino v3.1) SPI-Slave SoC Wrapper for CELL_17C
 * ============================================================================ */

module ky_nash_dk_upduino_top (
    input  logic clk_12m,
    input  logic rst_l01_btn_n,
    input  logic async_estop_n,
    input  logic spi_cs_n,
    input  logic spi_sck,
    input  logic spi_mosi,
    output logic spi_miso,
    output logic gate_open_pin,
    output logic gate_open_n_pin,
    output logic led_g_n,
    output logic led_b_n,
    output logic led_r_n
);
    /* 2-FF SPI CDC synchronizers */
    logic [2:0] cs_sync, sck_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk_12m) begin
        if (!rst_l01_btn_n) begin
            cs_sync   <= 3'b111;
            sck_sync  <= 3'b000;
            mosi_sync <= 2'b00;
        end else begin
            cs_sync   <= {cs_sync[1:0],   spi_cs_n};
            sck_sync  <= {sck_sync[1:0],  spi_sck};
            mosi_sync <= {mosi_sync[0],   spi_mosi};
        end
    end

    wire cs_active = ~cs_sync[1];
    wire sck_rise  = (sck_sync[2:1] == 2'b01);
    wire sck_fall  = (sck_sync[2:1] == 2'b10);
    wire cs_done   = (cs_sync[2:1]  == 2'b01);

    /* 304-bit MOSI frame -> ky_nash_dk_sluice inputs, 112-bit MISO telemetry */
    logic [303:0] rx_sh;
    logic [111:0] tx_sh;

    logic [7:0]         verdict_out;
    logic [2:0]         dk_vec;
    logic               q_open, q_open_n, kill_latched, trap_latched_out;
    logic signed [35:0] verified_u_net;
    logic [31:0]        wal_head, wal_count;

    always_ff @(posedge clk_12m) begin
        if (!rst_l01_btn_n) begin
            rx_sh    <= 304'd0;
            tx_sh    <= 112'd0;
            spi_miso <= 1'b0;
        end else begin
            if (cs_active && sck_rise) begin
                rx_sh <= {rx_sh[302:0], mosi_sync[1]};
            end
            if (cs_done) begin
                tx_sh <= {verdict_out, 3'd0, trap_latched_out, dk_vec, 1'b0,
                          verified_u_net[31:0], wal_head, wal_count};
            end else if (cs_active && sck_fall) begin
                spi_miso <= tx_sh[111];
                tx_sh    <= {tx_sh[110:0], 1'b0};
            end
        end
    end

    ky_nash_dk_sluice u_sluice (
        .clk                (clk_12m),
        .rst_n              (rst_l01_btn_n),
        .step_en            (cs_done),
        .async_kill_n       (async_estop_n),
        .l01_kill_reset     (rx_sh[303]),
        .l01_trap_clear     (rx_sh[302]),
        .symmetry_peer_equal(rx_sh[301]),
        .pi_zero            (rx_sh[300]),
        .inject_rail_fault  (rx_sh[299]),
        .in_action_space    (rx_sh[298]),
        .medium_intact      (rx_sh[297]),
        .uncertainty_high   (rx_sh[296]),
        .cand_arith_valid   (rx_sh[295]),
        .action_id          (rx_sh[294:263]),
        .witness_id         (rx_sh[262:231]),
        .u_local            (rx_sh[230:199]),
        .c_structure        (rx_sh[198:167]),
        .s_irreversible     (rx_sh[166:135]),
        .r_witness          (rx_sh[134:103]),
        .claimed_u_net      (rx_sh[102:67]),
        .current_u_net      (rx_sh[66:31]),
        .delta_k            ({rx_sh[30:0], rx_sh[294]}),
        .verdict_out        (verdict_out),
        .dk_vec             (dk_vec),
        .q_open             (q_open),
        .q_open_n           (q_open_n),
        .kill_latched       (kill_latched),
        .trap_latched_out   (trap_latched_out),
        .verified_u_net     (verified_u_net),
        .wal_head           (wal_head),
        .wal_count          (wal_count)
    );

    assign gate_open_pin   = q_open;
    assign gate_open_n_pin = q_open_n;
    assign led_g_n         = ~q_open;
    assign led_b_n         = ~(verdict_out == 8'h55);
    assign led_r_n         = ~(kill_latched | trap_latched_out);
endmodule
