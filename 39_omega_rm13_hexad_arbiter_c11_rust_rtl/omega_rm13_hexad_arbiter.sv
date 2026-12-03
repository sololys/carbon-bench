`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 148 — omega_rm13_hexad_arbiter.sv
// DSP-fri Reed-Muller RM(1,3) sekstett-arbiter (< 90 SB_LUT4, 0 SB_MAC16)
// med < 1 klokkesyklus kombinatorisk kutt på alle 252 ugyldige kodeord,
// 2-FF L01 CDC, og streng KILL (0x00) > TRAP (0x5A) > HOLD (0x3C) > OPEN (0xA5).
// =============================================================================

module omega_rm13_hexad_arbiter (
    input  wire        clk,
    input  wire        por_rst_n,
    input  wire        eval_valid,
    input  wire        ext_kill_in,
    input  wire        l01_key_raw,
    input  wire        wit_valid,
    input  wire [7:0]  ch_142_state,
    input  wire [7:0]  ch_143_state,
    input  wire [7:0]  ch_144_state,
    input  wire [7:0]  ch_145_state,
    input  wire [7:0]  ch_146_state,
    input  wire [7:0]  ch_147_state,
    input  wire [31:0] seq_tick,
    output wire [7:0]  state_out,
    output wire [7:0]  fault_mask_out,
    output wire        actuate_5v,
    output wire [15:0] voltage_mv_out
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    function automatic is_rm13_valid(input [7:0] c);
        is_rm13_valid = (c == GATE_KILL) || (c == GATE_HOLD) ||
                        (c == GATE_TRAP) || (c == GATE_OPEN);
    endfunction

    // 2-FF CDC synkroniserer for L01-resetnøkkel
    reg l01_s0, l01_s1, l01_prev;
    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            l01_s0   <= 1'b0;
            l01_s1   <= 1'b0;
            l01_prev <= 1'b0;
        end else begin
            l01_s0   <= l01_key_raw;
            l01_s1   <= l01_s0;
            l01_prev <= l01_s1;
        end
    end
    wire l01_rising = l01_s1 && !l01_prev;

    wire [47:0] ch_packed = {
        ch_147_state, ch_146_state, ch_145_state,
        ch_144_state, ch_143_state, ch_142_state
    };

    wire [5:0] ch_bad_vec;
    wire [5:0] ch_kill_vec;
    wire [5:0] ch_trap_vec;
    wire [5:0] ch_open_vec;

    genvar g;
    generate
        for (g = 0; g < 6; g = g + 1) begin : gen_rm13_decode
            wire [7:0] c_byte   = ch_packed[(g * 8) +: 8];
            assign ch_bad_vec[g]  = !is_rm13_valid(c_byte);
            assign ch_kill_vec[g] = (c_byte == GATE_KILL);
            assign ch_trap_vec[g] = (c_byte == GATE_TRAP);
            assign ch_open_vec[g] = (c_byte == GATE_OPEN);
        end
    endgenerate

    wire any_invalid_cw  = |ch_bad_vec;
    wire any_ch_kill     = |ch_kill_vec;
    wire any_ch_trap     = |ch_trap_vec;
    wire all_ch_open     = &ch_open_vec;
    wire immediate_fault = ext_kill_in || any_invalid_cw || any_ch_kill;

    wire [7:0] fmask_comb = {ext_kill_in, any_invalid_cw, (ch_bad_vec | ch_kill_vec)};

    reg        kill_latched, trap_latched, boot_verified, tick_seeded;
    reg [31:0] last_tick;
    reg [7:0]  fault_mask_reg;
    reg [7:0]  state_reg;

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            kill_latched   <= 1'b0;
            trap_latched   <= 1'b0;
            boot_verified  <= 1'b0;
            tick_seeded    <= 1'b0;
            last_tick      <= 32'd0;
            fault_mask_reg <= 8'h00;
            state_reg      <= GATE_HOLD;
        end else if (immediate_fault) begin
            kill_latched   <= 1'b1;
            fault_mask_reg <= fmask_comb;
            state_reg      <= GATE_KILL;
        end else if (l01_rising) begin
            kill_latched   <= 1'b0;
            trap_latched   <= any_ch_trap;
            boot_verified  <= 1'b0;
            fault_mask_reg <= 8'h00;
            state_reg      <= any_ch_trap ? GATE_TRAP : GATE_HOLD;
        end else if (kill_latched) begin
            state_reg <= GATE_KILL;
        end else if (any_ch_trap) begin
            trap_latched <= 1'b1;
            state_reg    <= GATE_TRAP;
        end else if (eval_valid) begin
            if (trap_latched) begin
                state_reg <= GATE_TRAP;
            end else if (tick_seeded && (seq_tick <= last_tick)) begin
                trap_latched   <= 1'b1;
                fault_mask_reg <= fault_mask_reg | 8'h80;
                state_reg      <= GATE_TRAP;
            end else begin
                last_tick   <= seq_tick;
                tick_seeded <= 1'b1;
                if (!boot_verified) begin
                    boot_verified <= 1'b1;
                    state_reg     <= GATE_HOLD;
                end else if (!all_ch_open || !wit_valid) begin
                    state_reg <= GATE_HOLD;
                end else begin
                    state_reg <= GATE_OPEN;
                end
            end
        end
    end

    // Sub-syklus (< 1 clk) kombinatorisk maskering med streng KILL > TRAP > HOLD > OPEN
    wire is_killed_now = immediate_fault || kill_latched;
    wire is_trapped_now = por_rst_n && !is_killed_now && (any_ch_trap || trap_latched);
    wire safe_open = (state_reg == GATE_OPEN) && !is_killed_now && !is_trapped_now;

    assign state_out      = is_killed_now ? GATE_KILL : (is_trapped_now ? GATE_TRAP : state_reg);
    assign fault_mask_out = immediate_fault ? fmask_comb : fault_mask_reg;
    assign actuate_5v     = safe_open;
    assign voltage_mv_out = safe_open ? 16'd5000 : 16'd0;

endmodule
`default_nettype wire
