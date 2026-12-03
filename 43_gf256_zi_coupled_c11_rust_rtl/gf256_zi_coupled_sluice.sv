`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 152 — gf256_zi_coupled_sluice.sv (v1.0)
// Syntetiserbar SystemVerilog-2012 GF(2^8) + Z[i] Motfase + 64-bit 2DIR
// Svak-Koblingssluse for Lattice iCE40UP5K-SG48 (0 float, 0 DSP, d_min = 4).
//
// Epistemisk skranke: INSPIRED_BY != IMPLEMENTS != PROVES.
// =============================================================================

module gf256_zi_coupled_sluice (
    input  wire               clk,
    input  wire               por_rst_n,
    input  wire               eval_valid,
    input  wire               ext_kill_in,
    input  wire               l01_key_raw,
    input  wire               link_lock_ok,
    input  wire               rfm_beat,
    input  wire               claim_open,
    input  wire               wal_committed,
    input  wire               xor_a,
    input  wire               xor_b,
    input  wire               np_xor_prop,
    input  wire        [7:0]  np_gf_cand,
    input  wire        [7:0]  p_gf_inv_key,
    input  wire        [7:0]  trap_lim,
    input  wire        [15:0] zi_min_l1,
    input  wire        [15:0] return_mask,
    input  wire        [15:0] lease_cycles,
    input  wire signed [15:0] z_tx_re,
    input  wire signed [15:0] z_tx_im,
    input  wire signed [15:0] z_rx_re,
    input  wire signed [15:0] z_rx_im,
    input  wire signed [31:0] cand_state,
    input  wire        [31:0] j_coupling,
    input  wire        [31:0] delta_omega,
    input  wire        [31:0] seq_tick,
    input  wire        [31:0] cand_id,
    input  wire        [31:0] wit_id,
    output wire        [7:0]  state_out,
    output wire        [7:0]  dir_code_out,
    output wire        [7:0]  gf_product_out,
    output wire        [15:0] pi_residual_out,
    output wire               actuate_5v,
    output wire        [15:0] voltage_mv_out
);

    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] DIR_NONE                = 8'h00;
    localparam [7:0] DIR_1_BEAT0_HOLD_LOAD   = 8'h01;
    localparam [7:0] DIR_2_REST_OR_BOOT_HOLD = 8'h02;
    localparam [7:0] DIR_3_SEAM_RESIDUAL     = 8'h03;
    localparam [7:0] DIR_4_TRAP_ISOLATED     = 8'h04;

    localparam [15:0]        MASK_FROZEN     = 16'h5A5A;
    localparam signed [31:0] CANONICAL_STATE = 32'sd256;
    localparam [7:0]         AES_MOD_POLY    = 8'h1B;

    function automatic [7:0] mul_aes(
        input [7:0] a,
        input [7:0] b
    );
        reg [7:0] p;
        reg [7:0] aa;
        reg [7:0] bb;
        integer k;
        begin
            p  = 8'h00;
            aa = a;
            bb = b;
            for (k = 0; k < 8; k = k + 1) begin
                p  = p ^ (bb[0] ? aa : 8'h00);
                aa = {aa[6:0], 1'b0} ^ (aa[7] ? AES_MOD_POLY : 8'h00);
                bb = {1'b0, bb[7:1]};
            end
            mul_aes = p;
        end
    endfunction

    reg               kill_latched;
    reg               trap_latched;
    reg               boot_verified;
    reg               tick_seeded;
    reg               rfm_loaded;
    reg               l01_s0;
    reg               l01_s1;
    reg               l01_prev;
    reg signed [31:0] hold_state_q;
    reg        [15:0] rfm_mirror_q;
    reg        [31:0] last_tick;
    reg        [15:0] lease_rem;
    reg        [7:0]  fail_streak;
    reg        [7:0]  state_reg;
    reg        [7:0]  dir_reg;
    reg        [7:0]  prod_reg;
    reg        [15:0] pi_reg;
    reg        [15:0] mv_reg;

    // 1. Konstant-tids GF(2^8)-invers + XOR-sjekk + 2-kanals Z[i] motfase + 64-bit skift-add 100|J| <= 19|dW|
    wire [7:0]  prod_comb  = mul_aes(np_gf_cand, p_gf_inv_key);
    wire        zero_guard = (np_gf_cand == 8'h00) || (p_gf_inv_key == 8'h00);
    wire [15:0] res_gf     = {8'h00, prod_comb ^ 8'h01} | (zero_guard ? 16'h0100 : 16'h0000);

    wire        xor_exp    = xor_a ^ xor_b;
    wire [15:0] res_xor    = (np_xor_prop != xor_exp) ? 16'h0200 : 16'h0000;

    wire rail_clip = (z_tx_re == -16'sd32768) || (z_tx_im == -16'sd32768) ||
                     (z_rx_re == -16'sd32768) || (z_rx_im == -16'sd32768);

    wire signed [31:0] tx_re32 = {{16{z_tx_re[15]}}, z_tx_re};
    wire signed [31:0] tx_im32 = {{16{z_tx_im[15]}}, z_tx_im};
    wire signed [31:0] rx_re32 = {{16{z_rx_re[15]}}, z_rx_re};
    wire signed [31:0] rx_im32 = {{16{z_rx_im[15]}}, z_rx_im};

    wire signed [31:0] sum_re  = tx_re32 + rx_re32;
    wire signed [31:0] sum_im  = tx_im32 + rx_im32;

    wire [31:0] abs_tx_re = (tx_re32 < 32'sd0) ? $unsigned(-tx_re32) : $unsigned(tx_re32);
    wire [31:0] abs_tx_im = (tx_im32 < 32'sd0) ? $unsigned(-tx_im32) : $unsigned(tx_im32);
    wire [31:0] mag_l1    = rail_clip ? 32'd0 : (abs_tx_re + abs_tx_im);
    wire        amp_bad   = rail_clip || (mag_l1 < {16'd0, zi_min_l1});

    wire [15:0] res_zi = ((sum_re != 32'sd0) ? 16'h0400 : 16'h0000) |
                         ((sum_im != 32'sd0) ? 16'h0800 : 16'h0000) |
                         (amp_bad            ? 16'h1000 : 16'h0000) |
                         (rail_clip          ? 16'h2000 : 16'h0000);

    // 40-bits bredde rommer eksakt opptil 100 * 0xFFFFFFFF = 429 496 729 500 < 2^39 (0 DSP!)
    wire [39:0] j40      = {8'd0, j_coupling};
    wire [39:0] dw40     = {8'd0, delta_omega};
    wire [39:0] lhs_100j = (j40 << 6) + (j40 << 5) + (j40 << 2);
    wire [39:0] rhs_19dw = (dw40 << 4) + (dw40 << 1) + dw40;
    wire        coup_bad = (delta_omega == 32'd0) || (lhs_100j > rhs_19dw);
    wire [15:0] res_coup = coup_bad ? 16'h4000 : 16'h0000;

    wire [15:0] pi_comb  = res_gf | res_xor | res_zi | res_coup;

    // 2. Overflytsfri 34-bits heltalls-halvering mot 0x0100 (trygg ved INT32_MIN)
    wire signed [33:0] cand34   = {{2{cand_state[31]}}, cand_state};
    wire signed [33:0] target34 = 34'sd256;
    wire signed [33:0] diff34   = cand34 - target34;
    wire [33:0]        abs_d34  = (diff34 < 34'sd0) ? $unsigned(-diff34) : $unsigned(diff34);
    wire [33:0]        half_u34 = abs_d34 >> 1;
    wire signed [33:0] step34   = (diff34 < 34'sd0) ? -$signed(half_u34) : $signed(half_u34);
    wire signed [33:0] next_h34 = target34 + step34;
    wire signed [31:0] next_hold_w = next_h34[31:0];

    // 3. To-takts RFM-sjekk og kombinatorisk immediate_fault (< 1 clk kutt)
    wire [15:0] hold_low16 = hold_state_q[15:0];
    wire [15:0] unmirrored = rfm_mirror_q ^ return_mask;
    wire        rfm_fault  = eval_valid && rfm_beat && rfm_loaded && (unmirrored != hold_low16);

    wire cfg_bad = (zi_min_l1 == 16'd0) || (lease_cycles == 16'd0) || (trap_lim == 8'd0);

    wire illegal_open_claim = eval_valid && claim_open && (
        (!rfm_beat) ||
        (!rfm_loaded) ||
        (pi_comb != 16'd0) ||
        (hold_state_q != CANONICAL_STATE) ||
        (!wal_committed)
    );

    wire async_hw_fault  = ext_kill_in ||
                           (!link_lock_ok) ||
                           cfg_bad;

    wire sync_eval_fault = (eval_valid && rail_clip) ||
                           rfm_fault ||
                           illegal_open_claim;

    wire immediate_fault = async_hw_fault || sync_eval_fault;

    wire       l01_rising  = l01_s1 && (!l01_prev);
    wire       tick_replay = tick_seeded && (seq_tick <= last_tick);
    wire [7:0] next_fail   = (fail_streak < 8'd255) ? (fail_streak + 8'd1) : 8'd255;
    wire       wit_ok      = wal_committed && (cand_id != 32'd0) && (wit_id != 32'd0) && (wit_id != cand_id);

    // por_rst_n og async_hw_fault er hardt koblet til utgangene: aldri 0xXX eller 0xA5 i reset, < 1 clk kutt!
    assign state_out       = async_hw_fault ? GATE_KILL : (!por_rst_n ? GATE_HOLD : state_reg);
    assign dir_code_out    = (async_hw_fault || !por_rst_n) ? DIR_NONE : dir_reg;
    assign gf_product_out  = (async_hw_fault || !por_rst_n) ? 8'd0 : prod_reg;
    assign pi_residual_out = (async_hw_fault || !por_rst_n) ? 16'd0 : pi_reg;
    assign voltage_mv_out  = (async_hw_fault || !por_rst_n) ? 16'd0 : mv_reg;
    assign actuate_5v      = (!async_hw_fault) && por_rst_n && (mv_reg == 16'd5000);

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            kill_latched  <= 1'b0;
            trap_latched  <= 1'b0;
            boot_verified <= 1'b0;
            tick_seeded   <= 1'b0;
            rfm_loaded    <= 1'b0;
            l01_s0        <= 1'b0;
            l01_s1        <= 1'b0;
            l01_prev      <= 1'b0;
            hold_state_q  <= 32'sd0;
            rfm_mirror_q  <= 16'd0;
            last_tick     <= 32'd0;
            lease_rem     <= 16'd0;
            fail_streak   <= 8'd0;
            state_reg     <= GATE_HOLD;
            dir_reg       <= DIR_NONE;
            prod_reg      <= 8'd0;
            pi_reg        <= 16'd0;
            mv_reg        <= 16'd0;
        end else begin
            l01_prev <= l01_s1;
            l01_s1   <= l01_s0;
            l01_s0   <= l01_key_raw;

            if (immediate_fault) begin
                kill_latched <= 1'b1;
                rfm_loaded   <= 1'b0;
                lease_rem    <= 16'd0;
                state_reg    <= GATE_KILL;
                dir_reg      <= DIR_NONE;
                prod_reg     <= 8'd0;
                pi_reg       <= 16'd0;
                mv_reg       <= 16'd0;
            end else if (l01_rising) begin
                kill_latched  <= 1'b0;
                trap_latched  <= 1'b0;
                boot_verified <= 1'b0;
                rfm_loaded    <= 1'b0;
                lease_rem     <= 16'd0;
                fail_streak   <= 8'd0;
                state_reg     <= GATE_HOLD;
                dir_reg       <= DIR_NONE;
                prod_reg      <= 8'd0;
                pi_reg        <= 16'd0;
                mv_reg        <= 16'd0;
            end else if (kill_latched) begin
                rfm_loaded <= 1'b0;
                lease_rem  <= 16'd0;
                state_reg  <= GATE_KILL;
                dir_reg    <= DIR_NONE;
                prod_reg   <= 8'd0;
                pi_reg     <= 16'd0;
                mv_reg     <= 16'd0;
            end else if (!eval_valid) begin
                if (trap_latched) begin
                    lease_rem <= 16'd0;
                    state_reg <= GATE_TRAP;
                    dir_reg   <= DIR_4_TRAP_ISOLATED;
                    prod_reg  <= 8'd0;
                    pi_reg    <= 16'd0;
                    mv_reg    <= 16'd0;
                end else if (state_reg == GATE_OPEN) begin
                    if (lease_rem <= 16'd1) begin
                        lease_rem <= 16'd0;
                        state_reg <= GATE_HOLD;
                        dir_reg   <= DIR_2_REST_OR_BOOT_HOLD;
                        prod_reg  <= 8'd0;
                        pi_reg    <= 16'd0;
                        mv_reg    <= 16'd0;
                    end else begin
                        lease_rem <= lease_rem - 16'd1;
                        mv_reg    <= 16'd5000;
                    end
                end else begin
                    lease_rem <= 16'd0;
                    mv_reg    <= 16'd0;
                end
            end else if (trap_latched || tick_replay) begin
                trap_latched <= 1'b1;
                rfm_loaded   <= 1'b0;
                lease_rem    <= 16'd0;
                state_reg    <= GATE_TRAP;
                dir_reg      <= DIR_4_TRAP_ISOLATED;
                prod_reg     <= 8'd0;
                pi_reg       <= 16'd0;
                mv_reg       <= 16'd0;
            end else if (!rfm_beat) begin
                last_tick    <= seq_tick;
                tick_seeded  <= 1'b1;
                hold_state_q <= next_hold_w;
                rfm_mirror_q <= next_hold_w[15:0] ^ MASK_FROZEN;
                rfm_loaded   <= 1'b1;
                lease_rem    <= 16'd0;
                state_reg    <= GATE_HOLD;
                dir_reg      <= DIR_1_BEAT0_HOLD_LOAD;
                prod_reg     <= prod_comb;
                pi_reg       <= 16'd0;
                mv_reg       <= 16'd0;
            end else if (!rfm_loaded) begin
                last_tick   <= seq_tick;
                tick_seeded <= 1'b1;
                lease_rem   <= 16'd0;
                state_reg   <= GATE_HOLD;
                dir_reg     <= DIR_1_BEAT0_HOLD_LOAD;
                prod_reg    <= prod_comb;
                pi_reg      <= pi_comb;
                mv_reg      <= 16'd0;
            end else if (pi_comb != 16'd0) begin
                last_tick    <= seq_tick;
                tick_seeded  <= 1'b1;
                rfm_loaded   <= 1'b0;
                fail_streak  <= next_fail;
                trap_latched <= (next_fail >= trap_lim);
                state_reg    <= (next_fail >= trap_lim) ? GATE_TRAP : GATE_HOLD;
                dir_reg      <= (next_fail >= trap_lim) ? DIR_4_TRAP_ISOLATED : DIR_3_SEAM_RESIDUAL;
                lease_rem    <= 16'd0;
                prod_reg     <= prod_comb;
                pi_reg       <= pi_comb;
                mv_reg       <= 16'd0;
            end else if ((hold_state_q != CANONICAL_STATE) || (!boot_verified) || (!claim_open) || (!wit_ok)) begin
                last_tick     <= seq_tick;
                tick_seeded   <= 1'b1;
                rfm_loaded    <= 1'b0;
                fail_streak   <= 8'd0;
                boot_verified <= boot_verified || (hold_state_q == CANONICAL_STATE);
                lease_rem     <= 16'd0;
                state_reg     <= GATE_HOLD;
                dir_reg       <= DIR_2_REST_OR_BOOT_HOLD;
                prod_reg      <= prod_comb;
                pi_reg        <= 16'd0;
                mv_reg        <= 16'd0;
            end else begin
                last_tick   <= seq_tick;
                tick_seeded <= 1'b1;
                rfm_loaded  <= 1'b0;
                fail_streak <= 8'd0;
                lease_rem   <= lease_cycles;
                state_reg   <= GATE_OPEN;
                dir_reg     <= DIR_NONE;
                prod_reg    <= prod_comb;
                pi_reg      <= 16'd0;
                mv_reg      <= 16'd5000;
            end
        end
    end

`ifndef YOSYS
`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (por_rst_n) begin
            if (async_hw_fault) begin
                assert (actuate_5v == 1'b0);
                assert (voltage_mv_out == 16'd0);
                assert (state_out == GATE_KILL);
            end
            assert ((state_out == GATE_KILL) || (state_out == GATE_HOLD) ||
                    (state_out == GATE_TRAP) || (state_out == GATE_OPEN));
        end
    end
`endif
`endif

endmodule

`default_nettype wire
