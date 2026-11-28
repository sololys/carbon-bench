`default_nettype none

module atomic_sluice_upduino_top (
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
    /* Synchronize external SPI control into 12 MHz domain (504-bit shift frame) */
    reg [2:0] sck_sync, cs_sync;
    reg [1:0] mosi_sync;
    always @(posedge clk_12mhz) begin
        sck_sync  <= {sck_sync[1:0],  spi_sck};
        cs_sync   <= {cs_sync[1:0],   spi_cs_n};
        mosi_sync <= {mosi_sync[0],   spi_mosi};
    end

    wire sck_rise = (sck_sync[2:1] == 2'b01);
    wire cs_rise  = (cs_sync[2:1]  == 2'b01);
    wire cs_active = ~cs_sync[1];

    reg [503:0] sh_in;
    reg [95:0]  sh_out;
    reg         step_start_r;

    wire        step_done;
    wire [7:0]  state_out;
    wire [3:0]  hpis_vec;
    wire signed [15:0] u_out;
    wire signed [15:0] de_photon;
    wire        q_open, kill_l, trap_l, cool_a;
    wire [31:0] wal_head_out, wal_count_out;

    always @(posedge clk_12mhz) begin
        step_start_r <= 1'b0;
        if (cs_active && sck_rise) begin
            sh_in  <= {sh_in[502:0], mosi_sync[1]};
            sh_out <= {sh_out[94:0], 1'b0};
        end else if (cs_rise) begin
            step_start_r <= 1'b1;
        end else if (step_done) begin
            sh_out <= {state_out, hpis_vec, 3'b000, trap_l, u_out, de_photon, wal_head_out, wal_count_out[15:0]};
        end
    end

    assign spi_miso           = sh_out[95];
    assign actuator_rail_en   = q_open;
    assign actuator_rail_en_n = ~q_open;
    assign kill_latched_pin   = kill_l;
    assign cooling_active_pin = cool_a;

    atomic_sluice_3600 core (
        .clk(clk_12mhz),
        .rst_n(1'b1),
        .async_kill_n(async_estop_n),
        .step_start(step_start_r),
        .s_anchor(sh_in[503:472]),
        .y_cand(sh_in[471:440]),
        .q_pass1(sh_in[439:408]),
        .q_pass2(sh_in[407:376]),
        .n_init(sh_in[375:368]),
        .l_init(sh_in[367:360]),
        .ml_init(sh_in[359:352]),
        .two_ms_init(sh_in[351:344]),
        .n_final(sh_in[343:336]),
        .l_final(sh_in[335:328]),
        .ml_final(sh_in[327:320]),
        .two_ms_final(sh_in[319:312]),
        .occ_valid(sh_in[311]),
        .occ_n(sh_in[310:303]),
        .occ_l(sh_in[302:295]),
        .occ_ml(sh_in[294:287]),
        .occ_two_ms(sh_in[286:279]),
        .de_rydberg_claimed(sh_in[278:263]),
        .error_count(sh_in[262:247]),
        .rho_min_pm(sh_in[246:231]),
        .load_pm(sh_in[230:215]),
        .witness_age_cycles(sh_in[214:183]),
        .symmetry_peer_equal(sh_in[182]),
        .mandate_granted(sh_in[181]),
        .action_id(sh_in[180:149]),
        .witness_id(sh_in[148:117]),
        .loop_residual_pi(sh_in[116:101]),
        .u_nom(sh_in[100:85]),
        .u_lo(sh_in[84:69]),
        .u_hi(sh_in[68:53]),
        .g_t(sh_in[52:37]),
        .g_prev(sh_in[36:21]),
        .beta({sh_in[20:5]}),
        .b_t({12'd0, sh_in[4:1]}),
        .tau_hold(16'sd4096),
        .tau_kill(16'sd2048),
        .l01_kill_reset(sh_in[0]),
        .l01_trap_clear(1'b0),
        .inject_rail_fault(1'b0),
        .step_done(step_done),
        .state_out(state_out),
        .hpis_vec(hpis_vec),
        .u_out(u_out),
        .de_photon(de_photon),
        .q_open(q_open),
        .kill_latched_out(kill_l),
        .trap_latched_out(trap_l),
        .cooling_active_out(cool_a),
        .wal_head_out(wal_head_out),
        .wal_count_out(wal_count_out)
    );
endmodule
`default_nettype wire
