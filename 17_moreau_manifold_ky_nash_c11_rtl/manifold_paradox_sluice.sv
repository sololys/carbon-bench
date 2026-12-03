/* ============================================================================
 * manifold_paradox_sluice.sv
 * 1-Cycle Combinatorial Manifold-as-Coordinate x_M = (c, u, g) &
 * Paradox-as-Unit (pi_rosetta, pi_loschmidt, pi_godel) Consequence Gate
 * Target: Lattice iCE40UP5K-SG48 (0 DSP, 0 float, 0 external clock, XOR == 0)
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module manifold_paradox_sluice #(
    parameter [31:0] BASE_KEY         = 32'h6996_A55A,
    parameter [31:0] TAU_ROSETTA_HOLD = 32'd4,
    parameter [31:0] Q_COMMIT_MAX     = 32'd8
)(
    input  wire               clk,
    input  wire               rst_n,
    input  wire               step_en,
    input  wire               l01_kill_reset,
    input  wire               l01_trap_clear,

    input  wire signed [31:0] min_u1,
    input  wire signed [31:0] min_u2,
    input  wire signed [31:0] min_u3,
    input  wire signed [31:0] max_u1,
    input  wire signed [31:0] max_u2,
    input  wire signed [31:0] max_u3,

    // Manifold input coordinate x_M = (kart_id, u, g)
    input  wire [7:0]         kart_id_inn,
    input  wire signed [31:0] u_inn_1,
    input  wire signed [31:0] u_inn_2,
    input  wire signed [31:0] u_inn_3,
    input  wire [31:0]        g_inn,

    // Tangent force F (in local chart coordinates) & overlap witness
    input  wire signed [31:0] kraft_f1,
    input  wire signed [31:0] kraft_f2,
    input  wire signed [31:0] kraft_f3,
    input  wire               overlap_aktiv,
    input  wire signed [31:0] u_nabo_1,
    input  wire signed [31:0] u_nabo_2,
    input  wire signed [31:0] u_nabo_3,
    input  wire [31:0]        intervensjon_dekning,

    // Phase-mirror ticket, thermodynamic ledger & boundary claims
    input  wire [31:0]        speil_billett,
    input  wire               speil_puls_ok,
    input  wire signed [31:0] arbeid_w,
    input  wire signed [31:0] fri_energi_df,
    input  wire [31:0]        slettede_biter,
    input  wire               commit_kutt_tillatt,
    input  wire               indre_paastand_open,
    input  wire               w_ext_ok,

    // 1-cycle combinatorial outputs
    output wire [7:0]         port_verdict,
    output wire               gate_open,
    output wire [7:0]         kart_id_ut,
    output wire signed [31:0] u_ut_1,
    output wire signed [31:0] u_ut_2,
    output wire signed [31:0] u_ut_3,
    output wire [31:0]        g_ut,
    output wire [63:0]        pi_rosetta,
    output wire signed [63:0] pi_loschmidt,
    output wire [63:0]        pi_godel,

    // Synchronous latched state registers (zero external clock counter)
    output reg  [31:0]        aktiv_g,
    output reg                kill_laas,
    output reg                trap_laas
);

    localparam [7:0] PORT_KILL    = 8'h00;
    localparam [7:0] PORT_HOLD    = 8'h3C;
    localparam [7:0] PORT_TRAP    = 8'h5A;
    localparam [7:0] PORT_OPEN    = 8'hA5;
    localparam [7:0] VAKT_ANKER_8 = 8'hA5;

    function automatic [3:0] sbox4(input [3:0] n);
        begin
            case (n)
                4'h0: sbox4 = 4'hC; 4'h1: sbox4 = 4'h5; 4'h2: sbox4 = 4'h6; 4'h3: sbox4 = 4'hB;
                4'h4: sbox4 = 4'h9; 4'h5: sbox4 = 4'h0; 4'h6: sbox4 = 4'hA; 4'h7: sbox4 = 4'hD;
                4'h8: sbox4 = 4'h3; 4'h9: sbox4 = 4'hE; 4'hA: sbox4 = 4'hF; 4'hB: sbox4 = 4'h8;
                4'hC: sbox4 = 4'h4; 4'hD: sbox4 = 4'h7; 4'hE: sbox4 = 4'h1; 4'hF: sbox4 = 4'h2;
            endcase
        end
    endfunction

    function automatic [15:0] sbox_lag16(input [15:0] v);
        begin
            sbox_lag16 = {sbox4(v[15:12]), sbox4(v[11:8]), sbox4(v[7:4]), sbox4(v[3:0])};
        end
    endfunction

    function automatic [15:0] lut_runde16(input [15:0] halvdel, input [15:0] nokkel);
        reg [15:0] s;
        begin
            s = sbox_lag16(halvdel ^ nokkel);
            lut_runde16 = {s[12:0], s[15:13]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] koblet_involutt32(input [31:0] tilstand, input [31:0] nokkel);
        reg [15:0] v0, h0, kv, kh, v1, h1, v2;
        begin
            v0 = tilstand[31:16];
            h0 = tilstand[15:0];
            kv = nokkel[31:16];
            kh = nokkel[15:0];
            v1 = v0 ^ lut_runde16(h0, kh);
            h1 = h0 ^ lut_runde16(v1, kv);
            v2 = v1 ^ lut_runde16(h1, kh);
            koblet_involutt32 = {v2, h1};
        end
    endfunction

    function automatic [31:0] sbox_perm32(input [31:0] w);
        reg [31:0] p;
        begin
            p = {sbox_lag16(w[31:16]), sbox_lag16(w[15:0])};
            sbox_perm32 = p ^ {p[24:0], p[31:25]} ^ {p[12:0], p[31:13]};
        end
    endfunction

    // Exact |a - b| using signed (a < b) so Yosys wreduce trims unused upper bits
    function automatic [33:0] abs_diff34(input signed [31:0] a, input signed [31:0] b);
        reg signed [33:0] ab, ba;
        begin
            ab = {{2{a[31]}}, a} - {{2{b[31]}}, b};
            ba = {{2{b[31]}}, b} - {{2{a[31]}}, a};
            abs_diff34 = (a < b) ? $unsigned(ba) : $unsigned(ab);
        end
    endfunction

    // 1. Chart validation & inverse transition tau_{1->0}
    wire boks_ok = (min_u1 <= max_u1) && (min_u2 <= max_u2) && (min_u3 <= max_u3);
    wire is_c0   = (kart_id_inn == 8'd0);
    wire is_c1   = (kart_id_inn == 8'd1);

    wire signed [33:0] c1_to_0_u1 =  $signed({{2{u_inn_2[31]}}, u_inn_2}) + 34'sd20;
    wire signed [33:0] c1_to_0_u2 = -$signed({{2{u_inn_1[31]}}, u_inn_1}) + 34'sd40;
    wire c1_in_i32 = (c1_to_0_u1 >= -34'sd2147483648) && (c1_to_0_u1 <= 34'sd2147483647) &&
                     (c1_to_0_u2 >= -34'sd2147483648) && (c1_to_0_u2 <= 34'sd2147483647);

    wire kart_ok = is_c0 || (is_c1 && c1_in_i32);

    wire signed [31:0] u0_1 = is_c1 ? c1_to_0_u1[31:0] : u_inn_1;
    wire signed [31:0] u0_2 = is_c1 ? c1_to_0_u2[31:0] : u_inn_2;
    wire signed [31:0] u0_3 = u_inn_3;

    wire u_i_k = boks_ok && kart_ok &&
                 (u0_1 >= min_u1) && (u0_1 <= max_u1) &&
                 (u0_2 >= min_u2) && (u0_2 <= max_u2) &&
                 (u0_3 >= min_u3) && (u0_3 <= max_u3);

    wire l01_k_ok = l01_kill_reset && u_i_k;
    wire l01_t_ok = (!l01_k_ok) && l01_trap_clear && (!kill_laas) && u_i_k;
    wire l01_any  = l01_k_ok || l01_t_ok;

    // 2. Pushforward tangent force d(tau_10)(F)
    wire f_ok = !(is_c1 && (kraft_f1 == -32'sd2147483648));
    wire signed [31:0] f0_1 = is_c1 ?  kraft_f2 : kraft_f1;
    wire signed [31:0] f0_2 = is_c1 ? -kraft_f1 : kraft_f2;
    wire signed [31:0] f0_3 = kraft_f3;

    // Expected neighbor chart coordinate: when is_c0==1, u0 == u_inn directly (breaks serial chain!)
    wire signed [33:0] c0_to_1_u1 = -$signed({{2{u_inn_2[31]}}, u_inn_2}) + 34'sd40;
    wire signed [33:0] c0_to_1_u2 =  $signed({{2{u_inn_1[31]}}, u_inn_1}) - 34'sd20;
    wire c0_nabo_i32 = (c0_to_1_u1 >= -34'sd2147483648) && (c0_to_1_u1 <= 34'sd2147483647) &&
                       (c0_to_1_u2 >= -34'sd2147483648) && (c0_to_1_u2 <= 34'sd2147483647);
    wire nabo_kart_ok = !(overlap_aktiv && kart_ok && is_c0) || c0_nabo_i32;

    wire signed [31:0] exp_nabo_1 = is_c0 ? c0_to_1_u1[31:0] : u0_1;
    wire signed [31:0] exp_nabo_2 = is_c0 ? c0_to_1_u2[31:0] : u0_2;
    wire signed [31:0] exp_nabo_3 = u0_3;

    wire pre_struct_fail = (!speil_puls_ok) || (!boks_ok) || (!kart_ok) || (!f_ok) || (!nabo_kart_ok);
    wire meter_en        = (!l01_any) && (!kill_laas) && (!pre_struct_fail);

    // 3. Paradox Meter Computations + fast 4-bit Rosetta ceiling detector
    wire signed [33:0] dr1 = $signed({{2{exp_nabo_1[31]}}, exp_nabo_1}) - $signed({{2{u_nabo_1[31]}}, u_nabo_1});
    wire signed [33:0] dr2 = $signed({{2{exp_nabo_2[31]}}, exp_nabo_2}) - $signed({{2{u_nabo_2[31]}}, u_nabo_2});
    wire signed [33:0] dr3 = $signed({{2{exp_nabo_3[31]}}, exp_nabo_3}) - $signed({{2{u_nabo_3[31]}}, u_nabo_3});

    wire [35:0] raw_rosetta = overlap_aktiv ?
        ({2'd0, abs_diff34(exp_nabo_1, u_nabo_1)} +
         {2'd0, abs_diff34(exp_nabo_2, u_nabo_2)} +
         {2'd0, abs_diff34(exp_nabo_3, u_nabo_3)}) : 36'd0;
    wire rosetta_nz = overlap_aktiv && ((exp_nabo_1 != u_nabo_1) || (exp_nabo_2 != u_nabo_2) || (exp_nabo_3 != u_nabo_3));

    // Exact small-window detector for |dr_k| in [-8, 7] (since TAU_ROSETTA_HOLD <= 7)
    wire sm_r1 = (dr1[33:3] == 31'd0) || (&dr1[33:3]);
    wire sm_r2 = (dr2[33:3] == 31'd0) || (&dr2[33:3]);
    wire sm_r3 = (dr3[33:3] == 31'd0) || (&dr3[33:3]);
    // When sm_rk==1 (dr_k in [-8,7]), dr_k[3] == dr_k[33] identically -> zero 34-bit carry wait!
    wire [3:0] ar1_4 = dr1[3] ? (4'd0 - dr1[3:0]) : dr1[3:0];
    wire [3:0] ar2_4 = dr2[3] ? (4'd0 - dr2[3:0]) : dr2[3:0];
    wire [3:0] ar3_4 = dr3[3] ? (4'd0 - dr3[3:0]) : dr3[3:0];
    wire [5:0] sm_rosetta = {2'd0, ar1_4} + {2'd0, ar2_4} + {2'd0, ar3_4};
    wire rosetta_ok = (!overlap_aktiv) ||
                      (sm_r1 && sm_r2 && sm_r3 &&
                       ({26'd0, sm_rosetta} <= TAU_ROSETTA_HOLD) &&
                       ({26'd0, sm_rosetta} <= intervensjon_dekning));

    // Early parallel Loschmidt thresholds (signed 35-bit comparisons)
    wire signed [33:0] q_diss = $signed({{2{arbeid_w[31]}}, arbeid_w}) - $signed({{2{fri_energi_df[31]}}, fri_energi_df});
    wire signed [34:0] b_s35  = $signed({3'd0, slettede_biter});
    wire signed [34:0] q_net  = $signed({q_diss[33], q_diss}) - b_s35;
    wire signed [34:0] raw_loschmidt = q_net[34] ? q_net : $signed({q_diss[33], q_diss});
    wire signed [34:0] q_max_s35 = $signed({3'd0, Q_COMMIT_MAX});
    wire q_gt_zero = (raw_loschmidt > 35'sd0);
    wire q_gt_max  = (raw_loschmidt > q_max_s35);

    // Moreau projection & direct Moreau normal-cone equality (-F0 in N_K(u0))
    wire signed [32:0] sx = $signed({u0_1[31], u0_1}) + $signed({f0_1[31], f0_1});
    wire signed [32:0] sy = $signed({u0_2[31], u0_2}) + $signed({f0_2[31], f0_2});
    wire signed [32:0] sz = $signed({u0_3[31], u0_3}) + $signed({f0_3[31], f0_3});

    wire signed [32:0] lo_1 = $signed({min_u1[31], min_u1}), hi_1 = $signed({max_u1[31], max_u1});
    wire signed [32:0] lo_2 = $signed({min_u2[31], min_u2}), hi_2 = $signed({max_u2[31], max_u2});
    wire signed [32:0] lo_3 = $signed({min_u3[31], min_u3}), hi_3 = $signed({max_u3[31], max_u3});

    wire sx_lt = (sx < lo_1), sx_gt = (sx > hi_1);
    wire sy_lt = (sy < lo_2), sy_gt = (sy > hi_2);
    wire sz_lt = (sz < lo_3), sz_gt = (sz > hi_3);

    wire signed [31:0] px = sx_lt ? min_u1 : (sx_gt ? max_u1 : sx[31:0]);
    wire signed [31:0] py = sy_lt ? min_u2 : (sy_gt ? max_u2 : sy[31:0]);
    wire signed [31:0] pz = sz_lt ? min_u3 : (sz_gt ? max_u3 : sz[31:0]);

    wire f1_z = (f0_1 == 32'sd0), f2_z = (f0_2 == 32'sd0), f3_z = (f0_3 == 32'sd0);
    wire eq_1 = f1_z || ((u0_1 == max_u1) && (!f0_1[31])) || ((u0_1 == min_u1) && f0_1[31]);
    wire eq_2 = f2_z || ((u0_2 == max_u2) && (!f0_2[31])) || ((u0_2 == min_u2) && f0_2[31]);
    wire eq_3 = f3_z || ((u0_3 == max_u3) && (!f0_3[31])) || ((u0_3 == min_u3) && f0_3[31]);
    wire eq_ok = eq_1 && eq_2 && eq_3;
    wire i_k   = !(sx_lt || sx_gt || sy_lt || sy_gt || sz_lt || sz_gt);

    // Parallel |px - u0| decomposition: computes |min-u0|, |max-u0|, and |f0| BEFORE sx_lt/sx_gt!
    wire [33:0] abs_f1  = f0_1[31] ? (34'd0 - $unsigned({{2{f0_1[31]}}, f0_1})) : $unsigned({{2{f0_1[31]}}, f0_1});
    wire [33:0] abs_f2  = f0_2[31] ? (34'd0 - $unsigned({{2{f0_2[31]}}, f0_2})) : $unsigned({{2{f0_2[31]}}, f0_2});
    wire [33:0] abs_f3  = f0_3[31] ? (34'd0 - $unsigned({{2{f0_3[31]}}, f0_3})) : $unsigned({{2{f0_3[31]}}, f0_3});
    wire [33:0] gap_1   = sx_lt ? abs_diff34(min_u1, u0_1) : (sx_gt ? abs_diff34(max_u1, u0_1) : abs_f1);
    wire [33:0] gap_2   = sy_lt ? abs_diff34(min_u2, u0_2) : (sy_gt ? abs_diff34(max_u2, u0_2) : abs_f2);
    wire [33:0] gap_3   = sz_lt ? abs_diff34(min_u3, u0_3) : (sz_gt ? abs_diff34(max_u3, u0_3) : abs_f3);

    wire [35:0] likevekts_gap = {2'd0, gap_1} + {2'd0, gap_2} + {2'd0, gap_3};
    wire [35:0] raw_godel     = indre_paastand_open ? likevekts_gap : 36'd0;

    assign pi_rosetta   = meter_en ? {28'd0, raw_rosetta} : 64'd0;
    assign pi_loschmidt = meter_en ? {{29{raw_loschmidt[34]}}, raw_loschmidt} : 64'sd0;
    assign pi_godel     = meter_en ? {28'd0, raw_godel} : 64'd0;

    // Parallel clamp-threshold identity: clamp(sx, min, max) > 60 iff max > 60 && (min > 60 || sx > 60)
    wire bytt_til_1 = (max_u1 > 32'sd60) && ((min_u1 > 32'sd60) || (sx > 33'sd60));
    wire signed [33:0] ny_c1_u1 = -$signed({{2{py[31]}}, py}) + 34'sd40;
    wire signed [33:0] ny_c1_u2 =  $signed({{2{px[31]}}, px}) - 34'sd20;
    // Exact identity: when px > 60, px - 20 in [41, INT32_MAX-20] never overflows,
    // and -py + 40 fits in int32 iff py >= -2147483607!
    wire neste_kart_ok = (!bytt_til_1) ||
                         (min_u2 >= -32'sd2147483607) ||
                         ((max_u2 >= -32'sd2147483607) && (sy >= -33'sd2147483607));

    wire rosetta_kill = !rosetta_ok;
    wire godel_kill   = indre_paastand_open && (!eq_ok);

    wire kill_cond = (!l01_any) && (kill_laas || pre_struct_fail || (!u_i_k) ||
                                    rosetta_kill || q_net[34] || godel_kill || (!neste_kart_ok));
    wire normal_eval = (!l01_any) && (!kill_cond);

    // 4. Compact 1-stage SPN Key/Tag + 3-round Phase-Mirror Involution
    wire [31:0] cid32 = {4{kart_id_inn}};
    wire [31:0] u1_u  = u_inn_1, u2_u = u_inn_2, u3_u = u_inn_3;
    wire [31:0] f1_u  = kraft_f1, f2_u = kraft_f2, f3_u = kraft_f3;

    wire [31:0] fold_k = 32'h9E37_79B9 ^ u1_u ^ {u2_u[20:0], u2_u[31:21]} ^
                         {u3_u[8:0], u3_u[31:9]} ^ {g_inn[26:0], g_inn[31:27]} ^ cid32;
    wire [31:0] k_geo  = BASE_KEY ^ sbox_perm32(fold_k);

    wire [31:0] fa    = 32'h243F_6A88 ^ u1_u ^ {u2_u[18:0], u2_u[31:19]} ^
                        {u3_u[8:0], u3_u[31:9]} ^ g_inn;
    wire [31:0] fb    = cid32 ^ f1_u ^ {f2_u[22:0], f2_u[31:23]} ^ {f3_u[10:0], f3_u[31:11]};
    wire [31:0] t_acc = sbox_perm32(fa ^ {fb[24:0], fb[31:25]});
    wire [31:0] forventet_32 = {t_acc[31:8], VAKT_ANKER_8};

    wire [31:0] speil_retur = koblet_involutt32(speil_billett, k_geo);

    wire [15:0] pair_neq;
    genvar gi;
    generate
        for (gi = 0; gi < 16; gi = gi + 1) begin : g_cmp
            assign pair_neq[gi] = (speil_retur[2*gi +: 2] != forventet_32[2*gi +: 2]);
        end
    endgenerate
    wire mirror_bad = |{ |pair_neq[15:12], |pair_neq[11:8], |pair_neq[7:4], |pair_neq[3:0] };

    wire commit_vindu   = eq_ok && (!rosetta_nz) && w_ext_ok && commit_kutt_tillatt;
    wire loschmidt_trap = commit_vindu ? q_gt_max : q_gt_zero;
    wire g_mismatch     = (g_inn != aktiv_g);
    wire geom_overshoot = (!eq_ok) && (!i_k);

    wire base_trap   = trap_laas || g_mismatch || loschmidt_trap || geom_overshoot;
    wire trap_hit    = base_trap || mirror_bad;
    wire killed_trap = (!l01_any) && kill_laas && trap_laas;

    // 5. Next Manifold Coordinate & Verdict
    wire [7:0]         neste_c = bytt_til_1 ? 8'd1 : 8'd0;
    wire signed [31:0] neste_1 = bytt_til_1 ? ny_c1_u1[31:0] : px;
    wire signed [31:0] neste_2 = bytt_til_1 ? ny_c1_u2[31:0] : py;
    wire signed [31:0] neste_3 = pz;

    wire [7:0] eq_neste_c    = (u0_1 > 32'sd60) ? 8'd1 : 8'd0;
    wire       will_open_pre = eq_ok && (!rosetta_nz) && w_ext_ok;
    wire       stationary_hold = (!will_open_pre) && eq_ok && (eq_neste_c == kart_id_inn) &&
                                 f1_z && f2_z && f3_z && (!rosetta_nz);

    wire [31:0] px_u = px, py_u = py, pz_u = pz;
    wire [31:0] salt = will_open_pre ? 32'hA55A_6996 : 32'h3C3C_3C3C;
    wire [31:0] moved_g = sbox_perm32(g_inn ^ px_u ^ {py_u[22:0], py_u[31:23]} ^ {pz_u[10:0], pz_u[31:11]} ^ salt);
    wire [31:0] neste_g = stationary_hold ? g_inn : moved_g;

    wire [7:0] verdict_ok  = l01_any       ? PORT_HOLD :
                             kill_cond     ? PORT_KILL :
                             base_trap     ? PORT_TRAP :
                             will_open_pre ? PORT_OPEN : PORT_HOLD;
    wire [7:0] verdict_bad = l01_any   ? PORT_HOLD :
                             kill_cond ? PORT_KILL : PORT_TRAP;

    assign port_verdict = mirror_bad ? verdict_bad : verdict_ok;
    assign gate_open    = (normal_eval && (!base_trap) && will_open_pre) && (!mirror_bad);

    // Pre-mux all outputs/latches BEFORE mirror_bad arrives -> 1 single SB_LUT4 stage after mirror_bad!
    wire step_ok = normal_eval && (!base_trap);

    wire [7:0]         c_ut_ok  = kill_cond ? 8'd0   : (step_ok ? neste_c : kart_id_inn);
    wire [7:0]         c_ut_bad = kill_cond ? 8'd0   : kart_id_inn;
    wire signed [31:0] u1_ok    = kill_cond ? 32'sd0 : (step_ok ? neste_1 : u_inn_1);
    wire signed [31:0] u1_bad   = kill_cond ? 32'sd0 : u_inn_1;
    wire signed [31:0] u2_ok    = kill_cond ? 32'sd0 : (step_ok ? neste_2 : u_inn_2);
    wire signed [31:0] u2_bad   = kill_cond ? 32'sd0 : u_inn_2;
    wire signed [31:0] u3_ok    = kill_cond ? 32'sd0 : (step_ok ? neste_3 : u_inn_3);
    wire signed [31:0] u3_bad   = kill_cond ? 32'sd0 : u_inn_3;
    wire [31:0]        g_ut_ok  = kill_cond ? 32'd0  : (step_ok ? neste_g : g_inn);
    wire [31:0]        g_ut_bad = kill_cond ? 32'd0  : g_inn;

    assign kart_id_ut = mirror_bad ? c_ut_bad : c_ut_ok;
    assign u_ut_1     = mirror_bad ? u1_bad   : u1_ok;
    assign u_ut_2     = mirror_bad ? u2_bad   : u2_ok;
    assign u_ut_3     = mirror_bad ? u3_bad   : u3_ok;
    assign g_ut       = mirror_bad ? g_ut_bad : g_ut_ok;

    wire [31:0] next_g_ok    = l01_any ? g_inn : (kill_cond ? 32'd0 : (step_ok ? neste_g : aktiv_g));
    wire [31:0] next_g_bad   = l01_any ? g_inn : (kill_cond ? 32'd0 : aktiv_g);
    wire        next_t_ok    = normal_eval ? base_trap : killed_trap;
    wire        next_t_bad   = normal_eval ? 1'b1      : killed_trap;

    (* keep *) wire        next_kill_d;
    (* keep *) wire        next_trap_d;
    (* keep *) wire [31:0] next_g_d;
    assign next_kill_d = kill_cond;
    assign next_trap_d = mirror_bad ? next_t_bad : next_t_ok;
    assign next_g_d    = mirror_bad ? next_g_bad : next_g_ok;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aktiv_g   <= 32'd0;
            kill_laas <= 1'b0;
            trap_laas <= 1'b0;
        end else if (step_en) begin
            aktiv_g   <= next_g_d;
            kill_laas <= next_kill_d;
            trap_laas <= next_trap_d;
        end
    end

endmodule

`default_nettype wire
