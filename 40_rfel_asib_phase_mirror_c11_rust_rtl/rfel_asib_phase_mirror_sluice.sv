`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 149 — rfel_asib_phase_mirror_sluice.sv
// Syntetiserbar IEEE 1800-2012 RTL (0 SB_MAC16 DSP!) som sveiser R-FEL 50 kWh
// vandig Na2SO4-batterisluse med gjennomskytingsfritt 34-bits 2D (p, -e)-speil.
// =============================================================================

module rfel_asib_phase_mirror_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               eval_valid,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire [15:0]        bom_mass_sum_kg,
    input  wire [15:0]        declared_mass_kg,
    input  wire [31:0]        rated_energy_wh,
    input  wire [7:0]         claimed_wh_per_kg,
    input  wire signed [31:0] temp_min_mk,
    input  wire signed [31:0] temp_max_mk,
    input  wire signed [31:0] v_cell_min_mv,
    input  wire signed [31:0] v_cell_max_mv,
    input  wire [15:0]        pressure_kpag,
    input  wire               spill_tray_wet,
    input  wire               drain_valve_closed,
    input  wire               lid_bolts_torqued,
    input  wire               service_lockout_sw,
    input  wire               contactor_prev,
    input  wire [15:0]        bus_measured_mv,
    input  wire               precharge_ready,
    input  wire               wal_synced,
    input  wire [7:0]         collar_trap_lim,
    input  wire [31:0]        seq_tick,
    input  wire [31:0]        cand_id,
    input  wire [31:0]        wit_id,
    output wire [7:0]         state_out,
    output wire [7:0]         bms_dir_out,
    output wire signed [31:0] p_temp_mk_out,
    output wire signed [63:0] r_temp_mk_out,
    output wire signed [31:0] p_volt_mv_out,
    output wire signed [63:0] r_volt_mv_out,
    output wire               actuate_5v,
    output wire [15:0]        voltage_mv_out
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] BMS_DIR_NONE              = 8'h00;
    localparam [7:0] BMS_DIR_1_CHARGE_TAPER    = 8'h01;
    localparam [7:0] BMS_DIR_2_SHED_LOAD       = 8'h02;
    localparam [7:0] BMS_DIR_3_MIRABILITE_HEAT = 8'h03;
    localparam [7:0] BMS_DIR_4_ACTIVE_COOL     = 8'h04;

    localparam signed [31:0] POISON_32          = -32'sd2147483648;
    localparam signed [31:0] TEMP_EUTECTIC_KILL = 32'sd272150;
    localparam signed [31:0] TEMP_SAFE_MIN      = 32'sd278150;
    localparam signed [31:0] TEMP_SAFE_MAX      = 32'sd308150;
    localparam signed [31:0] TEMP_HARD_MAX_KILL = 32'sd313150;

    localparam signed [31:0] CELL_UV_KILL       = 32'sd800;
    localparam signed [31:0] CELL_SAFE_MIN      = 32'sd1050;
    localparam signed [31:0] CELL_SAFE_MAX      = 32'sd1720;
    localparam signed [31:0] CELL_HER_KILL      = 32'sd1800;
    localparam signed [31:0] CELL_SPREAD_LIM    = 32'sd80;

    // 2-FF CDC L01-synkronisering
    reg l01_s0, l01_s1, l01_prev;
    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            l01_s0   <= 1'b0;
            l01_s1   <= 1'b0;
            l01_prev <= 1'b0;
        end else begin
            l01_s0   <= l01_key_raw;
            l01_s1   <= l01_s0;
            l01_prev <= l01_s1;
        end
    end
    wire l01_rising = l01_s1 && !l01_prev;

    wire poison = (temp_min_mk == POISON_32) || (temp_max_mk == POISON_32) ||
                  (v_cell_min_mv == POISON_32) || (v_cell_max_mv == POISON_32);

    // DSP-fritt 4-trinns 3:2 Carry-Save Adder (CSA) tre for 8x16 -> 24-bits BOM-energisjekk (< 12 ns, 0 DSP!)
    wire [24:0] b25 = {9'd0, bom_mass_sum_kg};
    wire [24:0] pp0 = claimed_wh_per_kg[0] ? b25        : 25'd0;
    wire [24:0] pp1 = claimed_wh_per_kg[1] ? (b25 << 1) : 25'd0;
    wire [24:0] pp2 = claimed_wh_per_kg[2] ? (b25 << 2) : 25'd0;
    wire [24:0] pp3 = claimed_wh_per_kg[3] ? (b25 << 3) : 25'd0;
    wire [24:0] pp4 = claimed_wh_per_kg[4] ? (b25 << 4) : 25'd0;
    wire [24:0] pp5 = claimed_wh_per_kg[5] ? (b25 << 5) : 25'd0;
    wire [24:0] pp6 = claimed_wh_per_kg[6] ? (b25 << 6) : 25'd0;
    wire [24:0] pp7 = claimed_wh_per_kg[7] ? (b25 << 7) : 25'd0;

    wire [24:0] sA = pp0 ^ pp1 ^ pp2;
    wire [24:0] cA = ((pp0 & pp1) | (pp1 & pp2) | (pp0 & pp2)) << 1;
    wire [24:0] sB = pp3 ^ pp4 ^ pp5;
    wire [24:0] cB = ((pp3 & pp4) | (pp4 & pp5) | (pp3 & pp5)) << 1;

    wire [24:0] sC = sA ^ cA ^ pp6;
    wire [24:0] cC = ((sA & cA) | (cA & pp6) | (sA & pp6)) << 1;
    wire [24:0] sD = sB ^ cB ^ pp7;
    wire [24:0] cD = ((sB & cB) | (cB & pp7) | (sB & pp7)) << 1;

    wire [24:0] sE = sC ^ cC ^ sD;
    wire [24:0] cE = ((sC & cC) | (cC & sD) | (sC & sD)) << 1;

    wire [24:0] sF = sE ^ cE ^ cD;
    wire [24:0] cF = ((sE & cE) | (cE & cD) | (sE & cD)) << 1;

    wire [24:0] claimed_wh_25 = sF + cF;
    wire [23:0] claimed_wh    = claimed_wh_25[23:0];
    wire bom_bad = (bom_mass_sum_kg == 16'd0) ||
                   (declared_mass_kg < bom_mass_sum_kg) ||
                   (rated_energy_wh == 32'd0) ||
                   ({8'd0, claimed_wh} > rated_energy_wh);

    wire weld_bad = (!contactor_prev) && (bus_measured_mv > 16'd500);
    wire gas_leak = (pressure_kpag > 16'd35) || spill_tray_wet;
    wire cfg_bad  = (collar_trap_lim == 8'd0);

    wire temp_kill = poison ||
                     (temp_min_mk > temp_max_mk) ||
                     (temp_min_mk <= TEMP_EUTECTIC_KILL) ||
                     (temp_max_mk > TEMP_HARD_MAX_KILL);

    wire volt_kill = poison ||
                     (v_cell_min_mv > v_cell_max_mv) ||
                     (v_cell_min_mv < CELL_UV_KILL) ||
                     (v_cell_max_mv > CELL_HER_KILL);

    wire immediate_fault = ext_kill_in || poison || bom_bad || weld_bad || gas_leak || cfg_bad || temp_kill || volt_kill;

    wire spread_trap  = !volt_kill && ((v_cell_max_mv - v_cell_min_mv) > CELL_SPREAD_LIM);
    wire service_trap = (!service_lockout_sw) && (!drain_valve_closed || !lid_bolts_torqued);
    wire imm_trap     = spread_trap || service_trap;

    // Parallelt 1-trinns 34-bits 2D (p, -e)-fasespeil over K_T x K_V (eliminerer 4 serielle carry-kjeder!)
    wire signed [33:0] tmin34  = $signed({{2{temp_min_mk[31]}}, temp_min_mk});
    wire signed [33:0] tmax34  = $signed({{2{temp_max_mk[31]}}, temp_max_mk});
    wire signed [33:0] vmin34  = $signed({{2{v_cell_min_mv[31]}}, v_cell_min_mv});
    wire signed [33:0] vmax34  = $signed({{2{v_cell_max_mv[31]}}, v_cell_max_mv});

    wire signed [33:0] d_t_lo  = 34'sd278150 - tmin34;
    wire signed [33:0] d_t_hi  = tmax34 - 34'sd308150;
    wire signed [33:0] r_t_hi  = 34'sd308150 - tmax34;

    wire signed [33:0] d_v_lo  = 34'sd1050 - vmin34;
    wire signed [33:0] d_v_hi  = vmax34 - 34'sd1720;
    wire signed [33:0] r_v_hi  = 34'sd1720 - vmax34;

    wire               t_under = (temp_min_mk < TEMP_SAFE_MIN);
    wire               t_over  = !t_under && (temp_max_mk > TEMP_SAFE_MAX);
    wire               v_under = (v_cell_min_mv < CELL_SAFE_MIN);
    wire               v_over  = !v_under && (v_cell_max_mv > CELL_SAFE_MAX);

    wire signed [31:0] p_t     = t_under ? TEMP_SAFE_MIN : (t_over ? TEMP_SAFE_MAX : temp_max_mk);
    wire signed [31:0] p_v     = v_under ? CELL_SAFE_MIN : (v_over ? CELL_SAFE_MAX : v_cell_max_mv);

    wire signed [33:0] r_t34   = t_under ? d_t_lo : (t_over ? r_t_hi : 34'sd0);
    wire signed [33:0] r_v34   = v_under ? d_v_lo : (v_over ? r_v_hi : 34'sd0);

    wire [33:0]        abs_et  = t_under ? d_t_lo[33:0] : (t_over ? d_t_hi[33:0] : 34'd0);
    wire [33:0]        abs_ev  = v_under ? d_v_lo[33:0] : (v_over ? d_v_hi[33:0] : 34'd0);
    wire [39:0]        scaled_ev = {abs_ev, 6'd0};

    wire               any_collar = t_under || t_over || v_under || v_over;
    wire [7:0] dir_comb =
        (!any_collar)                 ? BMS_DIR_NONE :
        (scaled_ev >= {6'd0, abs_et}) ? (v_over ? BMS_DIR_1_CHARGE_TAPER : BMS_DIR_2_SHED_LOAD) :
                                        (t_under ? BMS_DIR_3_MIRABILITE_HEAT : BMS_DIR_4_ACTIVE_COOL);

    wire wit_ok = (cand_id != 32'd0) && (wit_id != 32'd0) && (wit_id != cand_id);

    reg               kill_latched, trap_latched, boot_verified, tick_seeded;
    reg [31:0]        last_tick;
    reg [7:0]         collar_streak;
    reg [7:0]         state_reg;
    reg [7:0]         bms_dir_reg;
    reg signed [31:0] p_t_reg, p_v_reg;
    reg signed [63:0] r_t_reg, r_v_reg;

    wire [7:0] next_streak = (collar_streak == 8'hFF) ? 8'hFF : (collar_streak + 8'd1);

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            kill_latched  <= 1'b0;
            trap_latched  <= 1'b0;
            boot_verified <= 1'b0;
            tick_seeded   <= 1'b0;
            last_tick     <= 32'd0;
            collar_streak <= 8'd0;
            state_reg     <= GATE_HOLD;
            bms_dir_reg   <= BMS_DIR_NONE;
            p_t_reg       <= 32'sd0;
            r_t_reg       <= 64'sd0;
            p_v_reg       <= 32'sd0;
            r_v_reg       <= 64'sd0;
        end else if (immediate_fault) begin
            kill_latched <= 1'b1;
            state_reg    <= GATE_KILL;
            bms_dir_reg  <= BMS_DIR_NONE;
            p_t_reg      <= 32'sd0;
            r_t_reg      <= 64'sd0;
            p_v_reg      <= 32'sd0;
            r_v_reg      <= 64'sd0;
        end else if (l01_rising) begin
            kill_latched  <= 1'b0;
            trap_latched  <= imm_trap;
            boot_verified <= 1'b0;
            collar_streak <= 8'd0;
            state_reg     <= imm_trap ? GATE_TRAP : GATE_HOLD;
            bms_dir_reg   <= BMS_DIR_NONE;
            p_t_reg       <= 32'sd0;
            r_t_reg       <= 64'sd0;
            p_v_reg       <= 32'sd0;
            r_v_reg       <= 64'sd0;
        end else if (kill_latched) begin
            state_reg   <= GATE_KILL;
            bms_dir_reg <= BMS_DIR_NONE;
            p_t_reg     <= 32'sd0;
            r_t_reg     <= 64'sd0;
            p_v_reg     <= 32'sd0;
            r_v_reg     <= 64'sd0;
        end else if (!eval_valid) begin
            if (imm_trap || trap_latched) begin
                trap_latched <= 1'b1;
                state_reg    <= GATE_TRAP;
            end
        end else begin
            p_t_reg     <= p_t;
            r_t_reg     <= $signed({{30{r_t34[33]}}, r_t34});
            p_v_reg     <= p_v;
            r_v_reg     <= $signed({{30{r_v34[33]}}, r_v34});
            bms_dir_reg <= dir_comb;

            if (imm_trap || trap_latched || (tick_seeded && (seq_tick <= last_tick))) begin
                trap_latched <= 1'b1;
                state_reg    <= GATE_TRAP;
            end else begin
                last_tick   <= seq_tick;
                tick_seeded <= 1'b1;
                if (dir_comb != BMS_DIR_NONE) begin
                    collar_streak <= next_streak;
                    if (next_streak >= collar_trap_lim) begin
                        trap_latched <= 1'b1;
                        state_reg    <= GATE_TRAP;
                    end else begin
                        state_reg <= GATE_HOLD;
                    end
                end else begin
                    collar_streak <= 8'd0;
                    if (!boot_verified) begin
                        boot_verified <= 1'b1;
                        state_reg     <= GATE_HOLD;
                    end else if (service_lockout_sw || !precharge_ready || !wal_synced || !wit_ok) begin
                        state_reg <= GATE_HOLD;
                    end else begin
                        state_reg <= GATE_OPEN;
                    end
                end
            end
        end
    end

    // Sub-syklus (< 1 clk) kombinatorisk maskering av utgang, spenning og direktivbuss!
    wire is_killed_now  = immediate_fault || kill_latched;
    wire is_trapped_now = por_rst_n && !is_killed_now && (imm_trap || trap_latched);
    wire safe_open      = (state_reg == GATE_OPEN) && !is_killed_now && !is_trapped_now;

    assign state_out      = is_killed_now ? GATE_KILL : (is_trapped_now ? GATE_TRAP : state_reg);
    assign bms_dir_out    = is_killed_now ? BMS_DIR_NONE : bms_dir_reg;
    assign p_temp_mk_out  = is_killed_now ? 32'sd0 : p_t_reg;
    assign r_temp_mk_out  = is_killed_now ? 64'sd0 : r_t_reg;
    assign p_volt_mv_out  = is_killed_now ? 32'sd0 : p_v_reg;
    assign r_volt_mv_out  = is_killed_now ? 64'sd0 : r_v_reg;
    assign actuate_5v     = safe_open;
    assign voltage_mv_out = safe_open ? 16'd5000 : 16'd0;

endmodule
`default_nettype wire
