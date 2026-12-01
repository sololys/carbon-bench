/* ============================================================================
 * carbon-bench // Cell 22 — dw3000_l3_gate.sv
 * Synthesizable SystemVerilog RTL for Lattice iCE40UP5K-SG48 @ 24.00 MHz
 * Qorvo DW3000 (63.8976 GHz, 15.65 ps/tick) Relativistic Consequence Sluice
 *
 * Cycle-exact bit parity (XOR == 0) with dw3000_l3_gate.h & dw3000_l3_gate.rs:
 *   - 40-bit modulo subtraction ((t_rx - t_tx) & 40'hFF_FFFF_FFFF)
 *   - Fixed hardware turnaround subtraction (underflow or zero-ToF -> KILL)
 *   - 20.00 m one-way radius = 40.00 m RTT = 8525 ticks @ 63.8976 GHz
 *   - Monotonic 48-bit epoch + explicit non-zero w_ext_tag (W_ext != empty)
 *   - Two-step safety-relay recovery TRAP/KILL -> HOLD (0x3C) -> OPEN (0xA5)
 *     gated by physical Level 01 key input (eliminates NBA overwrite bug!)
 *   - Monotonic integer cycle lease (LEASE_TIMEOUT_CYCLES) + spi_frame_err
 *     immediate revoke to HOLD (0x3C) + hardware async_kill_n E-stop
 *   - Zero DSP (0 / 8 SB_MAC16), zero float
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module dw3000_l3_gate #(
    parameter logic [39:0] MIN_FLIGHT_TICKS     = 40'd1,
    parameter logic [39:0] MAX_FLIGHT_TICKS     = 40'd8525,     // 20.00 m radius (40.00 m RTT)
    parameter logic [39:0] T_TURNAROUND_TICKS   = 40'd19169280, // 300.000 us fixed HW turnaround
    parameter logic [23:0] LEASE_TIMEOUT_CYCLES = 24'd2400000   // 100.000 ms @ 24.00 MHz
) (
    input  wire         clk_24mhz,
    input  wire         rst_n,

    // Synchronized control & physical Level 01 safety inputs
    input  wire         measurement_valid,
    input  wire         spi_frame_err,
    input  wire         async_kill_n,
    input  wire         l01_hw_key_clear,
    input  wire         key_clear_req,

    // Raw 40-bit DW3000 timestamps (63.8976 GHz integer ticks)
    input  wire [39:0]  t_tx_ticks,
    input  wire [39:0]  t_rx_ticks,

    // Phase A (IEEE 802.15.4z STS) & Phase B (Ed25519 / Noise + Epoch + W_ext)
    input  wire         sts_auth_ok,
    input  wire         phase_b_sig_ok,
    input  wire [47:0]  epoch_in,
    input  wire [7:0]   w_ext_tag,

    // Registered consequence outputs & MISO telemetry
    output logic        open_out,
    output logic        kill_active_out,
    output logic        trap_latched_out,
    output logic [7:0]  verdict_out,
    output logic [39:0] net_flight_ticks_out,
    output logic [47:0] last_epoch_out,
    output logic [31:0] valid_frame_cnt_out
);

    localparam logic [7:0] VERDICT_KILL = 8'h00;
    localparam logic [7:0] VERDICT_HOLD = 8'h3C;
    localparam logic [7:0] VERDICT_TRAP = 8'h5A;
    localparam logic [7:0] VERDICT_OPEN = 8'hA5;

    logic [23:0] lease_cnt;

    // 1. Single-carry-chain 3:2 Carry-Save Adder (CSA) in Z / 2^40 Z for >28 MHz STA!
    //    Ring bijection theorem (for T_TURN + MAX < 2^40):
    //      d_ring = (t_rx - t_tx - T_TURN) mod 2^40
    //             = (t_rx + ~t_tx + (40'd1 - T_TURN)) mod 2^40
    //    Whenever raw_rtt < T_TURN (underflow), d_ring >= 2^40 - T_TURN >> MAX_FLIGHT_TICKS.
    //    Hence (!underflow && MIN <= net_flight <= MAX) <=> (MIN <= d_ring <= MAX)!
    localparam logic [39:0] K_CSA = 40'd1 - T_TURNAROUND_TICKS;
    wire [39:0] inv_tx    = ~t_tx_ticks;
    wire [39:0] csa_sum   = t_rx_ticks ^ inv_tx ^ K_CSA;
    wire [39:0] csa_carry = (t_rx_ticks & inv_tx) | (t_rx_ticks & K_CSA) | (inv_tx & K_CSA);
    wire [39:0] d_ring    = csa_sum + {csa_carry[38:0], 1'b0};

    // Single 40-bit 3:2 CSA + parallel split 20+20 underflow check (eliminates 2nd 40-bit carry chain!)
    localparam logic [39:0] UNDERFLOW_LIM = 40'd0 - T_TURNAROUND_TICKS;
    wire        uf_hi_gt         = (d_ring[39:20] >  UNDERFLOW_LIM[39:20]);
    wire        uf_hi_eq         = (d_ring[39:20] == UNDERFLOW_LIM[39:20]);
    wire        uf_lo_ge         = (d_ring[19:0]  >= UNDERFLOW_LIM[19:0]);
    wire        underflow_fault  = uf_hi_gt || (uf_hi_eq && uf_lo_ge);
    wire [39:0] net_flight_ticks = underflow_fault ? 40'd0 : d_ring;

    wire d_upper_zero = (d_ring[39:14] == 26'd0);
    wire d_in_band    = d_upper_zero &&
                        (d_ring[13:0] >= MIN_FLIGHT_TICKS[13:0]) &&
                        (d_ring[13:0] <= MAX_FLIGHT_TICKS[13:0]);

    // Split 48-bit epoch comparison into TWO PARALLEL 24-bit halves (halves carry chain!)
    wire ep_hi_gt = (epoch_in[47:24] >  last_epoch_out[47:24]);
    wire ep_hi_eq = (epoch_in[47:24] == last_epoch_out[47:24]);
    wire ep_lo_gt = (epoch_in[23:0]  >  last_epoch_out[23:0]);
    wire pre_ep_w = (ep_hi_gt || (ep_hi_eq && ep_lo_gt)) && (w_ext_tag != 8'h00);

    wire hard_kill_cond = !(sts_auth_ok && phase_b_sig_ok && d_in_band);
    wire dual_clear_cmd = measurement_valid && l01_hw_key_clear && key_clear_req && pre_ep_w;

    always_ff @(posedge clk_24mhz or negedge rst_n) begin
        if (!rst_n) begin
            last_epoch_out       <= 48'd0;
            open_out             <= 1'b0;
            kill_active_out      <= 1'b0;
            trap_latched_out     <= 1'b0;
            verdict_out          <= VERDICT_HOLD;
            net_flight_ticks_out <= 40'd0;
            lease_cnt            <= 24'd0;
            valid_frame_cnt_out  <= 32'd0;
        end else if (!async_kill_n) begin
            // Priority 1: Hardware copper E-stop severs actuation & latches KILL
            open_out         <= 1'b0;
            kill_active_out  <= 1'b1;
            trap_latched_out <= 1'b1;
            lease_cnt        <= 24'd0;
            verdict_out      <= VERDICT_KILL;
            if (measurement_valid) begin
                net_flight_ticks_out <= net_flight_ticks;
            end
        end else if (l01_hw_key_clear) begin
            // Priority 2: Physical Level 01 key held -> disarm to HOLD (0x3C), inhibit OPEN
            if (measurement_valid) begin
                valid_frame_cnt_out  <= valid_frame_cnt_out + 32'd1;
                net_flight_ticks_out <= net_flight_ticks;
            end
            if (measurement_valid && hard_kill_cond) begin
                open_out         <= 1'b0;
                kill_active_out  <= 1'b1;
                trap_latched_out <= 1'b1;
                lease_cnt        <= 24'd0;
                verdict_out      <= VERDICT_KILL;
            end else if (dual_clear_cmd) begin
                open_out         <= 1'b0;
                kill_active_out  <= 1'b0;
                trap_latched_out <= 1'b0;
                lease_cnt        <= 24'd0;
                verdict_out      <= VERDICT_HOLD;
            end else begin
                open_out    <= 1'b0;
                lease_cnt   <= 24'd0;
                verdict_out <= trap_latched_out ? VERDICT_TRAP : VERDICT_HOLD;
            end
        end else if (measurement_valid) begin
            // Priority 3: Complete CRC-verified SPI measurement frame
            valid_frame_cnt_out  <= valid_frame_cnt_out + 32'd1;
            net_flight_ticks_out <= net_flight_ticks;

            if (trap_latched_out) begin
                open_out         <= 1'b0;
                kill_active_out  <= 1'b1;
                trap_latched_out <= 1'b1;
                lease_cnt        <= 24'd0;
                verdict_out      <= VERDICT_TRAP;
            end else if (hard_kill_cond) begin
                open_out         <= 1'b0;
                kill_active_out  <= 1'b1;
                trap_latched_out <= 1'b1;
                lease_cnt        <= 24'd0;
                verdict_out      <= VERDICT_KILL;
            end else if (!pre_ep_w) begin
                open_out        <= 1'b0;
                kill_active_out <= 1'b0;
                lease_cnt       <= 24'd0;
                verdict_out     <= VERDICT_HOLD;
            end else begin
                open_out          <= 1'b1;
                kill_active_out   <= 1'b0;
                last_epoch_out    <= epoch_in;
                lease_cnt         <= (LEASE_TIMEOUT_CYCLES == 24'd0) ? 24'd1 : LEASE_TIMEOUT_CYCLES;
                verdict_out       <= VERDICT_OPEN;
            end
        end else if (spi_frame_err) begin
            // Priority 4: Corrupted/truncated SPI frame immediately revokes OPEN -> HOLD
            open_out  <= 1'b0;
            lease_cnt <= 24'd0;
            if (!trap_latched_out) begin
                kill_active_out <= 1'b0;
                verdict_out     <= VERDICT_HOLD;
            end
        end else if (open_out) begin
            // Priority 5: Monotonic cycle lease countdown prevents stuck-OPEN on cable cut
            if (lease_cnt <= 24'd1) begin
                lease_cnt   <= 24'd0;
                open_out    <= 1'b0;
                verdict_out <= VERDICT_HOLD;
            end else begin
                lease_cnt <= lease_cnt - 24'd1;
            end
        end
    end

endmodule
`default_nettype wire
