`timescale 1ns/1ps
/* ============================================================================
 * cvtk_cpca_upduino_top.sv
 * Lattice iCE40UP5K-SG48 (UPduino v3.1) SPI-Slave SoC Wrapper for CELL_18A
 * ============================================================================ */

module cvtk_cpca_upduino_top (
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
    logic [2:0] cs_sync, sck_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk_12m) begin
        if (!rst_l01_btn_n) begin
            cs_sync   <= 3'b111;
            sck_sync  <= 3'b000;
            mosi_sync <= 2'b00;
        end else begin
            cs_sync   <= {cs_sync[1:0],  spi_cs_n};
            sck_sync  <= {sck_sync[1:0], spi_sck};
            mosi_sync <= {mosi_sync[0],  spi_mosi};
        end
    end

    wire cs_active = ~cs_sync[1];
    wire sck_rise  = (sck_sync[2:1] == 2'b01);
    wire sck_fall  = (sck_sync[2:1] == 2'b10);
    wire cs_done   = (cs_sync[2:1]  == 2'b01);

    logic [404:0] rx_sh;
    logic [95:0]  tx_sh;

    logic               eval_done;
    logic [7:0]         verdict_out;
    logic [3:0]         hpis_vec;
    logic signed [15:0] u_out;
    logic               q_open, kill_latched, trap_latched_out, cooling_active;
    logic [31:0]        wal_head, wal_count;

    always_ff @(posedge clk_12m) begin
        if (!rst_l01_btn_n) begin
            rx_sh    <= 405'd0;
            tx_sh    <= 96'd0;
            spi_miso <= 1'b0;
        end else begin
            if (cs_active && sck_rise) begin
                rx_sh <= {rx_sh[403:0], mosi_sync[1]};
            end
            if (eval_done) begin
                tx_sh <= {verdict_out, 3'd0, trap_latched_out, hpis_vec,
                          u_out[15:0], wal_head, wal_count};
            end else if (cs_active && sck_fall) begin
                spi_miso <= tx_sh[95];
                tx_sh    <= {tx_sh[94:0], 1'b0};
            end
        end
    end

    cvtk_cpca_stack u_stack (
        .clk                 (clk_12m),
        .rst_n               (rst_l01_btn_n),
        .eval_start          (cs_done),
        .async_kill_n        (async_estop_n),
        .s_anchor            (rx_sh[404:373]),
        .y_cand              (rx_sh[372:341]),
        .q_key_pass1         (rx_sh[340:309]),
        .q_key_pass2         (rx_sh[308:277]),
        .uncertainty_permille(rx_sh[276:261]),
        .irreversib_permille (rx_sh[260:245]),
        .capa_load_permille  (rx_sh[244:229]),
        .witness_age_cycles  (rx_sh[228:197]),
        .action_id           (rx_sh[196:165]),
        .witness_id          (rx_sh[164:133]),
        .u_nom               (rx_sh[132:117]),
        .u_lo                (rx_sh[116:101]),
        .u_hi                (rx_sh[100:85]),
        .g_t                 (rx_sh[84:69]),
        .g_prev              (rx_sh[68:53]),
        .beta                (rx_sh[52:37]),
        .b_t                 (rx_sh[36:21]),
        .tau_hold            (rx_sh[20:5]),
        .tau_kill            ({rx_sh[4:0], rx_sh[15:5]}),
        .symmetry_peer_equal (rx_sh[4]),
        .mandate_granted     (rx_sh[3]),
        .l01_kill_reset      (rx_sh[2]),
        .l01_trap_clear      (rx_sh[1]),
        .inject_rail_fault   (rx_sh[0]),
        .eval_done           (eval_done),
        .verdict_out         (verdict_out),
        .hpis_vec            (hpis_vec),
        .u_out               (u_out),
        .q_open              (q_open),
        .kill_latched        (kill_latched),
        .trap_latched_out    (trap_latched_out),
        .cooling_active      (cooling_active),
        .wal_head            (wal_head),
        .wal_count           (wal_count)
    );

    assign gate_open_pin   = q_open;
    assign gate_open_n_pin = ~q_open;
    assign led_g_n         = ~q_open;
    assign led_b_n         = ~(verdict_out == 8'h3C);
    assign led_r_n         = ~(kill_latched | trap_latched_out);
endmodule
