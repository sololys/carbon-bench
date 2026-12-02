// tb_kora_sylvester_hw_gate.sv
//
// Cycle-by-cycle 4-way differential parity testbench for kora_sylvester_hw_gate
// (behavioral SystemVerilog-2012 RTL and synthesized Yosys iCE40 gate+SB_MAC16
// netlist), including explicit sub-cycle (#1 ns, 0-clock) raw-copper shutoff
// assertions on hw_fault_async and welded-relay sabotage mid-Stage 1 / Stage 2.

`timescale 1ns/1ps

module tb_kora_sylvester_hw_gate;
    reg                clk;
    reg                rst_n;
    reg                frame_start;
    reg         [31:0] tick;
    reg  signed [15:0] p11_in, p12_in, p13_in, p22_in, p23_in, p33_in;
    reg  signed [15:0] k1_q12, k2_q12, k3_q12;
    reg  signed [15:0] h1_q12, h2_q12, h3_q12;
    reg  signed [15:0] r_q12;
    reg  signed [31:0] u_classical;
    reg  signed [15:0] u_quantum;
    reg         [15:0] eps_q_q12;
    reg  signed [31:0] u_clamp_max;
    reg                wal_pre_committed;
    reg                hw_line_active;
    reg                hw_fault_async;
    reg                operator_ack;
    reg                l01_reset;

    wire        [7:0]  verdict;
    wire signed [31:0] u_out_safe;
    wire        [2:0]  pipe_stage;
    wire               frame_done;
    wire signed [31:0] p11_post, p12_post, p13_post, p22_post, p23_post, p33_post;
    wire signed [15:0] delta1;
    wire signed [31:0] delta2;
    wire signed [51:0] delta3;
    wire               sylvester_pd_ok;
    wire               sabotage_latched;
    wire               hw_open_fault;
    wire        [7:0]  open_debounce;
    wire        [7:0]  sabotage_count;

    kora_sylvester_hw_gate dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .frame_start       (frame_start),
        .tick              (tick),
        .p11_in            (p11_in),
        .p12_in            (p12_in),
        .p13_in            (p13_in),
        .p22_in            (p22_in),
        .p23_in            (p23_in),
        .p33_in            (p33_in),
        .k1_q12            (k1_q12),
        .k2_q12            (k2_q12),
        .k3_q12            (k3_q12),
        .h1_q12            (h1_q12),
        .h2_q12            (h2_q12),
        .h3_q12            (h3_q12),
        .r_q12             (r_q12),
        .u_classical       (u_classical),
        .u_quantum         (u_quantum),
        .eps_q_q12         (eps_q_q12),
        .u_clamp_max       (u_clamp_max),
        .wal_pre_committed (wal_pre_committed),
        .hw_line_active    (hw_line_active),
        .hw_fault_async    (hw_fault_async),
        .operator_ack      (operator_ack),
        .l01_reset         (l01_reset),
        .verdict           (verdict),
        .u_out_safe        (u_out_safe),
        .pipe_stage        (pipe_stage),
        .frame_done        (frame_done),
        .p11_post          (p11_post),
        .p12_post          (p12_post),
        .p13_post          (p13_post),
        .p22_post          (p22_post),
        .p23_post          (p23_post),
        .p33_post          (p33_post),
        .delta1            (delta1),
        .delta2            (delta2),
        .delta3            (delta3),
        .sylvester_pd_ok   (sylvester_pd_ok),
        .sabotage_latched  (sabotage_latched),
        .hw_open_fault     (hw_open_fault),
        .open_debounce     (open_debounce),
        .sabotage_count    (sabotage_count)
    );

    always #20 clk = ~clk;

    integer      fd_in;
    integer      fd_out;
    integer      rc;
    reg [1023:0] vec_path;
    reg [1023:0] out_path;

    integer in_fstart, in_tick;
    integer in_p11, in_p12, in_p13, in_p22, in_p23, in_p33;
    integer in_k1, in_k2, in_k3, in_h1, in_h2, in_h3, in_r;
    integer in_ucls, in_uqnt, in_eps, in_umax;
    integer in_wal, in_line, in_flt, in_ack, in_l01;
    reg signed [63:0] d3_s64;

    initial begin
        clk               = 1'b0;
        rst_n             = 1'b0;
        frame_start       = 1'b0;
        tick              = 32'd0;
        p11_in            = 16'sd0; p12_in = 16'sd0; p13_in = 16'sd0;
        p22_in            = 16'sd0; p23_in = 16'sd0; p33_in = 16'sd0;
        k1_q12            = 16'sd0; k2_q12 = 16'sd0; k3_q12 = 16'sd0;
        h1_q12            = 16'sd0; h2_q12 = 16'sd0; h3_q12 = 16'sd0;
        r_q12             = 16'sd0;
        u_classical       = 32'sd0;
        u_quantum         = 16'sd0;
        eps_q_q12         = 16'd0;
        u_clamp_max       = 32'sd0;
        wal_pre_committed = 1'b0;
        hw_line_active    = 1'b0;
        hw_fault_async    = 1'b0;
        operator_ack      = 1'b0;
        l01_reset         = 1'b0;

        if (!$value$plusargs("VEC=%s", vec_path)) $finish(1);
        if (!$value$plusargs("OUT=%s", out_path)) $finish(1);

        fd_in  = $fopen(vec_path, "r");
        fd_out = $fopen(out_path, "w");
        if (fd_in == 0 || fd_out == 0) $finish(1);

        #50;

        while (!$feof(fd_in)) begin
            rc = $fscanf(fd_in, "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d\n",
                         in_fstart, in_tick,
                         in_p11, in_p12, in_p13, in_p22, in_p23, in_p33,
                         in_k1, in_k2, in_k3, in_h1, in_h2, in_h3, in_r,
                         in_ucls, in_uqnt, in_eps, in_umax,
                         in_wal, in_line, in_flt, in_ack, in_l01);
            if (rc == 24) begin
                @(negedge clk);
                rst_n             = 1'b1;
                frame_start       = (in_fstart != 0);
                tick              = in_tick[31:0];
                p11_in            = in_p11[15:0];
                p12_in            = in_p12[15:0];
                p13_in            = in_p13[15:0];
                p22_in            = in_p22[15:0];
                p23_in            = in_p23[15:0];
                p33_in            = in_p33[15:0];
                k1_q12            = in_k1[15:0];
                k2_q12            = in_k2[15:0];
                k3_q12            = in_k3[15:0];
                h1_q12            = in_h1[15:0];
                h2_q12            = in_h2[15:0];
                h3_q12            = in_h3[15:0];
                r_q12             = in_r[15:0];
                u_classical       = in_ucls;
                u_quantum         = in_uqnt[15:0];
                eps_q_q12         = in_eps[15:0];
                u_clamp_max       = in_umax;
                wal_pre_committed = (in_wal != 0);
                hw_line_active    = (in_line != 0);
                hw_fault_async    = (in_flt != 0);
                operator_ack      = (in_ack != 0);
                l01_reset         = (in_l01 != 0);

                // 0-cycle raw-copper combinational check: 1 ns after input change
                // (19 ns BEFORE the rising clock edge!), u_out_safe MUST already be 0!
                #1;
                if (hw_fault_async || ((verdict !== 8'hA5) && hw_line_active)) begin
                    if (u_out_safe !== 32'sd0) begin
                        $display("FATAL: 0-cycle raw-copper cut failed at stage=%0d u_out_safe=%0d",
                                 pipe_stage, $signed(u_out_safe));
                        $finish(1);
                    end
                end

                @(posedge clk);
                #5;
                d3_s64 = $signed({{12{delta3[51]}}, delta3});
                $fwrite(fd_out, "%02X,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d\n",
                        verdict,
                        pipe_stage,
                        frame_done,
                        $signed(u_out_safe),
                        $signed(p11_post),
                        $signed(p12_post),
                        $signed(p13_post),
                        $signed(p22_post),
                        $signed(p23_post),
                        $signed(p33_post),
                        $signed(delta1),
                        $signed(delta2),
                        d3_s64,
                        sylvester_pd_ok,
                        sabotage_latched,
                        hw_open_fault,
                        open_debounce,
                        sabotage_count);
            end
        end

        $fclose(fd_in);
        $fclose(fd_out);
        $finish(0);
    end
endmodule
