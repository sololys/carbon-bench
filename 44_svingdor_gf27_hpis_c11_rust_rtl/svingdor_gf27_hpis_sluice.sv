`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 153 — svingdor_gf27_hpis_sluice.sv (v1.0)
// Syntetiserbar SystemVerilog-2012 Svingdør mellom Infranett (P), Fase-speil
// (Pi_K + HPIS) og Internett (NP) for Lattice iCE40UP5K-SG48 (0 float, 0 DSP).
//
// Epistemisk skranke: INSPIRED_BY != IMPLEMENTS != PROVES.
// =============================================================================

module svingdor_gf27_hpis_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               eval_valid,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire               link_lock_ok,
    input  wire               diode_reverse_leak,
    input  wire               seed_override_en,
    input  wire               np_claim_direct_open,
    input  wire               p_authorize_open,
    input  wire               p_force_illegal_open,
    input  wire               require_orth_mu,
    input  wire               hpis_permit,
    input  wire               hpis_bypass_sense,
    input  wire               wal_committed,
    input  wire        [7:0]  track_id,
    input  wire        [7:0]  trap_lim,
    input  wire        [7:0]  p_gf3_tr_exp,
    input  wire        [7:0]  p_gf3_norm_exp,
    input  wire        [7:0]  gf27_b0,
    input  wire        [7:0]  gf27_b1,
    input  wire        [7:0]  gf27_b2,
    input  wire        [15:0] np_epoch_tag,
    input  wire        [15:0] lease_cycles,
    input  wire signed [7:0]  x0,
    input  wire signed [7:0]  x1,
    input  wire signed [7:0]  x2,
    input  wire signed [7:0]  x3,
    input  wire signed [7:0]  lam00,
    input  wire signed [7:0]  lam01,
    input  wire signed [7:0]  lam11,
    input  wire signed [7:0]  sig00,
    input  wire signed [7:0]  sig01,
    input  wire signed [7:0]  sig11,
    input  wire signed [7:0]  mu0,
    input  wire signed [7:0]  mu1,
    input  wire        [31:0] q_max,
    input  wire        [31:0] tof_ps,
    input  wire        [31:0] seed_override_val,
    input  wire        [31:0] seq_tick,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    output wire        [7:0]  state_out,
    output wire        [7:0]  outcome_out,
    output wire        [15:0] pi_residual_out,
    output wire        [15:0] np_scar_mask_out,
    output wire        [15:0] epoch_tag_out,
    output wire        [31:0] quad_energy_out,
    output wire               actuate_5v,
    output wire        [15:0] voltage_mv_out
);

    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] OUT_SAFE_HOLD        = 8'h00;
    localparam [7:0] OUT_REALIZED         = 8'h01;
    localparam [7:0] OUT_HW_INCONSISTENCY = 8'h02;
    localparam [7:0] OUT_SHADOW_TRAP      = 8'h03;
    localparam [7:0] OUT_KILLED           = 8'h04;
    localparam [7:0] OUT_SABOTAGE_BYPASS  = 8'h05;

    localparam [31:0] TGFSR_SEED       = 32'hA53C_9E37;
    localparam [31:0] MAX_TOF_PS       = 32'd133425;
    localparam [31:0] HARD_KILL_TOF_PS = 32'd266850;

    function automatic [15:0] chi16_shell(input [15:0] v);
        reg [15:0] r1;
        reg [15:0] r2;
        begin
            r1 = {v[14:0], v[15]};
            r2 = {v[13:0], v[15:14]};
            chi16_shell = v ^ ((~r1) & r2) ^ 16'h9E37;
        end
    endfunction

    function automatic [15:0] epoch_tag_fn(input [31:0] s);
        begin
            epoch_tag_fn = chi16_shell(s[15:0] ^ s[31:16]);
        end
    endfunction

    function automatic [31:0] step_tgfsr_b32(input [31:0] s);
        reg [7:0] w0, w1, w2, w3, tw;
        begin
            w0 = s[7:0];
            w1 = s[15:8];
            w2 = s[23:16];
            w3 = s[31:24];
            tw = {1'b0, w3[7:1]} ^ (w3[0] ? 8'hB8 : 8'h00);
            step_tgfsr_b32 = {w2, w1, w0, w2 ^ tw};
        end
    endfunction

    function automatic [1:0] mod3_u5(input [4:0] v);
        begin
            case (v)
                5'd0,  5'd3,  5'd6,  5'd9,  5'd12, 5'd15, 5'd18, 5'd21, 5'd24, 5'd27, 5'd30: mod3_u5 = 2'd0;
                5'd1,  5'd4,  5'd7,  5'd10, 5'd13, 5'd16, 5'd19, 5'd22, 5'd25, 5'd28, 5'd31: mod3_u5 = 2'd1;
                default:                                                                      mod3_u5 = 2'd2;
            endcase
        end
    endfunction

    function automatic gf27_valid(input [7:0] p);
        begin
            gf27_valid = (p[7:6] == 2'b00) && (p[1:0] < 2'd3) && (p[3:2] < 2'd3) && (p[5:4] < 2'd3);
        end
    endfunction

    function automatic [5:0] gf27_frob3(input [5:0] x);
        reg [4:0] a0, a1, a2;
        begin
            a0 = {3'd0, x[1:0]};
            a1 = {3'd0, x[3:2]};
            a2 = {3'd0, x[5:4]};
            gf27_frob3 = {a2[1:0], mod3_u5(a1 + a2), mod3_u5(a0 + (a1 << 1) + a2)};
        end
    endfunction

    function automatic [5:0] gf27_add(input [5:0] x, input [5:0] y);
        begin
            gf27_add = {
                mod3_u5({3'd0, x[5:4]} + {3'd0, y[5:4]}),
                mod3_u5({3'd0, x[3:2]} + {3'd0, y[3:2]}),
                mod3_u5({3'd0, x[1:0]} + {3'd0, y[1:0]})
            };
        end
    endfunction

    function automatic [2:0] trit_mul(input [1:0] u, input [1:0] v);
        begin
            case ({u, v})
                4'b01_01: trit_mul = 3'd1;
                4'b01_10: trit_mul = 3'd2;
                4'b10_01: trit_mul = 3'd2;
                4'b10_10: trit_mul = 3'd4;
                default:  trit_mul = 3'd0;
            endcase
        end
    endfunction

    function automatic [5:0] gf27_mul(input [5:0] x, input [5:0] y);
        reg [4:0] c0, c1, c2, c3, c4;
        begin
            c0 = {2'd0, trit_mul(x[1:0], y[1:0])};
            c1 = {2'd0, trit_mul(x[1:0], y[3:2])} + {2'd0, trit_mul(x[3:2], y[1:0])};
            c2 = {2'd0, trit_mul(x[1:0], y[5:4])} + {2'd0, trit_mul(x[3:2], y[3:2])} + {2'd0, trit_mul(x[5:4], y[1:0])};
            c3 = {2'd0, trit_mul(x[3:2], y[5:4])} + {2'd0, trit_mul(x[5:4], y[3:2])};
            c4 = {2'd0, trit_mul(x[5:4], y[5:4])};
            gf27_mul = {
                mod3_u5(c2 + c4),
                mod3_u5(c1 + c3 + (c4 << 1)),
                mod3_u5(c0 + (c3 << 1))
            };
        end
    endfunction

    // Eksakt 1-LUT absoluttverdi på [-15, +15] (0.9 ns, 0 SB_CARRY!) + 2-nivås tre-addisjon (0 DSP!)
    function automatic [3:0] abs_i5(input signed [7:0] v);
        begin
            abs_i5[0] = v[0];
            abs_i5[1] = v[4] ? (v[1] ^ v[0])                 : v[1];
            abs_i5[2] = v[4] ? (v[2] ^ (v[1] | v[0]))        : v[2];
            abs_i5[3] = v[4] ? (v[3] ^ (v[2] | v[1] | v[0])) : v[3];
        end
    endfunction

    function automatic signed [11:0] mul_i5(
        input signed [7:0] a,
        input signed [7:0] b
    );
        reg        neg;
        reg [3:0]  ua, ub;
        reg [7:0]  p01, p23, mag;
        begin
            neg = a[4] ^ b[4];
            ua  = abs_i5(a);
            ub  = abs_i5(b);
            p01 = (ub[0] ? {4'd0, ua}       : 8'd0) + (ub[1] ? {3'd0, ua, 1'b0}  : 8'd0);
            p23 = (ub[2] ? {2'd0, ua, 2'b0} : 8'd0) + (ub[3] ? {1'd0, ua, 3'b0}  : 8'd0);
            mag = p01 + p23;
            mul_i5 = neg ? -$signed({4'd0, mag}) : $signed({4'd0, mag});
        end
    endfunction

    // 1-LUT kvadrat-tabell på [0..15] (0.9 ns, 0 SB_CARRY!)
    function automatic [7:0] sq_u4(input [3:0] u);
        begin
            case (u)
                4'd0:  sq_u4 = 8'd0;   4'd1:  sq_u4 = 8'd1;   4'd2:  sq_u4 = 8'd4;   4'd3:  sq_u4 = 8'd9;
                4'd4:  sq_u4 = 8'd16;  4'd5:  sq_u4 = 8'd25;  4'd6:  sq_u4 = 8'd36;  4'd7:  sq_u4 = 8'd49;
                4'd8:  sq_u4 = 8'd64;  4'd9:  sq_u4 = 8'd81;  4'd10: sq_u4 = 8'd100; 4'd11: sq_u4 = 8'd121;
                4'd12: sq_u4 = 8'd144; 4'd13: sq_u4 = 8'd169; 4'd14: sq_u4 = 8'd196; default: sq_u4 = 8'd225;
            endcase
        end
    endfunction

    function automatic [11:0] mul_u4_u8(input [3:0] u, input [7:0] w);
        reg [11:0] s01, s23;
        begin
            s01 = (u[0] ? {4'd0, w}       : 12'd0) + (u[1] ? {3'd0, w, 1'b0}  : 12'd0);
            s23 = (u[2] ? {2'd0, w, 2'b0} : 12'd0) + (u[3] ? {1'd0, w, 3'b0}  : 12'd0);
            mul_u4_u8 = s01 + s23;
        end
    endfunction

    localparam [15:0] SEED_EPOCH_TAG = 16'h2D14; // chi16_shell(0x9E37 ^ 0xA53C)

    reg        kill_latched;
    reg        sabotage_latched;
    reg        p_trap_latched;
    reg        boot_verified;
    reg        tick_seeded;
    reg        l01_s0, l01_s1, l01_prev;
    reg [31:0] tgfsr_q;
    reg [31:0] last_tick;
    reg [31:0] quad_reg;
    reg [15:0] np_scar_mask;
    reg [15:0] epoch_tag_reg;
    reg [15:0] pi_reg;
    reg [15:0] lease_rem;
    reg [15:0] mv_reg;
    reg [7:0]  np_fail_streak;
    reg [7:0]  state_reg;
    reg [7:0]  outcome_reg;

    wire cfg_bad = (q_max == 32'd0) || (lease_cycles == 16'd0) || (trap_lim == 8'd0) ||
                   (p_gf3_tr_exp >= 8'd3) || (p_gf3_norm_exp == 8'd0) || (p_gf3_norm_exp >= 8'd3);

    wire async_sabotage = hpis_bypass_sense && (!hpis_permit);
    wire async_hw_fault = ext_kill_in || (!link_lock_ok) || diode_reverse_leak || cfg_bad || async_sabotage;

    wire [31:0] tgfsr_eff = seed_override_en ? seed_override_val : tgfsr_q;
    wire [15:0] exp_tag   = epoch_tag_fn(tgfsr_eff);

    wire out_i5_any = (lam00 < -8'sd15) || (lam00 > 8'sd15) ||
                      (lam01 < -8'sd15) || (lam01 > 8'sd15) ||
                      (lam11 < -8'sd15) || (lam11 > 8'sd15) ||
                      (sig00 < -8'sd15) || (sig00 > 8'sd15) ||
                      (sig01 < -8'sd15) || (sig01 > 8'sd15) ||
                      (sig11 < -8'sd15) || (sig11 > 8'sd15) ||
                      (mu0   < -8'sd15) || (mu0   > 8'sd15) ||
                      (mu1   < -8'sd15) || (mu1   > 8'sd15);

    wire rail_clip = (x0 == -8'sd128) || (x1 == -8'sd128) || (x2 == -8'sd128) || (x3 == -8'sd128) || out_i5_any;

    wire signed [11:0] det_lam = mul_i5(lam00, lam11) - mul_i5(lam01, lam01);
    wire signed [11:0] det_sig = mul_i5(sig00, sig11) - mul_i5(sig01, sig01);
    wire               sylv_ok = (!rail_clip) &&
                                 (lam00 > 8'sd0) && (det_lam > 12'sd0) &&
                                 (sig00 >= 8'sd0) && (sig11 >= 8'sd0) && (det_sig >= 12'sd0);

    wire signed [11:0] ls00    = mul_i5(lam00, sig00);
    wire signed [11:0] ls01    = mul_i5(lam01, sig01);
    wire signed [11:0] ls11    = mul_i5(lam11, sig11);
    wire signed [15:0] tr_ls   = $signed({{4{ls00[11]}}, ls00}) +
                                 ($signed({{4{ls01[11]}}, ls01}) <<< 1) +
                                 $signed({{4{ls11[11]}}, ls11});

    wire [3:0]         ua_mu0    = abs_i5(mu0);
    wire [3:0]         ua_mu1    = abs_i5(mu1);
    wire [3:0]         ua_lam01  = abs_i5(lam01);
    wire [11:0]        d_mu0     = mul_u4_u8(lam00[3:0], sq_u4(ua_mu0));
    wire [11:0]        d_mu1     = mul_u4_u8(lam11[3:0], sq_u4(ua_mu1));
    wire [7:0]         u_m01     = ((ua_mu1[0] ? {4'd0, ua_mu0}       : 8'd0) + (ua_mu1[1] ? {3'd0, ua_mu0, 1'b0} : 8'd0)) +
                                   ((ua_mu1[2] ? {2'd0, ua_mu0, 2'b0} : 8'd0) + (ua_mu1[3] ? {1'd0, ua_mu0, 3'b0} : 8'd0));
    wire [12:0]        two_cross = {mul_u4_u8(ua_lam01, u_m01), 1'b0};
    wire               neg_cross = lam01[4] ^ mu0[4] ^ mu1[4];
    wire signed [15:0] diag_sum  = $signed({3'd0, d_mu0} + {3'd0, d_mu1});
    wire signed [15:0] cross_s16 = neg_cross ? -$signed({3'd0, two_cross}) : $signed({3'd0, two_cross});
    wire signed [16:0] tot_s17   = $signed({tr_ls[15], tr_ls}) + $signed({diag_sum[15], diag_sum}) + $signed({cross_s16[15], cross_s16});

    // Ved sylv_ok == 1 er tr(Lambda*Sigma) >= 0 og mu^T*Lambda*mu >= 0 og <= 13 920 < 2^14!
    wire [14:0] tot_u15     = $unsigned(tot_s17[14:0]);
    wire [31:0] quad_e      = sylv_ok ? {17'd0, tot_u15} : 32'd0;
    wire [15:0] q_diff16    = {1'b0, q_max[14:0]} - {1'b0, quad_e[14:0]};
    wire        quad_gt_max = (q_max[31:15] == 17'd0) && q_diff16[15];

    wire trits_ok  = gf27_valid(gf27_b0) && gf27_valid(gf27_b1) && gf27_valid(gf27_b2);
    wire is_split  = (gf27_b0[5:2] != 4'd0);
    wire frob_ok   = trits_ok && is_split &&
                     (gf27_b1[5:0] == gf27_frob3(gf27_b0[5:0])) &&
                     (gf27_b2[5:0] == gf27_frob3(gf27_b1[5:0]));
    wire [5:0] tr_el = trits_ok ? gf27_add(gf27_add(gf27_b0[5:0], gf27_b1[5:0]), gf27_b2[5:0]) : 6'h3F;
    wire [5:0] nm_el = trits_ok ? gf27_mul(gf27_mul(gf27_b0[5:0], gf27_b1[5:0]), gf27_b2[5:0]) : 6'h3F;
    wire       tr_ok = trits_ok && (tr_el[5:2] == 4'd0) && ({6'd0, tr_el[1:0]} == p_gf3_tr_exp);
    wire       nm_ok = trits_ok && (nm_el[5:2] == 4'd0) && ({6'd0, nm_el[1:0]} == p_gf3_norm_exp);

    wire signed [9:0] sum_x23 = $signed({{2{x2[7]}}, x2}) + $signed({{2{x3[7]}}, x3});
    wire signed [9:0] sum_mu  = $signed({{2{mu0[7]}}, mu0}) + $signed({{2{mu1[7]}}, mu1});
    wire              mir_ok  = (x0 == x1) && (sum_x23 == 10'sd0);
    wire              orth_bad = require_orth_mu && (sum_mu != 10'sd0);

    wire [15:0] pi_comb = ((np_epoch_tag != exp_tag) ? 16'h0001 : 16'h0000) |
                          ((!frob_ok)                ? 16'h0002 : 16'h0000) |
                          ((!tr_ok)                  ? 16'h0004 : 16'h0000) |
                          ((!nm_ok)                  ? 16'h0008 : 16'h0000) |
                          ((!mir_ok)                 ? 16'h0010 : 16'h0000) |
                          (orth_bad                  ? 16'h0020 : 16'h0000) |
                          (quad_gt_max               ? 16'h0040 : 16'h0000) |
                          ((tof_ps > MAX_TOF_PS)     ? 16'h0080 : 16'h0000);

    wire [15:0] track_bit   = 16'd1 << track_id[3:0];
    wire        l01_rising  = l01_s1 && (!l01_prev);
    wire        tick_replay = tick_seeded && (seq_tick <= last_tick);
    wire [7:0]  next_fail   = (np_fail_streak < 8'd255) ? (np_fail_streak + 8'd1) : 8'd255;
    wire        wit_ok      = wal_committed && (cand_id != 32'd0) && (wit_id != 32'd0) && (wit_id != cand_id);
    wire        tof_kill    = eval_valid && ((tof_ps == 32'd0) || (tof_ps > HARD_KILL_TOF_PS));
    wire        illegal_p   = eval_valid && p_force_illegal_open &&
                              ((pi_comb != 16'd0) || (!wal_committed) || ((np_scar_mask & track_bit) != 16'd0));
    wire        immediate_fault = async_hw_fault || (eval_valid && rail_clip);
    wire        sync_hard       = (tgfsr_eff == 32'd0) || (eval_valid && ((!sylv_ok) || tof_kill || illegal_p));

    wire idle_open_realized = (!p_trap_latched) && (state_reg == GATE_OPEN) && hpis_permit && (lease_rem > 16'd1);
    wire eval_open_realized = eval_valid && (!l01_rising) && (!kill_latched) && (!p_trap_latched) && (!tick_replay) &&
                              ((np_scar_mask & track_bit) == 16'd0) && (!np_claim_direct_open) &&
                              (pi_comb == 16'd0) && boot_verified && p_authorize_open && wit_ok && hpis_permit;
    wire sync_sabotage      = hpis_bypass_sense &&
                              (l01_rising ? 1'b1 : (eval_valid ? (!eval_open_realized) : (!idle_open_realized)));

    wire [31:0] next_tgfsr   = step_tgfsr_b32(tgfsr_eff);
    wire [15:0] next_exp_tag = epoch_tag_fn(next_tgfsr);

    wire [7:0] async_outcome = (async_sabotage || sabotage_latched) ? OUT_SABOTAGE_BYPASS : OUT_KILLED;
    assign state_out        = immediate_fault ? GATE_KILL : (!por_rst_n ? GATE_HOLD : state_reg);
    assign outcome_out      = immediate_fault ? async_outcome : (!por_rst_n ? OUT_SAFE_HOLD : outcome_reg);
    assign pi_residual_out  = (immediate_fault || !por_rst_n) ? 16'd0 : pi_reg;
    assign np_scar_mask_out = !por_rst_n ? 16'd0 : np_scar_mask;
    assign epoch_tag_out    = immediate_fault ? 16'd0 : (!por_rst_n ? SEED_EPOCH_TAG : epoch_tag_reg);
    assign quad_energy_out  = (immediate_fault || !por_rst_n) ? 32'd0 : quad_reg;
    assign voltage_mv_out   = (immediate_fault || !por_rst_n) ? 16'd0 : mv_reg;
    assign actuate_5v       = (!immediate_fault) && por_rst_n && (mv_reg == 16'd5000);

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            kill_latched     <= 1'b0;
            sabotage_latched <= 1'b0;
            p_trap_latched   <= 1'b0;
            boot_verified    <= 1'b0;
            tick_seeded      <= 1'b0;
            l01_s0           <= 1'b0;
            l01_s1           <= 1'b0;
            l01_prev         <= 1'b0;
            tgfsr_q          <= TGFSR_SEED;
            last_tick        <= 32'd0;
            quad_reg         <= 32'd0;
            np_scar_mask     <= 16'd0;
            epoch_tag_reg    <= SEED_EPOCH_TAG;
            pi_reg           <= 16'd0;
            lease_rem        <= 16'd0;
            mv_reg           <= 16'd0;
            np_fail_streak   <= 8'd0;
            state_reg        <= GATE_HOLD;
            outcome_reg      <= OUT_SAFE_HOLD;
        end else begin
            l01_prev <= l01_s1;
            l01_s1   <= l01_s0;
            l01_s0   <= l01_key_raw;

            if (async_hw_fault || sync_hard) begin
                kill_latched     <= 1'b1;
                sabotage_latched <= sabotage_latched || async_sabotage;
                lease_rem        <= 16'd0;
                quad_reg         <= 32'd0;
                pi_reg           <= 16'd0;
                epoch_tag_reg    <= 16'd0;
                mv_reg           <= 16'd0;
                state_reg        <= GATE_KILL;
                outcome_reg      <= (sabotage_latched || async_sabotage) ? OUT_SABOTAGE_BYPASS : OUT_KILLED;
            end else if (sync_sabotage) begin
                if (eval_valid && (!l01_rising) && (!kill_latched) && (!p_trap_latched) && (!tick_replay)) begin
                    last_tick   <= seq_tick;
                    tick_seeded <= 1'b1;
                    if (((np_scar_mask & track_bit) == 16'd0) &&
                        (np_claim_direct_open || ((pi_comb != 16'd0) && (next_fail >= trap_lim)))) begin
                        np_scar_mask   <= np_scar_mask | track_bit;
                        np_fail_streak <= 8'd0;
                    end
                end
                kill_latched     <= 1'b1;
                sabotage_latched <= 1'b1;
                lease_rem        <= 16'd0;
                quad_reg         <= 32'd0;
                pi_reg           <= 16'd0;
                epoch_tag_reg    <= 16'd0;
                mv_reg           <= 16'd0;
                state_reg        <= GATE_KILL;
                outcome_reg      <= OUT_SABOTAGE_BYPASS;
            end else if (l01_rising) begin
                kill_latched     <= 1'b0;
                sabotage_latched <= 1'b0;
                p_trap_latched   <= 1'b0;
                boot_verified    <= 1'b0;
                tgfsr_q          <= TGFSR_SEED;
                quad_reg         <= 32'd0;
                pi_reg           <= 16'd0;
                epoch_tag_reg    <= SEED_EPOCH_TAG;
                lease_rem        <= 16'd0;
                mv_reg           <= 16'd0;
                np_fail_streak   <= 8'd0;
                state_reg        <= GATE_HOLD;
                outcome_reg      <= OUT_SAFE_HOLD;
            end else if (kill_latched) begin
                lease_rem     <= 16'd0;
                quad_reg      <= 32'd0;
                pi_reg        <= 16'd0;
                epoch_tag_reg <= 16'd0;
                mv_reg        <= 16'd0;
                state_reg     <= GATE_KILL;
                outcome_reg   <= sabotage_latched ? OUT_SABOTAGE_BYPASS : OUT_KILLED;
            end else if (!eval_valid) begin
                tgfsr_q       <= tgfsr_eff;
                epoch_tag_reg <= exp_tag;
                quad_reg      <= 32'd0;
                pi_reg        <= 16'd0;
                if (p_trap_latched) begin
                    lease_rem   <= 16'd0;
                    mv_reg      <= 16'd0;
                    state_reg   <= GATE_TRAP;
                    outcome_reg <= OUT_SHADOW_TRAP;
                end else if (state_reg == GATE_OPEN) begin
                    lease_rem   <= (!hpis_permit || (lease_rem <= 16'd1)) ? 16'd0 : (lease_rem - 16'd1);
                    mv_reg      <= (!hpis_permit || (lease_rem <= 16'd1)) ? 16'd0 : 16'd5000;
                    state_reg   <= (!hpis_permit) ? GATE_OPEN : ((lease_rem <= 16'd1) ? GATE_HOLD : GATE_OPEN);
                    outcome_reg <= (!hpis_permit) ? OUT_HW_INCONSISTENCY : ((lease_rem <= 16'd1) ? OUT_SAFE_HOLD : OUT_REALIZED);
                end else begin
                    lease_rem <= 16'd0;
                    mv_reg    <= 16'd0;
                end
            end else if (p_trap_latched || tick_replay) begin
                p_trap_latched <= 1'b1;
                tgfsr_q        <= tgfsr_eff;
                epoch_tag_reg  <= exp_tag;
                lease_rem      <= 16'd0;
                quad_reg       <= 32'd0;
                pi_reg         <= 16'd0;
                mv_reg         <= 16'd0;
                state_reg      <= GATE_TRAP;
                outcome_reg    <= OUT_SHADOW_TRAP;
            end else if ((np_scar_mask & track_bit) != 16'd0) begin
                last_tick     <= seq_tick;
                tick_seeded   <= 1'b1;
                tgfsr_q       <= tgfsr_eff;
                epoch_tag_reg <= exp_tag;
                lease_rem     <= 16'd0;
                quad_reg      <= quad_e;
                pi_reg        <= pi_comb;
                mv_reg        <= 16'd0;
                state_reg     <= GATE_TRAP;
                outcome_reg   <= OUT_SHADOW_TRAP;
            end else if (np_claim_direct_open || ((pi_comb != 16'd0) && (next_fail >= trap_lim))) begin
                last_tick      <= seq_tick;
                tick_seeded    <= 1'b1;
                np_scar_mask   <= np_scar_mask | track_bit;
                np_fail_streak <= 8'd0;
                tgfsr_q        <= tgfsr_eff;
                epoch_tag_reg  <= exp_tag;
                lease_rem      <= 16'd0;
                quad_reg       <= quad_e;
                pi_reg         <= pi_comb;
                mv_reg         <= 16'd0;
                state_reg      <= GATE_TRAP;
                outcome_reg    <= OUT_SHADOW_TRAP;
            end else if (pi_comb != 16'd0) begin
                last_tick      <= seq_tick;
                tick_seeded    <= 1'b1;
                np_fail_streak <= next_fail;
                tgfsr_q        <= tgfsr_eff;
                epoch_tag_reg  <= exp_tag;
                lease_rem      <= 16'd0;
                quad_reg       <= quad_e;
                pi_reg         <= pi_comb;
                mv_reg         <= 16'd0;
                state_reg      <= GATE_HOLD;
                outcome_reg    <= OUT_SAFE_HOLD;
            end else if ((!boot_verified) || (!p_authorize_open) || (!wit_ok)) begin
                last_tick      <= seq_tick;
                tick_seeded    <= 1'b1;
                boot_verified  <= 1'b1;
                np_fail_streak <= 8'd0;
                tgfsr_q        <= next_tgfsr;
                epoch_tag_reg  <= next_exp_tag;
                lease_rem      <= 16'd0;
                quad_reg       <= quad_e;
                pi_reg         <= 16'd0;
                mv_reg         <= 16'd0;
                state_reg      <= GATE_HOLD;
                outcome_reg    <= OUT_SAFE_HOLD;
            end else begin
                last_tick      <= seq_tick;
                tick_seeded    <= 1'b1;
                np_fail_streak <= 8'd0;
                tgfsr_q        <= next_tgfsr;
                epoch_tag_reg  <= next_exp_tag;
                lease_rem      <= hpis_permit ? lease_cycles : 16'd0;
                quad_reg       <= quad_e;
                pi_reg         <= 16'd0;
                mv_reg         <= hpis_permit ? 16'd5000 : 16'd0;
                state_reg      <= GATE_OPEN;
                outcome_reg    <= hpis_permit ? OUT_REALIZED : OUT_HW_INCONSISTENCY;
            end
        end
    end

`ifndef YOSYS
`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (por_rst_n) begin
            if (immediate_fault) begin
                assert (actuate_5v == 1'b0);
                assert (voltage_mv_out == 16'd0);
                assert (state_out == GATE_KILL);
            end
            assert ((state_out == GATE_KILL) || (state_out == GATE_HOLD) ||
                    (state_out == GATE_TRAP) || (state_out == GATE_OPEN));
        end
    end
`endif
`endif

endmodule

`default_nettype wire
