`timescale 1ns / 1ps
`default_nettype none

module tb_moreau_nash_mirror_sluice;

    reg                clk;
    reg                rst_n;
    reg                step_en;
    reg                l01_kill_reset;
    reg                l01_trap_clear;
    reg  signed [31:0] min_x, min_y, min_z;
    reg  signed [31:0] max_x, max_y, max_z;
    reg  signed [31:0] x_naa_x, x_naa_y, x_naa_z;
    reg  signed [31:0] kraft_fx, kraft_fy, kraft_fz;
    reg  [31:0]        speil_kandidat;
    reg  [31:0]        pakke_syklus;
    reg                speil_puls_ok;
    reg                w_ext_ok;

    wire [7:0]         port_verdict;
    wire               gate_open;
    wire signed [31:0] x_ut_x, x_ut_y, x_ut_z;
    wire [31:0]        klokke_syklus;
    wire               kill_laas;
    wire               trap_laas;

    moreau_nash_mirror_sluice u_dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .step_en        (step_en),
        .l01_kill_reset (l01_kill_reset),
        .l01_trap_clear (l01_trap_clear),
        .min_x          (min_x), .min_y (min_y), .min_z (min_z),
        .max_x          (max_x), .max_y (max_y), .max_z (max_z),
        .x_naa_x        (x_naa_x), .x_naa_y (x_naa_y), .x_naa_z (x_naa_z),
        .kraft_fx       (kraft_fx), .kraft_fy (kraft_fy), .kraft_fz (kraft_fz),
        .speil_kandidat (speil_kandidat),
        .pakke_syklus   (pakke_syklus),
        .speil_puls_ok  (speil_puls_ok),
        .w_ext_ok       (w_ext_ok),
        .port_verdict   (port_verdict),
        .gate_open      (gate_open),
        .x_ut_x         (x_ut_x), .x_ut_y (x_ut_y), .x_ut_z (x_ut_z),
        .klokke_syklus  (klokke_syklus),
        .kill_laas      (kill_laas),
        .trap_laas      (trap_laas)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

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

    function automatic [31:0] mint_ticket32(
        input [31:0] cyc,
        input signed [31:0] xx, input signed [31:0] xy, input signed [31:0] xz,
        input signed [31:0] fx, input signed [31:0] fy, input signed [31:0] fz
    );
        reg [31:0] k, ux, uy, uz, ufx, ufy, ufz, a, b, ab, ac, m, tag;
        reg [15:0] v0, h0, kv, kh, v1, h1, v2;
        begin
            k = 32'h6996_A55A ^ (cyc ^ 32'h517C_C1B7 ^
                {cyc[24:0], cyc[31:25]} ^ {cyc[12:0], cyc[31:13]} ^ {3'd0, cyc[31:3]});
            ux = xx; uy = xy; uz = xz;
            ufx = fx; ufy = fy; ufz = fz;
            a   = ux ^ {uy[20:0], uy[31:21]} ^ {uz[8:0], uz[31:9]};
            b   = ufx ^ {ufy[24:0], ufy[31:25]} ^ {ufz[14:0], ufz[31:15]} ^ cyc;
            ab  = a ^ b;
            ac  = {a[31:16] + 16'h811C, a[15:0] + 16'h9DC5};
            m   = ac ^ b ^ {ab[26:0], ab[31:27]};
            tag = {m[31:8], 8'hA5};
            v0  = tag[31:16]; h0 = tag[15:0];
            kv  = k[31:16];   kh = k[15:0];
            v1  = v0 ^ runde_f16(h0, kh);
            h1  = h0 ^ runde_f16(v1, kv);
            v2  = v1 ^ runde_f16(h1, kh);
            mint_ticket32 = {v2, h1};
        end
    endfunction

    reg  [7:0]         cap_port;
    reg                cap_open;
    reg  signed [31:0] cap_x, cap_y, cap_z;

    task automatic run_vec(
        input integer idx,
        input         do_emit,
        input         upd_state,
        input         k_rst,
        input         t_clr,
        input signed [31:0] xx, input signed [31:0] xy, input signed [31:0] xz,
        input signed [31:0] fx, input signed [31:0] fy, input signed [31:0] fz,
        input [31:0]  tkt,
        input [31:0]  pcyc,
        input         puls_ok,
        input         wext
    );
        begin
            @(negedge clk);
            l01_kill_reset = k_rst;
            l01_trap_clear = t_clr;
            x_naa_x  = xx; x_naa_y  = xy; x_naa_z  = xz;
            kraft_fx = fx; kraft_fy = fy; kraft_fz = fz;
            speil_kandidat = tkt;
            pakke_syklus   = pcyc;
            speil_puls_ok  = puls_ok;
            w_ext_ok       = wext;
            step_en        = 1'b1;
            #2;
            // Sample 1-cycle combinatorial gate outputs BEFORE posedge clk
            cap_port = port_verdict;
            cap_open = gate_open;
            cap_x    = x_ut_x;
            cap_y    = x_ut_y;
            cap_z    = x_ut_z;
            @(posedge clk);
            #1;
            step_en = 1'b0;
            if (upd_state) begin
                cx = cap_x; cy = cap_y; cz = cap_z;
            end
            if (do_emit) begin
                $display("M%02d: port=0x%02x open=%0d x=(%0d,%0d,%0d) cyc=%0d kill=%0d trap=%0d",
                         idx, cap_port, cap_open, cap_x, cap_y, cap_z,
                         klokke_syklus, kill_laas, trap_laas);
            end
        end
    endtask

    reg signed [31:0] cx, cy, cz;
    reg [31:0] t;

    initial begin
        rst_n   = 1'b0;
        step_en = 1'b0;
        l01_kill_reset = 1'b0;
        l01_trap_clear = 1'b0;
        min_x = -32'sd100; min_y = -32'sd100; min_z = -32'sd100;
        max_x =  32'sd100; max_y =  32'sd100; max_z =  32'sd100;
        x_naa_x = 0; x_naa_y = 0; x_naa_z = 0;
        kraft_fx = 0; kraft_fy = 0; kraft_fz = 0;
        speil_kandidat = 0; pakke_syklus = 0; speil_puls_ok = 0; w_ext_ok = 0;

        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        cx = 32'sd40; cy = -32'sd20; cz = 32'sd10;

        t = mint_ticket32(32'd10, cx, cy, cz, 32'sd15, 32'sd10, -32'sd5);
        run_vec(1, 1'b1, 1'b1, 1'b0, 1'b0, cx, cy, cz, 32'sd15, 32'sd10, -32'sd5, t, 32'd10, 1'b1, 1'b1);

        t = mint_ticket32(32'd11, cx, cy, cz, 0, 0, 0);
        run_vec(2, 1'b1, 1'b1, 1'b0, 1'b0, cx, cy, cz, 0, 0, 0, t, 32'd11, 1'b1, 1'b0);

        t = mint_ticket32(32'd12, cx, cy, cz, 0, 0, 0);
        run_vec(3, 1'b1, 1'b1, 1'b0, 1'b0, cx, cy, cz, 0, 0, 0, t, 32'd12, 1'b1, 1'b1);

        t = mint_ticket32(32'd13, cx, cy, cz, 32'sd45, 0, 0);
        run_vec(4, 1'b1, 1'b1, 1'b0, 1'b0, cx, cy, cz, 32'sd45, 0, 0, t, 32'd13, 1'b1, 1'b1);

        t = mint_ticket32(32'd14, cx, cy, cz, 32'sd25, 0, 0);
        run_vec(5, 1'b1, 1'b1, 1'b0, 1'b0, cx, cy, cz, 32'sd25, 0, 0, t, 32'd14, 1'b1, 1'b1);

        t = mint_ticket32(32'd15, cx, cy, cz, 0, -32'sd90, 32'sd95);
        run_vec(6, 1'b1, 1'b1, 1'b0, 1'b0, cx, cy, cz, 0, -32'sd90, 32'sd95, t, 32'd15, 1'b1, 1'b1);

        t = mint_ticket32(32'd16, cx, cy, cz, 32'sd30, -32'sd40, 32'sd50);
        run_vec(7, 1'b1, 1'b1, 1'b0, 1'b0, cx, cy, cz, 32'sd30, -32'sd40, 32'sd50, t, 32'd16, 1'b1, 1'b1);

        t = mint_ticket32(32'd17, cx, cy, cz, 32'sd20, 32'sd15, 0);
        run_vec(8, 1'b1, 1'b0, 1'b0, 1'b0, cx, cy, cz, 32'sd20, 32'sd15, 0, t, 32'd17, 1'b1, 1'b1);

        t = mint_ticket32(32'd18, cx, cy, cz, 0, 0, 0);
        run_vec(9, 1'b1, 1'b0, 1'b0, 1'b0, cx, cy, cz, 0, 0, 0, t, 32'd18, 1'b1, 1'b1);

        run_vec(10, 1'b1, 1'b0, 1'b0, 1'b1, cx, cy, cz, 0, 0, 0, 32'd0, 32'd19, 1'b1, 1'b0);

        t = mint_ticket32(32'd20, cx, cy, cz, 0, 0, 0);
        run_vec(11, 1'b1, 1'b0, 1'b0, 1'b0, cx, cy, cz, -32'sd10, 0, 0, t, 32'd20, 1'b1, 1'b1);

        run_vec(12, 1'b1, 1'b0, 1'b0, 1'b1, cx, cy, cz, 0, 0, 0, 32'd0, 32'd21, 1'b1, 1'b0);

        t = mint_ticket32(32'd22, cx, cy, cz, 0, 0, 0) ^ 32'h0001_0000;
        run_vec(13, 1'b1, 1'b0, 1'b0, 1'b0, cx, cy, cz, 0, 0, 0, t, 32'd22, 1'b1, 1'b1);

        t = mint_ticket32(32'd24, cx, cy, cz, 0, 0, 0);
        run_vec(14, 1'b1, 1'b0, 1'b0, 1'b0, cx, cy, cz, 0, 0, 0, t, 32'd99, 1'b1, 1'b1);

        t = mint_ticket32(32'd24, cx, cy, cz, 0, 0, 0);
        run_vec(15, 1'b1, 1'b0, 1'b0, 1'b0, cx, cy, cz, 0, 0, 0, t, 32'd24, 1'b1, 1'b1);

        run_vec(16, 1'b1, 1'b0, 1'b1, 1'b0, 0, 0, 0, 0, 0, 0, 32'd0, 32'd24, 1'b1, 1'b0);

        t = mint_ticket32(32'd25, 32'sh7FFF_FFFF, 0, 0, 32'sh7FFF_FFFF, 0, 0);
        run_vec(17, 1'b1, 1'b0, 1'b0, 1'b0, 32'sh7FFF_FFFF, 0, 0, 32'sh7FFF_FFFF, 0, 0, t, 32'd25, 1'b1, 1'b1);

        run_vec(0, 1'b0, 1'b0, 1'b1, 1'b0, 0, 0, 0, 0, 0, 0, 32'd0, 32'd25, 1'b1, 1'b0);
        t = mint_ticket32(32'd26, 0, 0, 0, 0, 0, 0);
        run_vec(18, 1'b1, 1'b0, 1'b0, 1'b0, 0, 0, 0, 0, 0, 0, t, 32'd26, 1'b0, 1'b1);

        $finish;
    end

endmodule

`default_nettype wire
