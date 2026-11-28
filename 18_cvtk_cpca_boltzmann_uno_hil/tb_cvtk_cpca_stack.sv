`timescale 1ns/1ps

module tb_cvtk_cpca_stack;
    logic               clk = 1'b0;
    logic               rst_n = 1'b0;
    logic               eval_start = 1'b0;
    logic               async_kill_n = 1'b1;
    logic [31:0]        s_anchor, y_cand, q_key_pass1, q_key_pass2;
    logic signed [15:0] uncertainty_permille, irreversib_permille, capa_load_permille;
    logic [31:0]        witness_age_cycles;
    logic               symmetry_peer_equal, mandate_granted;
    logic [31:0]        action_id, witness_id;
    logic signed [15:0] u_nom, u_lo, u_hi, g_t, g_prev, beta, b_t, tau_hold, tau_kill;
    logic               l01_kill_reset, l01_trap_clear, inject_rail_fault;

    logic               eval_done;
    logic [7:0]         verdict_out;
    logic [3:0]         hpis_vec;
    logic signed [15:0] u_out;
    logic               q_open, kill_latched, trap_latched_out, cooling_active;
    logic [31:0]        wal_head, wal_count;

    cvtk_cpca_stack dut (
        .clk(clk), .rst_n(rst_n), .eval_start(eval_start), .async_kill_n(async_kill_n),
        .s_anchor(s_anchor), .y_cand(y_cand), .q_key_pass1(q_key_pass1), .q_key_pass2(q_key_pass2),
        .uncertainty_permille(uncertainty_permille), .irreversib_permille(irreversib_permille),
        .capa_load_permille(capa_load_permille), .witness_age_cycles(witness_age_cycles),
        .symmetry_peer_equal(symmetry_peer_equal), .mandate_granted(mandate_granted),
        .action_id(action_id), .witness_id(witness_id),
        .u_nom(u_nom), .u_lo(u_lo), .u_hi(u_hi), .g_t(g_t), .g_prev(g_prev),
        .beta(beta), .b_t(b_t), .tau_hold(tau_hold), .tau_kill(tau_kill),
        .l01_kill_reset(l01_kill_reset), .l01_trap_clear(l01_trap_clear),
        .inject_rail_fault(inject_rail_fault),
        .eval_done(eval_done), .verdict_out(verdict_out), .hpis_vec(hpis_vec),
        .u_out(u_out), .q_open(q_open), .kill_latched(kill_latched),
        .trap_latched_out(trap_latched_out), .cooling_active(cooling_active),
        .wal_head(wal_head), .wal_count(wal_count)
    );

    always #10 clk = ~clk;

    function automatic [3:0] sb4(input [3:0] nib);
        case (nib)
            4'h0: sb4 = 4'hC; 4'h1: sb4 = 4'h5; 4'h2: sb4 = 4'h6; 4'h3: sb4 = 4'hB;
            4'h4: sb4 = 4'h9; 4'h5: sb4 = 4'h0; 4'h6: sb4 = 4'hA; 4'h7: sb4 = 4'hD;
            4'h8: sb4 = 4'h3; 4'h9: sb4 = 4'hE; 4'hA: sb4 = 4'hF; 4'hB: sb4 = 4'h8;
            4'hC: sb4 = 4'h4; 4'hD: sb4 = 4'h7; 4'hE: sb4 = 4'h1; 4'hF: sb4 = 4'h2;
        endcase
    endfunction

    function automatic [15:0] f16(input [15:0] h, input [15:0] k);
        reg [15:0] x, s;
        begin
            x = h ^ k;
            s = {sb4(x[15:12]), sb4(x[11:8]), sb4(x[7:4]), sb4(x[3:0])};
            f16 = {s[12:0], s[15:13]} ^ {s[4:0], s[15:5]};
        end
    endfunction

    function automatic [31:0] nlk_inv(input [31:0] st, input [31:0] qk);
        reg [15:0] l0, r1, l2;
        begin
            l0 = st[31:16] ^ f16(st[15:0], qk[15:0]);
            r1 = st[15:0]  ^ f16(l0,       qk[31:16]);
            l2 = l0        ^ f16(r1,       qk[15:0]);
            nlk_inv = {l2, r1};
        end
    endfunction

    task set_nominal(input [31:0] act, input [31:0] wit, input signed [15:0] unom);
        begin
            s_anchor             = 32'hCAFE_12A5;
            q_key_pass1          = 32'h3141_5926;
            q_key_pass2          = 32'h3141_5926;
            y_cand               = nlk_inv(32'hCAFE_12A5, 32'h3141_5926);
            uncertainty_permille = 16'sd100;
            irreversib_permille  = 16'sd300;
            capa_load_permille   = 16'sd300;
            witness_age_cycles   = 32'd10;
            symmetry_peer_equal  = 1'b1;
            mandate_granted      = 1'b1;
            action_id            = act;
            witness_id           = wit;
            u_nom                = unom;
            u_lo                 = -16'sd4096;
            u_hi                 = 16'sd4096;
            g_t                  = -16'sd2048;
            g_prev               = -16'sd2304;
            beta                 = 16'sd4096;
            b_t                  = 16'sd1024;
            tau_hold             = 16'sd4096;
            tau_kill             = 16'sd2048;
            async_kill_n         = 1'b1;
            l01_kill_reset       = 1'b0;
            l01_trap_clear       = 1'b0;
            inject_rail_fault    = 1'b0;
        end
    endtask

    task run_frame(input [8*3-1:0] label);
        integer guard;
        begin
            @(negedge clk);
            eval_start = 1'b1;
            @(posedge clk);
            #2;
            eval_start = 1'b0;
            guard = 0;
            while (!eval_done && guard < 40) begin
                @(posedge clk);
                #2;
                guard = guard + 1;
            end
            $display("%0s: v=0x%02x hpis=0x%01x u=%0d open=%0d kill=%0d trap=%0d cool=%0d wal=0x%08x cnt=%0d",
                     label, verdict_out, hpis_vec, u_out,
                     q_open, kill_latched, trap_latched_out, cooling_active,
                     wal_head, wal_count);
        end
    endtask

    initial begin
        set_nominal(32'h0, 32'h0, 16'sd0);
        rst_n = 1'b0;
        @(posedge clk);
        @(posedge clk);
        #2;
        rst_n = 1'b1;

        set_nominal(32'h201, 32'hB001, 16'sd800);  run_frame("C01");
        set_nominal(32'h202, 32'hB002, 16'sd3000); run_frame("C02");
        set_nominal(32'h203, 32'hB003, 16'sd800);  witness_age_cycles = 32'd150; run_frame("C03");
        set_nominal(32'h204, 32'hB004, 16'sd800);  run_frame("C04");
        set_nominal(32'h205, 32'hB005, 16'sd800);  run_frame("C05");
        set_nominal(32'h206, 32'hB006, 16'sd0);    beta = 16'sd8192;  b_t = -16'sd1; run_frame("C06");
        set_nominal(32'h207, 32'hB007, 16'sd0);    beta = -16'sd8192; b_t = -16'sd1; run_frame("C07");
        set_nominal(32'h208, 32'hB008, 16'sd777);  beta = 16'sd0;     b_t = 16'sd500; run_frame("C08");
        set_nominal(32'h209, 32'hB009, 16'sd500);  y_cand = y_cand ^ 32'd1; run_frame("C09");
        set_nominal(32'h20A, 32'hB00A, 16'sd500);  l01_trap_clear = 1'b1; run_frame("C10");
        set_nominal(32'h20B, 32'hB00B, 16'sd500);  run_frame("C11");
        set_nominal(32'h20C, 32'hB00C, 16'sd500);  mandate_granted = 1'b0; run_frame("C12");
        set_nominal(32'h20D, 32'hB00D, 16'sd500);  uncertainty_permille = 16'sd400; irreversib_permille = 16'sd300; run_frame("C13");
        set_nominal(32'h20E, 32'hB00E, 16'sd500);  l01_kill_reset = 1'b1; run_frame("C14");
        set_nominal(32'h20F, 32'hB00F, 16'sd500);  run_frame("C15");
        set_nominal(32'h210, 32'hB010, 16'sd500);  l01_kill_reset = 1'b1; run_frame("C16");
        set_nominal(32'h211, 32'hB011, 16'sd600);  run_frame("C17");

        /* Mid-cycle hardware E-stop glitch between clock edges */
        #2;
        async_kill_n = 1'b0;
        #2;
        $display("C17_ASYNC: hpis=0x%01x u=%0d open=%0d kill=%0d cool=%0d",
                 hpis_vec, u_out, q_open, kill_latched, cooling_active);
        #2;
        async_kill_n = 1'b1;

        set_nominal(32'h212, 32'hB012, 16'sd600);  run_frame("C18");

        $finish;
    end
endmodule
