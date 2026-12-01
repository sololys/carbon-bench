/* ============================================================================
 * carbon-bench // Cell 28 — tb_h2_vesta_ors.sv
 * 24-Vector Canonical Parity Testbench (RTL & Yosys Gate-Level Netlist)
 * ============================================================================ */

`timescale 1ns / 1ps

module tb_h2_vesta_ors;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg rst_n = 1'b0, eval_start = 1'b0, frame_ext_kill = 1'b0;
    reg signed [7:0] z0=0, z1=0, z2=0, z3=0, z4=0, z5=0, z6=0, z7=0, z8=0;
    reg commit_req = 1'b0, ext_wit_ok = 1'b0, l01_reset_stb = 1'b0;
    reg [15:0] cand_tag = 16'h0101, wit_tag = 16'd0, q_thermal = 16'd780, tau_soec = 16'd750;
    reg [31:0] n = 32'd0, n_star = 32'd500, l01_token = 32'd0;
    reg signed [31:0] n_h = 32'sd100;

    wire busy, eval_done, u_act, kill_l, trap_l;
    wire [7:0] gate_out, reason_out;
    wire [15:0] commit_cnt;
    wire signed [15:0] kg00, kg01, kg11;
    wire [34:0] n_drift;
    wire [31:0] wal_out;
    wire [63:0] parity_out;

    h2_vesta_ors_sluice dut (
        .clk(clk), .rst_n(rst_n), .logic_rst_n(rst_n), .eval_start(eval_start),
        .ext_kill_in(1'b0), .frame_ext_kill(frame_ext_kill),
        .z0(z0), .z1(z1), .z2(z2), .z3(z3), .z4(z4), .z5(z5), .z6(z6), .z7(z7), .z8(z8),
        .commit_req(commit_req), .ext_wit_ok(ext_wit_ok), .cand_tag(cand_tag), .wit_tag(wit_tag),
        .n(n), .n_star(n_star), .n_h(n_h), .q_thermal(q_thermal), .tau_soec(tau_soec),
        .kref00(16'sd18), .kref01(16'sd18), .kref11(16'sd18), .d_ref(16'd1),
        .n_tau1(32'd2000), .n_tau2(32'd80000), .d_tau(16'd1),
        .l01_reset_stb(l01_reset_stb), .l01_token(l01_token),
        .busy(busy), .eval_done(eval_done), .gate_out(gate_out), .reason_out(reason_out),
        .u_h2_active_out(u_act), .kill_latched_out(kill_l), .trap_latched_out(trap_l),
        .commit_count_out(commit_cnt), .kg00_out(kg00), .kg01_out(kg01), .kg11_out(kg11),
        .n_drift_out(n_drift), .wal_tag_out(wal_out), .parity_word_out(parity_out)
    );

    task automatic run_vec(
        input integer idx,
        input signed [7:0] iz0, input signed [7:0] iz1, input signed [7:0] iz2,
        input signed [7:0] iz3, input signed [7:0] iz4, input signed [7:0] iz5,
        input signed [7:0] iz6, input signed [7:0] iz7, input signed [7:0] iz8,
        input ek, input cr, input ew, input [15:0] wtag,
        input [31:0] in_v, input [31:0] ins, input signed [31:0] inh, input [15:0] iqth,
        input l01, input [31:0] tok
    );
        integer g;
        begin
            @(negedge clk);
            z0=iz0; z1=iz1; z2=iz2; z3=iz3; z4=iz4; z5=iz5; z6=iz6; z7=iz7; z8=iz8;
            frame_ext_kill=ek; commit_req=cr; ext_wit_ok=ew; wit_tag=wtag;
            n=in_v; n_star=ins; n_h=inh; q_thermal=iqth; l01_reset_stb=l01; l01_token=tok;
            eval_start = 1'b1;
            @(negedge clk);
            eval_start = 1'b0;
            g = 0;
            while (!eval_done && g < 150) begin
                @(posedge clk);
                g = g + 1;
            end
            if (!eval_done) begin
                $display("[FAIL] Timeout on vector %0d", idx);
                $finish(1);
            end
            #1;
            $display("VEC %02d: %016X:%0d:%0d,%0d,%0d",
                     idx, parity_out, n_drift, kg00, kg01, kg11);
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        run_vec(0,   8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd10,  32'd500, 32'sd100, 16'd650, 0, 32'd0);
        run_vec(1,   8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,0, 16'h0000, 32'd20,  32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(2,   8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd30,  32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(3,   8'sd2, 8'sd1, 8'sd8, 8'sd1, 8'sd2,-8'sd6, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd40,  32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(4,   8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd50,  32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(5,   8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd60,  32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(6,   8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,0,1, 16'h0909, 32'd70,  32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(7,   8'sd2, 8'sd1, 8'sd0, 8'sd0, 8'sd2, 8'sd1, 8'sd30,8'sd0, 8'sd1, 0,1,1, 16'h0909, 32'd80,  32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(8,   8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd90,  32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(9,   8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 0,0,0, 16'h0000, 32'd100, 32'd500, 32'sd100, 16'd780, 1, 32'h5249534F);
        run_vec(10,  8'sd30,8'sd25,8'sd20,8'sd15,8'sd20,-8'sd25,8'sd15,8'sd20,8'sd10,0,1,1, 16'h0909, 32'd110, 32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(11,  8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd120, 32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(12,  8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 0,0,0, 16'h0000, 32'd110, 32'd500, 32'sd100, 16'd780, 1, 32'h5249534F);
        run_vec(13,  8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 0,0,0, 16'h0000, 32'd130, 32'd500, 32'sd100, 16'd780, 1, 32'h5249534F);
        run_vec(14,  8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd140, 32'd500, 32'sd0,   16'd780, 0, 32'd0);
        run_vec(15,  8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 0,0,0, 16'h0000, 32'd150, 32'd500, 32'sd100, 16'd780, 1, 32'h5249534F);
        run_vec(16,  8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2,-8'sd65,8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd160, 32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(17,  8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 0,0,0, 16'h0000, 32'd170, 32'd500, 32'sd100, 16'd780, 1, 32'h5249534F);
        run_vec(18,  8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd250, 32'd200, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(19,  8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 0,0,0, 16'h0000, 32'd260, 32'd500, 32'sd100, 16'd780, 1, 32'h5249534F);
        run_vec(20,  8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0909, 32'd260, 32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(21,  8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd0, 0,0,0, 16'h0000, 32'd270, 32'd500, 32'sd100, 16'd780, 1, 32'h5249534F);
        run_vec(22,  8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 0,1,1, 16'h0101, 32'd280, 32'd500, 32'sd100, 16'd780, 0, 32'd0);
        run_vec(23,  8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd2, 8'sd1, 8'sd1, 8'sd1, 8'sd1, 1,1,1, 16'h0909, 32'd290, 32'd500, 32'sd100, 16'd780, 0, 32'd0);

        $finish(0);
    end
endmodule
