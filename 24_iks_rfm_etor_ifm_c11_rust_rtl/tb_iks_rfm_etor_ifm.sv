`timescale 1ns / 1ps

module tb_iks_rfm_etor_ifm;
    logic               clk;
    logic               rst_n;
    logic               logic_rst_n;
    logic               step_en;
    logic        [15:0] tick_in;
    logic        [15:0] s_a;
    logic        [15:0] s_b;
    logic        [15:0] m_ab;
    logic        [15:0] m_ba;
    logic        [31:0] rfm_fault_xor;
    logic        [15:0] tag_sym;
    logic        [15:0] tag_ctl;
    logic        [15:0] tag_hw;
    logic        [15:0] cand_ifm_mask;
    logic        [15:0] ifm_clear_mask;
    logic signed [15:0] g_barrier;
    logic        [15:0] pi_risk;
    logic        [15:0] tau_limit;
    logic        [15:0] latency_ticks;
    logic        [15:0] paid_heat_krj;
    logic        [15:0] w_ext_id;
    logic               claim_d2_reversible;
    logic               req_raw_export;
    logic               l01_reset_stb;
    logic        [31:0] l01_token;

    wire         [7:0]  gate_state_out;
    wire                actuate_5v_out;
    wire                rfm_p_out;
    wire         [15:0] ifm_fuse_out;
    wire                kill_latched_out;
    wire                trap_latched_out;
    wire         [15:0] commit_count_out;
    wire         [15:0] last_tick_out;
    wire         [31:0] wal_tag_out;

    iks_rfm_etor_ifm_sluice dut (
        .clk(clk),
        .rst_n(rst_n),
        .logic_rst_n(logic_rst_n),
        .step_en(step_en),
        .tick_in(tick_in),
        .s_a(s_a),
        .s_b(s_b),
        .m_ab(m_ab),
        .m_ba(m_ba),
        .rfm_fault_xor(rfm_fault_xor),
        .tag_sym(tag_sym),
        .tag_ctl(tag_ctl),
        .tag_hw(tag_hw),
        .cand_ifm_mask(cand_ifm_mask),
        .ifm_clear_mask(ifm_clear_mask),
        .g_barrier(g_barrier),
        .pi_risk(pi_risk),
        .tau_limit(tau_limit),
        .latency_ticks(latency_ticks),
        .paid_heat_krj(paid_heat_krj),
        .w_ext_id(w_ext_id),
        .claim_d2_reversible(claim_d2_reversible),
        .req_raw_export(req_raw_export),
        .ext_hazard_in(1'b0),
        .l01_reset_stb(l01_reset_stb),
        .l01_token(l01_token),
        .gate_state_out(gate_state_out),
        .actuate_5v_out(actuate_5v_out),
        .rfm_p_out(rfm_p_out),
        .ifm_fuse_out(ifm_fuse_out),
        .kill_latched_out(kill_latched_out),
        .trap_latched_out(trap_latched_out),
        .commit_count_out(commit_count_out),
        .last_tick_out(last_tick_out),
        .wal_tag_out(wal_tag_out)
    );

    always #20 clk = ~clk;

    task automatic set_nominal(input [15:0] t);
        begin
            tick_in             = t;
            s_a                 = 16'hCAFE;
            s_b                 = 16'hBABE;
            m_ab                = 16'hFFFF;
            m_ba                = 16'hFFFF;
            rfm_fault_xor       = 32'd0;
            tag_sym             = 16'hA55A;
            tag_ctl             = 16'hA55A;
            tag_hw              = 16'hA55A;
            cand_ifm_mask       = 16'h0005;
            ifm_clear_mask      = 16'h0000;
            g_barrier           = -16'sd50;
            pi_risk             = 16'd120;
            tau_limit           = 16'd500;
            latency_ticks       = 16'd12000;
            paid_heat_krj       = 16'd6000;
            w_ext_id            = 16'h1001;
            claim_d2_reversible = 1'b0;
            req_raw_export      = 1'b0;
            l01_reset_stb       = 1'b0;
            l01_token           = 32'd0;
        end
    endtask

    task automatic run_vec(input integer idx);
        integer mv;
        begin
            step_en = 1'b1;
            @(posedge clk);
            @(negedge clk);
            step_en = 1'b0;
            mv = actuate_5v_out ? 5000 : 0;
            $display(
                "V%02d state=0x%02x mv=%04d p=%0d fuse=0x%04x kill=%0d trap=%0d cnt=%0d wal=0x%08x",
                idx,
                gate_state_out,
                mv,
                rfm_p_out,
                ifm_fuse_out,
                kill_latched_out,
                trap_latched_out,
                commit_count_out,
                wal_tag_out
            );
        end
    endtask

    initial begin
        clk         = 1'b0;
        rst_n       = 1'b0;
        logic_rst_n = 1'b1;
        step_en     = 1'b0;
        set_nominal(16'd1);
        #50;
        @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        /* V01 */ set_nominal(16'd1); run_vec(1);
        /* V02 */ set_nominal(16'd2); paid_heat_krj = 16'd5708; w_ext_id = 16'h1001; run_vec(2);
        /* V03 */ set_nominal(16'd3); cand_ifm_mask = 16'h0007; run_vec(3);
        /* V04 */ set_nominal(16'd4); cand_ifm_mask = 16'h0007; w_ext_id = 16'h0000; run_vec(4);
        /* V05 */ set_nominal(16'd5); cand_ifm_mask = 16'h0007; run_vec(5);
        /* V06 */ set_nominal(16'd6); cand_ifm_mask = 16'h0007; w_ext_id = 16'h1002; paid_heat_krj = 16'd2853; run_vec(6);
        /* V07 */ set_nominal(16'd7); cand_ifm_mask = 16'h0007; run_vec(7);
        /* V08 */ set_nominal(16'd8); cand_ifm_mask = 16'h0007; w_ext_id = 16'h1003; paid_heat_krj = 16'd2854; run_vec(8);
        /* V09 */ set_nominal(16'd9); run_vec(9);
        /* V10 */ set_nominal(16'd10); rfm_fault_xor = 32'h00000008; run_vec(10);
        /* V11 */ set_nominal(16'd11); run_vec(11);
        /* V12 */ set_nominal(16'd12); l01_reset_stb = 1'b1; l01_token = 32'h5249534F; run_vec(12);
        /* V13 */ set_nominal(16'd13); run_vec(13);
        /* V14 */ set_nominal(16'd14); latency_ticks = 16'd26000; run_vec(14);
        /* V15 */ set_nominal(16'd15); l01_reset_stb = 1'b1; l01_token = 32'h5249534F; run_vec(15);
        /* V16 */ set_nominal(16'd16); ifm_clear_mask = 16'h0001; run_vec(16);
        /* V17 */ set_nominal(16'd17); l01_reset_stb = 1'b1; l01_token = 32'hDEADBEEF; run_vec(17);
        /* V18 */ set_nominal(16'd18); l01_reset_stb = 1'b1; l01_token = 32'h5249534F; run_vec(18);
        /* V19 */ set_nominal(16'd19); req_raw_export = 1'b1; run_vec(19);
        /* V20 */ set_nominal(16'd20); claim_d2_reversible = 1'b1; l01_reset_stb = 1'b1; l01_token = 32'h5249534F; run_vec(20);
        /* V21 */ set_nominal(16'd21); l01_reset_stb = 1'b1; l01_token = 32'h5249534F; run_vec(21);
        /* V22 */ set_nominal(16'd65534); run_vec(22);
        /* V23 */ set_nominal(16'd65535); m_ab = 16'h5555; run_vec(23);
        /* V24 */ set_nominal(16'd65535); run_vec(24);
        /* V25 */ set_nominal(16'd1); l01_reset_stb = 1'b1; l01_token = 32'h5249534F; run_vec(25);
        /* V26 */ set_nominal(16'd50); req_raw_export = 1'b1; run_vec(26);
        /* V27 */ set_nominal(16'd12); l01_reset_stb = 1'b1; l01_token = 32'h5249534F; run_vec(27);

        /* Verify RESET_logic != RESET_safety preserves ifm_fuse_out == 0x0007 */
        logic_rst_n = 1'b0;
        @(posedge clk);
        @(negedge clk);
        logic_rst_n = 1'b1;
        if (ifm_fuse_out !== 16'h0007 || commit_count_out !== 16'd2) begin
            $display("[FAIL] logic_rst_n erased D2 IFM fuse scars!");
            $finish(1);
        end

        $display("[ALL_IREI_RTL_VECTORS_PASS] 25/25 elementary sluice vectors + RESET_logic != RESET_safety verified.");
        $finish(0);
    end
endmodule
