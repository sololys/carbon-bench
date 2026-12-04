`timescale 1ns/1ps
`default_nettype none

/*
 * Cell 47 — SG48 Pin-Bounded Mode-0 SPI + HPIS Copper Override Top Wrapper (iCE40UP5K-SG48)
 */

module motherboard_mmu_spi_top (
    input  wire clk_12mhz,
    input  wire por_rst_n,
    input  wire logic_rst_n,
    input  wire ext_kill_n,
    input  wire spi_cs_n,
    input  wire spi_sck,
    input  wire spi_mosi,
    output wire spi_miso,
    output wire actuate_5v_pin,
    output wire weir_dump_pin,
    output wire kill_led_pin
);

    reg [2:0] sck_sync_q;
    reg [2:0] cs_sync_q;
    reg [1:0] mosi_sync_q;
    reg [1:0] kill_sync_q;
    reg [1:0] lrst_sync_q;

    reg [415:0] rx_shift_q;
    reg [127:0] tx_shift_q;
    reg [8:0]   bit_cnt_q;
    reg         eval_start_q;
    reg         spi_err_lrst_q;
    reg [2:0]   weir_cmd_q;
    reg [1:0]   rails_cmd_q;
    reg         hpis_byp_cmd_q;

    wire cs_active  = !cs_sync_q[1];
    wire cs_falling = cs_sync_q[2] && (!cs_sync_q[1]);
    wire cs_rising  = (!cs_sync_q[2]) && cs_sync_q[1];
    wire sck_rising = (!sck_sync_q[2]) && sck_sync_q[1];
    wire sck_fall   = sck_sync_q[2] && (!sck_sync_q[1]);

    wire               busy_w, eval_done_w, act_5v_w, weir_dump_w, rtrip_w, wal_app_w;
    wire        [7:0]  state_w, scar_w, fault_w, cool_w, cg_w;
    wire        [15:0] v_mv_w, pi_w, wal_cnt_w;
    wire signed [15:0] u_out_w;
    wire        [31:0] margin_w, lreq_w, wal_head_w;

    wire [7:0] status_pack_w = {cg_w[3:0], rtrip_w, wal_app_w, cool_w[1:0]};
    wire       ext_kill_comb = (!ext_kill_n) || (!kill_sync_q[1]);

    always @(posedge clk_12mhz or negedge por_rst_n) begin
        if (!por_rst_n) begin
            sck_sync_q     <= 3'b000;
            cs_sync_q      <= 3'b111;
            mosi_sync_q    <= 2'b00;
            kill_sync_q    <= 2'b11;
            lrst_sync_q    <= 2'b11;
            rx_shift_q     <= {416{1'b0}};
            tx_shift_q     <= 128'd0;
            bit_cnt_q      <= 9'd0;
            eval_start_q   <= 1'b0;
            spi_err_lrst_q <= 1'b0;
            weir_cmd_q     <= 3'd1;
            rails_cmd_q    <= 2'b01;
            hpis_byp_cmd_q <= 1'b0;
        end else begin
            sck_sync_q     <= {sck_sync_q[1:0], spi_sck};
            cs_sync_q      <= {cs_sync_q[1:0], spi_cs_n};
            mosi_sync_q    <= {mosi_sync_q[0], spi_mosi};
            kill_sync_q    <= {kill_sync_q[0], ext_kill_n};
            lrst_sync_q    <= {lrst_sync_q[0], logic_rst_n};
            eval_start_q   <= 1'b0;
            spi_err_lrst_q <= 1'b0;

            if (cs_falling) begin
                bit_cnt_q  <= 9'd0;
                tx_shift_q <= {
                    state_w, scar_w, fault_w, status_pack_w,
                    v_mv_w, u_out_w[15:0],
                    margin_w, wal_head_w
                };
            end else if (cs_active && sck_rising) begin
                rx_shift_q <= {rx_shift_q[414:0], mosi_sync_q[1]};
                bit_cnt_q  <= (bit_cnt_q == 9'h1FF) ? 9'h1FF : (bit_cnt_q + 9'd1);
            end else if (cs_active && sck_fall) begin
                tx_shift_q <= {tx_shift_q[126:0], 1'b0};
            end else if (cs_rising) begin
                if ((bit_cnt_q == 9'd416) && (!busy_w)) begin
                    eval_start_q   <= 1'b1;
                    weir_cmd_q     <= rx_shift_q[10:8];
                    rails_cmd_q    <= rx_shift_q[2:1];
                    hpis_byp_cmd_q <= rx_shift_q[6];
                end else if ((bit_cnt_q != 9'd0) && (bit_cnt_q != 9'd128) && (bit_cnt_q != 9'd416)) begin
                    spi_err_lrst_q <= 1'b1;
                end
            end
        end
    end

    motherboard_mmu_sluice u_core (
        .clk                  (clk_12mhz),
        .rst_n                (por_rst_n),
        .logic_rst_n          (lrst_sync_q[1] && (!spi_err_lrst_q)),
        .ext_kill_in          (ext_kill_comb),
        .eval_start           (eval_start_q),
        .seq_tick_in          (rx_shift_q[415:384]),
        .act_id_in            (rx_shift_q[383:352]),
        .wit_id_in            (rx_shift_q[351:320]),
        .l01_token_in         (rx_shift_q[319:288]),
        .candidate_x_in       (rx_shift_q[287:256]),
        .mirror_key_in        (32'hA55AA55A),
        .fwd_bus_y_in         (rx_shift_q[255:224]),
        .addr_offset_in       (rx_shift_q[223:192]),
        .page_bytes_in        (32'd4096),
        .mem_cur_pages_in     (rx_shift_q[191:160]),
        .mem_high_pages_in    (32'd80),
        .mem_max_pages_in     (32'd100),
        .n_erased_bits_in     (16'd320),
        .landauer_min_uj_in   (16'd3),
        .q_diss_uj_in         (rx_shift_q[159:128]),
        .hyst_area_pdq_in     (rx_shift_q[127:112]),
        .hyst_min_pdq_in      (16'd50),
        .dstate_wait_ticks_in (rx_shift_q[111:96]),
        .watchdog_max_ticks_in(16'd20),
        .sigkill_sent_in      (rx_shift_q[95:88]),
        .os_proc_reaped_in    (rx_shift_q[87:80]),
        .u_cmd_in             ($signed(rx_shift_q[79:64])),
        .u_max_in             (16'sd200),
        .weir_pressure_in     ({8'd0, weir_cmd_q, 5'd0}),
        .weir_geom_max_in     (16'd100),
        .cand_scar_in         ({4'd0, rx_shift_q[15:12]}),
        .flags_in             ({rx_shift_q[7], hpis_byp_cmd_q, rx_shift_q[5:3], rails_cmd_q, rx_shift_q[0]}),
        .busy_out             (busy_w),
        .eval_done_out        (eval_done_w),
        .actuate_5v           (act_5v_w),
        .weir_dump_out        (weir_dump_w),
        .state_out            (state_w),
        .scar_mask_out        (scar_w),
        .fault_code_out       (fault_w),
        .cooldown_out         (cool_w),
        .cgroup_zone_out      (cg_w),
        .roundtrip_ok_out     (rtrip_w),
        .wal_appended_out     (wal_app_w),
        .voltage_mv_out       (v_mv_w),
        .pi_comb_out          (pi_w),
        .wal_count_out        (wal_cnt_w),
        .u_out                (u_out_w),
        .margin_pages_out     (margin_w),
        .landauer_req_uj_out  (lreq_w),
        .wal_head_out         (wal_head_w)
    );

    assign spi_miso       = cs_active ? tx_shift_q[127] : 1'b0;
    assign actuate_5v_pin = act_5v_w && ext_kill_n;
    assign weir_dump_pin  = weir_dump_w;
    assign kill_led_pin   = (state_w == 8'h00) || (!ext_kill_n);

endmodule

`default_nettype wire
