`timescale 1ns / 1ps

module tb_curvilinear_nabla;
    reg               clk = 1'b0;
    reg               rst_n = 1'b0;
    reg               async_kill_n = 1'b1;
    reg               step_start = 1'b0;

    reg        [31:0] s_anchor, y_cand, q_pass1, q_pass2;
    reg        [7:0]  coord_sys;
    reg               at_radial_origin, at_north_pole;
    reg signed [15:0] fc [0:7];
    reg signed [15:0] ee [0:11];
    reg signed [15:0] bf [0:5];
    reg signed [15:0] q_source;
    reg signed [15:0] ss [0:6];
    reg        [7:0]  hw [0:5];
    reg signed [31:0] lap_source, lap_open_max, lap_kill_max;
    reg               require_exact_grad, require_curl_zero, mandate_granted;
    reg        [31:0] action_id, witness_id;
    reg               l01_kill_reset, l01_trap_clear;

    wire       [127:0] f_corners_flat = {fc[7], fc[6], fc[5], fc[4], fc[3], fc[2], fc[1], fc[0]};
    wire       [191:0] e_edges_flat   = {ee[11], ee[10], ee[9], ee[8], ee[7], ee[6], ee[5], ee[4], ee[3], ee[2], ee[1], ee[0]};
    wire       [95:0]  b_faces_flat   = {bf[5], bf[4], bf[3], bf[2], bf[1], bf[0]};
    wire       [111:0] s_star_flat    = {ss[6], ss[5], ss[4], ss[3], ss[2], ss[1], ss[0]};
    wire       [47:0]  hodge_w_flat   = {hw[5], hw[4], hw[3], hw[2], hw[1], hw[0]};

    wire              step_done;
    wire       [7:0]  state_out;
    wire       [3:0]  hpis_vec;
    wire signed [31:0] lap_residual_out, div_residual_out;
    wire              singularity_fault_out, vortex_detected_out;
    wire              q_open, kill_latched_out, trap_latched_out, cooling_active_out;
    wire       [31:0] wal_head_out, wal_count_out;

    always #5 clk = ~clk;

    curvilinear_nabla_sluice dut (
        .clk(clk), .rst_n(rst_n), .async_kill_n(async_kill_n), .step_start(step_start),
        .s_anchor(s_anchor), .y_cand(y_cand), .q_pass1(q_pass1), .q_pass2(q_pass2),
        .coord_sys(coord_sys), .at_radial_origin(at_radial_origin), .at_north_pole(at_north_pole),
        .f_corners_flat(f_corners_flat), .e_edges_flat(e_edges_flat),
        .b_faces_flat(b_faces_flat), .q_source(q_source),
        .s_star_flat(s_star_flat), .hodge_w_flat(hodge_w_flat),
        .lap_source(lap_source), .lap_open_max(lap_open_max), .lap_kill_max(lap_kill_max),
        .require_exact_grad(require_exact_grad), .require_curl_zero(require_curl_zero),
        .mandate_granted(mandate_granted), .action_id(action_id), .witness_id(witness_id),
        .l01_kill_reset(l01_kill_reset), .l01_trap_clear(l01_trap_clear),
        .step_done(step_done), .state_out(state_out), .hpis_vec(hpis_vec),
        .lap_residual_out(lap_residual_out), .div_residual_out(div_residual_out),
        .singularity_fault_out(singularity_fault_out), .vortex_detected_out(vortex_detected_out),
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

    task sync_grad;
        begin
            ee[0] = fc[1]-fc[0]; ee[1] = fc[3]-fc[2]; ee[2] = fc[5]-fc[4]; ee[3] = fc[7]-fc[6];
            ee[4] = fc[2]-fc[0]; ee[5] = fc[3]-fc[1]; ee[6] = fc[6]-fc[4]; ee[7] = fc[7]-fc[5];
            ee[8] = fc[4]-fc[0]; ee[9] = fc[5]-fc[1]; ee[10]= fc[6]-fc[2]; ee[11]= fc[7]-fc[3];
        end
    endtask

    task set_cart_base(input [31:0] act, input [31:0] wit);
        reg signed [15:0] a_v [0:11];
        integer m;
        begin
            s_anchor = 32'hCAFE_12A5; q_pass1 = 32'h3141_5926; q_pass2 = 32'h3141_5926;
            y_cand   = tb_involute(32'hCAFE_12A5, 32'h3141_5926);
            coord_sys = 8'd0; at_radial_origin = 1'b0; at_north_pole = 1'b0;

            fc[0]=16'sd100; fc[1]=-16'sd250; fc[2]=16'sd320; fc[3]=16'sd40;
            fc[4]=-16'sd150; fc[5]=16'sd610; fc[6]=16'sd80;  fc[7]=-16'sd490;
            sync_grad;

            a_v[0]=16'sd21; a_v[1]=-16'sd45; a_v[2]=16'sd73; a_v[3]=-16'sd12;
            a_v[4]=16'sd64; a_v[5]=16'sd31;  a_v[6]=-16'sd52; a_v[7]=16'sd19;
            a_v[8]=-16'sd81; a_v[9]=16'sd44; a_v[10]=16'sd15; a_v[11]=-16'sd27;

            bf[0] = a_v[4]  + a_v[10] - a_v[6]  - a_v[8];
            bf[1] = a_v[5]  + a_v[11] - a_v[7]  - a_v[9];
            bf[2] = a_v[8]  + a_v[2]  - a_v[9]  - a_v[0];
            bf[3] = a_v[10] + a_v[3]  - a_v[11] - a_v[1];
            bf[4] = a_v[0]  + a_v[5]  - a_v[1]  - a_v[4];
            bf[5] = a_v[2]  + a_v[7]  - a_v[3]  - a_v[6];
            q_source = 16'sd0;

            ss[0]=16'sd500; ss[1]=16'sd400; ss[2]=16'sd600; ss[3]=16'sd550; ss[4]=16'sd450; ss[5]=16'sd300; ss[6]=16'sd700;
            for (m = 0; m < 6; m = m + 1) hw[m] = 8'd1;

            lap_source = 32'sd0; lap_open_max = 32'sd50; lap_kill_max = 32'sd2000;
            require_exact_grad = 1'b1; require_curl_zero = 1'b1; mandate_granted = 1'b1;
            action_id = act; witness_id = wit;
            async_kill_n = 1'b1; l01_kill_reset = 1'b0; l01_trap_clear = 1'b0;
        end
    endtask

    task set_sph_coulomb(input [31:0] act, input [31:0] wit);
        begin
            set_cart_base(act, wit);
            coord_sys = 8'd2;
            hw[0]=8'd2; hw[1]=8'd6; hw[2]=8'd4; hw[3]=8'd4; hw[4]=8'd4; hw[5]=8'd4;
            ss[0]=16'sd300; ss[1]=16'sd600; ss[2]=16'sd200;
            ss[3]=16'sd300; ss[4]=16'sd300; ss[5]=16'sd300; ss[6]=16'sd300;
        end
    endtask

    task set_cyl_offaxis(input [31:0] act, input [31:0] wit);
        begin
            set_cart_base(act, wit);
            coord_sys = 8'd1;
            hw[0]=8'd1; hw[1]=8'd3; hw[2]=8'd2; hw[3]=8'd2; hw[4]=8'd2; hw[5]=8'd2;
            ss[0]=16'sd300; ss[1]=16'sd600; ss[2]=16'sd200;
            ss[3]=16'sd300; ss[4]=16'sd300; ss[5]=16'sd300; ss[6]=16'sd300;
        end
    endtask

    task set_sph_northpole(input [31:0] act, input [31:0] wit);
        integer m;
        begin
            set_cart_base(act, wit);
            coord_sys = 8'd2; at_radial_origin = 1'b1; at_north_pole = 1'b1;
            fc[0]=16'sd600; fc[2]=16'sd600; fc[4]=16'sd600; fc[6]=16'sd600;
            fc[1]=16'sd300; fc[5]=16'sd300; fc[3]=16'sd280; fc[7]=16'sd260;
            sync_grad;
            for (m = 0; m < 6; m = m + 1) bf[m] = 16'sd0;
            bf[1] = 16'sd600; q_source = 16'sd600;
            hw[0]=8'd0; hw[1]=8'd2; hw[2]=8'd0; hw[3]=8'd1; hw[4]=8'd1; hw[5]=8'd1;
            ss[0]=16'sd600; ss[1]=16'sd0; ss[2]=16'sd300; ss[3]=16'sd0; ss[4]=16'sd600; ss[5]=16'sd600; ss[6]=16'sd600;
            lap_source = -32'sd600;
        end
    endtask

    task run_vec(input [23:0] label);
        begin
            @(negedge clk); step_start = 1'b1;
            @(negedge clk); step_start = 1'b0;
            while (!step_done) @(posedge clk);
            #1;
            $display("%s: c=%0d s=0x%02x hpis=0x%x lap=%0d div=%0d sing=%0d vort=%0d open=%0d kill=%0d trap=%0d cool=%0d wal=0x%08x cnt=%0d",
                     label, coord_sys, state_out, hpis_vec, lap_residual_out, div_residual_out,
                     singularity_fault_out, vortex_detected_out,
                     q_open, kill_latched_out, trap_latched_out, cooling_active_out,
                     wal_head_out, wal_count_out);
        end
    endtask

    integer m;
    initial begin
        set_cart_base(32'd0, 32'd0);
        #20; rst_n = 1'b1; #20;

        set_cart_base(32'h601, 32'hF001);
        run_vec("V01");

        set_cyl_offaxis(32'h602, 32'hF002);
        run_vec("V02");

        set_cart_base(32'h603, 32'hF003);
        coord_sys = 8'd1; at_radial_origin = 1'b1;
        fc[2] = fc[0]; fc[6] = fc[4]; sync_grad;
        for (m = 0; m < 6; m = m + 1) bf[m] = 16'sd0;
        bf[1] = 16'sd400; q_source = 16'sd400;
        hw[0] = 8'd0; hw[1] = 8'd2;
        ss[0]=16'sd500; ss[1]=16'sd9999; ss[2]=16'sd300; ss[3]=16'sd500; ss[4]=16'sd500; ss[5]=16'sd500; ss[6]=16'sd500;
        lap_source = -32'sd400;
        run_vec("V03");

        set_sph_coulomb(32'h604, 32'hF004);
        run_vec("V04");

        set_sph_northpole(32'h605, 32'hF005);
        run_vec("V05");

        set_sph_coulomb(32'h606, 32'hF006);
        ss[1] = 16'sd720;
        run_vec("V06");

        set_sph_coulomb(32'h607, 32'hF007); run_vec("V07");
        set_sph_coulomb(32'h608, 32'hF008); run_vec("V08");

        set_cyl_offaxis(32'h609, 32'hF009);
        ee[4] = ee[4] + 16'sd19;
        run_vec("V09");

        set_cyl_offaxis(32'h60A, 32'hF00A);
        l01_trap_clear = 1'b1; mandate_granted = 1'b0;
        run_vec("V10");

        set_sph_northpole(32'h60B, 32'hF00B);
        ee[8] = 16'sd15;
        run_vec("V11");

        set_sph_coulomb(32'h60C, 32'hF00C); l01_kill_reset = 1'b1; run_vec("V12");
        set_sph_coulomb(32'h60D, 32'hF00D); run_vec("V13");
        set_sph_coulomb(32'h60E, 32'hF00E); l01_kill_reset = 1'b1; run_vec("V14");

        set_sph_coulomb(32'h60F, 32'hF00F);
        bf[1] = bf[1] + 16'sd9; y_cand = y_cand ^ 32'd1;
        run_vec("V15");

        set_sph_coulomb(32'h610, 32'hF010); run_vec("V16");
        set_sph_coulomb(32'h611, 32'hF011); run_vec("V17");
        set_sph_coulomb(32'h612, 32'hF012); l01_kill_reset = 1'b1; run_vec("V18");

        set_sph_coulomb(32'h613, 32'hF013); run_vec("V19");

        #2; async_kill_n = 1'b0; #1;
        $display("V19_ASYNC: hpis=0x%x open=%0d kill=%0d cool=%0d",
                 hpis_vec, q_open, kill_latched_out, cooling_active_out);
        #1; async_kill_n = 1'b1;

        set_sph_coulomb(32'h614, 32'hF014); run_vec("V20");

        #20; $finish;
    end
endmodule
