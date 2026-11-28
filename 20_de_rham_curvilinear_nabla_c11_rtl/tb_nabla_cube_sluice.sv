`timescale 1ns / 1ps

module tb_nabla_cube_sluice;
    reg               clk = 1'b0;
    reg               rst_n = 1'b0;
    reg               async_kill_n = 1'b1;
    reg               step_en = 1'b0;

    reg        [31:0] s_anchor, y_cand, q_pass1, q_pass2;
    reg signed [15:0] fc [0:7];
    reg signed [15:0] ee [0:11];
    reg signed [15:0] bf [0:5];
    reg signed [15:0] q_source;
    reg signed [15:0] ss [0:6];
    reg signed [31:0] lap_open_max, lap_kill_max;
    reg               require_exact_grad, require_curl_zero, mandate_granted;
    reg        [31:0] action_id, witness_id;
    reg               l01_kill_reset, l01_trap_clear;

    wire       [127:0] f_corners_flat = {fc[7], fc[6], fc[5], fc[4], fc[3], fc[2], fc[1], fc[0]};
    wire       [191:0] e_edges_flat   = {ee[11], ee[10], ee[9], ee[8], ee[7], ee[6], ee[5], ee[4], ee[3], ee[2], ee[1], ee[0]};
    wire       [95:0]  b_faces_flat   = {bf[5], bf[4], bf[3], bf[2], bf[1], bf[0]};
    wire       [111:0] s_star_flat    = {ss[6], ss[5], ss[4], ss[3], ss[2], ss[1], ss[0]};

    wire       [7:0]  state_out;
    wire       [3:0]  hpis_vec;
    wire signed [31:0] laplacian_out, div_residual_out, curl_l1_out, grad_l1_out;
    wire              q_open, kill_latched_out, trap_latched_out, cooling_active_out;
    wire       [31:0] wal_head_out, wal_count_out;

    always #5 clk = ~clk;

    nabla_cube_sluice dut (
        .clk(clk), .rst_n(rst_n), .async_kill_n(async_kill_n), .step_en(step_en),
        .s_anchor(s_anchor), .y_cand(y_cand), .q_pass1(q_pass1), .q_pass2(q_pass2),
        .f_corners_flat(f_corners_flat), .e_edges_flat(e_edges_flat),
        .b_faces_flat(b_faces_flat), .q_source(q_source), .s_star_flat(s_star_flat),
        .lap_open_max(lap_open_max), .lap_kill_max(lap_kill_max),
        .require_exact_grad(require_exact_grad), .require_curl_zero(require_curl_zero),
        .mandate_granted(mandate_granted), .action_id(action_id), .witness_id(witness_id),
        .l01_kill_reset(l01_kill_reset), .l01_trap_clear(l01_trap_clear),
        .state_out(state_out), .hpis_vec(hpis_vec),
        .laplacian_out(laplacian_out), .div_residual_out(div_residual_out),
        .curl_l1_out(curl_l1_out), .grad_l1_out(grad_l1_out),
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

    task set_harmonic_cube(input [31:0] act, input [31:0] wit);
        reg signed [15:0] a_v [0:11];
        begin
            s_anchor = 32'hCAFE_12A5;
            q_pass1  = 32'h3141_5926;
            q_pass2  = 32'h3141_5926;
            y_cand   = tb_involute(32'hCAFE_12A5, 32'h3141_5926);

            fc[0] = 16'sd120; fc[1] = -16'sd340; fc[2] = 16'sd510; fc[3] = 16'sd90;
            fc[4] = -16'sd200; fc[5] = 16'sd770; fc[6] = 16'sd45;  fc[7] = -16'sd610;

            ee[0] = fc[1]-fc[0]; ee[1] = fc[3]-fc[2]; ee[2] = fc[5]-fc[4]; ee[3] = fc[7]-fc[6];
            ee[4] = fc[2]-fc[0]; ee[5] = fc[3]-fc[1]; ee[6] = fc[6]-fc[4]; ee[7] = fc[7]-fc[5];
            ee[8] = fc[4]-fc[0]; ee[9] = fc[5]-fc[1]; ee[10]= fc[6]-fc[2]; ee[11]= fc[7]-fc[3];

            a_v[0]=16'sd33; a_v[1]=-16'sd71; a_v[2]=16'sd105; a_v[3]=-16'sd19;
            a_v[4]=16'sd88; a_v[5]=16'sd42;  a_v[6]=-16'sd63; a_v[7]=16'sd17;
            a_v[8]=-16'sd94; a_v[9]=16'sd51; a_v[10]=16'sd12; a_v[11]=-16'sd38;

            bf[0] = a_v[4]  + a_v[10] - a_v[6]  - a_v[8];
            bf[1] = a_v[5]  + a_v[11] - a_v[7]  - a_v[9];
            bf[2] = a_v[8]  + a_v[2]  - a_v[9]  - a_v[0];
            bf[3] = a_v[10] + a_v[3]  - a_v[11] - a_v[1];
            bf[4] = a_v[0]  + a_v[5]  - a_v[1]  - a_v[4];
            bf[5] = a_v[2]  + a_v[7]  - a_v[3]  - a_v[6];
            q_source = 16'sd0;

            ss[0] = 16'sd500; ss[1] = 16'sd400; ss[2] = 16'sd600;
            ss[3] = 16'sd550; ss[4] = 16'sd450; ss[5] = 16'sd300; ss[6] = 16'sd700;

            lap_open_max       = 32'sd50;
            lap_kill_max       = 32'sd2000;
            require_exact_grad = 1'b1;
            require_curl_zero  = 1'b1;
            mandate_granted    = 1'b1;
            action_id          = act;
            witness_id         = wit;
            async_kill_n       = 1'b1;
            l01_kill_reset     = 1'b0;
            l01_trap_clear     = 1'b0;
        end
    endtask

    task run_vec(input [23:0] label);
        begin
            @(negedge clk);
            step_en = 1'b1;
            @(posedge clk);
            #1;
            step_en = 1'b0;
            $display("%s: s=0x%02x hpis=0x%x lap=%0d div=%0d curl=%0d grad=%0d open=%0d kill=%0d trap=%0d cool=%0d wal=0x%08x cnt=%0d",
                     label, state_out, hpis_vec, laplacian_out, div_residual_out,
                     curl_l1_out, grad_l1_out, q_open, kill_latched_out,
                     trap_latched_out, cooling_active_out, wal_head_out, wal_count_out);
        end
    endtask

    integer si;
    initial begin
        set_harmonic_cube(32'd0, 32'd0);
        #20;
        rst_n = 1'b1;
        #20;

        set_harmonic_cube(32'h501, 32'hE001);
        run_vec("N01");

        set_harmonic_cube(32'h502, 32'hE002);
        ss[0]=16'sd0; ss[1]=16'sd100; ss[2]=16'sd100; ss[3]=-16'sd100; ss[4]=-16'sd100; ss[5]=16'sd0; ss[6]=16'sd0;
        bf[0]=16'sd0; bf[1]=16'sd100; bf[2]=16'sd0; bf[3]=16'sd100; bf[4]=16'sd0; bf[5]=16'sd100;
        q_source = 16'sd300;
        run_vec("N02");

        set_harmonic_cube(32'h503, 32'hE003);
        ss[0] = 16'sd470;
        run_vec("N03");

        set_harmonic_cube(32'h504, 32'hE004);
        run_vec("N04");

        set_harmonic_cube(32'h505, 32'hE005);
        run_vec("N05");

        set_harmonic_cube(32'h506, 32'hE006);
        ee[0] = ee[0] + 16'sd25;
        run_vec("N06");

        set_harmonic_cube(32'h507, 32'hE007);
        l01_trap_clear  = 1'b1;
        mandate_granted = 1'b0;
        run_vec("N07");

        set_harmonic_cube(32'h508, 32'hE008);
        ss[0] = 16'sd5000;
        for (si = 1; si < 7; si = si + 1) ss[si] = -16'sd5000;
        run_vec("N08");

        set_harmonic_cube(32'h509, 32'hE009);
        l01_kill_reset = 1'b1;
        run_vec("N09");

        set_harmonic_cube(32'h50A, 32'hE00A);
        run_vec("N10");

        set_harmonic_cube(32'h50B, 32'hE00B);
        l01_kill_reset = 1'b1;
        run_vec("N11");

        set_harmonic_cube(32'h50C, 32'hE00C);
        bf[1]  = bf[1] + 16'sd5;
        y_cand = y_cand ^ 32'd1;
        run_vec("N12");

        set_harmonic_cube(32'h50D, 32'hE00D);
        run_vec("N13");

        set_harmonic_cube(32'h50E, 32'hE00E);
        run_vec("N14");

        set_harmonic_cube(32'h50F, 32'hE00F);
        l01_kill_reset = 1'b1;
        run_vec("N15");

        set_harmonic_cube(32'h510, 32'hE010);
        run_vec("N16");

        /* Sub-cycle asynchronous crowbar strictly BETWEEN clock edges */
        #2;
        async_kill_n = 1'b0;
        #1;
        $display("N16_ASYNC: hpis=0x%x open=%0d kill=%0d cool=%0d",
                 hpis_vec, q_open, kill_latched_out, cooling_active_out);
        #1;
        async_kill_n = 1'b1;

        set_harmonic_cube(32'h511, 32'hE011);
        run_vec("N17");

        #20;
        $finish;
    end
endmodule
