/* ============================================================================
 * moreau_nash_mirror_sluice.sv
 * 1-Cycle Combinatorial Moreau-Nash Fixed-Point + Phase-Mirror Gate
 * with Synchronous Sticky kill_laas & Latched trap_laas Flip-Flops
 * Target: Lattice iCE40UP5K-SG48 (0 DSP, 0 float, exact XOR == 0 vs C11/Rust)
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module moreau_nash_mirror_sluice #(
    parameter [31:0] INIT_CYCLE = 32'd10,
    parameter [31:0] BASE_KEY   = 32'h6996_A55A
)(
    input  wire               clk,
    input  wire               rst_n,
    input  wire               step_en,
    input  wire               l01_kill_reset,
    input  wire               l01_trap_clear,

    input  wire signed [31:0] min_x,
    input  wire signed [31:0] min_y,
    input  wire signed [31:0] min_z,
    input  wire signed [31:0] max_x,
    input  wire signed [31:0] max_y,
    input  wire signed [31:0] max_z,

    input  wire signed [31:0] x_naa_x,
    input  wire signed [31:0] x_naa_y,
    input  wire signed [31:0] x_naa_z,
    input  wire signed [31:0] kraft_fx,
    input  wire signed [31:0] kraft_fy,
    input  wire signed [31:0] kraft_fz,

    input  wire [31:0]        speil_kandidat,
    input  wire [31:0]        pakke_syklus,
    input  wire               speil_puls_ok,
    input  wire               w_ext_ok,

    // 1-cycle combinatorial port outputs
    output wire [7:0]         port_verdict,
    output wire               gate_open,
    output wire signed [31:0] x_ut_x,
    output wire signed [31:0] x_ut_y,
    output wire signed [31:0] x_ut_z,

    // Synchronous latched state registers
    output reg  [31:0]        klokke_syklus,
    output reg                kill_laas,
    output reg                trap_laas
);

    localparam [7:0] PORT_HOLD  = 8'h3C;
    localparam [7:0] PORT_OPEN  = 8'hA5;
    localparam [7:0] PORT_TRAP  = 8'h5A;
    localparam [7:0] PORT_KILL  = 8'h00;
    localparam [7:0] VAKT_ANKER = 8'hA5;

    // 1-LUT4 nonlinear bijective S-box (PRESENT S-box, 0 fixed points, 0 carry chains)
    function automatic [3:0] sbox4(input [3:0] n);
        begin
            case (n)
                4'h0: sbox4 = 4'hC;
                4'h1: sbox4 = 4'h5;
                4'h2: sbox4 = 4'h6;
                4'h3: sbox4 = 4'hB;
                4'h4: sbox4 = 4'h9;
                4'h5: sbox4 = 4'h0;
                4'h6: sbox4 = 4'hA;
                4'h7: sbox4 = 4'hD;
                4'h8: sbox4 = 4'h3;
                4'h9: sbox4 = 4'hE;
                4'hA: sbox4 = 4'hF;
                4'hB: sbox4 = 4'h8;
                4'hC: sbox4 = 4'h4;
                4'hD: sbox4 = 4'h7;
                4'hE: sbox4 = 4'h1;
                4'hF: sbox4 = 4'h2;
            endcase
        end
    endfunction

    function automatic [15:0] runde_f16(input [15:0] halvdel, input [15:0] nokkel);
        reg [15:0] x, s;
        begin
            x = halvdel ^ nokkel;
            s = {sbox4(x[15:12]), sbox4(x[11:8]), sbox4(x[7:4]), sbox4(x[3:0])};
            runde_f16 = s ^ {s[10:0], s[15:11]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] koblet_involutt32(input [31:0] tilstand, input [31:0] nokkel);
        reg [15:0] v0, h0, kv, kh, v1, h1, v2;
        begin
            v0 = tilstand[31:16];
            h0 = tilstand[15:0];
            kv = nokkel[31:16];
            kh = nokkel[15:0];
            v1 = v0 ^ runde_f16(h0, kh);
            h1 = h0 ^ runde_f16(v1, kv);
            v2 = v1 ^ runde_f16(h1, kh);
            koblet_involutt32 = {v2, h1};
        end
    endfunction

    wire [31:0] key_mix = klokke_syklus ^ 32'h517C_C1B7 ^
                          {klokke_syklus[24:0], klokke_syklus[31:25]} ^
                          {klokke_syklus[12:0], klokke_syklus[31:13]} ^
                          {3'd0, klokke_syklus[31:3]};
    wire [31:0] aktiv_k = BASE_KEY ^ key_mix;
    wire [31:0] retur   = koblet_involutt32(speil_kandidat, aktiv_k);

    wire [31:0] ux = x_naa_x;
    wire [31:0] uy = x_naa_y;
    wire [31:0] uz = x_naa_z;
    wire [31:0] fx = kraft_fx;
    wire [31:0] fy = kraft_fy;
    wire [31:0] fz = kraft_fz;

    wire [31:0] tag_a  = ux ^ {uy[20:0], uy[31:21]} ^ {uz[8:0], uz[31:9]};
    wire [31:0] tag_b  = fx ^ {fy[24:0], fy[31:25]} ^ {fz[14:0], fz[31:15]} ^ klokke_syklus;
    wire [31:0] tag_ab = tag_a ^ tag_b;
    wire [31:0] tag_ac = {tag_a[31:16] + 16'h811C, tag_a[15:0] + 16'h9DC5};
    wire [31:0] tag_m  = tag_ac ^ tag_b ^ {tag_ab[26:0], tag_ab[31:27]};
    wire [31:0] expected_tag = {tag_m[31:8], VAKT_ANKER};

    // Balanced 3-LUT-level 32-bit inequality tree for fast critical-path convergence
    wire [15:0] pair_neq;
    genvar gi;
    generate
        for (gi = 0; gi < 16; gi = gi + 1) begin : g_cmp
            assign pair_neq[gi] = (retur[2*gi +: 2] != expected_tag[2*gi +: 2]);
        end
    endgenerate
    wire [3:0] quad_neq = { |pair_neq[15:12], |pair_neq[11:8], |pair_neq[7:4], |pair_neq[3:0] };
    wire       mirror_bad = |quad_neq;

    wire cyc_ok    = (klokke_syklus != 32'hFFFF_FFFF);
    wire box_valid = (min_x <= max_x) && (min_y <= max_y) && (min_z <= max_z);
    wire x_in_box  = (x_naa_x >= min_x) && (x_naa_x <= max_x) &&
                     (x_naa_y >= min_y) && (x_naa_y <= max_y) &&
                     (x_naa_z >= min_z) && (x_naa_z <= max_z);

    // 33-bit signed sum captures full int32 + int32 range without wraparound
    wire signed [32:0] cx = $signed({x_naa_x[31], x_naa_x}) + $signed({kraft_fx[31], kraft_fx});
    wire signed [32:0] cy = $signed({x_naa_y[31], x_naa_y}) + $signed({kraft_fy[31], kraft_fy});
    wire signed [32:0] cz = $signed({x_naa_z[31], x_naa_z}) + $signed({kraft_fz[31], kraft_fz});

    wire signed [32:0] lo_x33 = $signed({min_x[31], min_x});
    wire signed [32:0] hi_x33 = $signed({max_x[31], max_x});
    wire signed [32:0] lo_y33 = $signed({min_y[31], min_y});
    wire signed [32:0] hi_y33 = $signed({max_y[31], max_y});
    wire signed [32:0] lo_z33 = $signed({min_z[31], min_z});
    wire signed [32:0] hi_z33 = $signed({max_z[31], max_z});

    wire signed [31:0] proj_x = (cx < lo_x33) ? min_x : ((cx > hi_x33) ? max_x : cx[31:0]);
    wire signed [31:0] proj_y = (cy < lo_y33) ? min_y : ((cy > hi_y33) ? max_y : cy[31:0]);
    wire signed [31:0] proj_z = (cz < lo_z33) ? min_z : ((cz > hi_z33) ? max_z : cz[31:0]);

    wire nash_eq = (proj_x == x_naa_x) && (proj_y == x_naa_y) && (proj_z == x_naa_z);
    wire clip_ok = (cx == {proj_x[31], proj_x}) &&
                   (cy == {proj_y[31], proj_y}) &&
                   (cz == {proj_z[31], proj_z});

    // Early control terms (all independent of 3-round phase mirror!)
    wire l01_k_ok    = l01_kill_reset && box_valid && x_in_box && cyc_ok;
    wire l01_t_ok    = (!l01_k_ok) && l01_trap_clear && (!kill_laas) && box_valid && x_in_box && cyc_ok;
    wire l01_any     = l01_k_ok || l01_t_ok;

    wire proto_fault = (!speil_puls_ok) || (pakke_syklus != klokke_syklus) ||
                       (!cyc_ok) || (!box_valid) || (!x_in_box);
    wire kill_cond   = (!l01_any) && (kill_laas || proto_fault);
    wire normal_eval = (!l01_any) && (!kill_cond);

    wire geom_trap   = (!nash_eq) && (!clip_ok);
    wire base_trap   = trap_laas || geom_trap;
    wire killed_trap = (!l01_any) && kill_laas && (!proto_fault) && trap_laas;

    wire [7:0] verdict_ok  = l01_any   ? PORT_HOLD :
                             kill_cond ? PORT_KILL :
                             base_trap ? PORT_TRAP :
                             (nash_eq && w_ext_ok) ? PORT_OPEN : PORT_HOLD;

    wire [7:0] verdict_bad = l01_any   ? PORT_HOLD :
                             kill_cond ? PORT_KILL : PORT_TRAP;

    // Final 1-LUT mux stage on mirror_bad
    assign port_verdict = mirror_bad ? verdict_bad : verdict_ok;
    assign gate_open    = (normal_eval && (!base_trap) && nash_eq && w_ext_ok) && (!mirror_bad);

    wire use_proj = normal_eval && (!base_trap) && (!mirror_bad);
    assign x_ut_x = kill_cond ? 32'sd0 : (use_proj ? proj_x : x_naa_x);
    assign x_ut_y = kill_cond ? 32'sd0 : (use_proj ? proj_y : x_naa_y);
    assign x_ut_z = kill_cond ? 32'sd0 : (use_proj ? proj_z : x_naa_z);

    wire        next_kill  = kill_cond;
    wire        next_trap  = normal_eval ? (base_trap || mirror_bad) : killed_trap;
    wire [31:0] next_cycle = (l01_any || normal_eval) ? (klokke_syklus + 32'd1) : klokke_syklus;

    // Synchronous state & sticky fault flip-flops
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            klokke_syklus <= INIT_CYCLE;
            kill_laas     <= 1'b0;
            trap_laas     <= 1'b0;
        end else if (step_en) begin
            klokke_syklus <= next_cycle;
            kill_laas     <= next_kill;
            trap_laas     <= next_trap;
        end
    end

endmodule

`default_nettype wire
