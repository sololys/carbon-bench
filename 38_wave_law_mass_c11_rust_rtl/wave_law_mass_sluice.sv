`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 147 — wave_law_mass_sluice.sv
// Syntetiserbar IEEE 1800-2012 RTL med eksakt 65-bits M^2 = |m|^2 - m0^2,
// død-bølge-sperre uten cut_streak-hvitvasking, 2-FF L01 CDC-synkronisering,
// og < 1 klokkesyklus kombinatorisk kutt på immediate_fault.
// =============================================================================

// Eksakt usignert 16x16 -> 32-bits multiplikator på iCE40UP5K SB_MAC16 DSP
module w147_mul16_dsp (
    input  wire [15:0] a,
    input  wire [15:0] b,
    output wire [31:0] y
);
`ifdef YOSYS
    SB_MAC16 #(
        .NEG_TRIGGER(1'b0),
        .C_REG(1'b0),
        .A_REG(1'b0),
        .B_REG(1'b0),
        .D_REG(1'b0),
        .TOP_8x8_MULT_REG(1'b0),
        .BOT_8x8_MULT_REG(1'b0),
        .PIPELINE_16x16_MULT_REG1(1'b0),
        .PIPELINE_16x16_MULT_REG2(1'b0),
        .TOPOUTPUT_SELECT(2'b11),
        .TOPADDSUB_LOWERINPUT(2'b00),
        .TOPADDSUB_UPPERINPUT(2'b00),
        .TOPADDSUB_CARRYSELECT(2'b00),
        .BOTOUTPUT_SELECT(2'b11),
        .BOTADDSUB_LOWERINPUT(2'b00),
        .BOTADDSUB_UPPERINPUT(2'b00),
        .BOTADDSUB_CARRYSELECT(2'b00),
        .MODE_8x8(1'b0),
        .A_SIGNED(1'b0),
        .B_SIGNED(1'b0)
    ) u_mac (
        .A(a),
        .B(b),
        .O(y)
    );
`else
    assign y = a * b;
`endif
endmodule

// 1-LUT4 nibble-kvadrerer (0.9 ns) -> 8-bits og 16-bits kvadrerer uten 8x8 Wallace-tre
module w147_sq8_lut (
    input  wire [7:0]  x,
    output wire [15:0] y
);
    function automatic [7:0] sq4(input [3:0] n);
        case (n)
            4'd0:  sq4 = 8'd0;   4'd1:  sq4 = 8'd1;   4'd2:  sq4 = 8'd4;   4'd3:  sq4 = 8'd9;
            4'd4:  sq4 = 8'd16;  4'd5:  sq4 = 8'd25;  4'd6:  sq4 = 8'd36;  4'd7:  sq4 = 8'd49;
            4'd8:  sq4 = 8'd64;  4'd9:  sq4 = 8'd81;  4'd10: sq4 = 8'd100; 4'd11: sq4 = 8'd121;
            4'd12: sq4 = 8'd144; 4'd13: sq4 = 8'd169; 4'd14: sq4 = 8'd196; default: sq4 = 8'd225;
        endcase
    endfunction

    wire [7:0]  hi_sq = sq4(x[7:4]);
    wire [7:0]  lo_sq = sq4(x[3:0]);
    (* mul2dsp = 0 *) wire [7:0] hl = x[7:4] * x[3:0];
    assign y = {hi_sq, lo_sq} + {3'd0, hl, 5'd0};
endmodule

module w147_sq16_lut (
    input  wire [15:0] x,
    output wire [31:0] y
);
    wire [15:0] uu, vv;
    w147_sq8_lut u_hi (.x(x[15:8]), .y(uu));
    w147_sq8_lut u_lo (.x(x[7:0]),  .y(vv));
    (* mul2dsp = 0 *) wire [15:0] uv = x[15:8] * x[7:0];
    assign y = {uu, vv} + {7'd0, uv, 9'd0};
endmodule

// Carry-fri 1-komplement inngang: |m|^2 = (~m)^2 + 2*(~m) + 1 (2 SB_MAC16 per akse)
module w147_abs_sq64 (
    input  wire signed [31:0] m,
    output wire [63:0]        sq
);
    wire        neg = m[31];
    wire [31:0] tm  = neg ? ~m : m;
    wire [31:0] hh, ll, hl;

    w147_sq16_lut  u_hh (.x(tm[31:16]), .y(hh));
    w147_mul16_dsp u_ll (.a(tm[15:0]),  .b(tm[15:0]), .y(ll));
    w147_mul16_dsp u_hl (.a(tm[31:16]), .b(tm[15:0]), .y(hl));

    wire [63:0] p_a = {hh, ll};
    wire [63:0] p_b = {15'd0, hl, 17'd0};
    wire [63:0] p_c = neg ? {31'd0, tm, 1'b1} : 64'd0;

    wire [63:0] csa_s = p_a ^ p_b ^ p_c;
    wire [63:0] csa_c = ((p_a & p_b) | (p_b & p_c) | (p_a & p_c)) << 1;
    assign sq = csa_s + csa_c;
endmodule

module wave_law_mass_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               eval_valid,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire signed [31:0] m0,
    input  wire signed [31:0] m1,
    input  wire signed [31:0] m2,
    input  wire signed [31:0] m3,
    input  wire signed [31:0] cut_1,
    input  wire signed [31:0] cut_2,
    input  wire signed [31:0] cut_3,
    input  wire signed [31:0] cut_4,
    input  wire [1:0]         belnap_t,
    input  wire [1:0]         belnap_f,
    input  wire [31:0]        seq_tick,
    input  wire [31:0]        cand_id,
    input  wire [31:0]        wit_id,
    input  wire [15:0]        cut_trap_lim,
    output wire [7:0]         state_out,
    output wire [1:0]         m2_sign_out,
    output wire [63:0]        m2_mag_out,
    output wire               actuate_5v,
    output wire [15:0]        voltage_mv_out
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;
    localparam signed [31:0] POISON_32 = -32'sd2147483648;

    // 2-FF CDC synkroniserer for L01-nøkkel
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

    // Ubetinget gift-, Belnap- og konfigurasjonsvakt (uavhengig av eval_valid)
    wire poison = (m0 == POISON_32) || (m1 == POISON_32) ||
                  (m2 == POISON_32) || (m3 == POISON_32) ||
                  (cut_1 == POISON_32) || (cut_2 == POISON_32) ||
                  (cut_3 == POISON_32) || (cut_4 == POISON_32);

    wire belnap_bad = (belnap_t > 2'd1) || (belnap_f > 2'd1) ||
                      ((belnap_t == 2'd1) && (belnap_f == 2'd1));

    wire cfg_bad         = (cut_trap_lim == 16'd0);
    wire immediate_fault = ext_kill_in || poison || belnap_bad || cfg_bad;

    // Eksakt 64/65-bits M^2 = |m|^2 - m0^2 med parallell nulltest og 1-LUT4 registermux
    wire [63:0] sq0, sq1, sq2, sq3;
    w147_abs_sq64 u_sq0 (.m(m0), .sq(sq0));
    w147_abs_sq64 u_sq1 (.m(m1), .sq(sq1));
    w147_abs_sq64 u_sq2 (.m(m2), .sq(sq2));
    w147_abs_sq64 u_sq3 (.m(m3), .sq(sq3));

    wire [64:0] a0    = {1'b0, sq0};
    wire [64:0] a1    = {1'b0, sq1};
    wire [64:0] a2    = {1'b0, sq2};
    wire [64:0] a3    = {1'b0, sq3};
    wire [64:0] msq_s = a1 ^ a2 ^ a3;
    wire [64:0] msq_c = ((a1 & a2) | (a2 & a3) | (a1 & a3)) << 1;

    // 1) Eksakt carry-fri nulltest: m_sq == sq0 <=> msq_s + msq_c + ~a0 == 2^65 - 1 <=> !diff_w[64] && &(diff_s ^ (diff_w << 1))!
    wire [64:0] na0      = ~a0;
    wire [64:0] diff_s   = msq_s ^ msq_c ^ na0;
    wire [64:0] diff_w   = (msq_s & msq_c) | (msq_c & na0) | (msq_s & na0);
    wire [64:0] diff_shl = diff_w << 1;
    wire        m2_is_zero = (!diff_w[64]) && (&(diff_s ^ diff_shl));

    // 2) m2_diff_65 gaar direkte fra (diff_s, diff_shl | 1) i en enkelt 65-bits SB_CARRY-kjede
    wire [64:0] diff_c = diff_shl | 65'd1;
    wire signed [64:0] m2_diff_65 = $signed(diff_s + diff_c);
    wire m2_is_neg = m2_diff_65[64];

    // 3) m2_neg_mag gaar direkte fra (sq0, ~msq_s, ~msq_c) via 1-LUT CSA (hopper over m_sq!)
    wire [63:0] nms_s = ~msq_s[63:0];
    wire [63:0] nms_c = ~msq_c[63:0];
    wire [63:0] neg_s = sq0 ^ nms_s ^ nms_c;
    wire [63:0] neg_c = (((sq0 & nms_s) | (nms_s & nms_c) | (sq0 & nms_c)) << 1) | 64'd1;
    wire [63:0] m2_neg_mag = neg_s + neg_c + 64'd1;

    wire dead_wave    = (m0 == 32'sd0) && (m1 == 32'sd0) && (m2 == 32'sd0) && (m3 == 32'sd0);
    wire cuts_ok      = (cut_1 == 32'sd0) && (cut_2 == 32'sd0) && (cut_3 == 32'sd0) && (cut_4 == 32'sd0);
    wire belnap_true  = (belnap_t == 2'd1) && (belnap_f == 2'd0);
    wire witness_ok   = (cand_id != 32'd0) && (wit_id != 32'd0) && (wit_id != cand_id);

    reg        kill_latched, trap_latched, boot_verified, tick_seeded;
    wire       active_tachyonic = eval_valid && !dead_wave && m2_is_neg;
    reg [31:0] last_tick;
    reg [15:0] cut_streak;
    reg [7:0]  state_reg;
    reg [1:0]  m2_sign_reg;
    reg [63:0] m2_mag_reg;

    wire [15:0] next_cut_streak = (cut_streak == 16'hFFFF) ? 16'hFFFF : (cut_streak + 16'd1);
    wire        pre_zero_mag    = immediate_fault || l01_rising || kill_latched || !eval_valid || dead_wave;

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            m2_mag_reg  <= 64'd0;
            m2_sign_reg <= 2'd0;
        end else begin
            m2_mag_reg  <= pre_zero_mag ? 64'd0 : (m2_is_neg ? m2_neg_mag : m2_diff_65[63:0]);
            m2_sign_reg <= pre_zero_mag ? 2'd0  : (m2_is_neg ? 2'd2 : (m2_is_zero ? 2'd0 : 2'd1));
        end
    end

    wire        early_clear_streak = (!immediate_fault) && l01_rising;
    wire        early_step_ok      = (!immediate_fault) && (!l01_rising) && (!kill_latched) &&
                                     eval_valid && (!dead_wave) && (!trap_latched) &&
                                     (!(tick_seeded && (seq_tick <= last_tick)));
    wire [31:0] pre_tick_d         = early_step_ok ? seq_tick : last_tick;
    (* keep *) wire [31:0] last_tick_d = m2_is_neg ? last_tick : pre_tick_d;

    wire [15:0] active_streak_val  = early_clear_streak ? 16'd0 :
                                     (early_step_ok ? (cuts_ok ? 16'd0 : next_cut_streak) : cut_streak);
    wire        hold_on_m2         = (!early_clear_streak) && (m2_is_neg || m2_is_zero);
    (* keep *) wire [15:0] cut_streak_d = hold_on_m2 ? cut_streak : active_streak_val;

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            last_tick  <= 32'd0;
            cut_streak <= 16'd0;
        end else begin
            last_tick  <= last_tick_d;
            cut_streak <= cut_streak_d;
        end
    end

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            kill_latched  <= 1'b0;
            trap_latched  <= 1'b0;
            boot_verified <= 1'b0;
            tick_seeded   <= 1'b0;
            state_reg     <= GATE_HOLD;
        end else if (immediate_fault) begin
            kill_latched <= 1'b1;
            state_reg    <= GATE_KILL;
        end else if (l01_rising) begin
            kill_latched  <= active_tachyonic;
            trap_latched  <= 1'b0;
            boot_verified <= 1'b0;
            state_reg     <= active_tachyonic ? GATE_KILL : GATE_HOLD;
        end else if (kill_latched) begin
            state_reg <= GATE_KILL;
        end else if (!eval_valid) begin
            state_reg <= state_reg;
        end else if (dead_wave) begin
            state_reg <= trap_latched ? GATE_TRAP : GATE_HOLD;
        end else if (m2_is_neg) begin
            kill_latched <= 1'b1;
            state_reg    <= GATE_KILL;
        end else if (trap_latched) begin
            state_reg <= GATE_TRAP;
        end else if (tick_seeded && (seq_tick <= last_tick)) begin
            trap_latched <= 1'b1;
            state_reg    <= GATE_TRAP;
        end else begin
            tick_seeded <= 1'b1;
            if (m2_is_zero) begin
                state_reg <= GATE_HOLD;
            end else if (!cuts_ok) begin
                if (next_cut_streak >= cut_trap_lim) begin
                    trap_latched <= 1'b1;
                    state_reg    <= GATE_TRAP;
                end else begin
                    state_reg    <= GATE_HOLD;
                end
            end else begin
                if (!boot_verified) begin
                    boot_verified <= 1'b1;
                    state_reg     <= GATE_HOLD;
                end else if (!belnap_true || !witness_ok) begin
                    state_reg <= GATE_HOLD;
                end else begin
                    state_reg <= GATE_OPEN;
                end
            end
        end
    end

    // Sub-syklus (< 1 clk) kombinatorisk maskering av utgang og spenning
    wire safe_open = (state_reg == GATE_OPEN) && !kill_latched && !trap_latched && !immediate_fault;
    assign state_out      = immediate_fault ? GATE_KILL : state_reg;
    assign m2_sign_out    = immediate_fault ? 2'd0      : m2_sign_reg;
    assign m2_mag_out     = immediate_fault ? 64'd0     : m2_mag_reg;
    assign actuate_5v     = safe_open;
    assign voltage_mv_out = safe_open ? 16'd5000 : 16'd0;

endmodule
`default_nettype wire
