`default_nettype none

module arithmetic_upduino_top (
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

    reg [586:0] sh_in;
    reg [95:0]  sh_out;
    reg         step_start_r;

    wire        step_done;
    wire [7:0]  state_out;
    wire [3:0]  hpis_vec;
    wire signed [15:0] u_btern_out;
    wire [15:0] hensel_inv_out, zeck_dec_out;
    wire        si_ok, zeck_ok, q_open, kill_l, trap_l, cool_a;
    wire [31:0] wal_head_out, wal_count_out;

    always @(posedge clk_12mhz) begin
        step_start_r <= 1'b0;
        if (cs_active && sck_rise) begin
            sh_in  <= {sh_in[585:0], mosi_sync[1]};
            sh_out <= {sh_out[94:0], 1'b0};
        end else if (cs_rise) begin
            step_start_r <= 1'b1;
        end else if (step_done) begin
            sh_out <= {state_out, hpis_vec, 1'b0, si_ok, zeck_ok, trap_l, u_btern_out, hensel_inv_out, wal_head_out, zeck_dec_out ^ wal_count_out[15:0]};
        end
    end

    assign spi_miso           = sh_out[95];
    assign actuator_rail_en   = q_open;
    assign actuator_rail_en_n = ~q_open;
    assign kill_latched_pin   = kill_l;
    assign cooling_active_pin = cool_a;

    arithmetic_codex_sluice core (
        .clk(clk_12mhz),
        .rst_n(1'b1),
        .async_kill_n(async_estop_n),
        .step_start(step_start_r),
        .s_anchor(sh_in[586:555]),
        .y_cand(sh_in[554:523]),
        .q_pass1(sh_in[522:491]),
        .q_pass2(sh_in[490:459]),
        .dim_num_flat(sh_in[458:403]),
        .dim_den_flat(sh_in[402:347]),
        .dim_req_flat(sh_in[346:291]),
        .p_l(sh_in[290:275]),
        .q_l(sh_in[274:259]),
        .p_r(sh_in[258:243]),
        .q_r(sh_in[242:227]),
        .a_l(sh_in[226:211]),
        .b_l(sh_in[210:195]),
        .a_r(sh_in[194:179]),
        .b_r(sh_in[178:163]),
        .hensel_odd_d(sh_in[162:147]),
        .hensel_rhs(sh_in[146:131]),
        .hensel_x_claimed(sh_in[130:115]),
        .zeck_bits(sh_in[114:99]),
        .zeck_expected_val(sh_in[98:83]),
        .btern_rails(sh_in[82:67]),
        .mandate_granted(sh_in[66]),
        .action_id(sh_in[65:34]),
        .witness_id(sh_in[33:2]),
        .l01_kill_reset(sh_in[1]),
        .l01_trap_clear(sh_in[0]),
        .step_done(step_done),
        .state_out(state_out),
        .hpis_vec(hpis_vec),
        .u_btern_out(u_btern_out),
        .hensel_inv_out(hensel_inv_out),
        .zeck_decoded_out(zeck_dec_out),
        .si_ok_out(si_ok),
        .zeck_ok_out(zeck_ok),
        .q_open(q_open),
        .kill_latched_out(kill_l),
        .trap_latched_out(trap_l),
        .cooling_active_out(cool_a),
        .wal_head_out(wal_head_out),
        .wal_count_out(wal_count_out)
    );
endmodule
`default_nettype wire
