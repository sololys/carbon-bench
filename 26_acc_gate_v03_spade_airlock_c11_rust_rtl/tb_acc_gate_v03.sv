/* ============================================================================
 * carbon-bench // Cell 26 — tb_acc_gate_v03.sv
 * 24-Vector Lockstep Testbench for RTL & Post-Synthesis Gate-Level Netlist
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_acc_gate_v03;
    reg         clk = 1'b0;
    always #20 clk = ~clk;

    reg         rst_n = 1'b0;
    reg         logic_rst_n = 1'b1;
    reg         eval_start = 1'b0;
    reg         id_chain_valid, ext_wit_prefix, commit_req, l01_reset_stb;
    reg  [7:0]  breach_action, mrn_shift;
    reg  [15:0] cand_tag, subj_tag, wit_tag, na, dt, dt_min, dt_max;
    reg  signed [31:0] val, limit;
    reg  [31:0] n, n0, l01_token;
    reg  [15:0] drift_num, drift_den, gain_num, gain_den, noise_num, noise_den, tau_num, tau_den;
    reg  signed [15:0] decl_c, decl_a, decl_e, meas_c, meas_a, meas_e, tol_k;

    wire        busy, eval_done, commit_out, kill_latched_out, trap_latched_out;
    wire [7:0]  gate_out, q_n_out, reason_out;
    wire [15:0] commit_count_out, profile_l1_out;
    wire signed [31:0] s_bar_out;
    wire [31:0] last_n_out, wal_tag_out;
    wire [63:0] parity_word_out;

    acc_gate_v03_sluice dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .logic_rst_n     (logic_rst_n),
        .eval_start      (eval_start),
        .ext_kill_in     (1'b0),
        .id_chain_valid  (id_chain_valid),
        .ext_wit_prefix  (ext_wit_prefix),
        .commit_req      (commit_req),
        .breach_action   (breach_action),
        .cand_tag        (cand_tag),
        .subj_tag        (subj_tag),
        .wit_tag         (wit_tag),
        .val             (val),
        .n               (n),
        .n0              (n0),
        .na              (na),
        .dt              (dt),
        .dt_min          (dt_min),
        .dt_max          (dt_max),
        .limit           (limit),
        .mrn_shift       (mrn_shift),
        .drift_num       (drift_num),
        .drift_den       (drift_den),
        .gain_num        (gain_num),
        .gain_den        (gain_den),
        .noise_num       (noise_num),
        .noise_den       (noise_den),
        .tau_num         (tau_num),
        .tau_den         (tau_den),
        .decl_c          (decl_c),
        .decl_a          (decl_a),
        .decl_e          (decl_e),
        .meas_c          (meas_c),
        .meas_a          (meas_a),
        .meas_e          (meas_e),
        .tol_k           (tol_k),
        .l01_reset_stb   (l01_reset_stb),
        .l01_token       (l01_token),
        .busy            (busy),
        .eval_done       (eval_done),
        .gate_out        (gate_out),
        .q_n_out         (q_n_out),
        .reason_out      (reason_out),
        .commit_out      (commit_out),
        .kill_latched_out(kill_latched_out),
        .trap_latched_out(trap_latched_out),
        .commit_count_out(commit_count_out),
        .s_bar_out       (s_bar_out),
        .profile_l1_out  (profile_l1_out),
        .last_n_out      (last_n_out),
        .wal_tag_out     (wal_tag_out),
        .parity_word_out (parity_word_out)
    );

    task automatic set_nominal(input [31:0] v_n);
    begin
        id_chain_valid = 1'b1;
        ext_wit_prefix = 1'b1;
        commit_req     = 1'b1;
        breach_action  = 8'h3C;
        cand_tag       = 16'h0101;
        subj_tag       = 16'h0202;
        wit_tag        = 16'h0909;
        val            = -32'sd4123;
        n              = v_n;
        n0             = 32'd100;
        na             = 16'd5;
        dt             = 16'd1;
        dt_min         = 16'd1;
        dt_max         = 16'd4;
        limit          = 32'sd30000;
        mrn_shift      = 8'd2;
        drift_num      = 16'd66;
        drift_den      = 16'd10000;
        gain_num       = 16'd6;
        gain_den       = 16'd1;
        noise_num      = 16'd6;
        noise_den      = 16'd1000;
        tau_num        = 16'd10;
        tau_den        = 16'd1000;
        decl_c         = 16'sd800;
        decl_a         = 16'sd600;
        decl_e         = 16'sd1000;
        meas_c         = 16'sd790;
        meas_a         = 16'sd600;
        meas_e         = 16'sd1000;
        tol_k          = 16'sd50;
        l01_reset_stb  = 1'b0;
        l01_token      = 32'd0;
    end
    endtask

    task automatic run_vec(input integer idx);
        integer guard;
    begin
        @(negedge clk);
        eval_start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        eval_start = 1'b0;
        guard = 0;
        while (!eval_done && guard < 64) begin
            @(posedge clk);
            guard = guard + 1;
        end
        if (!eval_done) begin
            $display("TIMEOUT on V%02d", idx);
            $fatal(1);
        end
        #1;
        $display(
            "V%02d state=0x%02x q=0x%02x rsn=0x%02x c=%0d kl=%0d tl=%0d cnt=%0d sbar=%0d l1=%0d wal=0x%08x pw=0x%016x",
            idx, gate_out, q_n_out, reason_out, commit_out,
            kill_latched_out, trap_latched_out, commit_count_out,
            s_bar_out, profile_l1_out, wal_tag_out, parity_word_out
        );
    end
    endtask

    initial begin
        set_nominal(32'd102);
        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        set_nominal(32'd102); run_vec(1);

        set_nominal(32'd105); ext_wit_prefix = 1'b0; wit_tag = 16'd0; run_vec(2);

        set_nominal(32'd106); subj_tag = 16'd0; run_vec(3);

        set_nominal(32'd107); run_vec(4);

        set_nominal(32'd108); val = 32'sd4123; run_vec(5);

        set_nominal(32'd109); gain_num = 16'd394; run_vec(6);

        set_nominal(32'd110); gain_num = 16'd393; run_vec(7);

        set_nominal(32'd111); drift_num = 16'd100; run_vec(8);

        set_nominal(32'd112);
        decl_c = 16'sd900; decl_a = 16'sd800; decl_e = 16'sd1000;
        meas_c = 16'sd100; meas_a = 16'sd0;   meas_e = 16'sd0;
        run_vec(9);

        set_nominal(32'd113); run_vec(10);

        set_nominal(32'd114); l01_reset_stb = 1'b1; l01_token = 32'hDEAD_BEEF; run_vec(11);

        set_nominal(32'd115); l01_reset_stb = 1'b1; l01_token = 32'h5249_534F; run_vec(12);

        set_nominal(32'd116); val = -32'sd2147483648; limit = 32'sd2147483647; run_vec(13);

        set_nominal(32'd117); wit_tag = 16'h0101; run_vec(14);

        set_nominal(32'd118); run_vec(15);

        set_nominal(32'd110); l01_reset_stb = 1'b1; l01_token = 32'h5249_534F; run_vec(16);

        set_nominal(32'd119); l01_reset_stb = 1'b1; l01_token = 32'h5249_534F; run_vec(17);

        set_nominal(32'd120); decl_c = 16'sd1200; run_vec(18);

        set_nominal(32'd121); l01_reset_stb = 1'b1; l01_token = 32'h5249_534F; run_vec(19);

        set_nominal(32'd122); dt = 16'd9; run_vec(20);

        set_nominal(32'd123); l01_reset_stb = 1'b1; l01_token = 32'h5249_534F; run_vec(21);

        set_nominal(32'hFFFF_FFFF); n0 = 32'hFFFF_FFF0; run_vec(22);

        set_nominal(32'hFFFF_FFFF); n0 = 32'hFFFF_FFF0; run_vec(23);

        set_nominal(32'd1); n0 = 32'd1; l01_reset_stb = 1'b1; l01_token = 32'h5249_534F; run_vec(24);

        $finish;
    end
endmodule
`default_nettype wire
