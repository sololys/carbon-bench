`default_nettype none

module curvilinear_upduino_top (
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

    reg [829:0] sh_in;
    reg [95:0]  sh_out;
    reg         step_start_r;

    wire        step_done;
    wire [7:0]  state_out;
    wire [3:0]  hpis_vec;
    wire signed [31:0] lap_res_out, div_res_out;
    wire        sing_flt, vort_det, q_open, kill_l, trap_l, cool_a;
    wire [31:0] wal_head_out, wal_count_out;

    always @(posedge clk_12mhz) begin
        step_start_r <= 1'b0;
        if (cs_active && sck_rise) begin
            sh_in  <= {sh_in[828:0], mosi_sync[1]};
            sh_out <= {sh_out[94:0], 1'b0};
        end else if (cs_rise) begin
            step_start_r <= 1'b1;
        end else if (step_done) begin
            sh_out <= {state_out, hpis_vec, 1'b0, sing_flt, vort_det, trap_l, lap_res_out[15:0], div_res_out[15:0], wal_head_out, wal_count_out[15:0]};
        end
    end

    assign spi_miso           = sh_out[95];
    assign actuator_rail_en   = q_open;
    assign actuator_rail_en_n = ~q_open;
    assign kill_latched_pin   = kill_l;
    assign cooling_active_pin = cool_a;

    curvilinear_nabla_sluice core (
        .clk(clk_12mhz),
        .rst_n(1'b1),
        .async_kill_n(async_estop_n),
        .step_start(step_start_r),
        .s_anchor(sh_in[829:798]),
        .y_cand(sh_in[797:766]),
        .q_pass1(sh_in[765:734]),
        .q_pass2(sh_in[733:702]),
        .coord_sys(sh_in[701:694]),
        .at_radial_origin(sh_in[693]),
        .at_north_pole(sh_in[692]),
        .f_corners_flat(sh_in[691:564]),
        .e_edges_flat(sh_in[563:372]),
        .b_faces_flat(sh_in[371:276]),
        .q_source(sh_in[275:260]),
        .s_star_flat(sh_in[259:148]),
        .hodge_w_flat(sh_in[147:100]),
        .lap_source(sh_in[99:68]),
        .lap_open_max(32'sd50),
        .lap_kill_max(32'sd2000),
        .require_exact_grad(sh_in[67]),
        .require_curl_zero(sh_in[66]),
        .mandate_granted(sh_in[65]),
        .action_id(sh_in[64:33]),
        .witness_id(sh_in[32:1]),
        .l01_kill_reset(sh_in[0]),
        .l01_trap_clear(1'b0),
        .step_done(step_done),
        .state_out(state_out),
        .hpis_vec(hpis_vec),
        .lap_residual_out(lap_res_out),
        .div_residual_out(div_res_out),
        .singularity_fault_out(sing_flt),
        .vortex_detected_out(vort_det),
        .q_open(q_open),
        .kill_latched_out(kill_l),
        .trap_latched_out(trap_l),
        .cooling_active_out(cool_a),
        .wal_head_out(wal_head_out),
        .wal_count_out(wal_count_out)
    );
endmodule
`default_nettype wire
