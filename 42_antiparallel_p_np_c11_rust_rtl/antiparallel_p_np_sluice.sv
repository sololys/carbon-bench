`default_nettype none
`ifndef YOSYS
`ifndef SYNTHESIS
timeunit 1ns;
timeprecision 1ps;
`endif
`endif

// =============================================================================
// CARBON 151 — antiparallel_p_np_sluice.sv (v1.0)
// Syntetiserbar SystemVerilog-2012 Antiparallell P-mot-NP Wheatstone-sluse
// for Lattice iCE40UP5K-SG48 (0 float, 0 DSP / 0 SB_MAC16, RM(1,3) d_min = 4).
//
// Epistemisk skranke: INSPIRED_BY != IMPLEMENTS != PROVES.
// =============================================================================

module antiparallel_p_np_sluice (
    input  wire        clk,
    input  wire        por_rst_n,
    input  wire        eval_valid,
    input  wire        ext_kill_in,
    input  wire        l01_key_raw,
    input  wire        diode_reverse_leak,
    input  wire        p_link_lock_ok,
    input  wire        np_valid,
    input  wire        p_valid,
    input  wire        np_claim_direct_open,
    input  wire        p_force_open_claim,
    input  wire        wal_committed,
    input  wire [7:0]  np_slot_id,
    input  wire [7:0]  np_trap_lim,
    input  wire [7:0]  min_step_pop,
    input  wire [7:0]  max_step_pop,
    input  wire [15:0] lease_cycles,
    input  wire [31:0] np_w_pre,
    input  wire [31:0] np_step,
    input  wire [31:0] np_w_post,
    input  wire [31:0] p_state_anchor,
    input  wire [31:0] p_target_syndrome,
    input  wire [31:0] p_mirror_stamp,
    input  wire [31:0] p_tof_ps,
    input  wire [31:0] p_max_tof_ps,
    input  wire [31:0] p_hard_kill_tof_ps,
    input  wire [31:0] seq_tick,
    input  wire [31:0] cand_id,
    input  wire [31:0] wit_id,
    output wire [7:0]  state_out,
    output wire [7:0]  pnp_dir_out,
    output wire [31:0] pi_residual_out,
    output wire [15:0] np_scar_mask_out,
    output wire        actuate_5v,
    output wire [15:0] voltage_mv_out
);

    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h3C;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    localparam [7:0] PNP_DIR_NONE                   = 8'h00;
    localparam [7:0] PNP_DIR_1_WAIT_PAIR            = 8'h01;
    localparam [7:0] PNP_DIR_2_SEAM_RESIDUAL_REJECT = 8'h02;
    localparam [7:0] PNP_DIR_3_NP_SLOT_QUARANTINED  = 8'h03;
    localparam [7:0] PNP_DIR_4_P_CAUSAL_COLLAR      = 8'h04;

    function automatic [15:0] chi16(
        input [15:0] x,
        input [15:0] key
    );
        reg [15:0] r2;
        reg [15:0] r5;
        reg [15:0] r11;
        begin
            r2    = {x[13:0], x[15:14]};
            r5    = {x[10:0], x[15:11]};
            r11   = {x[4:0],  x[15:5]};
            chi16 = r2 ^ ((~r5) & r11) ^ key;
        end
    endfunction

    function automatic [7:0] popcount16(input [15:0] x);
        integer k;
        reg [7:0] acc;
        begin
            acc = 8'd0;
            for (k = 0; k < 16; k = k + 1) begin
                acc = acc + {7'd0, x[k]};
            end
            popcount16 = acc;
        end
    endfunction

    reg        kill_latched;
    reg        p_trap_latched;
    reg        boot_verified;
    reg        tick_seeded;
    reg        l01_s0;
    reg        l01_s1;
    reg        l01_prev;
    reg [31:0] last_tick;
    reg [15:0] lease_rem;
    reg [15:0] np_scar_mask;
    reg [7:0]  np_fail_streak;
    reg [7:0]  p_collar_streak;
    reg [7:0]  state_reg;
    reg [7:0]  dir_reg;
    reg [31:0] pi_reg;
    reg [15:0] mv_reg;

    // 1. O(1) Keccak-chi fremover-steg, syndrom og fikspunktfri speilinvolusjon (0 DSP)
    wire [15:0] pre_lo  = np_w_pre[15:0];
    wire [15:0] pre_hi  = np_w_pre[31:16];
    wire [15:0] step_lo = np_step[15:0];
    wire [15:0] step_hi = np_step[31:16];
    wire [15:0] post_lo = np_w_post[15:0];
    wire [15:0] post_hi = np_w_post[31:16];

    (* keep *) wire [15:0] exp_v0 = pre_hi ^ chi16(pre_lo ^ step_lo, 16'h9E37);
    (* keep *) wire [15:0] exp_u0 = pre_lo ^ chi16(exp_v0 ^ step_hi, 16'hA55A);
    wire [31:0] exp_post = {exp_v0, exp_u0};

    (* keep *) wire [15:0] syn_lo = chi16(post_lo ^ step_hi, 16'hC3A5);
    (* keep *) wire [15:0] syn_hi = chi16(post_hi ^ step_lo, 16'h5A3C);
    wire [31:0] comp_syn = {syn_hi, syn_lo};

    wire [15:0] m_lo0 = p_mirror_stamp[15:0];
    wire [15:0] m_hi0 = p_mirror_stamp[31:16];
    (* keep *) wire [15:0] m_v    = m_hi0 ^ chi16(m_lo0, 16'h9E37);
    (* keep *) wire [15:0] m_u    = m_lo0 ^ chi16(m_v,   16'hA55A);
    wire [15:0] m_u_mid = m_u ^ 16'h5A3C;
    wire [15:0] m_v_mid = m_v ^ 16'hA5C3;
    (* keep *) wire [15:0] m_lo1  = m_u_mid ^ chi16(m_v_mid, 16'hA55A);
    (* keep *) wire [15:0] m_hi1  = m_v_mid ^ chi16(m_lo1,   16'h9E37);
    wire [31:0] unmirrored = {m_hi1, m_lo1};

    wire [7:0]  step_pop = popcount16(step_lo);
    wire        pop_ok   = (step_pop >= min_step_pop) && (step_pop <= max_step_pop);
    wire [31:0] pi_pop   = pop_ok ? 32'd0 : (32'h80000000 | {24'd0, step_pop});

    wire [31:0] pi_pre    = np_w_pre ^ p_state_anchor;
    wire [31:0] pi_trans  = np_w_post ^ exp_post;
    wire [31:0] pi_syn    = comp_syn ^ p_target_syndrome;
    wire [31:0] pi_mirror = unmirrored ^ (np_w_post ^ seq_tick);
    wire [31:0] pi_comb   = pi_pre | pi_trans | pi_syn | pi_mirror | pi_pop;

    // 2. Suverenitetsskott og kombinatorisk immediate_fault (< 1 clk kutt)
    wire        slot_bad     = (np_slot_id >= 8'd16);
    wire [15:0] slot_bit     = slot_bad ? 16'd0 : (16'd1 << np_slot_id[3:0]);
    wire        slot_scarred = (!slot_bad) && ((np_scar_mask & slot_bit) != 16'd0);

    wire cfg_bad = (p_max_tof_ps == 32'd0) ||
                   (p_hard_kill_tof_ps <= p_max_tof_ps) ||
                   (lease_cycles == 16'd0) ||
                   (np_trap_lim == 8'd0) ||
                   (min_step_pop > max_step_pop) ||
                   (max_step_pop > 8'd16);

    wire p_tof_kill = (p_tof_ps == 32'd0) || (p_tof_ps > p_hard_kill_tof_ps);

    wire internal_bypass = p_force_open_claim && (
        (!np_valid) ||
        (!p_valid) ||
        (!wal_committed) ||
        slot_bad ||
        slot_scarred ||
        np_claim_direct_open ||
        (pi_comb != 32'd0)
    );

    wire immediate_fault = ext_kill_in ||
                           diode_reverse_leak ||
                           (!p_link_lock_ok) ||
                           cfg_bad ||
                           (eval_valid && p_valid && p_tof_kill) ||
                           (eval_valid && internal_bypass);

    wire l01_rising = l01_s1 && (!l01_prev);
    wire p_replay   = p_valid && tick_seeded && (seq_tick <= last_tick);

    wire [7:0] next_p_collar = (p_collar_streak < 8'd255) ? (p_collar_streak + 8'd1) : 8'd255;
    wire [7:0] next_np_fail  = (np_fail_streak < 8'd255)  ? (np_fail_streak + 8'd1)  : 8'd255;

    wire wit_ok = wal_committed &&
                  (cand_id != 32'd0) &&
                  (wit_id != 32'd0) &&
                  (wit_id != cand_id);

    assign state_out        = immediate_fault ? GATE_KILL : state_reg;
    assign pnp_dir_out      = immediate_fault ? PNP_DIR_NONE : dir_reg;
    assign pi_residual_out  = immediate_fault ? 32'd0 : pi_reg;
    assign np_scar_mask_out = np_scar_mask;
    assign voltage_mv_out   = immediate_fault ? 16'd0 : mv_reg;
    assign actuate_5v       = (!immediate_fault) && (mv_reg == 16'd5000);

    always @(posedge clk or negedge por_rst_n) begin
        if (!por_rst_n) begin
            kill_latched    <= 1'b0;
            p_trap_latched  <= 1'b0;
            boot_verified   <= 1'b0;
            tick_seeded     <= 1'b0;
            l01_s0          <= 1'b0;
            l01_s1          <= 1'b0;
            l01_prev        <= 1'b0;
            last_tick       <= 32'd0;
            lease_rem       <= 16'd0;
            np_scar_mask    <= 16'd0;
            np_fail_streak  <= 8'd0;
            p_collar_streak <= 8'd0;
            state_reg       <= GATE_HOLD;
            dir_reg         <= PNP_DIR_NONE;
            pi_reg          <= 32'd0;
            mv_reg          <= 16'd0;
        end else begin
            l01_prev <= l01_s1;
            l01_s1   <= l01_s0;
            l01_s0   <= l01_key_raw;

            if (immediate_fault) begin
                kill_latched <= 1'b1;
                lease_rem    <= 16'd0;
                state_reg    <= GATE_KILL;
                dir_reg      <= PNP_DIR_NONE;
                pi_reg       <= 32'd0;
                mv_reg       <= 16'd0;
            end else if (l01_rising) begin
                kill_latched    <= 1'b0;
                p_trap_latched  <= 1'b0;
                boot_verified   <= 1'b0;
                lease_rem       <= 16'd0;
                np_fail_streak  <= 8'd0;
                p_collar_streak <= 8'd0;
                state_reg       <= GATE_HOLD;
                dir_reg         <= PNP_DIR_NONE;
                pi_reg          <= 32'd0;
                mv_reg          <= 16'd0;
            end else if (kill_latched) begin
                lease_rem <= 16'd0;
                state_reg <= GATE_KILL;
                dir_reg   <= PNP_DIR_NONE;
                pi_reg    <= 32'd0;
                mv_reg    <= 16'd0;
            end else if (!eval_valid) begin
                if (p_trap_latched) begin
                    lease_rem <= 16'd0;
                    state_reg <= GATE_TRAP;
                    dir_reg   <= PNP_DIR_4_P_CAUSAL_COLLAR;
                    pi_reg    <= 32'd0;
                    mv_reg    <= 16'd0;
                end else if (state_reg == GATE_OPEN) begin
                    if (lease_rem <= 16'd1) begin
                        lease_rem <= 16'd0;
                        state_reg <= GATE_HOLD;
                        dir_reg   <= PNP_DIR_1_WAIT_PAIR;
                        pi_reg    <= 32'd0;
                        mv_reg    <= 16'd0;
                    end else begin
                        lease_rem <= lease_rem - 16'd1;
                        mv_reg    <= 16'd5000;
                    end
                end else begin
                    lease_rem <= 16'd0;
                    mv_reg    <= 16'd0;
                end
            end else if (p_trap_latched || p_replay) begin
                p_trap_latched <= 1'b1;
                lease_rem      <= 16'd0;
                state_reg      <= GATE_TRAP;
                dir_reg        <= PNP_DIR_4_P_CAUSAL_COLLAR;
                pi_reg         <= 32'd0;
                mv_reg         <= 16'd0;
            end else if (p_valid && (p_tof_ps > p_max_tof_ps)) begin
                last_tick       <= seq_tick;
                tick_seeded     <= 1'b1;
                p_collar_streak <= next_p_collar;
                p_trap_latched  <= (next_p_collar >= np_trap_lim);
                state_reg       <= (next_p_collar >= np_trap_lim) ? GATE_TRAP : GATE_HOLD;
                lease_rem       <= 16'd0;
                dir_reg         <= PNP_DIR_4_P_CAUSAL_COLLAR;
                pi_reg          <= 32'd0;
                mv_reg          <= 16'd0;
            end else if (np_valid && (slot_bad || slot_scarred || np_claim_direct_open)) begin
                last_tick       <= p_valid ? seq_tick : last_tick;
                tick_seeded     <= tick_seeded || p_valid;
                p_collar_streak <= p_valid ? 8'd0 : p_collar_streak;
                np_scar_mask    <= ((!slot_bad) && np_claim_direct_open) ? (np_scar_mask | slot_bit) : np_scar_mask;
                lease_rem       <= 16'd0;
                state_reg       <= GATE_TRAP;
                dir_reg         <= PNP_DIR_3_NP_SLOT_QUARANTINED;
                pi_reg          <= pi_comb;
                mv_reg          <= 16'd0;
            end else if ((!np_valid) || (!p_valid)) begin
                last_tick       <= p_valid ? seq_tick : last_tick;
                tick_seeded     <= tick_seeded || p_valid;
                p_collar_streak <= p_valid ? 8'd0 : p_collar_streak;
                lease_rem       <= 16'd0;
                state_reg       <= GATE_HOLD;
                dir_reg         <= PNP_DIR_1_WAIT_PAIR;
                pi_reg          <= 32'd0;
                mv_reg          <= 16'd0;
            end else if (pi_comb != 32'd0) begin
                last_tick       <= seq_tick;
                tick_seeded     <= 1'b1;
                p_collar_streak <= 8'd0;
                np_scar_mask    <= (next_np_fail >= np_trap_lim) ? (np_scar_mask | slot_bit) : np_scar_mask;
                np_fail_streak  <= (next_np_fail >= np_trap_lim) ? 8'd0 : next_np_fail;
                state_reg       <= (next_np_fail >= np_trap_lim) ? GATE_TRAP : GATE_HOLD;
                dir_reg         <= (next_np_fail >= np_trap_lim) ? PNP_DIR_3_NP_SLOT_QUARANTINED : PNP_DIR_2_SEAM_RESIDUAL_REJECT;
                lease_rem       <= 16'd0;
                pi_reg          <= pi_comb;
                mv_reg          <= 16'd0;
            end else if ((!boot_verified) || (!wit_ok)) begin
                last_tick       <= seq_tick;
                tick_seeded     <= 1'b1;
                p_collar_streak <= 8'd0;
                np_fail_streak  <= 8'd0;
                boot_verified   <= 1'b1;
                lease_rem       <= 16'd0;
                state_reg       <= GATE_HOLD;
                dir_reg         <= PNP_DIR_1_WAIT_PAIR;
                pi_reg          <= 32'd0;
                mv_reg          <= 16'd0;
            end else begin
                last_tick       <= seq_tick;
                tick_seeded     <= 1'b1;
                p_collar_streak <= 8'd0;
                np_fail_streak  <= 8'd0;
                lease_rem       <= lease_cycles;
                state_reg       <= GATE_OPEN;
                dir_reg         <= PNP_DIR_NONE;
                pi_reg          <= 32'd0;
                mv_reg          <= 16'd5000;
            end
        end
    end

`ifndef YOSYS
`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (por_rst_n) begin
            if (immediate_fault) begin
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
