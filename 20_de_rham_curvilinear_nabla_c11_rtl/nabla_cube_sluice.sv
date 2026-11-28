/* ============================================================================
 * nabla_cube_sluice.sv
 * Single-Cycle Synthesizable SystemVerilog RTL for 3D Discrete de Rham + Laplace
 *   - 0 float, 0 SB_MAC16 DSPs (100% pure integer add/sub/shift!)
 *   - Sub-cycle asynchronous SB_DFFER crowbar (async_kill_n)
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module nabla_cube_sluice #(
    parameter logic [7:0] COOLDOWN_STEPS = 8'd2
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               async_kill_n,
    input  wire               step_en,

    input  wire        [31:0] s_anchor,
    input  wire        [31:0] y_cand,
    input  wire        [31:0] q_pass1,
    input  wire        [31:0] q_pass2,

    /* Flattened 3D Cube Vectors (Yosys/iverilog clean packed buses) */
    input  wire        [127:0] f_corners_flat, /* 8  x 16b */
    input  wire        [191:0] e_edges_flat,   /* 12 x 16b */
    input  wire        [95:0]  b_faces_flat,   /* 6  x 16b */
    input  wire signed [15:0]  q_source,
    input  wire        [111:0] s_star_flat,    /* 7  x 16b */

    input  wire signed [31:0] lap_open_max,
    input  wire signed [31:0] lap_kill_max,
    input  wire               require_exact_grad,
    input  wire               require_curl_zero,
    input  wire               mandate_granted,
    input  wire        [31:0] action_id,
    input  wire        [31:0] witness_id,
    input  wire               l01_kill_reset,
    input  wire               l01_trap_clear,

    output reg         [7:0]  state_out,
    output wire        [3:0]  hpis_vec,
    output wire signed [31:0] laplacian_out,
    output wire signed [31:0] div_residual_out,
    output wire signed [31:0] curl_l1_out,
    output wire signed [31:0] grad_l1_out,
    output wire               q_open,
    output wire               kill_latched_out,
    output reg                trap_latched_out,
    output wire               cooling_active_out,
    output reg         [31:0] wal_head_out,
    output reg         [31:0] wal_count_out
);

    localparam logic [7:0] NB_GATE_KILL = 8'h00;
    localparam logic [7:0] NB_GATE_HOLD = 8'h3C;
    localparam logic [7:0] NB_GATE_TRAP = 8'h5A;
    localparam logic [7:0] NB_GATE_OPEN = 8'hA5;

    function automatic [3:0] sbox4(input [3:0] nib);
        case (nib)
            4'h0: sbox4 = 4'hC; 4'h1: sbox4 = 4'h5; 4'h2: sbox4 = 4'h6; 4'h3: sbox4 = 4'hB;
            4'h4: sbox4 = 4'h9; 4'h5: sbox4 = 4'h0; 4'h6: sbox4 = 4'hA; 4'h7: sbox4 = 4'hD;
            4'h8: sbox4 = 4'h3; 4'h9: sbox4 = 4'hE; 4'hA: sbox4 = 4'hF; 4'hB: sbox4 = 4'h8;
            4'hC: sbox4 = 4'h4; 4'hD: sbox4 = 4'h7; 4'hE: sbox4 = 4'h1; 4'hF: sbox4 = 4'h2;
        endcase
    endfunction

    function automatic [15:0] sbox16(input [15:0] v);
        sbox16 = {sbox4(v[15:12]), sbox4(v[11:8]), sbox4(v[7:4]), sbox4(v[3:0])};
    endfunction

    function automatic [15:0] feistel_f16(input [15:0] h, input [15:0] k);
        logic [15:0] s;
        begin
            s = sbox16(h ^ k);
            feistel_f16 = {s[12:0], s[15:13]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] nlk_involute(input [31:0] st, input [31:0] qk);
        logic [15:0] l, r, kl, kr;
        begin
            l = st[31:16]; r = st[15:0]; kl = qk[31:16]; kr = qk[15:0];
            l = l ^ feistel_f16(r, kr);
            r = r ^ feistel_f16(l, kl);
            l = l ^ feistel_f16(r, kr);
            nlk_involute = {l, r};
        end
    endfunction

    function automatic [31:0] perm32(input [31:0] w);
        logic [31:0] p;
        begin
            p = {sbox16(w[31:16]), sbox16(w[15:0])};
            perm32 = p ^ {p[24:0], p[31:25]} ^ {p[12:0], p[31:13]};
        end
    endfunction

    function automatic [31:0] wal_advance(
        input [31:0] prev, input [31:0] act, input [31:0] wit,
        input [7:0] st, input [31:0] lap, input [31:0] q_src
    );
        logic [31:0] w0, w1, p1;
        begin
            w0 = prev ^ act ^ 32'h9E37_79B9 ^ {16'h0000, lap[15:0]};
            w1 = wit ^ {st, 8'h00, q_src[15:0]};
            p1 = perm32(w1);
            wal_advance = perm32(w0) ^ {p1[20:0], p1[31:21]};
        end
    endfunction

    function automatic [17:0] uabs18(input signed [17:0] x);
        uabs18 = (x < 18'sd0) ? $unsigned(-x) : $unsigned(x);
    endfunction

    function automatic [19:0] uabs20(input signed [19:0] x);
        uabs20 = (x < 20'sd0) ? $unsigned(-x) : $unsigned(x);
    endfunction

    /* Unpack exact signed 16-bit inputs */
    wire signed [15:0] fc [0:7];
    wire signed [15:0] ee [0:11];
    wire signed [15:0] bf [0:5];
    wire signed [15:0] ss [0:6];

    genvar gi;
    generate
        for (gi = 0; gi < 8; gi = gi + 1) begin : g_fc
            assign fc[gi] = $signed(f_corners_flat[gi*16 +: 16]);
        end
        for (gi = 0; gi < 12; gi = gi + 1) begin : g_ee
            assign ee[gi] = $signed(e_edges_flat[gi*16 +: 16]);
        end
        for (gi = 0; gi < 6; gi = gi + 1) begin : g_bf
            assign bf[gi] = $signed(b_faces_flat[gi*16 +: 16]);
        end
        for (gi = 0; gi < 7; gi = gi + 1) begin : g_ss
            assign ss[gi] = $signed(s_star_flat[gi*16 +: 16]);
        end
    endgenerate

    /* 1. Gradient d_0 (exact 17-bit signed differences) */
    wire signed [16:0] gr [0:11];
    assign gr[0]  = fc[1] - fc[0];
    assign gr[1]  = fc[3] - fc[2];
    assign gr[2]  = fc[5] - fc[4];
    assign gr[3]  = fc[7] - fc[6];
    assign gr[4]  = fc[2] - fc[0];
    assign gr[5]  = fc[3] - fc[1];
    assign gr[6]  = fc[6] - fc[4];
    assign gr[7]  = fc[7] - fc[5];
    assign gr[8]  = fc[4] - fc[0];
    assign gr[9]  = fc[5] - fc[1];
    assign gr[10] = fc[6] - fc[2];
    assign gr[11] = fc[7] - fc[3];

    /* 2. Curl d_1 (exact 18-bit signed 4-edge plaquette sums) */
    wire signed [17:0] cu [0:5];
    assign cu[0] = (ee[4]  - ee[6])  + (ee[10] - ee[8]);
    assign cu[1] = (ee[5]  - ee[7])  + (ee[11] - ee[9]);
    assign cu[2] = (ee[8]  - ee[9])  + (ee[2]  - ee[0]);
    assign cu[3] = (ee[10] - ee[11]) + (ee[3]  - ee[1]);
    assign cu[4] = (ee[0]  - ee[1])  + (ee[5]  - ee[4]);
    assign cu[5] = (ee[2]  - ee[3])  + (ee[7]  - ee[6]);

    /* 3. Divergence d_2 (19-bit signed) & 4. 7-Point Laplacian (20-bit signed) */
    wire signed [18:0] div_val19 = (bf[1] - bf[0]) + (bf[3] - bf[2]) + (bf[5] - bf[4]);
    wire signed [18:0] div_res19 = div_val19 - q_source;
    wire signed [19:0] s0_20     = {{4{ss[0][15]}}, ss[0]};
    wire signed [19:0] sum_nb20  = (ss[1] + ss[2]) + (ss[3] + ss[4]) + (ss[5] + ss[6]);
    wire signed [19:0] lap_val20 = sum_nb20 - ((s0_20 <<< 2) + (s0_20 <<< 1));
    wire signed [31:0] abs_lap   = {12'd0, uabs20(lap_val20)};

    wire [20:0] curl_l1_u = uabs18(cu[0]) + uabs18(cu[1]) + uabs18(cu[2]) +
                            uabs18(cu[3]) + uabs18(cu[4]) + uabs18(cu[5]);
    wire [20:0] grad_l1_u = uabs18($signed({{2{ee[0][15]}},  ee[0]})  - $signed({gr[0][16],  gr[0]})) +
                            uabs18($signed({{2{ee[1][15]}},  ee[1]})  - $signed({gr[1][16],  gr[1]})) +
                            uabs18($signed({{2{ee[2][15]}},  ee[2]})  - $signed({gr[2][16],  gr[2]})) +
                            uabs18($signed({{2{ee[3][15]}},  ee[3]})  - $signed({gr[3][16],  gr[3]})) +
                            uabs18($signed({{2{ee[4][15]}},  ee[4]})  - $signed({gr[4][16],  gr[4]})) +
                            uabs18($signed({{2{ee[5][15]}},  ee[5]})  - $signed({gr[5][16],  gr[5]})) +
                            uabs18($signed({{2{ee[6][15]}},  ee[6]})  - $signed({gr[6][16],  gr[6]})) +
                            uabs18($signed({{2{ee[7][15]}},  ee[7]})  - $signed({gr[7][16],  gr[7]})) +
                            uabs18($signed({{2{ee[8][15]}},  ee[8]})  - $signed({gr[8][16],  gr[8]})) +
                            uabs18($signed({{2{ee[9][15]}},  ee[9]})  - $signed({gr[9][16],  gr[9]})) +
                            uabs18($signed({{2{ee[10][15]}}, ee[10]}) - $signed({gr[10][16], gr[10]})) +
                            uabs18($signed({{2{ee[11][15]}}, ee[11]}) - $signed({gr[11][16], gr[11]}));

    wire signed [31:0] lap_val = {{12{lap_val20[19]}}, lap_val20};
    wire signed [31:0] div_res = {{13{div_res19[18]}}, div_res19};
    wire signed [31:0] curl_l1 = {11'd0, curl_l1_u};
    wire signed [31:0] grad_l1 = {11'd0, grad_l1_u};

    wire curl_nz = (cu[0] != 18'sd0) | (cu[1] != 18'sd0) | (cu[2] != 18'sd0) |
                   (cu[3] != 18'sd0) | (cu[4] != 18'sd0) | (cu[5] != 18'sd0);
    wire grad_nz = ($signed({ee[0][15],  ee[0]})  != gr[0])  | ($signed({ee[1][15],  ee[1]})  != gr[1])  |
                   ($signed({ee[2][15],  ee[2]})  != gr[2])  | ($signed({ee[3][15],  ee[3]})  != gr[3])  |
                   ($signed({ee[4][15],  ee[4]})  != gr[4])  | ($signed({ee[5][15],  ee[5]})  != gr[5])  |
                   ($signed({ee[6][15],  ee[6]})  != gr[6])  | ($signed({ee[7][15],  ee[7]})  != gr[7])  |
                   ($signed({ee[8][15],  ee[8]})  != gr[8])  | ($signed({ee[9][15],  ee[9]})  != gr[9])  |
                   ($signed({ee[10][15], ee[10]}) != gr[10]) | ($signed({ee[11][15], ee[11]}) != gr[11]);

    assign laplacian_out    = lap_val;
    assign div_residual_out = div_res;
    assign curl_l1_out      = curl_l1;
    assign grad_l1_out      = grad_l1;

    /* Sub-cycle asynchronous crowbar flip-flop (SB_DFFER) */
    reg async_kill_ok_r;
    reg sync_clear_async;
    always @(posedge clk or negedge async_kill_n) begin
        if (!async_kill_n)          async_kill_ok_r <= 1'b0;
        else if (!rst_n)            async_kill_ok_r <= 1'b1;
        else if (sync_clear_async)  async_kill_ok_r <= 1'b1;
    end

    reg       kill_latched_r;
    reg [7:0] cooldown_cnt_r;
    reg       q_open_r;

    assign q_open             = q_open_r & async_kill_ok_r;
    assign kill_latched_out   = kill_latched_r | (~async_kill_ok_r);
    assign cooling_active_out = (cooldown_cnt_r != 8'd0) | (~async_kill_ok_r);
    assign hpis_vec           = {cooling_active_out, kill_latched_out, ~q_open, q_open};

    wire anchor_ok   = (s_anchor[7:0] == 8'hA5);
    wire mask_frozen = (q_pass1 == q_pass2);
    wire nlk_ok      = (nlk_involute(y_cand, q_pass1) == s_anchor);
    wire cfg_bad     = (lap_open_max < 32'sd0) || (lap_kill_max < lap_open_max);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_out        <= NB_GATE_HOLD;
            kill_latched_r   <= 1'b0;
            trap_latched_out <= 1'b0;
            cooldown_cnt_r   <= 8'd0;
            q_open_r         <= 1'b0;
            wal_head_out     <= 32'h811C_9DC5;
            wal_count_out    <= 32'd0;
            sync_clear_async <= 1'b0;
        end else begin
            sync_clear_async <= 1'b0;
            if (step_en) begin : step_blk
                reg       eff_trap, any_k, vortex_t, any_t, any_h;
                reg [7:0] cand_v;

                if (!async_kill_n) begin
                    kill_latched_r <= 1'b1;
                    q_open_r       <= 1'b0;
                    cooldown_cnt_r <= COOLDOWN_STEPS;
                    state_out      <= NB_GATE_KILL;
                end else if (kill_latched_r || !async_kill_ok_r) begin
                    q_open_r       <= 1'b0;
                    kill_latched_r <= 1'b1;
                    if (!async_kill_ok_r) begin
                        sync_clear_async <= 1'b1;
                        cooldown_cnt_r   <= COOLDOWN_STEPS;
                        state_out        <= NB_GATE_KILL;
                    end else if (cooldown_cnt_r != 8'd0) begin
                        cooldown_cnt_r <= cooldown_cnt_r - 8'd1;
                        state_out      <= NB_GATE_KILL;
                    end else if (l01_kill_reset && (witness_id != 32'd0)) begin
                        kill_latched_r   <= 1'b0;
                        trap_latched_out <= 1'b0;
                        wal_head_out     <= wal_advance(wal_head_out, action_id, witness_id, NB_GATE_HOLD, 32'd0, 32'd0);
                        wal_count_out    <= wal_count_out + 32'd1;
                        state_out        <= NB_GATE_HOLD;
                    end else begin
                        state_out        <= NB_GATE_KILL;
                    end
                end else begin
                    eff_trap = (l01_trap_clear && (witness_id != 32'd0)) ? 1'b0 : trap_latched_out;
                    any_k    = (!anchor_ok) || (!mask_frozen) || cfg_bad || (div_res19 != 19'sd0) || (abs_lap > lap_kill_max);
                    vortex_t = (require_curl_zero && curl_nz) || (require_exact_grad && grad_nz);
                    any_t    = (!any_k) && ((!nlk_ok) || vortex_t || eff_trap);
                    any_h    = (!any_k) && (!any_t) && ((abs_lap > lap_open_max) || (!mandate_granted) || (witness_id == 32'd0));

                    cand_v   = any_k ? NB_GATE_KILL :
                               any_t ? NB_GATE_TRAP :
                               any_h ? NB_GATE_HOLD : NB_GATE_OPEN;

                    if (cand_v == NB_GATE_KILL) begin
                        kill_latched_r   <= 1'b1;
                        trap_latched_out <= eff_trap;
                        q_open_r         <= 1'b0;
                        cooldown_cnt_r   <= COOLDOWN_STEPS;
                        state_out        <= NB_GATE_KILL;
                    end else if (cand_v == NB_GATE_TRAP) begin
                        if (q_open_r) cooldown_cnt_r <= COOLDOWN_STEPS;
                        else if (cooldown_cnt_r != 8'd0) cooldown_cnt_r <= cooldown_cnt_r - 8'd1;
                        trap_latched_out <= 1'b1;
                        q_open_r         <= 1'b0;
                        state_out        <= NB_GATE_TRAP;
                    end else if (cooldown_cnt_r != 8'd0) begin
                        trap_latched_out <= eff_trap;
                        q_open_r         <= 1'b0;
                        cooldown_cnt_r   <= cooldown_cnt_r - 8'd1;
                        state_out        <= NB_GATE_HOLD;
                    end else if (cand_v == NB_GATE_OPEN) begin
                        trap_latched_out <= 1'b0;
                        q_open_r         <= 1'b1;
                        wal_head_out     <= wal_advance(wal_head_out, action_id, witness_id, NB_GATE_OPEN, lap_val, $signed({{16{q_source[15]}}, q_source}));
                        wal_count_out    <= wal_count_out + 32'd1;
                        state_out        <= NB_GATE_OPEN;
                    end else begin
                        if (q_open_r) cooldown_cnt_r <= COOLDOWN_STEPS;
                        trap_latched_out <= eff_trap;
                        q_open_r         <= 1'b0;
                        state_out        <= NB_GATE_HOLD;
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
