`default_nettype none
`timescale 1ns/1ps

module tb_antiparallel_p_np_sluice;
    localparam [31:0] ANCHOR = 32'h4A7F219C;
    localparam [31:0] STEP_W = 32'h00A50F33;
    // Eksakte verdier for ANCHOR og STEP_W (beregnet av chi16):
    // POST_W = step_chi32(ANCHOR, STEP_W)
    // SYN_W  = syndrome_chi32(POST_W, STEP_W)

    function automatic [15:0] tb_chi16(input [15:0] x, input [15:0] k);
        reg [15:0] r2, r5, r11;
        begin
            r2  = {x[13:0], x[15:14]};
            r5  = {x[10:0], x[15:11]};
            r11 = {x[4:0],  x[15:5]};
            tb_chi16 = r2 ^ ((~r5) & r11) ^ k;
        end
    endfunction

    function automatic [31:0] tb_step_chi32(input [31:0] w_pre, input [31:0] s);
        reg [15:0] v0, u0;
        begin
            v0 = w_pre[31:16] ^ tb_chi16(w_pre[15:0] ^ s[15:0], 16'h9E37);
            u0 = w_pre[15:0]  ^ tb_chi16(v0 ^ s[31:16],         16'hA55A);
            tb_step_chi32 = {v0, u0};
        end
    endfunction

    function automatic [31:0] tb_syn_chi32(input [31:0] w_post, input [31:0] s);
        reg [15:0] lo, hi;
        begin
            lo = tb_chi16(w_post[15:0]  ^ s[31:16], 16'hC3A5);
            hi = tb_chi16(w_post[31:16] ^ s[15:0],  16'h5A3C);
            tb_syn_chi32 = {hi, lo};
        end
    endfunction

    function automatic [31:0] tb_mirror_chi32(input [31:0] x);
        reg [15:0] mv, mu, umid, vmid, lo1, hi1;
        begin
            mv   = x[31:16] ^ tb_chi16(x[15:0], 16'h9E37);
            mu   = x[15:0]  ^ tb_chi16(mv,      16'hA55A);
            umid = mu ^ 16'h5A3C;
            vmid = mv ^ 16'hA5C3;
            lo1  = umid ^ tb_chi16(vmid, 16'hA55A);
            hi1  = vmid ^ tb_chi16(lo1,  16'h9E37);
            tb_mirror_chi32 = {hi1, lo1};
        end
    endfunction

    reg         clk = 1'b0;
    reg         por_rst_n = 1'b1;
    reg         eval_valid = 1'b0;
    reg         ext_kill_in = 1'b0;
    reg         l01_key_raw = 1'b0;
    reg         diode_reverse_leak = 1'b0;
    reg         p_link_lock_ok = 1'b1;
    reg         np_valid = 1'b1;
    reg         p_valid = 1'b1;
    reg         np_claim_direct_open = 1'b0;
    reg         p_force_open_claim = 1'b0;
    reg         wal_committed = 1'b1;
    reg  [7:0]  np_slot_id = 8'd0;
    reg  [7:0]  np_trap_lim = 8'd2;
    reg  [7:0]  min_step_pop = 8'd2;
    reg  [7:0]  max_step_pop = 8'd12;
    reg  [15:0] lease_cycles = 16'd4;
    reg  [31:0] np_w_pre = ANCHOR;
    reg  [31:0] np_step = STEP_W;
    reg  [31:0] np_w_post = 32'd0;
    reg  [31:0] p_state_anchor = ANCHOR;
    reg  [31:0] p_target_syndrome = 32'd0;
    reg  [31:0] p_mirror_stamp = 32'd0;
    reg  [31:0] p_tof_ps = 32'd65000;
    reg  [31:0] p_max_tof_ps = 32'd133425;
    reg  [31:0] p_hard_kill_tof_ps = 32'd266850;
    reg  [31:0] seq_tick = 32'd0;
    reg  [31:0] cand_id = 32'd11;
    reg  [31:0] wit_id = 32'd707;

    wire [7:0]  state_out, pnp_dir_out;
    wire [31:0] pi_residual_out;
    wire [15:0] np_scar_mask_out;
    wire        actuate_5v;
    wire [15:0] voltage_mv_out;

    antiparallel_p_np_sluice dut (
        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid),
        .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw),
        .diode_reverse_leak(diode_reverse_leak), .p_link_lock_ok(p_link_lock_ok),
        .np_valid(np_valid), .p_valid(p_valid),
        .np_claim_direct_open(np_claim_direct_open), .p_force_open_claim(p_force_open_claim),
        .wal_committed(wal_committed),
        .np_slot_id(np_slot_id), .np_trap_lim(np_trap_lim),
        .min_step_pop(min_step_pop), .max_step_pop(max_step_pop),
        .lease_cycles(lease_cycles),
        .np_w_pre(np_w_pre), .np_step(np_step), .np_w_post(np_w_post),
        .p_state_anchor(p_state_anchor), .p_target_syndrome(p_target_syndrome),
        .p_mirror_stamp(p_mirror_stamp),
        .p_tof_ps(p_tof_ps), .p_max_tof_ps(p_max_tof_ps), .p_hard_kill_tof_ps(p_hard_kill_tof_ps),
        .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),
        .state_out(state_out), .pnp_dir_out(pnp_dir_out),
        .pi_residual_out(pi_residual_out), .np_scar_mask_out(np_scar_mask_out),
        .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)
    );

    reg  spi_sclk = 1'b0, spi_mosi = 1'b0, spi_cs_n = 1'b1;
    wire spi_miso, top_actuate_5v;
    antiparallel_p_np_spi_top u_top (
        .clk_24mhz(clk), .por_rst_n(por_rst_n), .ext_kill_in(ext_kill_in),
        .l01_key_raw(l01_key_raw), .spi_sclk(spi_sclk), .spi_mosi(spi_mosi),
        .spi_cs_n(spi_cs_n), .spi_miso(spi_miso), .actuate_5v(top_actuate_5v)
    );

    task step_clk;
        begin
            #5 clk = 1'b1;
            #5 clk = 1'b0;
        end
    endtask

    task spi_xfer_408(input [407:0] tx_frame, output [95:0] rx_miso);
        integer b;
        begin
            rx_miso = 96'd0;
            spi_cs_n = 1'b0;
            #2;
            for (b = 407; b >= 0; b = b - 1) begin
                spi_mosi = tx_frame[b];
                #2 spi_sclk = 1'b1;
                if (b >= 312) rx_miso[b - 312] = spi_miso;
                #2 spi_sclk = 1'b0;
            end
            step_clk(); step_clk(); step_clk();
            #2 spi_cs_n = 1'b1;
            step_clk(); step_clk(); step_clk(); step_clk(); step_clk();
        end
    endtask

    reg [31:0] post_calc, syn_calc, stamp1, stamp2;
    reg [95:0] miso_word;
    reg [407:0] spi_f1, spi_f2;

    initial begin
        post_calc = tb_step_chi32(ANCHOR, STEP_W);
        syn_calc  = tb_syn_chi32(post_calc, STEP_W);
        stamp1    = tb_mirror_chi32(post_calc ^ 32'd70000);
        stamp2    = tb_mirror_chi32(post_calc ^ 32'd70001);

        spi_f1 = {
            ANCHOR, STEP_W, post_calc,
            ANCHOR, syn_calc, stamp1,
            32'd65000, 32'd133425, 32'd266850,
            32'd70000,
            16'd11, 16'd707, 16'd8,
            8'd0, 8'd2, 8'd2, 8'd12,
            8'b0100_0111
        };
        spi_f2 = {
            ANCHOR, STEP_W, post_calc,
            ANCHOR, syn_calc, stamp2,
            32'd65000, 32'd133425, 32'd266850,
            32'd70001,
            16'd11, 16'd707, 16'd8,
            8'd0, 8'd2, 8'd2, 8'd12,
            8'b0100_0111
        };

        #1 por_rst_n = 1'b0;
        #4 por_rst_n = 1'b1;

        // A. SPI-topp hviler i kald HOLD (0x3C) og åpner OPEN etter 2 gyldige 408-bits rammer
        step_clk(); step_clk(); step_clk();
        spi_xfer_408(spi_f1, miso_word);
        if (miso_word[95:88] !== 8'h3C || top_actuate_5v !== 1'b0) begin
            $fatal(1, "SPI top failed cold-POR HOLD check: got %h", miso_word[95:88]);
        end
        spi_xfer_408(spi_f2, miso_word);
        if (top_actuate_5v !== 1'b1) begin
            $fatal(1, "SPI top failed 408-bit OPEN transition!");
        end

        // B. Kjerne: oppstarts-HOLD -> OPEN -> sub-syklus (< 1 clk) diode_reverse_leak kutt!
        por_rst_n = 1'b0; #2 por_rst_n = 1'b1;
        np_w_post = post_calc;
        p_target_syndrome = syn_calc;
        eval_valid = 1'b1;

        seq_tick = 32'd1;
        p_mirror_stamp = tb_mirror_chi32(post_calc ^ 32'd1);
        step_clk();
        if (state_out !== 8'h3C || actuate_5v !== 1'b0) $fatal(1, "Core boot HOLD failed");

        seq_tick = 32'd2;
        p_mirror_stamp = tb_mirror_chi32(post_calc ^ 32'd2);
        step_clk();
        if (state_out !== 8'hA5 || actuate_5v !== 1'b1 || voltage_mv_out !== 16'd5000) $fatal(1, "Core OPEN failed");

        // Sub-syklus (< 1 clk) kombinatorisk kutt på optisk diode-bakstrøm uten klokkeflanke!
        #1 diode_reverse_leak = 1'b1;
        #1;
        if (state_out !== 8'h00 || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
            $fatal(1, "Combinational sub-cycle diode_reverse_leak cut failed!");
        end

        $display("[TB C151 PASS] Core + 408-bit SPI top verified.");
        $finish;
    end
endmodule

`default_nettype wire
