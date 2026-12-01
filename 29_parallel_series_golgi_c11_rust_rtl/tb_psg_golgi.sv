/* ============================================================================
 * Cell 29 — tb_psg_golgi.sv
 * 24-Vector Canonical Parity Testbench (Core RTL & Post-Synthesis Gate-Level)
 * ============================================================================ */

`timescale 1ns / 1ps

module tb_psg_golgi;
    reg               clk = 1'b0;
    reg               rst_n = 1'b0;
    reg               logic_rst_n = 1'b0;
    reg               eval_start = 1'b0;
    reg               ext_kill_in = 1'b0;
    reg               frame_ext_kill = 1'b0;

    reg signed [15:0] q1, q2, q3;
    reg        [15:0] box_lim;
    reg        [7:0]  k_imp;
    reg        [31:0] f_series, f_golgi_max;
    reg        [15:0] i_act, i_leak_max;
    reg        [31:0] r_sq_max;
    reg signed [15:0] u_gain;
    reg        [15:0] c_cost, noise_load, rest_gain, gamma_min;
    reg        [15:0] airlock_step, airlock_req;
    reg               nomos_flag, commit_req, ext_wit_ok;
    reg        [15:0] cand_tag, wit_tag;
    reg        [31:0] n, n_star;
    reg               l01_reset_stb;
    reg        [31:0] l01_token;

    wire              busy, eval_done, commit_out, kill_latched_out, trap_latched_out;
    wire       [7:0]  gate_out, reason_out;
    wire       [15:0] u_act_mv_out, gamma_out, commit_count_out;
    wire       [31:0] r_sigma_out, f_haptic_out, r_sq_out, wal_tag_out;
    wire       [63:0] parity_word_out;

    always #20 clk = ~clk;

    psg_golgi_sluice dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .logic_rst_n     (logic_rst_n),
        .eval_start      (eval_start),
        .ext_kill_in     (ext_kill_in),
        .frame_ext_kill  (frame_ext_kill),
        .q1              (q1),
        .q2              (q2),
        .q3              (q3),
        .box_lim         (box_lim),
        .k_imp           (k_imp),
        .f_series        (f_series),
        .f_golgi_max     (f_golgi_max),
        .i_act           (i_act),
        .i_leak_max      (i_leak_max),
        .r_sq_max        (r_sq_max),
        .u_gain          (u_gain),
        .c_cost          (c_cost),
        .noise_load      (noise_load),
        .rest_gain       (rest_gain),
        .gamma_min       (gamma_min),
        .airlock_step    (airlock_step),
        .airlock_req     (airlock_req),
        .nomos_flag      (nomos_flag),
        .commit_req      (commit_req),
        .ext_wit_ok      (ext_wit_ok),
        .cand_tag        (cand_tag),
        .wit_tag         (wit_tag),
        .n               (n),
        .n_star          (n_star),
        .l01_reset_stb   (l01_reset_stb),
        .l01_token       (l01_token),
        .busy            (busy),
        .eval_done       (eval_done),
        .gate_out        (gate_out),
        .reason_out      (reason_out),
        .u_act_mv_out    (u_act_mv_out),
        .commit_out      (commit_out),
        .kill_latched_out(kill_latched_out),
        .trap_latched_out(trap_latched_out),
        .r_sigma_out     (r_sigma_out),
        .f_haptic_out    (f_haptic_out),
        .r_sq_out        (r_sq_out),
        .gamma_out       (gamma_out),
        .commit_count_out(commit_count_out),
        .wal_tag_out     (wal_tag_out),
        .parity_word_out (parity_word_out)
    );

    task automatic run_vec(
        input integer idx,
        input signed [15:0] iq1, input signed [15:0] iq2, input signed [15:0] iq3,
        input [15:0] ibox, input [7:0] ikimp,
        input [31:0] ifs, input [31:0] ifmax,
        input [15:0] iiact, input [15:0] iileak,
        input [31:0] irsqmax,
        input signed [15:0] iugain, input [15:0] iccost,
        input [15:0] inoise, input [15:0] irest, input [15:0] igmin,
        input [15:0] iairstep, input [15:0] iairreq,
        input iek, input inom, input icr, input iew,
        input [15:0] ictag, input [15:0] iwtag,
        input [31:0] in_cyc, input [31:0] instar,
        input il01stb, input [31:0] il01tok
    );
        integer guard;
        begin
            @(negedge clk);
            q1 = iq1; q2 = iq2; q3 = iq3;
            box_lim = ibox; k_imp = ikimp;
            f_series = ifs; f_golgi_max = ifmax;
            i_act = iiact; i_leak_max = iileak;
            r_sq_max = irsqmax;
            u_gain = iugain; c_cost = iccost;
            noise_load = inoise; rest_gain = irest; gamma_min = igmin;
            airlock_step = iairstep; airlock_req = iairreq;
            frame_ext_kill = iek; nomos_flag = inom;
            commit_req = icr; ext_wit_ok = iew;
            cand_tag = ictag; wit_tag = iwtag;
            n = in_cyc; n_star = instar;
            l01_reset_stb = il01stb; l01_token = il01tok;
            eval_start = 1'b1;
            @(negedge clk);
            eval_start = 1'b0;

            guard = 0;
            while (!eval_done && guard < 200) begin
                @(posedge clk);
                guard = guard + 1;
            end
            if (!eval_done) begin
                $display("[FAIL] Timeout on vector %0d", idx);
                $finish(1);
            end
            @(negedge clk);
            $display("VEC %02d: %016X:%0d:%0d:%0d",
                     idx, parity_word_out, f_haptic_out, u_act_mv_out, gamma_out);
        end
    endtask

    initial begin
        q1 = 0; q2 = 0; q3 = 0; box_lim = 100; k_imp = 12;
        f_series = 0; f_golgi_max = 1200; i_act = 0; i_leak_max = 5;
        r_sq_max = 60000; u_gain = 0; c_cost = 0;
        noise_load = 0; rest_gain = 0; gamma_min = 200;
        airlock_step = 50; airlock_req = 100;
        nomos_flag = 0; commit_req = 0; ext_wit_ok = 0;
        cand_tag = 16'h0101; wit_tag = 0; n = 0; n_star = 5000;
        l01_reset_stb = 0; l01_token = 0;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        logic_rst_n = 1'b1;
        repeat (2) @(posedge clk);

        run_vec( 0,    130,   -80,   -50, 100, 12,  300, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 1, 16'h0101, 16'h0909,  10, 5000, 0, 32'd0);
        run_vec( 1,     60,   -40,   -20, 100, 12,  300, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 1, 16'h0101, 16'h0909,  20, 5000, 0, 32'd0);
        run_vec( 2,     60,   -40,   -20, 100, 12,  300, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 0, 1, 16'h0101, 16'h0909,  30, 5000, 0, 32'd0);
        run_vec( 3,     60,   -40,   -20, 100, 12,  300, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 0, 16'h0101, 16'h0000,  40, 5000, 0, 32'd0);
        run_vec( 4,     60,   -40,   -20, 100, 12,  300, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 1, 16'h0101, 16'h0909,  50, 5000, 0, 32'd0);
        run_vec( 5,     20,   -10,   -10, 100, 12, 1200, 1200, 50, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 1, 16'h0101, 16'h0909,  60, 5000, 0, 32'd0);
        run_vec( 6,     20,   -10,   -10, 100, 12,  200, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 1, 16'h0101, 16'h0909,  70, 5000, 0, 32'd0);
        run_vec( 7,      0,     0,     0, 100, 12,    0, 1200,  0, 5, 60000, 20, 10,  10, 10, 200,  50, 100, 0, 0, 0, 0, 16'h0101, 16'h0000,  60, 5000, 1, 32'h4C30_3152);
        run_vec( 8,      0,     0,     0, 100, 12,    0, 1200,  0, 5, 60000, 20, 10,  10, 10, 200,  50, 100, 0, 0, 0, 0, 16'h0101, 16'h0000,  90, 5000, 1, 32'h4C30_3152);
        run_vec( 9,     40,   -20,   -15, 100, 12,  200, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 1, 16'h0101, 16'h0909, 100, 5000, 0, 32'd0);
        run_vec(10,     20,   -10,   -10, 100, 12,  200, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 1, 16'h0101, 16'h0909, 110, 5000, 0, 32'd0);
        run_vec(11,     20,   -10,   -10, 100, 12, 1500, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  50, 100, 0, 0, 1, 1, 16'h0101, 16'h0909, 120, 5000, 0, 32'd0);
        run_vec(12,      0,     0,     0, 100, 12,    0, 1200,  0, 5, 60000, 20, 10,  10, 10, 200,  50, 100, 0, 0, 0, 0, 16'h0101, 16'h0000, 130, 5000, 1, 32'h4C30_3152);
        run_vec(13,     20,   -10,   -10, 100, 12,  200, 1200,  0, 5, 60000, 40, 95,  10, 10, 200, 100, 100, 0, 0, 1, 1, 16'h0101, 16'h0909, 140, 5000, 0, 32'd0);
        run_vec(14,      0,     0,     0, 100, 12,    0, 1200,  0, 5, 60000, 20, 10,  10, 10, 200,  50, 100, 0, 0, 0, 0, 16'h0101, 16'h0000, 150, 5000, 1, 32'h4C30_3152);
        run_vec(15,     20,   -10,   -10, 100, 12,  200, 1200,  0, 5, 60000, 30, 10, 850, 10, 200, 100, 100, 0, 0, 1, 1, 16'h0101, 16'h0909, 160, 5000, 0, 32'd0);
        run_vec(16,      0,     0,     0, 100, 12,    0, 1200,  0, 5, 60000, 20, 10,  10, 10, 200,  50, 100, 0, 0, 0, 0, 16'h0101, 16'h0000, 170, 5000, 1, 32'h4C30_3152);
        run_vec(17,     20,   -10,   -10, 100, 12,  200, 1200, 18, 5, 60000, 30, 10,  10, 10, 200, 100, 100, 0, 0, 1, 1, 16'h0101, 16'h0909, 180, 5000, 0, 32'd0);
        run_vec(18,      0,     0,     0, 100, 12,    0, 1200,  0, 5, 60000, 20, 10,  10, 10, 200,  50, 100, 0, 0, 0, 0, 16'h0101, 16'h0000, 190, 5000, 1, 32'h4C30_3152);
        run_vec(19, -32768, 16384, 16384, 100, 12,  200, 1200,  0, 5, 60000, 30, 10,  10, 10, 200, 100, 100, 0, 0, 1, 1, 16'h0101, 16'h0909, 200, 5000, 0, 32'd0);
        run_vec(20,      0,     0,     0, 100, 12,    0, 1200,  0, 5, 60000, 20, 10,  10, 10, 200,  50, 100, 0, 0, 0, 0, 16'h0101, 16'h0000, 210, 5000, 1, 32'h4C30_3152);
        run_vec(21,     20,   -10,   -10, 100, 12,  200, 1200,  0, 5, 60000, 30, 10,  10, 10, 200,  10, 100, 0, 1, 1, 1, 16'h0101, 16'h0909, 220, 5000, 0, 32'd0);
        run_vec(22,      0,     0,     0, 100, 12,    0, 1200,  0, 5, 60000, 20, 10,  10, 10, 200,  50, 100, 0, 0, 0, 0, 16'h0101, 16'h0000, 230, 5000, 1, 32'h4C30_3152);
        run_vec(23,     20,   -10,   -10, 100, 12,  200, 1200,  0, 5, 60000, 30, 10,  10, 10, 200, 100, 100, 0, 0, 1, 1, 16'h0101, 16'h0101, 240, 5000, 0, 32'd0);

        $finish(0);
    end
endmodule
