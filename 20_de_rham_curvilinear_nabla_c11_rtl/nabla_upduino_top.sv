`default_nettype none

module nabla_upduino_top (
    input  wire clk_12mhz,
    input  wire async_estop_n,
    input  wire spi_sck,
    input  wire spi_cs_n,
    input  wire spi_mosi,
    output wire spi_miso,
    output wire actuator_rail_en,
    output wire actuator_rail_en_n,
    output wire kill_latched_pin,
    output wire cooling_active_pin
);
    reg [2:0] sck_sync, cs_sync;
    reg [1:0] mosi_sync;
    always @(posedge clk_12mhz) begin
        sck_sync  <= {sck_sync[1:0],  spi_sck};
        cs_sync   <= {cs_sync[1:0],   spi_cs_n};
        mosi_sync <= {mosi_sync[0],   spi_mosi};
    end

    wire sck_rise  = (sck_sync[2:1] == 2'b01);
    wire cs_rise   = (cs_sync[2:1]  == 2'b01);
    wire cs_active = ~cs_sync[1];

    reg [739:0] sh_in;
    reg [95:0]  sh_out;
    reg         step_en_r, latch_out_r;

    wire [7:0]  state_out;
    wire [3:0]  hpis_vec;
    wire signed [31:0] lap_out, div_out, curl_out, grad_out;
    wire        q_open, kill_l, trap_l, cool_a;
    wire [31:0] wal_head_out, wal_count_out;

    always @(posedge clk_12mhz) begin
        step_en_r   <= 1'b0;
        latch_out_r <= step_en_r;
        if (cs_active && sck_rise) begin
            sh_in  <= {sh_in[738:0], mosi_sync[1]};
            sh_out <= {sh_out[94:0], 1'b0};
        end else if (cs_rise) begin
            step_en_r <= 1'b1;
        end else if (latch_out_r) begin
            sh_out <= {state_out, hpis_vec, 3'b000, trap_l, lap_out[15:0], div_out[15:0], wal_head_out, wal_count_out[15:0]};
        end
    end

    assign spi_miso           = sh_out[95];
    assign actuator_rail_en   = q_open;
    assign actuator_rail_en_n = ~q_open;
    assign kill_latched_pin   = kill_l;
    assign cooling_active_pin = cool_a;

    nabla_cube_sluice core (
        .clk(clk_12mhz),
        .rst_n(1'b1),
        .async_kill_n(async_estop_n),
        .step_en(step_en_r),
        .s_anchor(sh_in[739:708]),
        .y_cand(sh_in[707:676]),
        .q_pass1(sh_in[675:644]),
        .q_pass2(sh_in[643:612]),
        .f_corners_flat(sh_in[611:484]),
        .e_edges_flat(sh_in[483:292]),
        .b_faces_flat(sh_in[291:196]),
        .q_source(sh_in[195:180]),
        .s_star_flat(sh_in[179:68]),
        .lap_open_max(32'sd50),
        .lap_kill_max(32'sd2000),
        .require_exact_grad(sh_in[67]),
        .require_curl_zero(sh_in[66]),
        .mandate_granted(sh_in[65]),
        .action_id(sh_in[64:33]),
        .witness_id(sh_in[32:1]),
        .l01_kill_reset(sh_in[0]),
        .l01_trap_clear(1'b0),
        .state_out(state_out),
        .hpis_vec(hpis_vec),
        .laplacian_out(lap_out),
        .div_residual_out(div_out),
        .curl_l1_out(curl_out),
        .grad_l1_out(grad_out),
        .q_open(q_open),
        .kill_latched_out(kill_l),
        .trap_latched_out(trap_l),
        .cooling_active_out(cool_a),
        .wal_head_out(wal_head_out),
        .wal_count_out(wal_count_out)
    );
endmodule
`default_nettype wire
