`default_nettype none
`timescale 1ns / 1ps

module tb_rfel_asib_phase_mirror_sluice;
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg               eval_valid = 1'b0;
    reg               ext_kill_in = 1'b0;
    reg               l01_key_raw = 1'b0;
    reg [15:0]        bom_mass_sum_kg = 16'd1441;
    reg [15:0]        declared_mass_kg = 16'd1441;
    reg [31:0]        rated_energy_wh = 32'd50000;
    reg [7:0]         claimed_wh_per_kg = 8'd34;
    reg signed [31:0] temp_min_mk = 32'sd293150;
    reg signed [31:0] temp_max_mk = 32'sd295150;
    reg signed [31:0] v_cell_min_mv = 32'sd1400;
    reg signed [31:0] v_cell_max_mv = 32'sd1420;
    reg [15:0]        pressure_kpag = 16'd5;
    reg               spill_tray_wet = 1'b0;
    reg               drain_valve_closed = 1'b1;
    reg               lid_bolts_torqued = 1'b1;
    reg               service_lockout_sw = 1'b0;
    reg               contactor_prev = 1'b0;
    reg [15:0]        bus_measured_mv = 16'd0;
    reg               precharge_ready = 1'b1;
    reg               wal_synced = 1'b1;
    reg [7:0]         collar_trap_lim = 8'd2;
    reg [31:0]        seq_tick = 32'd0;
    reg [31:0]        cand_id = 32'd10;
    reg [31:0]        wit_id = 32'd202;

    wire [7:0]         state_out, bms_dir_out;
    wire signed [31:0] p_temp_mk_out, p_volt_mv_out;
    wire signed [63:0] r_temp_mk_out, r_volt_mv_out;
    wire               actuate_5v;
    wire [15:0]        voltage_mv_out;

    always #10 clk = ~clk;

    rfel_asib_phase_mirror_sluice dut (
        .clk                (clk),
        .por_rst_n          (por_rst_n),
        .eval_valid         (eval_valid),
        .ext_kill_in        (ext_kill_in),
        .l01_key_raw        (l01_key_raw),
        .bom_mass_sum_kg    (bom_mass_sum_kg),
        .declared_mass_kg   (declared_mass_kg),
        .rated_energy_wh    (rated_energy_wh),
        .claimed_wh_per_kg  (claimed_wh_per_kg),
        .temp_min_mk        (temp_min_mk),
        .temp_max_mk        (temp_max_mk),
        .v_cell_min_mv      (v_cell_min_mv),
        .v_cell_max_mv      (v_cell_max_mv),
        .pressure_kpag      (pressure_kpag),
        .spill_tray_wet     (spill_tray_wet),
        .drain_valve_closed (drain_valve_closed),
        .lid_bolts_torqued  (lid_bolts_torqued),
        .service_lockout_sw (service_lockout_sw),
        .contactor_prev     (contactor_prev),
        .bus_measured_mv    (bus_measured_mv),
        .precharge_ready    (precharge_ready),
        .wal_synced         (wal_synced),
        .collar_trap_lim    (collar_trap_lim),
        .seq_tick           (seq_tick),
        .cand_id            (cand_id),
        .wit_id             (wit_id),
        .state_out          (state_out),
        .bms_dir_out        (bms_dir_out),
        .p_temp_mk_out      (p_temp_mk_out),
        .r_temp_mk_out      (r_temp_mk_out),
        .p_volt_mv_out      (p_volt_mv_out),
        .r_volt_mv_out      (r_volt_mv_out),
        .actuate_5v         (actuate_5v),
        .voltage_mv_out     (voltage_mv_out)
    );

    initial begin
        #1 por_rst_n = 1'b0;
        #4 por_rst_n = 1'b1;

        // 1. Oppstarts-HOLD -> OPEN (5000 mV)
        @(negedge clk); eval_valid = 1'b1; seq_tick = 32'd1;
        @(posedge clk); #1;
        @(negedge clk); seq_tick = 32'd2;
        @(posedge clk); #1;
        if (state_out !== 8'hA5 || actuate_5v !== 1'b1 || voltage_mv_out !== 16'd5000)
            $fatal(1, "Feil i OPEN");

        // 2. Glaubersalt-krage (+3 C) -> HOLD + bms_dir_out == 0x03
        @(negedge clk); seq_tick = 32'd3; temp_min_mk = 32'sd276150;
        @(posedge clk); #1;
        if (state_out !== 8'h3C || bms_dir_out !== 8'h03 || actuate_5v !== 1'b0)
            $fatal(1, "Feil i Mirabilite HOLD");

        // 3. Midt i syklus (#1, 16 ns før neste klokkeflanke!): H2-overtrykk 40 kPa_g ved eval_valid=0
        //    Skal tømme både state_out og bms_dir_out til 0x00 momentant!
        #2;
        eval_valid = 1'b0;
        pressure_kpag = 16'd40;
        #1;
        if (state_out !== 8'h00 || bms_dir_out !== 8'h00 || r_temp_mk_out !== 64'sd0 || actuate_5v !== 1'b0)
            $fatal(1, "Sub-syklus (<1 clk) kombinatorisk kutt på direktivbuss sviktet!");

        $display("SUBCYCLE_RFEL149_CUT_PASS");
        $finish;
    end
endmodule
