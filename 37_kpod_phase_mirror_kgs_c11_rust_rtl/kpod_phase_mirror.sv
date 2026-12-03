/* ============================================================================
 * CARBON 146 — kpod_phase_mirror.sv
 * Syntetiserbar IEEE 1800-2012 0-DSP 2D Involutivt Fasespeil R(p, e) = (p, -e)
 * & KGS-1..4 Ligand-Mutasjonsdirektiv (Candidate != Consequence).
 * ============================================================================ */

`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

`default_nettype none

module kpod_phase_mirror (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire        [31:0] l01_token,
    input  wire               eval_valid,
    input  wire        [31:0] seq_tick,
    input  wire        [31:0] capsule_anchor,
    input  wire signed [31:0] o2_ppb,
    input  wire signed [31:0] h2o_ppb,
    input  wire signed [31:0] delta_um_s,
    input  wire signed [31:0] deq_um_s,
    input  wire               hpis_ok,
    input  wire               wal_synced,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    input  wire        [7:0]  mb_trap_limit,
    output reg         [7:0]  state_out,
    output reg         [7:0]  reason_out,
    output wire        [7:0]  kgs_dir_out,
    output wire               actuate_5v,
    output wire        [15:0] voltage_mv_out,
    output wire signed [31:0] p_delta_out,
    output wire signed [63:0] r_delta_out,
    output wire signed [31:0] p_deq_out,
    output wire signed [63:0] r_deq_out,
    output reg                kill_latched_out,
    output reg                trap_latched_out,
    output reg                boot_verified_out,
    output reg         [7:0]  mb_streak_out,
    output reg         [15:0] commit_count_out
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] KGS_NONE   = 8'h00;
    localparam [7:0] KGS_1_NHC  = 8'h01;
    localparam [7:0] KGS_2_OME  = 8'h02;
    localparam [7:0] KGS_3_CF3  = 8'h03;
    localparam [7:0] KGS_4_PHOS = 8'h04;

    localparam [7:0] RSN_BOOT_HOLD      = 8'h00;
    localparam [7:0] RSN_OPEN_LOCKED    = 8'h01;
    localparam [7:0] RSN_L01_CLEARED    = 8'h02;
    localparam [7:0] RSN_IDLE_HOLD      = 8'h03;
    localparam [7:0] RSN_BOOT_CAL_OK    = 8'h05;
    localparam [7:0] RSN_AWAIT_HPIS_WAL = 8'h06;
    localparam [7:0] RSN_MB_MIRROR_HOLD = 8'h07;
    localparam [7:0] RSN_MB_MIRROR_TRAP = 8'h08;
    localparam [7:0] RSN_TICK_REPLAY    = 8'h09;
    localparam [7:0] RSN_TRAP_LATCHED   = 8'h0A;
    localparam [7:0] RSN_KILL_LATCHED   = 8'h0B;
    localparam [7:0] RSN_EXT_OR_CAPSULE = 8'h0C;
    localparam [7:0] RSN_POISON_INPUT   = 8'h0D;
    localparam [7:0] RSN_O2_H2O_BREACH  = 8'h0E;

    localparam [31:0] CAPSULE_205B_MAGIC = 32'h783D_988B;
    localparam [31:0] L01_MAGIC          = 32'h4B50_4F44;
    localparam signed [31:0] POISON_32   = 32'sh8000_0000;

    localparam signed [31:0] DELTA_MIN = 32'sd420;
    localparam signed [31:0] DELTA_MAX = 32'sd480;
    localparam signed [31:0] DEQ_MIN   = 32'sd1950;
    localparam signed [31:0] DEQ_MAX   = 32'sd2250;
    localparam signed [31:0] O2_LIMIT  = 32'sd1000;

    (* keep = "true" *) reg l01_s1_q;
    (* keep = "true" *) reg l01_s2_q;
    reg l01_prev_q;
    reg [31:0] last_tick_q;
    reg [7:0]  kgs_q;
    reg signed [31:0] p_delta_q;
    reg signed [63:0] r_delta_q;
    reg signed [31:0] p_deq_q;
    reg signed [63:0] r_deq_q;

    wire l01_rise = l01_s2_q && (!l01_prev_q);
    wire state_valid = (state_out == GATE_KILL) || (state_out == GATE_HOLD) ||
                       (state_out == GATE_TRAP) || (state_out == GATE_OPEN);
    wire corrupt = (!state_valid) || (mb_trap_limit == 8'd0);

    wire poison = (delta_um_s == POISON_32) || (deq_um_s == POISON_32) ||
                  (o2_ppb == POISON_32)     || (h2o_ppb == POISON_32);

    // 2D (p, e) klemme + 34-bits speilvending R(p, e) = (p, -e) uten overflyt
    wire signed [31:0] p_d_comb = (delta_um_s < DELTA_MIN) ? DELTA_MIN
                                : ((delta_um_s > DELTA_MAX) ? DELTA_MAX : delta_um_s);
    wire signed [31:0] p_q_comb = (deq_um_s < DEQ_MIN) ? DEQ_MIN
                                : ((deq_um_s > DEQ_MAX) ? DEQ_MAX : deq_um_s);

    wire signed [33:0] e_d_34 = $signed({{2{delta_um_s[31]}}, delta_um_s}) -
                                $signed({{2{p_d_comb[31]}}, p_d_comb});
    wire signed [33:0] e_q_34 = $signed({{2{deq_um_s[31]}}, deq_um_s}) -
                                $signed({{2{p_q_comb[31]}}, p_q_comb});
    wire signed [33:0] r_d_34 = -e_d_34;
    wire signed [33:0] r_q_34 = -e_q_34;

    wire [33:0] abs_ed = e_d_34[33] ? (34'd0 - e_d_34) : e_d_34;
    wire [33:0] abs_eq = e_q_34[33] ? (34'd0 - e_q_34) : e_q_34;

    // Eksakt 5:1 vindusvekt (0 DSP: 5 * |e_d| = (|e_d| << 2) + |e_d|)
    wire [36:0] five_abs_ed = ({3'd0, abs_ed} << 2) + {3'd0, abs_ed};
    wire        delta_dom   = (five_abs_ed >= {3'd0, abs_eq});

    wire [7:0] kgs_from_delta = (r_d_34 < -34'sd70) ? KGS_1_NHC
                              : ((r_d_34 < 34'sd0)  ? KGS_2_OME
                              : ((r_d_34 <= 34'sd20) ? KGS_3_CF3 : KGS_4_PHOS));
    wire [7:0] kgs_from_deq   = (r_q_34 < -34'sd350) ? KGS_1_NHC
                              : ((r_q_34 < 34'sd0)   ? KGS_3_CF3
                              : ((r_q_34 <= 34'sd100) ? KGS_2_OME : KGS_4_PHOS));
    wire [7:0] mir_kgs = poison ? KGS_NONE
                       : (((abs_ed == 34'd0) && (abs_eq == 34'd0)) ? KGS_NONE
                       : (delta_dom ? kgs_from_delta : kgs_from_deq));

    wire capsule_bad = (capsule_anchor != CAPSULE_205B_MAGIC);
    wire o2_breach   = (!poison) && ((o2_ppb < 32'sd0)  || (o2_ppb > O2_LIMIT) ||
                                     (h2o_ppb < 32'sd0) || (h2o_ppb > O2_LIMIT));
    wire immediate_fault = ext_kill_in || corrupt || poison || capsule_bad || o2_breach;

    wire tick_ok   = (seq_tick > last_tick_q);
    wire l01_auth  = l01_rise && (l01_token == L01_MAGIC) && tick_ok && (!immediate_fault);
    wire expose_next = (!immediate_fault) && (!kill_latched_out) && eval_valid &&
                       (trap_latched_out || tick_ok);
    wire wit_valid = hpis_ok && wal_synced &&
                     (wit_id != 32'd0) && (cand_id != 32'd0) && (wit_id != cand_id);
    wire [7:0] next_streak = (mb_streak_out == 8'hFF) ? 8'hFF : (mb_streak_out + 8'd1);

    always_ff @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            state_out         <= GATE_HOLD;
            reason_out        <= RSN_BOOT_HOLD;
            kgs_q             <= KGS_NONE;
            p_delta_q         <= 32'sd0;
            r_delta_q         <= 64'sd0;
            p_deq_q           <= 32'sd0;
            r_deq_q           <= 64'sd0;
            kill_latched_out  <= 1'b0;
            trap_latched_out  <= 1'b0;
            boot_verified_out <= 1'b0;
            mb_streak_out     <= 8'd0;
            commit_count_out  <= 16'd0;
            last_tick_q       <= 32'd0;
            l01_s1_q          <= 1'b0;
            l01_s2_q          <= 1'b0;
            l01_prev_q        <= 1'b0;
        end else begin
            l01_s1_q   <= l01_key_raw;
            l01_s2_q   <= l01_s1_q;
            l01_prev_q <= l01_s2_q;

            p_delta_q <= expose_next ? p_d_comb : 32'sd0;
            r_delta_q <= expose_next ? $signed({{30{r_d_34[33]}}, r_d_34}) : 64'sd0;
            p_deq_q   <= expose_next ? p_q_comb : 32'sd0;
            r_deq_q   <= expose_next ? $signed({{30{r_q_34[33]}}, r_q_34}) : 64'sd0;

            if (immediate_fault) begin
                kill_latched_out <= 1'b1;
                state_out        <= GATE_KILL;
                kgs_q            <= KGS_NONE;
                if (ext_kill_in || corrupt || (capsule_bad && !poison))
                    reason_out <= RSN_EXT_OR_CAPSULE;
                else if (poison)
                    reason_out <= RSN_POISON_INPUT;
                else
                    reason_out <= RSN_O2_H2O_BREACH;
            end else if (kill_latched_out || trap_latched_out) begin
                if (l01_auth && !eval_valid) begin
                    kill_latched_out  <= 1'b0;
                    trap_latched_out  <= 1'b0;
                    boot_verified_out <= 1'b0;
                    mb_streak_out     <= 8'd0;
                    last_tick_q       <= seq_tick;
                    state_out         <= GATE_HOLD;
                    reason_out        <= RSN_L01_CLEARED;
                    kgs_q             <= KGS_NONE;
                end else begin
                    state_out  <= kill_latched_out ? GATE_KILL : GATE_TRAP;
                    reason_out <= kill_latched_out ? RSN_KILL_LATCHED : RSN_TRAP_LATCHED;
                    kgs_q      <= (!kill_latched_out && eval_valid) ? mir_kgs : KGS_NONE;
                end
            end else if (!eval_valid) begin
                state_out  <= GATE_HOLD;
                reason_out <= RSN_IDLE_HOLD;
                kgs_q      <= KGS_NONE;
            end else if (!tick_ok) begin
                trap_latched_out <= 1'b1;
                state_out        <= GATE_TRAP;
                reason_out       <= RSN_TICK_REPLAY;
                kgs_q            <= KGS_NONE;
            end else if (mir_kgs != KGS_NONE) begin
                kgs_q         <= mir_kgs;
                mb_streak_out <= next_streak;
                last_tick_q   <= seq_tick;
                if (next_streak >= mb_trap_limit) begin
                    trap_latched_out <= 1'b1;
                    state_out        <= GATE_TRAP;
                    reason_out       <= RSN_MB_MIRROR_TRAP;
                end else begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_MB_MIRROR_HOLD;
                end
            end else begin
                kgs_q         <= KGS_NONE;
                mb_streak_out <= 8'd0;
                last_tick_q   <= seq_tick;
                if (!boot_verified_out) begin
                    boot_verified_out <= 1'b1;
                    state_out         <= GATE_HOLD;
                    reason_out        <= RSN_BOOT_CAL_OK;
                end else if (!wit_valid) begin
                    state_out  <= GATE_HOLD;
                    reason_out <= RSN_AWAIT_HPIS_WAL;
                end else begin
                    state_out  <= GATE_OPEN;
                    reason_out <= RSN_OPEN_LOCKED;
                    if (commit_count_out != 16'hFFFF)
                        commit_count_out <= commit_count_out + 16'd1;
                end
            end
        end
    end

    // 0-syklus kombinatorisk kutt av mutasjonsbuss, speilregistre og 5V ved immediate_fault
    wire is_kill_comb = immediate_fault || kill_latched_out || (state_out == GATE_KILL);
    wire live_ok      = (state_out == GATE_OPEN) && (!is_kill_comb) && state_valid;

    assign kgs_dir_out    = is_kill_comb ? KGS_NONE : kgs_q;
    assign actuate_5v     = live_ok;
    assign voltage_mv_out = live_ok ? 16'd5000 : 16'd0;
    assign p_delta_out    = is_kill_comb ? 32'sd0 : p_delta_q;
    assign r_delta_out    = is_kill_comb ? 64'sd0 : r_delta_q;
    assign p_deq_out      = is_kill_comb ? 32'sd0 : p_deq_q;
    assign r_deq_out      = is_kill_comb ? 64'sd0 : r_deq_q;

endmodule

`default_nettype wire
