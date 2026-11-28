`timescale 1ns / 1ps
`default_nettype none

module tb_manifold_paradox_sluice;

    reg                clk;
    reg                rst_n;
    reg                step_en;
    reg                l01_kill_reset;
    reg                l01_trap_clear;
    reg  signed [31:0] min_u1, min_u2, min_u3;
    reg  signed [31:0] max_u1, max_u2, max_u3;
    reg  [7:0]         kart_id_inn;
    reg  signed [31:0] u_inn_1, u_inn_2, u_inn_3;
    reg  [31:0]        g_inn;
    reg  signed [31:0] kraft_f1, kraft_f2, kraft_f3;
    reg                overlap_aktiv;
    reg  signed [31:0] u_nabo_1, u_nabo_2, u_nabo_3;
    reg  [31:0]        intervensjon_dekning;
    reg  [31:0]        speil_billett;
    reg                speil_puls_ok;
    reg  signed [31:0] arbeid_w;
    reg  signed [31:0] fri_energi_df;
    reg  [31:0]        slettede_biter;
    reg                commit_kutt_tillatt;
    reg                indre_paastand_open;
    reg                w_ext_ok;

    wire [7:0]         port_verdict;
    wire               gate_open;
    wire [7:0]         kart_id_ut;
    wire signed [31:0] u_ut_1, u_ut_2, u_ut_3;
    wire [31:0]        g_ut;
    wire [63:0]        pi_rosetta;
    wire signed [63:0] pi_loschmidt;
    wire [63:0]        pi_godel;
    wire [31:0]        aktiv_g;
    wire               kill_laas;
    wire               trap_laas;

    manifold_paradox_sluice u_dut (
        .clk                  (clk),
        .rst_n                (rst_n),
        .step_en              (step_en),
        .l01_kill_reset       (l01_kill_reset),
        .l01_trap_clear       (l01_trap_clear),
        .min_u1 (min_u1), .min_u2 (min_u2), .min_u3 (min_u3),
        .max_u1 (max_u1), .max_u2 (max_u2), .max_u3 (max_u3),
        .kart_id_inn          (kart_id_inn),
        .u_inn_1 (u_inn_1), .u_inn_2 (u_inn_2), .u_inn_3 (u_inn_3),
        .g_inn                (g_inn),
        .kraft_f1 (kraft_f1), .kraft_f2 (kraft_f2), .kraft_f3 (kraft_f3),
        .overlap_aktiv        (overlap_aktiv),
        .u_nabo_1 (u_nabo_1), .u_nabo_2 (u_nabo_2), .u_nabo_3 (u_nabo_3),
        .intervensjon_dekning (intervensjon_dekning),
        .speil_billett        (speil_billett),
        .speil_puls_ok        (speil_puls_ok),
        .arbeid_w             (arbeid_w),
        .fri_energi_df        (fri_energi_df),
        .slettede_biter       (slettede_biter),
        .commit_kutt_tillatt  (commit_kutt_tillatt),
        .indre_paastand_open  (indre_paastand_open),
        .w_ext_ok             (w_ext_ok),
        .port_verdict         (port_verdict),
        .gate_open            (gate_open),
        .kart_id_ut           (kart_id_ut),
        .u_ut_1 (u_ut_1), .u_ut_2 (u_ut_2), .u_ut_3 (u_ut_3),
        .g_ut                 (g_ut),
        .pi_rosetta           (pi_rosetta),
        .pi_loschmidt         (pi_loschmidt),
        .pi_godel             (pi_godel),
        .aktiv_g              (aktiv_g),
        .kill_laas            (kill_laas),
        .trap_laas            (trap_laas)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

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
        begin sbox_lag16 = {sbox4(v[15:12]), sbox4(v[11:8]), sbox4(v[7:4]), sbox4(v[3:0])}; end
    endfunction

    function automatic [15:0] lut_runde16(input [15:0] h, input [15:0] k);
        reg [15:0] s;
        begin
            s = sbox_lag16(h ^ k);
            lut_runde16 = {s[12:0], s[15:13]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] sbox_perm32(input [31:0] w);
        reg [31:0] p;
        begin
            p = {sbox_lag16(w[31:16]), sbox_lag16(w[15:0])};
            sbox_perm32 = p ^ {p[24:0], p[31:25]} ^ {p[12:0], p[31:13]};
        end
    endfunction

    function automatic [31:0] pakk_billett32(
        input [7:0] cid,
        input signed [31:0] u1, input signed [31:0] u2, input signed [31:0] u3,
        input [31:0] g,
        input signed [31:0] f1, input signed [31:0] f2, input signed [31:0] f3
    );
        reg [31:0] cid32, uu1, uu2, uu3, uf1, uf2, uf3, fk, kg, fa, fb, acc, tag;
        reg [15:0] v0, h0, kv, kh, v1, h1, v2;
        begin
            cid32 = {4{cid}};
            uu1 = u1; uu2 = u2; uu3 = u3;
            uf1 = f1; uf2 = f2; uf3 = f3;
            fk  = 32'h9E37_79B9 ^ uu1 ^ {uu2[20:0], uu2[31:21]} ^
                  {uu3[8:0], uu3[31:9]} ^ {g[26:0], g[31:27]} ^ cid32;
            kg  = 32'h6996_A55A ^ sbox_perm32(fk);

            fa  = 32'h243F_6A88 ^ uu1 ^ {uu2[18:0], uu2[31:19]} ^ {uu3[8:0], uu3[31:9]} ^ g;
            fb  = cid32 ^ uf1 ^ {uf2[22:0], uf2[31:23]} ^ {uf3[10:0], uf3[31:11]};
            acc = sbox_perm32(fa ^ {fb[24:0], fb[31:25]});
            tag = {acc[31:8], 8'hA5};

            v0 = tag[31:16]; h0 = tag[15:0];
            kv = kg[31:16];  kh = kg[15:0];
            v1 = v0 ^ lut_runde16(h0, kh);
            h1 = h0 ^ lut_runde16(v1, kv);
            v2 = v1 ^ lut_runde16(h1, kh);
            pakk_billett32 = {v2, h1};
        end
    endfunction

    reg [7:0]         cap_port, cap_c;
    reg               cap_open;
    reg signed [31:0] cap_u1, cap_u2, cap_u3;
    reg [31:0]        cap_g;
    reg [63:0]        cap_pir, cap_pig;
    reg signed [63:0] cap_pil;

    reg [7:0]         cur_c;
    reg signed [31:0] cur_u1, cur_u2, cur_u3;
    reg [31:0]        cur_g, b;

    task automatic run_vec(
        input integer idx,
        input         do_emit,
        input         upd_cur,
        input         k_rst,
        input         t_clr,
        input [7:0]   cid,
        input signed [31:0] u1, input signed [31:0] u2, input signed [31:0] u3,
        input [31:0]  gin,
        input signed [31:0] f1, input signed [31:0] f2, input signed [31:0] f3,
        input         ovl,
        input signed [31:0] nb1, input signed [31:0] nb2, input signed [31:0] nb3,
        input [31:0]  interv,
        input [31:0]  tkt,
        input         puls,
        input signed [31:0] w_in,
        input signed [31:0] df_in,
        input [31:0]  ebits,
        input         c_ok,
        input         claim_op,
        input         wext
    );
        begin
            @(negedge clk);
            l01_kill_reset       = k_rst;
            l01_trap_clear       = t_clr;
            kart_id_inn          = cid;
            u_inn_1 = u1; u_inn_2 = u2; u_inn_3 = u3;
            g_inn                = gin;
            kraft_f1 = f1; kraft_f2 = f2; kraft_f3 = f3;
            overlap_aktiv        = ovl;
            u_nabo_1 = nb1; u_nabo_2 = nb2; u_nabo_3 = nb3;
            intervensjon_dekning = interv;
            speil_billett        = tkt;
            speil_puls_ok        = puls;
            arbeid_w             = w_in;
            fri_energi_df        = df_in;
            slettede_biter       = ebits;
            commit_kutt_tillatt  = c_ok;
            indre_paastand_open  = claim_op;
            w_ext_ok             = wext;
            step_en              = 1'b1;
            #2;
            cap_port = port_verdict;
            cap_open = gate_open;
            cap_c    = kart_id_ut;
            cap_u1   = u_ut_1; cap_u2 = u_ut_2; cap_u3 = u_ut_3;
            cap_g    = g_ut;
            cap_pir  = pi_rosetta;
            cap_pil  = pi_loschmidt;
            cap_pig  = pi_godel;
            @(posedge clk);
            #1;
            step_en = 1'b0;
            if (upd_cur) begin
                cur_c  = cap_c;
                cur_u1 = cap_u1; cur_u2 = cap_u2; cur_u3 = cap_u3;
                cur_g  = cap_g;
            end
            if (do_emit) begin
                $display("P%02d: port=0x%02x open=%0d c=%0d u=(%0d,%0d,%0d) g=0x%08x pi=(%0d,%0d,%0d) kill=%0d trap=%0d",
                         idx, cap_port, cap_open, cap_c, cap_u1, cap_u2, cap_u3,
                         cap_g, cap_pir, cap_pil, cap_pig, kill_laas, trap_laas);
            end
        end
    endtask

    initial begin
        rst_n = 1'b0; step_en = 1'b0;
        l01_kill_reset = 1'b0; l01_trap_clear = 1'b0;
        min_u1 = -32'sd100; min_u2 = -32'sd100; min_u3 = -32'sd100;
        max_u1 =  32'sd100; max_u2 =  32'sd100; max_u3 =  32'sd100;
        kart_id_inn = 0; u_inn_1 = 0; u_inn_2 = 0; u_inn_3 = 0; g_inn = 0;
        kraft_f1 = 0; kraft_f2 = 0; kraft_f3 = 0;
        overlap_aktiv = 0; u_nabo_1 = 0; u_nabo_2 = 0; u_nabo_3 = 0;
        intervensjon_dekning = 0; speil_billett = 0; speil_puls_ok = 1'b1;
        arbeid_w = 0; fri_energi_df = 0; slettede_biter = 0;
        commit_kutt_tillatt = 0; indre_paastand_open = 0; w_ext_ok = 0;

        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        b = pakk_billett32(8'd0, 32'sd100, 0, 0, 32'd0, 32'sd10, 0, 0);
        run_vec(1, 1'b1, 1'b1, 1'b0, 1'b0, 8'd0, 32'sd100, 0, 0, 32'd0, 32'sd10, 0, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 32'sd8, 32'sd8, 32'd0, 1'b0, 1'b1, 1'b1);

        run_vec(2, 1'b1, 1'b0, 1'b0, 1'b0, cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 32'sd10, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 32'sd8, 32'sd8, 32'd0, 1'b0, 1'b1, 1'b1);

        run_vec(3, 1'b1, 1'b0, 1'b0, 1'b1, cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);

        b = pakk_billett32(cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 32'sd10, 0);
        run_vec(4, 1'b1, 1'b0, 1'b0, 1'b0, cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 32'sd10, 0, 1'b1, 32'sd100, 0, 0, 32'd0, b, 1'b1, 32'sd8, 32'sd8, 32'd0, 1'b0, 1'b1, 1'b1);

        run_vec(0, 1'b0, 1'b0, 1'b0, 1'b1, 8'd0, 32'sd20, 0, 0, 32'h1357_9BDF, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);
        b = pakk_billett32(8'd0, 32'sd20, 0, 0, 32'h1357_9BDF, 0, 0, 0);
        run_vec(5, 1'b1, 1'b0, 1'b0, 1'b0, 8'd0, 32'sd20, 0, 0, 32'h1357_9BDF, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);

        b = pakk_billett32(8'd0, 32'sd20, 0, 0, 32'h1357_9BDF, 32'sd50, 0, 0);
        run_vec(6, 1'b1, 1'b1, 1'b0, 1'b0, 8'd0, 32'sd20, 0, 0, 32'h1357_9BDF, 32'sd50, 0, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 32'sd5, 32'sd5, 32'd0, 1'b0, 1'b0, 1'b1);

        b = pakk_billett32(cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 0, 0);
        run_vec(7, 1'b1, 1'b1, 1'b0, 1'b0, cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 0, 0, 1'b1, 32'sd72, -32'sd1, 0, 32'd4, b, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b1);

        b = pakk_billett32(cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 0, 0);
        run_vec(8, 1'b1, 1'b0, 1'b0, 1'b0, cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 0, 0, 1'b1, 32'sd80, 0, 0, 32'd4, b, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b1);

        run_vec(9, 1'b1, 1'b0, 1'b1, 1'b0, 8'd0, 32'sd20, 0, 0, 32'd0, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);

        b = pakk_billett32(8'd0, 32'sd20, 0, 0, 32'd0, 32'sd5, 0, 0);
        run_vec(10, 1'b1, 1'b0, 1'b0, 1'b0, 8'd0, 32'sd20, 0, 0, 32'd0, 32'sd5, 0, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 32'sd10, 32'sd8, 32'd0, 1'b0, 1'b0, 1'b0);

        run_vec(0, 1'b0, 1'b0, 1'b0, 1'b1, 8'd0, 32'sd100, 0, 0, 32'd0, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);
        b = pakk_billett32(8'd0, 32'sd100, 0, 0, 32'd0, 32'sd10, 0, 0);
        run_vec(11, 1'b1, 1'b1, 1'b0, 1'b0, 8'd0, 32'sd100, 0, 0, 32'd0, 32'sd10, 0, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 32'sd11, 32'sd8, 32'd3, 1'b1, 1'b1, 1'b1);

        b = pakk_billett32(cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 32'sd10, 0);
        run_vec(12, 1'b1, 1'b0, 1'b0, 1'b0, cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 32'sd10, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 0, 32'sd5, 32'd10, 1'b1, 1'b1, 1'b1);

        run_vec(0, 1'b0, 1'b0, 1'b1, 1'b0, 8'd0, 32'sd20, 0, 0, 32'd0, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);
        b = pakk_billett32(8'd0, 32'sd20, 0, 0, 32'd0, 32'sd5, 0, 0);
        run_vec(13, 1'b1, 1'b0, 1'b0, 1'b0, 8'd0, 32'sd20, 0, 0, 32'd0, 32'sd5, 0, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 32'sd8, 32'sd8, 32'd0, 1'b0, 1'b1, 1'b1);

        run_vec(0, 1'b0, 1'b0, 1'b1, 1'b0, 8'd0, 32'sd100, -32'sd100, 32'sd100, 32'd0, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);
        b = pakk_billett32(8'd0, 32'sd100, -32'sd100, 32'sd100, 32'd0, 32'sd30, -32'sd40, 32'sd50);
        run_vec(14, 1'b1, 1'b1, 1'b0, 1'b0, 8'd0, 32'sd100, -32'sd100, 32'sd100, 32'd0, 32'sd30, -32'sd40, 32'sd50, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 0, 0, 32'd0, 1'b0, 1'b1, 1'b1);

        b = pakk_billett32(cur_c, cur_u1, cur_u2, cur_u3, cur_g, -32'sd15, 32'sd20, 0);
        run_vec(15, 1'b1, 1'b0, 1'b0, 1'b0, cur_c, cur_u1, cur_u2, cur_u3, cur_g, -32'sd15, 32'sd20, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b1);

        b = pakk_billett32(cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 0, 0);
        run_vec(16, 1'b1, 1'b0, 1'b0, 1'b0, cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b1);

        run_vec(0, 1'b0, 1'b0, 1'b0, 1'b1, cur_c, cur_u1, cur_u2, cur_u3, cur_g, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);
        run_vec(17, 1'b1, 1'b0, 1'b0, 1'b0, 8'd1, 0, 32'sd2147483640, 0, aktiv_g, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);

        run_vec(0, 1'b0, 1'b0, 1'b1, 1'b0, 8'd0, 0, 0, 0, 32'd0, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, 32'd0, 1'b1, 0, 0, 32'd0, 1'b0, 1'b0, 1'b0);
        b = pakk_billett32(8'd0, 0, 0, 0, 32'd0, 0, 0, 0);
        run_vec(18, 1'b1, 1'b0, 1'b0, 1'b0, 8'd0, 0, 0, 0, 32'd0, 0, 0, 0, 1'b0, 0, 0, 0, 32'd0, b, 1'b0, 0, 0, 32'd0, 1'b0, 1'b0, 1'b1);

        $finish;
    end

endmodule

`default_nettype wire
