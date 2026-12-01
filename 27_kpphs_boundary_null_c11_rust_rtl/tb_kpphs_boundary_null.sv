/* ============================================================================
 * carbon-bench // Cell 27 — tb_kpphs_boundary_null.sv
 * 24-Vector Canonical Parity Testbench (RTL & Yosys Gate-Level Netlist)
 * ============================================================================ */

`timescale 1ns / 1ps

module tb_kpphs_boundary_null;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg               rst_n = 1'b0;
    reg               eval_start = 1'b0;
    reg               ext_kill_in = 1'b0;
    reg               frame_ext_kill = 1'b0;
    reg signed [15:0] phi0 = 16'sd0;
    reg signed [15:0] phi1 = 16'sd0;
    reg        [7:0]  shift_in = 8'd1;
    reg               commit_req = 1'b0;
    reg               ext_wit_ok = 1'b0;
    reg        [15:0] cand_tag = 16'd0;
    reg        [15:0] wit_tag = 16'd0;
    reg        [15:0] inv_defect = 16'd0;
    reg        [15:0] comm_norm = 16'd10;
    reg        [31:0] n = 32'd0;
    reg        [31:0] n_star = 32'd500;
    reg signed [31:0] n_h = 32'sd100;
    reg        [15:0] d_h = 16'd100;
    reg        [15:0] d_o = 16'd1;
    reg        [31:0] n_tol = 32'd500;
    reg        [15:0] d_tol = 16'd1;
    reg        [15:0] n_alpha = 16'd1;
    reg        [15:0] d_alpha = 16'd100;
    reg               l01_reset_stb = 1'b0;
    reg        [31:0] l01_token = 32'd0;

    wire               busy, eval_done, commit_out, kill_l, trap_l, null_dom;
    wire        [7:0]  gate_out, reason_out;
    wire        [15:0] commit_cnt;
    wire signed [15:0] k00_out, k01_out, k11_out;
    wire        [34:0] n_o_out;
    wire        [31:0] wal_out;
    wire        [63:0] parity_out;

    kpphs_boundary_null_sluice dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .logic_rst_n     (rst_n),
        .eval_start      (eval_start),
        .ext_kill_in     (ext_kill_in),
        .frame_ext_kill  (frame_ext_kill),
        .phi0            (phi0),
        .phi1            (phi1),
        .shift_in        (shift_in),
        .commit_req      (commit_req),
        .ext_wit_ok      (ext_wit_ok),
        .cand_tag        (cand_tag),
        .wit_tag         (wit_tag),
        .inv_defect      (inv_defect),
        .comm_norm       (comm_norm),
        .n               (n),
        .n_star          (n_star),
        .n_h             (n_h),
        .d_h             (d_h),
        .d_o             (d_o),
        .n_tol           (n_tol),
        .d_tol           (d_tol),
        .n_alpha         (n_alpha),
        .d_alpha         (d_alpha),
        .l01_reset_stb   (l01_reset_stb),
        .l01_token       (l01_token),
        .busy            (busy),
        .eval_done       (eval_done),
        .gate_out        (gate_out),
        .reason_out      (reason_out),
        .commit_out      (commit_out),
        .kill_latched_out(kill_l),
        .trap_latched_out(trap_l),
        .null_dom_out    (null_dom),
        .commit_count_out(commit_cnt),
        .k00_out         (k00_out),
        .k01_out         (k01_out),
        .k11_out         (k11_out),
        .n_o_out         (n_o_out),
        .wal_tag_out     (wal_out),
        .parity_word_out (parity_out)
    );

    task automatic run_vec(
        input integer idx,
        input signed [15:0] p0,
        input signed [15:0] p1,
        input [7:0] sh,
        input ek,
        input cr,
        input ew,
        input [15:0] ctag,
        input [15:0] wtag,
        input [15:0] idef,
        input [15:0] cnorm,
        input [31:0] n_in,
        input [31:0] ns_in,
        input signed [31:0] nh_in,
        input [31:0] ntol_in,
        input l01,
        input [31:0] tok
    );
        integer guard;
        begin
            @(negedge clk);
            phi0           = p0;
            phi1           = p1;
            shift_in       = sh;
            frame_ext_kill = ek;
            commit_req     = cr;
            ext_wit_ok     = ew;
            cand_tag       = ctag;
            wit_tag        = wtag;
            inv_defect     = idef;
            comm_norm      = cnorm;
            n              = n_in;
            n_star         = ns_in;
            n_h            = nh_in;
            n_tol          = ntol_in;
            l01_reset_stb  = l01;
            l01_token      = tok;
            eval_start     = 1'b1;
            @(negedge clk);
            eval_start     = 1'b0;

            guard = 0;
            while (!eval_done && guard < 80) begin
                @(posedge clk);
                guard = guard + 1;
            end
            if (!eval_done) begin
                $display("[FAIL] Timeout on vector %0d", idx);
                $finish(1);
            end
            #1;
            $display("VEC %02d: %016X:%0d:%0d,%0d,%0d",
                     idx, parity_out, n_o_out, k00_out, k01_out, k11_out);
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        run_vec(0,  16'sd32,  16'sd24,  8'd2, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd10,  32'd500, 32'sd100, 32'd50000, 0, 32'd0);
        run_vec(1,  16'sd12, -16'sd8,   8'd1, 0, 1, 0, 16'h0101, 16'h0000, 16'd0, 16'd10, 32'd20,  32'd500, 32'sd100, 32'd50000, 0, 32'd0);
        run_vec(2,  16'sd12, -16'sd8,   8'd1, 0, 1, 0, 16'h0101, 16'h0000, 16'd0, 16'd10, 32'd30,  32'd500, 32'sd100, 32'd50000, 0, 32'd0);
        run_vec(3,  16'sd12, -16'sd8,   8'd1, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd40,  32'd500, 32'sd100, 32'd50000, 0, 32'd0);
        run_vec(4,  16'sd12, -16'sd8,   8'd1, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd50,  32'd500, 32'sd100, 32'd500,   0, 32'd0);
        run_vec(5,  16'sd12, -16'sd8,   8'd1, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd60,  32'd500, 32'sd100, 32'd500,   0, 32'd0);
        run_vec(6,  16'sd12, -16'sd8,   8'd1, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd70,  32'd500, 32'sd100, 32'd0,     0, 32'd0);
        run_vec(7,  16'sd12, -16'sd8,   8'd1, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd80,  32'd500, 32'sd100, 32'd0,     0, 32'd0);
        run_vec(8,  16'sd12, -16'sd8,   8'd3, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd90,  32'd500, 32'sd100, 32'd0,     0, 32'd0);
        run_vec(9,  16'sd12, -16'sd8,   8'd3, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd100, 32'd500, 32'sd100, 32'd0,     0, 32'd0);
        run_vec(10, 16'sd12, -16'sd8,   8'd3, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd0,  32'd110, 32'd500, 32'sd100, 32'd0,     0, 32'd0);
        run_vec(11, 16'sd12, -16'sd8,   8'd3, 0, 0, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd120, 32'd500, 32'sd100, 32'd0,     0, 32'd0);
        run_vec(12, 16'sd100, 16'sd100, 8'd2, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd0,  32'd130, 32'd500, 32'sd100, 32'd50000, 0, 32'd0);
        run_vec(13, 16'sd12, -16'sd8,   8'd2, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd140, 32'd500, 32'sd100, 32'd50000, 0, 32'd0);
        run_vec(14, 16'sd0,   16'sd0,   8'd2, 0, 0, 0, 16'h0101, 16'h0000, 16'd0, 16'd10, 32'd150, 32'd500, 32'sd100, 32'd500,   1, 32'h5249534F);
        run_vec(15, 16'sd10,  16'sd10,  8'd2, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd160, 32'd500, 32'sd0,   32'd500,   0, 32'd0);
        run_vec(16, 16'sd10,  16'sd10,  8'd2, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd170, 32'd500, 32'sd100, 32'd500,   0, 32'd0);
        run_vec(17, 16'sd0,   16'sd0,   8'd2, 0, 0, 0, 16'h0101, 16'h0000, 16'd0, 16'd10, 32'd160, 32'd500, 32'sd100, 32'd500,   1, 32'h5249534F);
        run_vec(18, 16'sd0,   16'sd0,   8'd2, 0, 0, 0, 16'h0101, 16'h0000, 16'd0, 16'd10, 32'd180, 32'd500, 32'sd100, 32'd500,   1, 32'h5249534F);
        run_vec(19, 16'sd10,  16'sd10,  8'd2, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd180, 32'd500, 32'sd100, 32'd500,   0, 32'd0);
        run_vec(20, 16'sd0,   16'sd0,   8'd2, 0, 0, 0, 16'h0101, 16'h0000, 16'd0, 16'd10, 32'd190, 32'd500, 32'sd100, 32'd500,   1, 32'h5249534F);
        run_vec(21, 16'sd10,  16'sd10,  8'd2, 0, 1, 1, 16'h0101, 16'h0909, 16'd0, 16'd10, 32'd250, 32'd200, 32'sd100, 32'd500,   0, 32'd0);
        run_vec(22, 16'sd0,   16'sd0,   8'd2, 0, 0, 0, 16'h0101, 16'h0000, 16'd0, 16'd10, 32'd260, 32'd500, 32'sd100, 32'd500,   1, 32'h5249534F);
        run_vec(23, 16'sd10,  16'sd10,  8'd2, 0, 1, 1, 16'h0101, 16'h0101, 16'd0, 16'd10, 32'd270, 32'd500, 32'sd100, 32'd500,   0, 32'd0);

        $finish(0);
    end
endmodule
