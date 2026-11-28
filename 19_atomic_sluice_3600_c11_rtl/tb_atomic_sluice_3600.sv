`timescale 1ns / 1ps

module tb_atomic_sluice_3600;
    reg               clk = 1'b0;
    reg               rst_n = 1'b0;
    reg               async_kill_n = 1'b1;
    reg               step_start = 1'b0;

    reg        [31:0] s_anchor;
    reg        [31:0] y_cand;
    reg        [31:0] q_pass1;
    reg        [31:0] q_pass2;

    reg signed [7:0]  n_init, l_init, ml_init, two_ms_init;
    reg signed [7:0]  n_final, l_final, ml_final, two_ms_final;
    reg               occ_valid;
    reg signed [7:0]  occ_n, occ_l, occ_ml, occ_two_ms;
    reg signed [15:0] de_rydberg_claimed;

    reg signed [15:0] error_count, rho_min_pm, load_pm;
    reg        [31:0] witness_age_cycles;
    reg               symmetry_peer_equal, mandate_granted;
    reg        [31:0] action_id, witness_id;
    reg signed [15:0] loop_residual_pi;

    reg signed [15:0] u_nom, u_lo, u_hi, g_t, g_prev, beta, b_t, tau_hold, tau_kill;
    reg               l01_kill_reset, l01_trap_clear, inject_rail_fault;

    wire              step_done;
    wire       [7:0]  state_out;
    wire       [3:0]  hpis_vec;
    wire signed [15:0] u_out;
    wire signed [15:0] de_photon;
    wire              q_open, kill_latched_out, trap_latched_out, cooling_active_out;
    wire       [31:0] wal_head_out, wal_count_out;

    always #5 clk = ~clk;

    atomic_sluice_3600 dut (
        .clk(clk), .rst_n(rst_n), .async_kill_n(async_kill_n), .step_start(step_start),
        .s_anchor(s_anchor), .y_cand(y_cand), .q_pass1(q_pass1), .q_pass2(q_pass2),
        .n_init(n_init), .l_init(l_init), .ml_init(ml_init), .two_ms_init(two_ms_init),
        .n_final(n_final), .l_final(l_final), .ml_final(ml_final), .two_ms_final(two_ms_final),
        .occ_valid(occ_valid), .occ_n(occ_n), .occ_l(occ_l), .occ_ml(occ_ml), .occ_two_ms(occ_two_ms),
        .de_rydberg_claimed(de_rydberg_claimed),
        .error_count(error_count), .rho_min_pm(rho_min_pm), .load_pm(load_pm),
        .witness_age_cycles(witness_age_cycles),
        .symmetry_peer_equal(symmetry_peer_equal), .mandate_granted(mandate_granted),
        .action_id(action_id), .witness_id(witness_id), .loop_residual_pi(loop_residual_pi),
        .u_nom(u_nom), .u_lo(u_lo), .u_hi(u_hi), .g_t(g_t), .g_prev(g_prev),
        .beta(beta), .b_t(b_t), .tau_hold(tau_hold), .tau_kill(tau_kill),
        .l01_kill_reset(l01_kill_reset), .l01_trap_clear(l01_trap_clear),
        .inject_rail_fault(inject_rail_fault),
        .step_done(step_done), .state_out(state_out), .hpis_vec(hpis_vec),
        .u_out(u_out), .de_photon(de_photon), .q_open(q_open),
        .kill_latched_out(kill_latched_out), .trap_latched_out(trap_latched_out),
        .cooling_active_out(cooling_active_out),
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
            l = l ^ tb_feistel(r, kr);
            r = r ^ tb_feistel(l, kl);
            l = l ^ tb_feistel(r, kr);
            tb_involute = {l, r};
        end
    endfunction

    task set_lyman_alpha(input [31:0] act, input [31:0] wit, input signed [15:0] un);
        begin
            s_anchor            = 32'hCAFE_12A5;
            q_pass1             = 32'h3141_5926;
            q_pass2             = 32'h3141_5926;
            y_cand              = tb_involute(32'hCAFE_12A5, 32'h3141_5926);
            n_init              = 8'sd2; l_init = 8'sd1; ml_init = 8'sd0; two_ms_init = 8'sd1;
            n_final             = 8'sd1; l_final = 8'sd0; ml_final = 8'sd0; two_ms_final = 8'sd1;
            occ_valid           = 1'b1;
            occ_n               = 8'sd1; occ_l = 8'sd0; occ_ml = 8'sd0; occ_two_ms = -8'sd1;
            de_rydberg_claimed  = 16'sd2700;
            error_count         = 16'sd100;
            rho_min_pm          = 16'sd300;
            load_pm             = 16'sd300;
            witness_age_cycles  = 32'd10;
            symmetry_peer_equal = 1'b1;
            mandate_granted     = 1'b1;
            action_id           = act;
            witness_id          = wit;
            loop_residual_pi    = 16'sd0;
            u_nom               = un;
            u_lo                = -16'sd4096;
            u_hi                = 16'sd4096;
            g_t                 = -16'sd2048;
            g_prev              = -16'sd2304;
            beta                = 16'sd4096;
            b_t                 = 16'sd1024;
            tau_hold            = 16'sd4096;
            tau_kill            = 16'sd2048;
            async_kill_n        = 1'b1;
            l01_kill_reset      = 1'b0;
            l01_trap_clear      = 1'b0;
            inject_rail_fault   = 1'b0;
        end
    endtask

    task run_vec(input [23:0] label);
        begin
            @(negedge clk);
            step_start = 1'b1;
            @(negedge clk);
            step_start = 1'b0;
            while (!step_done) @(posedge clk);
            #1;
            $display("%s: s=0x%02x hpis=0x%x u=%0d de=%0d open=%0d kill=%0d trap=%0d cool=%0d wal=0x%08x cnt=%0d",
                     label, state_out, hpis_vec, u_out, de_photon,
                     q_open, kill_latched_out, trap_latched_out, cooling_active_out,
                     wal_head_out, wal_count_out);
        end
    endtask

    initial begin
        set_lyman_alpha(32'd0, 32'd0, 16'sd0);
        #20;
        rst_n = 1'b1;
        #20;

        set_lyman_alpha(32'h401, 32'hD001, 16'sd800);
        run_vec("A01");

        set_lyman_alpha(32'h402, 32'hD002, 16'sd3000);
        n_init = 8'sd3; l_init = 8'sd2; ml_init = 8'sd1;
        n_final = 8'sd2; l_final = 8'sd1; ml_final = 8'sd0;
        occ_valid = 1'b0; de_rydberg_claimed = 16'sd500;
        run_vec("A02");

        set_lyman_alpha(32'h403, 32'hD003, 16'sd800);
        n_final = 8'sd2; l_final = 8'sd1; ml_final = 8'sd0;
        occ_valid = 1'b0; de_rydberg_claimed = 16'sd0;
        run_vec("A03");

        set_lyman_alpha(32'h404, 32'hD004, 16'sd800);
        run_vec("A04");

        set_lyman_alpha(32'h405, 32'hD005, 16'sd800);
        run_vec("A05");

        set_lyman_alpha(32'h406, 32'hD006, 16'sd0);
        n_init = 8'sd4; l_init = 8'sd1; ml_init = 8'sd0;
        n_final = 8'sd2; l_final = 8'sd0; ml_final = 8'sd0;
        occ_valid = 1'b0; de_rydberg_claimed = 16'sd675;
        beta = 16'sd8192; b_t = -16'sd1;
        run_vec("A06");

        set_lyman_alpha(32'h407, 32'hD007, 16'sd500);
        l_init = 8'sd0;
        run_vec("A07");

        set_lyman_alpha(32'h408, 32'hD008, 16'sd500);
        run_vec("A08");

        set_lyman_alpha(32'h409, 32'hD009, 16'sd500);
        run_vec("A09");

        set_lyman_alpha(32'h40A, 32'hD00A, 16'sd500);
        y_cand = y_cand ^ 32'd1;
        symmetry_peer_equal = 1'b0;
        run_vec("A10");

        set_lyman_alpha(32'h40B, 32'hD00B, 16'sd500);
        l01_kill_reset = 1'b1;
        run_vec("A11");

        set_lyman_alpha(32'h40C, 32'hD00C, 16'sd500);
        run_vec("A12");

        set_lyman_alpha(32'h40D, 32'hD00D, 16'sd500);
        l01_kill_reset = 1'b1;
        run_vec("A13");

        set_lyman_alpha(32'h40E, 32'hD00E, 16'sd500);
        y_cand = y_cand ^ 32'd1;
        run_vec("A14");

        set_lyman_alpha(32'h40F, 32'hD00F, 16'sd500);
        l01_trap_clear = 1'b1;
        loop_residual_pi = 16'sd7;
        run_vec("A15");

        set_lyman_alpha(32'h410, 32'hD010, 16'sd500);
        occ_two_ms = 8'sd1;
        run_vec("A16");

        set_lyman_alpha(32'h411, 32'hD011, 16'sd500);
        run_vec("A17");

        set_lyman_alpha(32'h412, 32'hD012, 16'sd500);
        run_vec("A18");

        set_lyman_alpha(32'h413, 32'hD013, 16'sd500);
        l01_kill_reset = 1'b1;
        run_vec("A19");

        set_lyman_alpha(32'h414, 32'hD014, 16'sd600);
        n_init = 8'sd4; l_init = 8'sd3; ml_init = 8'sd2;
        n_final = 8'sd3; l_final = 8'sd2; ml_final = 8'sd1;
        occ_valid = 1'b0; de_rydberg_claimed = 16'sd175;
        run_vec("A20");

        /* Sub-cycle asynchronous crowbar pulse strictly BETWEEN posedge clk edges! */
        #2;
        async_kill_n = 1'b0;
        #1;
        $display("A20_ASYNC: hpis=0x%x u=%0d de=%0d open=%0d kill=%0d cool=%0d",
                 hpis_vec, u_out, de_photon, q_open, kill_latched_out, cooling_active_out);
        #1;
        async_kill_n = 1'b1;

        set_lyman_alpha(32'h415, 32'hD015, 16'sd600);
        error_count = -16'sd5;
        run_vec("A21");

        #20;
        $finish;
    end
endmodule
