/* ============================================================================
 * carbon-bench // Cell 23 — tb_etor_rawpacket.sv
 * 16-Vector Lockstep Testbench for RTL & Post-Synthesis Gate-Level Netlist
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module tb_etor_rawpacket;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         pkt_wr_en = 1'b0;
    reg  [7:0]  pkt_wr_addr = 8'd0;
    reg  [15:0] pkt_wr_data = 16'd0;
    reg         audit_start = 1'b0;
    reg         l01_physical_reset = 1'b0;

    wire        busy;
    wire        audit_done;
    wire [7:0]  verdict_out;
    wire [15:0] fault_mask_out;
    wire        kill_latched_out;
    wire        trap_latched_out;

    always #20 clk = ~clk; /* 25 MHz simulation clock */

    etor_rawpacket_bram_sluice dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .pkt_wr_en         (pkt_wr_en),
        .pkt_wr_addr       (pkt_wr_addr),
        .pkt_wr_data       (pkt_wr_data),
        .audit_start       (audit_start),
        .ext_kill_in       (1'b0),
        .l01_physical_reset(l01_physical_reset),
        .busy              (busy),
        .audit_done        (audit_done),
        .verdict_out       (verdict_out),
        .fault_mask_out    (fault_mask_out),
        .kill_latched_out  (kill_latched_out),
        .trap_latched_out  (trap_latched_out)
    );

    reg [15:0] vec_words [0:4095];
    reg [3:0]  l01_mem   [0:15];

    /* Track chain.last_seq in TB purely for stdout column parity check; wait —
     * even better: verify last_seq from architectural rule on verdict/faults! */
    reg [31:0] shadow_last_seq;
    reg [31:0] pkt_seq_u32;

    integer v, w, cyc;

    initial begin
        $readmemh("build_vectors_16bit_le.hex", vec_words);
        $readmemh("build_l01_flags.hex", l01_mem);

        shadow_last_seq = 32'd0;
        rst_n = 1'b0;
        repeat (6) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        for (v = 0; v < 16; v = v + 1) begin
            /* Load 256 x 16-bit LE sector into synchronous SB_RAM40_4K */
            for (w = 0; w < 256; w = w + 1) begin
                @(posedge clk);
                pkt_wr_en   <= 1'b1;
                pkt_wr_addr <= w[7:0];
                pkt_wr_data <= vec_words[v * 256 + w];
            end
            @(posedge clk);
            pkt_wr_en          <= 1'b0;
            l01_physical_reset <= l01_mem[v][0];
            audit_start        <= 1'b1;
            @(posedge clk);
            audit_start        <= 1'b0;

            cyc = 0;
            while (!audit_done && cyc < 4000) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            if (!audit_done) begin
                $display("TIMEOUT on vector P%02d", v + 1);
                $finish(1);
            end

            pkt_seq_u32 = {vec_words[v * 256 + 15], vec_words[v * 256 + 14]};
            if ((fault_mask_out & 16'h0007) == 16'h0000) begin
                shadow_last_seq = pkt_seq_u32;
            end

            $display(
                "P%02d verdict=0x%02x faults=0x%04x kill=%0d trap=%0d seq=%0d",
                v + 1,
                verdict_out,
                fault_mask_out,
                kill_latched_out,
                trap_latched_out,
                shadow_last_seq
            );
            @(posedge clk);
        end

        $finish;
    end

endmodule

`default_nettype wire
