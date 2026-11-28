`timescale 1ns / 1ps

module tb_arithmetic_codex;
    reg               clk = 1'b0;
    reg               rst_n = 1'b0;
    reg               async_kill_n = 1'b1;
    reg               step_start = 1'b0;

    reg        [31:0] s_anchor, y_cand, q_pass1, q_pass2;
    reg signed [7:0]  dn [0:6];
    reg signed [7:0]  dd [0:6];
    reg signed [7:0]  dr [0:6];
    reg signed [15:0] p_l, q_l, p_r, q_r, a_l, b_l, a_r, b_r;
    reg        [15:0] hensel_odd_d, hensel_rhs, hensel_x_claimed;
    reg        [15:0] zeck_bits, zeck_expected_val, btern_rails;
    reg               mandate_granted, l01_kill_reset, l01_trap_clear;
    reg        [31:0] action_id, witness_id;

    wire       [55:0] dim_num_flat = {dn[6], dn[5], dn[4], dn[3], dn[2], dn[1], dn[0]};
    wire       [55:0] dim_den_flat = {dd[6], dd[5], dd[4], dd[3], dd[2], dd[1], dd[0]};
    wire       [55:0] dim_req_flat = {dr[6], dr[5], dr[4], dr[3], dr[2], dr[1], dr[0]};

    wire              step_done;
    wire       [7:0]  state_out;
    wire       [3:0]  hpis_vec;
    wire signed [15:0] u_btern_out;
    wire       [15:0] hensel_inv_out, zeck_decoded_out;
    wire              si_ok_out, zeck_ok_out;
    wire              q_open, kill_latched_out, trap_latched_out, cooling_active_out;
    wire       [31:0] wal_head_out, wal_count_out;

    always #5 clk = ~clk;

    arithmetic_codex_sluice dut (
        .clk(clk), .rst_n(rst_n), .async_kill_n(async_kill_n), .step_start(step_start),
        .s_anchor(s_anchor), .y_cand(y_cand), .q_pass1(q_pass1), .q_pass2(q_pass2),
        .dim_num_flat(dim_num_flat), .dim_den_flat(dim_den_flat), .dim_req_flat(dim_req_flat),
        .p_l(p_l), .q_l(q_l), .p_r(p_r), .q_r(q_r), .a_l(a_l), .b_l(b_l), .a_r(a_r), .b_r(b_r),
        .hensel_odd_d(hensel_odd_d), .hensel_rhs(hensel_rhs), .hensel_x_claimed(hensel_x_claimed),
        .zeck_bits(zeck_bits), .zeck_expected_val(zeck_expected_val), .btern_rails(btern_rails),
        .mandate_granted(mandate_granted), .action_id(action_id), .witness_id(witness_id),
        .l01_kill_reset(l01_kill_reset), .l01_trap_clear(l01_trap_clear),
        .step_done(step_done), .state_out(state_out), .hpis_vec(hpis_vec),
        .u_btern_out(u_btern_out), .hensel_inv_out(hensel_inv_out), .zeck_decoded_out(zeck_decoded_out),
        .si_ok_out(si_ok_out), .zeck_ok_out(zeck_ok_out),
        .q_open(q_open), .kill_latched_out(kill_latched_out),
        .trap_latched_out(trap_latched_out), .cooling_active_out(cooling_active_out),
        .wal_head_out(wal_head_out), .wal_count_out(wal_count_out)
    );

    function automatic [3:0] tb_sbox4(input [3:0] nib);
        case (nib)
            4'h0: tb_sbox4 = 4'hC; 4'h1: tb_sbox4 = 4'h5; 4'h2: tb_sbox4 = 4'h6; 4'h3: tb_sbox4 = 4'hB;
            4'h4: tb_sbox4 = 4'h9; 4'h5: tb_sbox4 = 4'h0; 4'h6: tb_sbox4 = 4'hA; 4'h7: tb_sbox4 = 4'hD;
            4'h8: tb_sbox4 = 4'h3; 4'h9: tb_sbox4 = 4'hE; 4'hA: tb_sbox4 = 4'hF; 4'hB: tb_sbox4 = 4'h8;
            4'hC: tb_sbox4 = 4'h4; 4'hD: tb_sbox4 = 4'h7; 4'hE: tb_sbox4 = 4'h1; 4'hF: tb_sbox4 = 4'h2;
        endcase
    endfunction

    function automatic [15:0] tb_sbox16(input [15:0] v);
        tb_sbox16 = {tb_sbox4(v[15:12]), tb_sbox4(v[11:8]), tb_sbox4(v[7:4]), tb_sbox4(v[3:0])};
    endfunction

    function automatic [15:0] tb_feistel(input [15:0] h, input [15:0] k);
        reg [15:0] s;
        begin
            s = tb_sbox16(h ^ k);
            tb_feistel = {s[12:0], s[15:13]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] tb_involute(input [31:0] st, input [31:0] qk);
        reg [15:0] l, r, kl, kr;
        begin
            l = st[31:16]; r = st[15:0]; kl = qk[31:16]; kr = qk[15:0];
            l = l ^ tb_feistel(r, kr); r = r ^ tb_feistel(l, kl); l = l ^ tb_feistel(r, kr);
            tb_involute = {l, r};
        end
    endfunction

    task set_martin_base(input [31:0] act, input [31:0] wit);
        begin
            s_anchor = 32'hCAFE_12A5; q_pass1 = 32'h3141_5926; q_pass2 = 32'h3141_5926;
            y_cand   = tb_involute(32'hCAFE_12A5, 32'h3141_5926);

            dn[0]=8'sd0; dn[1]=-8'sd2; dn[2]=8'sd0; dn[3]=8'sd1; dn[4]=8'sd0; dn[5]=8'sd0; dn[6]=8'sd0;
            dd[0]=8'sd0; dd[1]=-8'sd2; dd[2]=8'sd0; dd[3]=8'sd1; dd[4]=8'sd0; dd[5]=8'sd0; dd[6]=8'sd0;
            dr[0]=8'sd0; dr[1]=8'sd0;  dr[2]=8'sd0; dr[3]=8'sd0; dr[4]=8'sd0; dr[5]=8'sd0; dr[6]=8'sd0;

            p_l = 16'sd27; q_l = 16'sd64;
            p_r = 16'sd9;  q_r = 16'sd16;
            a_l = 16'sd0;  b_l = 16'sd1;
            a_r = 16'sd9;  b_r = 16'sd16;

            hensel_odd_d      = 16'd3;
            hensel_rhs        = 16'd21;
            hensel_x_claimed  = 16'd7;
            zeck_bits         = 16'h0214;
            zeck_expected_val = 16'd100;
            btern_rails       = 16'h0121;

            mandate_granted = 1'b1;
            action_id       = act;
            witness_id      = wit;
            async_kill_n    = 1'b1;
            l01_kill_reset  = 1'b0;
            l01_trap_clear  = 1'b0;
        end
    endtask

    task run_vec(input [23:0] label);
        begin
            @(negedge clk); step_start = 1'b1;
            @(negedge clk); step_start = 1'b0;
            while (!step_done) @(posedge clk);
            #1;
            $display("%s: s=0x%02x hpis=0x%x u=%0d hinv=0x%04x zeck=%0d si=%0d zok=%0d open=%0d kill=%0d trap=%0d cool=%0d wal=0x%08x cnt=%0d",
                     label, state_out, hpis_vec, u_btern_out, hensel_inv_out, zeck_decoded_out,
                     si_ok_out, zeck_ok_out, q_open, kill_latched_out,
                     trap_latched_out, cooling_active_out, wal_head_out, wal_count_out);
        end
    endtask

    integer i;
    initial begin
        set_martin_base(32'd0, 32'd0);
        #20; rst_n = 1'b1; #20;

        set_martin_base(32'h701, 32'hA001);
        run_vec("R01");

        set_martin_base(32'h702, 32'hA002);
        dn[0]=8'sd1; dn[1]=8'sd2; dn[2]=-8'sd3; dn[3]=-8'sd1; dn[4]=8'sd0; dn[5]=8'sd0; dn[6]=8'sd0;
        for (i = 0; i < 7; i = i + 1) dd[i] = 8'sd0;
        dr[0]=8'sd1; dr[1]=8'sd2; dr[2]=-8'sd3; dr[3]=-8'sd1; dr[4]=8'sd0; dr[5]=8'sd0; dr[6]=8'sd0;
        hensel_odd_d     = 16'hFFFF;
        hensel_rhs       = 16'd777;
        hensel_x_claimed = 16'd0 - 16'd777;
        btern_rails      = ((16'h0121 & 16'h5555) << 1) | ((16'h0121 & 16'hAAAA) >> 1);
        run_vec("R02");

        set_martin_base(32'h703, 32'hA003);
        a_r = 16'sd1; b_r = 16'sd2;
        run_vec("R03");

        set_martin_base(32'h704, 32'hA004); run_vec("R04");
        set_martin_base(32'h705, 32'hA005); run_vec("R05");

        set_martin_base(32'h706, 32'hA006);
        zeck_bits = 16'h0006; zeck_expected_val = 16'd5;
        run_vec("R06");

        set_martin_base(32'h707, 32'hA007);
        l01_trap_clear = 1'b1; mandate_granted = 1'b0;
        run_vec("R07");

        set_martin_base(32'h708, 32'hA008);
        a_l = 16'sd9; b_l = 16'sd16; a_r = 16'sd1; b_r = 16'sd1;
        run_vec("R08");

        set_martin_base(32'h709, 32'hA009); l01_kill_reset = 1'b1; run_vec("R09");
        set_martin_base(32'h70A, 32'hA00A); run_vec("R10");
        set_martin_base(32'h70B, 32'hA00B); l01_kill_reset = 1'b1; run_vec("R11");

        set_martin_base(32'h70C, 32'hA00C);
        dn[2] = -8'sd2; dd[2] = 8'sd0; dr[2] = -8'sd3;
        zeck_bits = 16'h0006;
        run_vec("R12");

        set_martin_base(32'h70D, 32'hA00D); run_vec("R13");
        set_martin_base(32'h70E, 32'hA00E); run_vec("R14");
        set_martin_base(32'h70F, 32'hA00F); l01_kill_reset = 1'b1; run_vec("R15");

        set_martin_base(32'h710, 32'hA010);
        hensel_x_claimed = 16'd8;
        run_vec("R16");

        set_martin_base(32'h711, 32'hA011);
        l01_trap_clear   = 1'b1;
        hensel_odd_d     = 16'd25;
        hensel_rhs       = 16'd250;
        hensel_x_claimed = 16'd10;
        btern_rails      = 16'h4000;
        run_vec("R17");

        set_martin_base(32'h712, 32'hA012);
        btern_rails = 16'h0003;
        run_vec("R18");

        set_martin_base(32'h713, 32'hA013); run_vec("R19");
        set_martin_base(32'h714, 32'hA014); run_vec("R20");
        set_martin_base(32'h715, 32'hA015); l01_kill_reset = 1'b1; run_vec("R21");

        set_martin_base(32'h716, 32'hA016);
        hensel_odd_d     = 16'd7;
        hensel_rhs       = 16'd700;
        hensel_x_claimed = 16'd100;
        btern_rails      = 16'h5555;
        run_vec("R22");

        #2; async_kill_n = 1'b0; #1;
        $display("R22_ASYNC: hpis=0x%x u=%0d open=%0d kill=%0d cool=%0d",
                 hpis_vec, u_btern_out, q_open, kill_latched_out, cooling_active_out);
        #1; async_kill_n = 1'b1;

        set_martin_base(32'h717, 32'hA017);
        hensel_odd_d = 16'd6;
        run_vec("R23");

        #20; $finish;
    end
endmodule
