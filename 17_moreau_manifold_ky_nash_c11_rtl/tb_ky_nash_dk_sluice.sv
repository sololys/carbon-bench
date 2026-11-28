`timescale 1ns/1ps

module tb_ky_nash_dk_sluice;
    logic               clk = 1'b0;
    logic               rst_n = 1'b0;
    logic               step_en = 1'b0;
    logic               async_kill_n = 1'b1;
    logic               l01_kill_reset = 1'b0;
    logic               l01_trap_clear = 1'b0;
    logic               symmetry_peer_equal = 1'b1;
    logic               pi_zero = 1'b1;
    logic               inject_rail_fault = 1'b0;
    logic [31:0]        action_id = 32'd0;
    logic [31:0]        witness_id = 32'd0;
    logic               in_action_space = 1'b1;
    logic               medium_intact = 1'b1;
    logic               uncertainty_high = 1'b0;
    logic               cand_arith_valid = 1'b1;
    logic signed [31:0] u_local = 32'sd0;
    logic signed [31:0] c_structure = 32'sd0;
    logic signed [31:0] s_irreversible = 32'sd0;
    logic signed [31:0] r_witness = 32'sd0;
    logic signed [35:0] claimed_u_net = 36'sd0;
    logic signed [35:0] current_u_net = 36'sd20;
    logic signed [31:0] delta_k = 32'sd5;

    logic [7:0]         verdict_out;
    logic [2:0]         dk_vec;
    logic               q_open;
    logic               q_open_n;
    logic               kill_latched;
    logic               trap_latched_out;
    logic signed [35:0] verified_u_net;
    logic [31:0]        wal_head;
    logic [31:0]        wal_count;

    ky_nash_dk_sluice dut (
        .clk(clk),
        .rst_n(rst_n),
        .step_en(step_en),
        .async_kill_n(async_kill_n),
        .l01_kill_reset(l01_kill_reset),
        .l01_trap_clear(l01_trap_clear),
        .symmetry_peer_equal(symmetry_peer_equal),
        .pi_zero(pi_zero),
        .inject_rail_fault(inject_rail_fault),
        .action_id(action_id),
        .witness_id(witness_id),
        .in_action_space(in_action_space),
        .medium_intact(medium_intact),
        .uncertainty_high(uncertainty_high),
        .cand_arith_valid(cand_arith_valid),
        .u_local(u_local),
        .c_structure(c_structure),
        .s_irreversible(s_irreversible),
        .r_witness(r_witness),
        .claimed_u_net(claimed_u_net),
        .current_u_net(current_u_net),
        .delta_k(delta_k),
        .verdict_out(verdict_out),
        .dk_vec(dk_vec),
        .q_open(q_open),
        .q_open_n(q_open_n),
        .kill_latched(kill_latched),
        .trap_latched_out(trap_latched_out),
        .verified_u_net(verified_u_net),
        .wal_head(wal_head),
        .wal_count(wal_count)
    );

    always #10 clk = ~clk;

    task run_vec(
        input [8*4-1:0] id_str,
        input logic a_kill_n,
        input logic k_rst,
        input logic t_clr,
        input logic sym_ok,
        input logic pi_z,
        input logic r_flt,
        input [31:0] act,
        input [31:0] wit,
        input logic in_sp,
        input logic med_ok,
        input logic unc,
        input signed [31:0] u_l,
        input signed [31:0] c_k,
        input signed [31:0] s_i,
        input signed [31:0] r_w,
        input logic tamper,
        input signed [35:0] tamp_val,
        input signed [35:0] cur_u,
        input signed [31:0] d_k
    );
        reg signed [63:0] net64;
        begin
            @(negedge clk);
            step_en             = 1'b1;
            async_kill_n        = a_kill_n;
            l01_kill_reset      = k_rst;
            l01_trap_clear      = t_clr;
            symmetry_peer_equal = sym_ok;
            pi_zero             = pi_z;
            inject_rail_fault   = r_flt;
            action_id           = act;
            witness_id          = wit;
            in_action_space     = in_sp;
            medium_intact       = med_ok;
            uncertainty_high    = unc;
            u_local             = u_l;
            c_structure         = c_k;
            s_irreversible      = s_i;
            r_witness           = r_w;
            cand_arith_valid    = (c_k >= 0) && (s_i >= 0) && (r_w >= 0);
            if (tamper) begin
                claimed_u_net = tamp_val;
            end else begin
                claimed_u_net = {{4{u_l[31]}}, u_l} - {{4{c_k[31]}}, c_k} -
                                {{4{s_i[31]}}, s_i} - {{4{r_w[31]}}, r_w};
            end
            current_u_net       = cur_u;
            delta_k             = d_k;

            @(posedge clk);
            #2;
            step_en = 1'b0;
            net64 = {{28{verified_u_net[35]}}, verified_u_net};
            $display("%0s: v=0x%02x dk=0x%01x open=%0d kill=%0d trap=%0d net=%0d wal=0x%08x cnt=%0d",
                     id_str, verdict_out, dk_vec, q_open, kill_latched,
                     trap_latched_out, net64, wal_head, wal_count);
        end
    endtask

    initial begin
        rst_n = 1'b0;
        @(posedge clk);
        @(posedge clk);
        #2;
        rst_n = 1'b1;

        run_vec("G01", 1, 0, 0, 1, 1, 0, 32'h101, 32'hA001, 1, 1, 0,  32'sd30,   32'sd10, 32'sd5,  32'sd5,  0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G02", 1, 0, 0, 1, 1, 0, 32'h102, 32'hA002, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G03", 1, 0, 0, 1, 1, 0, 32'h103, 32'hA003, 1, 1, 1,  32'sd120,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G04", 1, 0, 0, 1, 1, 0, 32'h104, 32'h0000, 1, 1, 0,  32'sd120,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G05", 1, 0, 0, 1, 1, 0, 32'h105, 32'hA005, 1, 1, 0,  32'sd120,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd60);
        run_vec("G06", 1, 0, 0, 1, 1, 0, 32'h106, 32'hA006, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 1, 36'sd999, 36'sd20, 32'sd5);
        run_vec("G07", 1, 0, 0, 1, 1, 0, 32'h107, 32'hA007, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G08", 1, 0, 1, 1, 1, 0, 32'h108, 32'hA008, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G09", 1, 0, 0, 1, 1, 0, 32'h109, 32'hA009, 1, 0, 0,  32'sd500,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G10", 1, 0, 0, 1, 1, 0, 32'h10A, 32'hA00A, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G11", 1, 1, 0, 1, 1, 0, 32'h10B, 32'hA00B, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G12", 1, 0, 0, 1, 1, 0, 32'h10C, 32'hA00C, 1, 1, 0,  32'sd10, -32'sd500, 32'sd0,  32'sd0,  0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G13", 1, 1, 0, 1, 1, 0, 32'h10D, 32'hA00D, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G14", 1, 0, 0, 0, 1, 0, 32'h10E, 32'hA00E, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G15", 1, 1, 0, 1, 1, 0, 32'h10F, 32'hA00F, 1, 1, 0,  32'sd100,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G16", 1, 0, 0, 1, 1, 0, 32'h110, 32'hA010, 1, 1, 0,  32'sd110,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);

        /* Sub-cycle hardware E-stop pulse BETWEEN clock edges (clk is stable!) */
        #2;
        async_kill_n = 1'b0;
        #2;
        $display("G16_ASYNC: dk=0x%01x open=%0d kill=%0d", dk_vec, q_open, kill_latched);
        #2;
        async_kill_n = 1'b1; /* Glitch ends before any clock edge - must stay latched! */

        run_vec("G17", 1, 0, 0, 1, 1, 0, 32'h111, 32'hA011, 1, 1, 0,  32'sd110,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G18", 1, 1, 0, 1, 1, 0, 32'h112, 32'hA012, 1, 1, 0,  32'sd110,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);
        run_vec("G19", 1, 0, 0, 1, 1, 1, 32'h113, 32'hA013, 1, 1, 0,  32'sd110,  32'sd10, 32'sd10, 32'sd10, 0, 36'sd0,   36'sd20, 32'sd5);

        $finish;
    end
endmodule
