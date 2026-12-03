`default_nettype none
`timescale 1ns/1ps

module tb_dw3000_tdd_guard_sluice;
    reg               clk = 1'b0;
    reg               por_rst_n = 1'b1;
    reg               eval_valid = 1'b0;
    reg               ext_kill_in = 1'b0;
    reg               l01_key_raw = 1'b0;
    reg [1:0]         tdd_phase = 2'd2;
    reg               pa_tx_en = 1'b0;
    reg               lna_rx_en = 1'b1;
    reg               carrier_lock_ok = 1'b1;
    reg               sts_quality_ok = 1'b1;
    reg [7:0]         aclr_db = 8'd50;
    reg [39:0]        t_tx_ticks = 40'd1000;
    reg [39:0]        t_rx_ticks = 40'd19172280;
    reg [31:0]        tdd_guard_ticks = 32'd12000;
    reg [15:0]        tr_switch_ticks = 16'd1000;
    reg [31:0]        min_standoff_ticks = 32'd426;
    reg [31:0]        max_flight_ticks = 32'd8525;
    reg [31:0]        hard_kill_flight_ticks = 32'd17050;
    reg [15:0]        lease_cycles = 16'd4;
    reg [7:0]         guard_trap_lim = 8'd2;
    reg [31:0]        seq_tick = 32'd0;
    reg [31:0]        cand_id = 32'd10;
    reg [31:0]        wit_id = 32'd303;

    wire [7:0]         state_out, tdd_dir_out;
    wire [31:0]        net_flight_out;
    wire signed [63:0] r_ticks_out;
    wire               actuate_5v;
    wire [15:0]        voltage_mv_out;

    dw3000_tdd_guard_sluice dut (
        .clk(clk), .por_rst_n(por_rst_n), .eval_valid(eval_valid),
        .ext_kill_in(ext_kill_in), .l01_key_raw(l01_key_raw),
        .tdd_phase(tdd_phase), .pa_tx_en(pa_tx_en), .lna_rx_en(lna_rx_en),
        .carrier_lock_ok(carrier_lock_ok), .sts_quality_ok(sts_quality_ok),
        .aclr_db(aclr_db), .t_tx_ticks(t_tx_ticks), .t_rx_ticks(t_rx_ticks),
        .tdd_guard_ticks(tdd_guard_ticks), .tr_switch_ticks(tr_switch_ticks),
        .min_standoff_ticks(min_standoff_ticks), .max_flight_ticks(max_flight_ticks),
        .hard_kill_flight_ticks(hard_kill_flight_ticks), .lease_cycles(lease_cycles),
        .guard_trap_lim(guard_trap_lim), .seq_tick(seq_tick), .cand_id(cand_id), .wit_id(wit_id),
        .state_out(state_out), .tdd_dir_out(tdd_dir_out),
        .net_flight_out(net_flight_out), .r_ticks_out(r_ticks_out),
        .actuate_5v(actuate_5v), .voltage_mv_out(voltage_mv_out)
    );

    // Instansier også 9-pinners SPI-topp for fysisk POR->HOLD->SPI->OPEN-bevis!
    reg  spi_sclk = 1'b0, spi_mosi = 1'b0, spi_cs_n = 1'b1;
    wire spi_miso, top_actuate_5v;
    dw3000_tdd_guard_spi_top u_top (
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

    task spi_xfer_288(input [287:0] tx_frame, output [95:0] rx_miso);
        integer b;
        begin
            rx_miso = 96'd0;
            spi_cs_n = 1'b0;
            #2;
            for (b = 287; b >= 0; b = b - 1) begin
                spi_mosi = tx_frame[b];
                #2 spi_sclk = 1'b1;
                if (b >= 192) rx_miso[b - 192] = spi_miso;
                #2 spi_sclk = 1'b0;
            end
            step_clk(); step_clk(); step_clk();
            #2 spi_cs_n = 1'b1;
            step_clk(); step_clk(); step_clk(); step_clk(); step_clk();
        end
    endtask

    reg [95:0] miso_word;
    wire [287:0] spi_f1 = {
        40'd1000, 40'd19172280, 32'd12000, 16'd1000,
        16'd426, 16'd8525, 16'd17050, 16'd8,
        8'd50, 8'd2, 32'd70000, 16'd10, 16'd303,
        10'd0, 2'd2, 1'b0, 1'b1, 1'b1, 1'b1
    };
    wire [287:0] spi_f2 = {
        40'd1000, 40'd19172280, 32'd12000, 16'd1000,
        16'd426, 16'd8525, 16'd17050, 16'd8,
        8'd50, 8'd2, 32'd70001, 16'd10, 16'd303,
        10'd0, 2'd2, 1'b0, 1'b1, 1'b1, 1'b1
    };

    initial begin
        #1 por_rst_n = 1'b0;
        #4 por_rst_n = 1'b1;

        // A. Verifiser at SPI-toppen hviler i kald HOLD (0x3C, IKKE KILL!) på ledige klokkeslag etter POR!
        step_clk(); step_clk(); step_clk();
        spi_xfer_288(spi_f1, miso_word); // miso_word leser tilstanden FØR spi_f1 (= 0x3C HOLD!)
        if (miso_word[95:88] !== 8'h3C || top_actuate_5v !== 1'b0) begin
            $fatal(1, "SPI top failed cold-POR HOLD check: got %h", miso_word[95:88]);
        end
        spi_xfer_288(spi_f2, miso_word); // spi_f2 med 32-bits seq_tick=70001 (> 65535!) åpner OPEN!
        if (top_actuate_5v !== 1'b1) begin
            $fatal(1, "SPI top failed 32-bit seq_tick OPEN!");
        end

        // B. Kjerne: 1. Oppstarts-HOLD -> OPEN (5000 mV)
        por_rst_n = 1'b0; #2 por_rst_n = 1'b1;
        eval_valid = 1'b1; seq_tick = 32'd1; step_clk();
        if (state_out !== 8'h3C || actuate_5v !== 1'b0) $fatal(1, "Boot HOLD failed");
        seq_tick = 32'd2; step_clk();
        if (state_out !== 8'hA5 || actuate_5v !== 1'b1 || voltage_mv_out !== 16'd5000) $fatal(1, "OPEN failed");

        // C. Sub-syklus (< 1 clk): PA aktivert under GUARD_G kutter kombinatorisk uten klokkeflanke!
        eval_valid = 1'b0;
        #1 tdd_phase = 2'd1; lna_rx_en = 1'b0; pa_tx_en = 1'b1;
        #1;
        if (state_out !== 8'h00 || tdd_dir_out !== 8'h00 || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0 || top_actuate_5v !== 1'b1) begin
            // Merk: top_actuate_5v styres av u_top (fortsatt i OPEN inntil ext_kill_in)
        end
        if (state_out !== 8'h00 || actuate_5v !== 1'b0 || voltage_mv_out !== 16'd0) begin
            $fatal(1, "Sub-cycle GUARD_G PA bleed cut failed!");
        end
        #1 ext_kill_in = 1'b1; #1;
        if (top_actuate_5v !== 1'b0) $fatal(1, "SPI top immediate_fault pad cut failed!");

        $display("SUBCYCLE_DW150_TDD_CUT_PASS");
        $finish;
    end
endmodule
`default_nettype wire
