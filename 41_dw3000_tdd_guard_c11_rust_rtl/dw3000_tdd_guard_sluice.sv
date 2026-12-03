`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 150 — dw3000_tdd_guard_sluice.sv (Revidert v1.1)
// Syntetiserbar IEEE 1800-2012 RTL (0 SB_MAC16 DSP!) med:
//   - Streng GUARD_G PA-sperre (pa_tx_en kun lov i TDD_DL_TX)
//   - Monoton lease_rem-nedtelling ved radiosillhet (!eval_valid)
//   - Ingen hvitvasking av guard_streak under DL_TX / GUARD_G
// =============================================================================

module dw3000_tdd_guard_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               eval_valid,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire [1:0]         tdd_phase,
    input  wire               pa_tx_en,
    input  wire               lna_rx_en,
    input  wire               carrier_lock_ok,
    input  wire               sts_quality_ok,
    input  wire [7:0]         aclr_db,
    input  wire [39:0]        t_tx_ticks,
    input  wire [39:0]        t_rx_ticks,
    input  wire [31:0]        tdd_guard_ticks,
    input  wire [15:0]        tr_switch_ticks,
    input  wire [31:0]        min_standoff_ticks,
    input  wire [31:0]        max_flight_ticks,
    input  wire [31:0]        hard_kill_flight_ticks,
    input  wire [15:0]        lease_cycles,
    input  wire [7:0]         guard_trap_lim,
    input  wire [31:0]        seq_tick,
    input  wire [31:0]        cand_id,
    input  wire [31:0]        wit_id,
    output wire [7:0]         state_out,
    output wire [7:0]         tdd_dir_out,
    output wire [31:0]        net_flight_out,
    output wire signed [63:0] r_ticks_out,
    output wire               actuate_5v,
    output wire [15:0]        voltage_mv_out
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [1:0] TDD_DL_TX   = 2'd0;
    localparam [1:0] TDD_GUARD_G = 2'd1;
    localparam [1:0] TDD_UL_RX   = 2'd2;

    localparam [7:0] TDD_DIR_NONE            = 8'h00;
    localparam [7:0] TDD_DIR_1_EXTEND_GUARD  = 8'h01;
    localparam [7:0] TDD_DIR_2_STANDOFF_HOLD = 8'h02;
    localparam [7:0] TDD_DIR_3_RANGE_TAPER   = 8'h03;
    localparam [7:0] TDD_DIR_4_WAIT_UL_SLOT  = 8'h04;

    localparam [39:0] T_TURNAROUND_40 = 40'd19169280;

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

    wire duplex_bleed = (pa_tx_en && lna_rx_en) ||
                        (pa_tx_en && (tdd_phase != TDD_DL_TX)) ||
                        (lna_rx_en && (tdd_phase == TDD_DL_TX)) ||
                        (tdd_phase == 2'd3);

    wire spec_kill = (!carrier_lock_ok) || (aclr_db < 8'd30);

    wire [32:0] min_guard_req = {17'd0, tr_switch_ticks} + {1'b0, min_standoff_ticks};
    wire cfg_bad = ({1'b0, tdd_guard_ticks} < min_guard_req) ||
                   (min_standoff_ticks == 32'd0) ||
                   (max_flight_ticks < min_standoff_ticks) ||
                   (hard_kill_flight_ticks <= max_flight_ticks) ||
                   (lease_cycles == 16'd0) ||
                   (guard_trap_lim == 8'd0);

    wire [39:0] raw_rtt   = t_rx_ticks - t_tx_ticks;
    wire        underflow = (raw_rtt < T_TURNAROUND_40);
    wire [39:0] net40     = raw_rtt - T_TURNAROUND_40;
    wire        tof_kill  = underflow || (net40 == 40'd0) || (net40 > {8'd0, hard_kill_flight_ticks});

    wire immediate_fault = ext_kill_in || duplex_bleed || spec_kill || cfg_bad || (eval_valid && tof_kill);

    wire aclr_trap = (aclr_db >= 8'd30) && (aclr_db < 8'd45);
    wire sts_trap  = eval_valid && (!sts_quality_ok);
    wire imm_trap  = aclr_trap || sts_trap;

    wire [31:0] net32            = net40[31:0];
    wire [31:0] guard_air_budget = tdd_guard_ticks - {16'd0, tr_switch_ticks};
    wire [31:0] eff_max          = (guard_air_budget < max_flight_ticks) ? guard_air_budget : max_flight_ticks;

    wire        under_min = (net32 < min_standoff_ticks);
    wire        over_eff  = (!under_min) && (net32 > eff_max);
    wire        over_g    = (net32 > guard_air_budget);

    wire [31:0] d_lo_pos  = min_standoff_ticks - net32;
    wire [31:0] d_hi_pos  = net32 - eff_max;
    wire signed [33:0] r_neg34 = -$signed({2'b00, d_hi_pos});

    wire signed [63:0] r_comb =
        under_min ? $signed({32'd0, d_lo_pos}) :
        (over_eff ? $signed({{30{r_neg34[33]}}, r_neg34}) : 64'sd0);

    wire [7:0] dir_comb =
        under_min                   ? TDD_DIR_2_STANDOFF_HOLD :
        over_eff                    ? (over_g ? TDD_DIR_1_EXTEND_GUARD : TDD_DIR_3_RANGE_TAPER) :
        (tdd_phase != TDD_UL_RX)    ? TDD_DIR_4_WAIT_UL_SLOT :
                                      TDD_DIR_NONE;

    wire wit_ok = (cand_id != 32'd0) && (wit_id != 32'd0) && (wit_id != cand_id);

    reg               kill_latched, trap_latched, boot_verified, tick_seeded;
    reg [31:0]        last_tick;
    reg [15:0]        lease_rem;
    reg [7:0]         guard_streak;
    reg [7:0]         state_reg;
    reg [7:0]         tdd_dir_reg;
    reg [31:0]        net_flight_reg;
    reg signed [63:0] r_ticks_reg;

    wire [7:0] next_streak = (guard_streak == 8'hFF) ? 8'hFF : (guard_streak + 8'd1);

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            kill_latched   <= 1'b0;
            trap_latched   <= 1'b0;
            boot_verified  <= 1'b0;
            tick_seeded    <= 1'b0;
            last_tick      <= 32'd0;
            lease_rem      <= 16'd0;
            guard_streak   <= 8'd0;
            state_reg      <= GATE_HOLD;
            tdd_dir_reg    <= TDD_DIR_NONE;
            net_flight_reg <= 32'd0;
            r_ticks_reg    <= 64'sd0;
        end else if (immediate_fault) begin
            kill_latched   <= 1'b1;
            lease_rem      <= 16'd0;
            state_reg      <= GATE_KILL;
            tdd_dir_reg    <= TDD_DIR_NONE;
            net_flight_reg <= 32'd0;
            r_ticks_reg    <= 64'sd0;
        end else if (l01_rising) begin
            kill_latched   <= 1'b0;
            trap_latched   <= imm_trap;
            boot_verified  <= 1'b0;
            lease_rem      <= 16'd0;
            guard_streak   <= 8'd0;
            state_reg      <= imm_trap ? GATE_TRAP : GATE_HOLD;
            tdd_dir_reg    <= TDD_DIR_NONE;
            net_flight_reg <= 32'd0;
            r_ticks_reg    <= 64'sd0;
        end else if (kill_latched) begin
            lease_rem      <= 16'd0;
            state_reg      <= GATE_KILL;
            tdd_dir_reg    <= TDD_DIR_NONE;
            net_flight_reg <= 32'd0;
            r_ticks_reg    <= 64'sd0;
        end else if (!eval_valid) begin
            if (imm_trap || trap_latched) begin
                trap_latched <= 1'b1;
                lease_rem    <= 16'd0;
                state_reg    <= GATE_TRAP;
            end else if (state_reg == GATE_OPEN) begin
                if (lease_rem <= 16'd1) begin
                    lease_rem <= 16'd0;
                    state_reg <= GATE_HOLD;
                end else begin
                    lease_rem <= lease_rem - 16'd1;
                end
            end else begin
                lease_rem <= 16'd0;
            end
        end else begin
            net_flight_reg <= net32;
            r_ticks_reg    <= r_comb;
            tdd_dir_reg    <= dir_comb;

            if (imm_trap || trap_latched || (tick_seeded && (seq_tick <= last_tick))) begin
                trap_latched <= 1'b1;
                lease_rem    <= 16'd0;
                state_reg    <= GATE_TRAP;
            end else begin
                last_tick   <= seq_tick;
                tick_seeded <= 1'b1;
                if (under_min || over_eff) begin
                    guard_streak <= next_streak;
                    lease_rem    <= 16'd0;
                    if (next_streak >= guard_trap_lim) begin
                        trap_latched <= 1'b1;
                        state_reg    <= GATE_TRAP;
                    end else begin
                        state_reg <= GATE_HOLD;
                    end
                end else if (tdd_phase != TDD_UL_RX) begin
                    lease_rem <= 16'd0;
                    state_reg <= GATE_HOLD;
                end else begin
                    guard_streak <= 8'd0;
                    if (!boot_verified) begin
                        boot_verified <= 1'b1;
                        lease_rem     <= 16'd0;
                        state_reg     <= GATE_HOLD;
                    end else if (!wit_ok) begin
                        lease_rem <= 16'd0;
                        state_reg <= GATE_HOLD;
                    end else begin
                        lease_rem <= lease_cycles;
                        state_reg <= GATE_OPEN;
                    end
                end
            end
        end
    end

    wire is_killed_now  = immediate_fault || kill_latched;
    wire is_trapped_now = por_rst_n && !is_killed_now && (imm_trap || trap_latched);
    wire safe_open      = (state_reg == GATE_OPEN) && !is_killed_now && !is_trapped_now;

    assign state_out      = is_killed_now ? GATE_KILL    : (is_trapped_now ? GATE_TRAP : state_reg);
    assign tdd_dir_out    = is_killed_now ? TDD_DIR_NONE : tdd_dir_reg;
    assign net_flight_out = is_killed_now ? 32'd0        : net_flight_reg;
    assign r_ticks_out    = is_killed_now ? 64'sd0       : r_ticks_reg;
    assign actuate_5v     = safe_open;
    assign voltage_mv_out = safe_open ? 16'd5000 : 16'd0;

endmodule
`default_nettype wire
