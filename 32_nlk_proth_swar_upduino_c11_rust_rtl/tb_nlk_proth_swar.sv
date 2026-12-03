/* ============================================================================
 * CARBON 140 — tb_nlk_proth_swar.sv
 * 36-Vector Canonical Parity Testbench (Behavioral RTL & Yosys Gate-Level)
 * + Cycle-1 0 mV Quench & 1-Cycle Mid-Eval ext_kill_in Verification
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_nlk_proth_swar;

    localparam [29:0] NLK_PROTH_P              = 30'd998244353;
    localparam [29:0] NLK_PROTH_W8             = 30'd372528824;
    localparam [63:0] NLK_LANDAUER_RJ_PER_BIT  = 64'd2652306;
    localparam [31:0] NLK_L01_TOKEN_MAGIC      = 32'h5249_534F;

    localparam [63:0] PRIMES_W0 = 64'h2820_8A20_A08A_28AC;
    localparam [63:0] PRIMES_W1 = 64'h8002_28A2_0208_8288;
    localparam [63:0] PRIMES_W2 = 64'h8028_2088_20A0_0A08;
    localparam [63:0] PRIMES_W3 = 64'h0802_8228_8008_00A2;

    reg          clk         = 1'b0;
    reg          rst_n       = 1'b0;
    reg          logic_rst_n = 1'b1;

    reg          eval_start    = 1'b0;
    reg          ext_kill_in   = 1'b0;
    reg          l01_reset_stb = 1'b0;
    reg  [31:0]  l01_token     = 32'd0;
    reg          selftest_ok   = 1'b0;
    reg          gap_mode      = 1'b0;

    reg  [29:0]  bf_u_in       = 30'd0;
    reg  [29:0]  bf_v_in       = 30'd0;
    reg  [29:0]  bf_w_in       = 30'd0;
    reg  [29:0]  cand_bf_u     = 30'd0;
    reg  [29:0]  cand_bf_v     = 30'd0;

    reg  [255:0] a_bits        = 256'd0;
    reg  [255:0] b_bits        = 256'd0;
    reg  [7:0]   probe_idx     = 8'd0;
    reg  [29:0]  ntt_conv_val  = 30'd0;
    reg  [29:0]  y_cand_conv   = 30'd0;

    reg  [31:0]  seq_num       = 32'd0;
    reg          meas_en       = 1'b0;
    reg          meas_stale    = 1'b0;
    reg  [31:0]  e_err         = 32'd0;
    reg  [31:0]  sigma_ref     = 32'd0;
    reg  [31:0]  bits_erased   = 32'd0;
    reg  [63:0]  q_diss_rj     = 64'd0;
    reg          hash_valid    = 1'b0;
    reg          wal_ready     = 1'b0;
    reg          crash_inject  = 1'b0;
    reg          l2_profile    = 1'b0;
    reg          hw_verified   = 1'b0;
    reg          ext_wit_ok    = 1'b0;
    reg  [15:0]  cand_tag      = 16'd0;
    reg  [15:0]  wit_tag       = 16'd0;

    wire         busy;
    wire         eval_done;
    wire [7:0]   gate_out;
    wire [7:0]   reason_out;
    wire [15:0]  u_act_mv_out;
    wire         kill_latched_out;
    wire         trap_latched_out;
    wire         monitor_coupled_out;
    wire         actuator_v_en_out;
    wire         boot_verified_out;
    wire [15:0]  commit_count_out;
    wire [15:0]  reset_epoch_out;
    wire [31:0]  y_out;
    wire [31:0]  bf_u_out;
    wire [31:0]  bf_v_out;
    wire [31:0]  seq_prev_out;
    wire [31:0]  wal_tag_out;
    wire [63:0]  parity_word_out;

    nlk_proth_swar_sluice dut (
        .clk                 (clk),
        .rst_n               (rst_n),
        .logic_rst_n         (logic_rst_n),
        .eval_start          (eval_start),
        .ext_kill_in         (ext_kill_in),
        .l01_reset_stb       (l01_reset_stb),
        .l01_token           (l01_token),
        .selftest_ok         (selftest_ok),
        .gap_mode            (gap_mode),
        .bf_u_in             (bf_u_in),
        .bf_v_in             (bf_v_in),
        .bf_w_in             (bf_w_in),
        .cand_bf_u           (cand_bf_u),
        .cand_bf_v           (cand_bf_v),
        .a_bits              (a_bits),
        .b_bits              (b_bits),
        .probe_idx           (probe_idx),
        .ntt_conv_val        (ntt_conv_val),
        .y_cand_conv         (y_cand_conv),
        .seq_num             (seq_num),
        .meas_en             (meas_en),
        .meas_stale          (meas_stale),
        .e_err               (e_err),
        .sigma_ref           (sigma_ref),
        .bits_erased         (bits_erased),
        .q_diss_rj           (q_diss_rj),
        .hash_valid          (hash_valid),
        .wal_ready           (wal_ready),
        .crash_inject        (crash_inject),
        .l2_profile          (l2_profile),
        .hw_verified         (hw_verified),
        .ext_wit_ok          (ext_wit_ok),
        .cand_tag            (cand_tag),
        .wit_tag             (wit_tag),
        .busy                (busy),
        .eval_done           (eval_done),
        .gate_out            (gate_out),
        .reason_out          (reason_out),
        .u_act_mv_out        (u_act_mv_out),
        .kill_latched_out    (kill_latched_out),
        .trap_latched_out    (trap_latched_out),
        .monitor_coupled_out (monitor_coupled_out),
        .actuator_v_en_out   (actuator_v_en_out),
        .boot_verified_out   (boot_verified_out),
        .commit_count_out    (commit_count_out),
        .reset_epoch_out     (reset_epoch_out),
        .y_out               (y_out),
        .bf_u_out            (bf_u_out),
        .bf_v_out            (bf_v_out),
        .seq_prev_out        (seq_prev_out),
        .wal_tag_out         (wal_tag_out),
        .parity_word_out     (parity_word_out)
    );

    always #5 clk = ~clk;

    function automatic [29:0] tb_mul_mod(input [29:0] a, input [29:0] b);
        reg [63:0] z;
        begin
            z = {34'd0, a} * {34'd0, b};
            tb_mul_mod = z % 64'd998244353;
        end
    endfunction

    function automatic [63:0] tb_bitrev64(input [63:0] w);
        integer i;
        begin
            for (i = 0; i < 64; i = i + 1) tb_bitrev64[i] = w[63 - i];
        end
    endfunction

    function automatic [29:0] tb_swar(input [255:0] aa, input [255:0] bb, input [7:0] idx, input gmode);
        integer k;
        reg [29:0] cnt;
        begin
            cnt = 30'd0;
            if (gmode) begin
                for (k = 0; k < 256; k = k + 1) begin
                    if ((k + idx < 256) && aa[k] && bb[k + idx]) cnt = cnt + 30'd1;
                end
            end else begin
                for (k = 0; k <= idx; k = k + 1) begin
                    if (aa[k] && bb[idx - k]) cnt = cnt + 30'd1;
                end
            end
            tb_swar = cnt;
        end
    endfunction

    task clear_inputs;
        begin
            ext_kill_in   = 1'b0;
            l01_reset_stb = 1'b0;
            l01_token     = 32'd0;
            selftest_ok   = 1'b0;
            gap_mode      = 1'b0;
            bf_u_in       = 30'd0;
            bf_v_in       = 30'd0;
            bf_w_in       = 30'd0;
            cand_bf_u     = 30'd0;
            cand_bf_v     = 30'd0;
            a_bits        = 256'd0;
            b_bits        = 256'd0;
            probe_idx     = 8'd0;
            ntt_conv_val  = 30'd0;
            y_cand_conv   = 30'd0;
            seq_num       = 32'd0;
            meas_en       = 1'b0;
            meas_stale    = 1'b0;
            e_err         = 32'd0;
            sigma_ref     = 32'd0;
            bits_erased   = 32'd0;
            q_diss_rj     = 64'd0;
            hash_valid    = 1'b0;
            wal_ready     = 1'b0;
            crash_inject  = 1'b0;
            l2_profile    = 1'b0;
            hw_verified   = 1'b0;
            ext_wit_ok    = 1'b0;
            cand_tag      = 16'd0;
            wit_tag       = 16'd0;
        end
    endtask

    task set_nominal(
        input [29:0] u,
        input [29:0] v,
        input [29:0] w,
        input [7:0]  p_idx,
        input        gmode,
        input [31:0] s_num
    );
        reg [29:0] vw, cu, cv, cc;
        begin
            clear_inputs();
            vw        = tb_mul_mod(v, w);
            cu        = ({1'b0, u} + {1'b0, vw} >= {1'b0, NLK_PROTH_P})
                      ? (u + vw - NLK_PROTH_P) : (u + vw);
            cv        = (u >= vw) ? (u - vw) : (u + NLK_PROTH_P - vw);
            gap_mode  = gmode;
            bf_u_in   = u;
            bf_v_in   = v;
            bf_w_in   = w;
            cand_bf_u = cu;
            cand_bf_v = cv;
            if (gmode) begin
                a_bits = {PRIMES_W3, PRIMES_W2, PRIMES_W1, PRIMES_W0};
                b_bits = {PRIMES_W3, PRIMES_W2, PRIMES_W1, PRIMES_W0};
            end else begin
                a_bits = {128'd0, PRIMES_W1, PRIMES_W0};
                b_bits = {128'd0, PRIMES_W1, PRIMES_W0};
            end
            probe_idx    = p_idx;
            cc           = tb_swar(a_bits, b_bits, p_idx, gmode);
            ntt_conv_val = cc;
            y_cand_conv  = cc;
            seq_num      = s_num;
            meas_en      = 1'b1;
            meas_stale   = 1'b0;
            e_err        = 32'd2;
            sigma_ref    = 32'd10;
            hash_valid   = 1'b1;
            wal_ready    = 1'b1;
            l2_profile   = 1'b1;
            hw_verified  = 1'b1;
            ext_wit_ok   = 1'b1;
            cand_tag     = 16'h0140;
            wit_tag      = 16'hBEEF;
        end
    endtask

    task set_l01(input [31:0] s_num, input st_ok);
        begin
            clear_inputs();
            l01_reset_stb = 1'b1;
            l01_token     = NLK_L01_TOKEN_MAGIC;
            selftest_ok   = st_ok;
            seq_num       = s_num;
        end
    endtask

    task run_step;
        integer guard;
        begin
            @(negedge clk);
            eval_start = 1'b1;
            @(posedge clk);
            #1;
            eval_start = 1'b0;
            /* Verify cycle-1 0 mV quench whenever busy */
            if (busy && (u_act_mv_out != 16'd0 || gate_out == 8'hA5)) begin
                $fatal(1, "Cycle-1 0 mV quench failed!");
            end
            guard = 0;
            while (!eval_done && busy) begin
                @(posedge clk);
                #1;
                if (busy && (u_act_mv_out != 16'd0)) begin
                    $fatal(1, "Mid-eval 0 mV invariant violated!");
                end
                guard = guard + 1;
                if (guard > 32) $fatal(1, "Timeout waiting for eval_done!");
            end
        end
    endtask

    task pulse_warm_reset;
        begin
            @(negedge clk);
            logic_rst_n = 1'b0;
            @(posedge clk);
            #1;
            logic_rst_n = 1'b1;
            @(posedge clk);
            #1;
        end
    endtask

    task print_vec(input integer idx);
        begin
            $display("VEC %02d: %016X:0x%02X:0x%02X:%0d:%0d:%09d:%09d",
                     idx, parity_word_out, gate_out, reason_out,
                     u_act_mv_out, y_out, bf_u_out, bf_v_out);
        end
    endtask

    initial begin
        rst_n       = 1'b0;
        logic_rst_n = 1'b1;
        #25;
        rst_n       = 1'b1;
        #15;

        set_nominal(NLK_PROTH_P - 30'd1, NLK_PROTH_P - 30'd1, NLK_PROTH_P - 30'd1, 8'd30, 1'b0, 32'd1);
        run_step(); print_vec(1);

        set_nominal(NLK_PROTH_P - 30'd1, NLK_PROTH_P - 30'd1, NLK_PROTH_P - 30'd1, 8'd30, 1'b0, 32'd2);
        run_step(); print_vec(2);

        set_nominal(30'd123456789, 30'd876543210, NLK_PROTH_W8, 8'd63, 1'b0, 32'd3);
        run_step(); print_vec(3);

        set_nominal(30'd555555555, 30'd777777777, NLK_PROTH_P - 30'd2, 8'd127, 1'b0, 32'd4);
        run_step(); print_vec(4);

        set_nominal(30'd0, NLK_PROTH_P - 30'd1, NLK_PROTH_W8, 8'd128, 1'b0, 32'd5);
        run_step(); print_vec(5);

        set_nominal(30'd314159265, 30'd271828182, NLK_PROTH_W8, 8'd2, 1'b1, 32'd6);
        run_step(); print_vec(6);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd6, 1'b1, 32'd7);
        run_step(); print_vec(7);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd8);
        a_bits[128] = 1'b1;
        run_step(); print_vec(8);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd9);
        run_step(); print_vec(9);

        pulse_warm_reset();
        print_vec(10);

        set_l01(32'd10, 1'b0);
        run_step(); print_vec(11);

        selftest_ok = 1'b1; seq_num = 32'd11;
        run_step(); print_vec(12);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd11);
        run_step(); print_vec(13);

        set_l01(32'd7, 1'b1);
        run_step(); print_vec(14);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd11);
        run_step();
        set_l01(32'd12, 1'b1);
        run_step(); print_vec(15);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd13);
        bf_u_in = NLK_PROTH_P;
        run_step(); print_vec(16);

        set_l01(32'd14, 1'b1);
        run_step();
        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd15);
        cand_bf_v = cand_bf_v ^ 30'd1;
        run_step(); print_vec(17);

        set_l01(32'd16, 1'b1);
        run_step();
        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd17);
        ntt_conv_val = ntt_conv_val + 30'd1;
        run_step(); print_vec(18);

        set_l01(32'd18, 1'b1);
        run_step();
        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd19);
        bits_erased = 32'd3;
        q_diss_rj   = 64'd3 * NLK_LANDAUER_RJ_PER_BIT - 64'd1;
        run_step(); print_vec(19);

        set_l01(32'd20, 1'b1);
        run_step();
        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd21);
        meas_en = 1'b1; sigma_ref = 32'd0;
        run_step(); print_vec(20);

        set_l01(32'd22, 1'b1);
        ext_kill_in = 1'b1;
        run_step(); print_vec(21);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd22);
        run_step();
        set_l01(32'd23, 1'b1);
        run_step();
        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd24);
        run_step(); print_vec(22);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd25);
        bits_erased = 32'd3;
        q_diss_rj   = 64'd3 * NLK_LANDAUER_RJ_PER_BIT;
        run_step(); print_vec(23);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd26);
        wit_tag = cand_tag;
        run_step(); print_vec(24);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd26);
        wit_tag = 16'd0;
        run_step(); print_vec(25);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd26);
        hw_verified = 1'b0;
        run_step(); print_vec(26);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd26);
        wal_ready = 1'b0;
        run_step(); print_vec(27);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd26);
        e_err = 32'd9; sigma_ref = 32'd10;
        run_step(); print_vec(28);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd26);
        crash_inject = 1'b1;
        run_step(); print_vec(29);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd27);
        run_step(); print_vec(30);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd28);
        e_err = 32'd15001; sigma_ref = 32'd10000;
        run_step(); print_vec(31);

        set_l01(32'd29, 1'b1);
        run_step();
        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd30);
        run_step();
        set_nominal(30'd42, 30'd137, NLK_PROTH_W8, 8'd210, 1'b0, 32'd31);
        run_step(); print_vec(32);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd32);
        meas_en = 1'b0;
        run_step(); print_vec(33);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd32);
        e_err = 32'h0100_0000; sigma_ref = 32'h1000_0000;
        run_step(); print_vec(34);

        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd33);
        e_err = 32'h1800_0001; sigma_ref = 32'h1000_0000;
        run_step(); print_vec(35);

        set_l01(32'd34, 1'b1);
        run_step();
        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd35);
        bf_u_in = 30'h3FFF_FFFF; bf_v_in = 30'h3FFF_FFFF; bf_w_in = 30'h3FFF_FFFF;
        run_step(); print_vec(36);

        /* Extra hardware assertion: 1-cycle mid-evaluation ext_kill_in abort */
        set_nominal(30'd10, 30'd20, NLK_PROTH_W8, 8'd30, 1'b0, 32'd36);
        @(negedge clk);
        eval_start = 1'b1;
        @(posedge clk); #1; eval_start = 1'b0;
        @(posedge clk); #1;
        if (!busy) $fatal(1, "Expected busy mid-evaluation!");
        @(negedge clk);
        ext_kill_in = 1'b1;
        #1;
        if (u_act_mv_out != 16'd0) $fatal(1, "0-ns combinational u_act_mv_out cut failed!");
        @(posedge clk); #1;
        ext_kill_in = 1'b0;
        if (busy || !kill_latched_out || gate_out != 8'h00) begin
            $fatal(1, "Mid-eval 1-cycle ext_kill_in abort failed!");
        end

        $finish;
    end

endmodule
`default_nettype wire
