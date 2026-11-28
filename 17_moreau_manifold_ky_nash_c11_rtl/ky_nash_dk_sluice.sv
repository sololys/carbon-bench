`timescale 1ns/1ps
/* ============================================================================
 * ky_nash_dk_sluice.sv
 * Synthesizable 1-Cycle KY-Nash Game Gate + Dual-Rail DK-Flip-Flop + SPN WAL
 * IEEE 1800-2012 SystemVerilog (Lattice iCE40UP5K-SG48, 0 float, 0 DSP)
 * ============================================================================ */

module dk_flip_flop_async (
    input  logic clk,
    input  logic rst_n,
    input  logic async_kill_n,       /* Hardware active-low sub-cycle E-stop */
    input  logic l01_kill_reset_ok,  /* Witnessed Level-01 recovery pulse    */
    input  logic sync_kill_req,      /* Omega_G == GATE_KILL                 */
    input  logic d_cand,             /* Dual-rail positive arm               */
    input  logic d_cand_n,           /* Dual-rail complementary arm          */
    input  logic pi_zero,            /* Loop-paradox check == 0              */
    output logic q_open,
    output logic q_open_n,
    output logic kill_latched,
    output logic [2:0] dk_vec,
    output logic open_fire           /* 1 on valid rising/sustained OPEN     */
);
    /* Single-async-edge flip-flop (maps natively to iCE40 SB_DFFER):
     * Drops to 0 immediately on negedge async_kill_n even if clk is dead,
     * and stays 0 across glitches until synchronous rst_n=0 or L01 recovery. */
    logic async_kill_ok;
    always_ff @(posedge clk or negedge async_kill_n) begin
        if (!async_kill_n) begin
            async_kill_ok <= 1'b0;
        end else if (!rst_n || l01_kill_reset_ok) begin
            async_kill_ok <= 1'b1;
        end
    end

    logic q_open_reg;
    logic kill_latched_reg;

    wire rail_valid = d_cand ^ d_cand_n;
    wire prior_kill = kill_latched_reg | ~async_kill_ok;
    wire kill_now   = prior_kill | sync_kill_req | ~rail_valid;

    assign open_fire = (~l01_kill_reset_ok) & (~kill_now) & d_cand & pi_zero & async_kill_n;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            q_open_reg       <= 1'b0;
            kill_latched_reg <= 1'b0;
        end else if (!async_kill_n) begin
            q_open_reg       <= 1'b0;
            kill_latched_reg <= 1'b1;
        end else if (l01_kill_reset_ok) begin
            q_open_reg       <= 1'b0;
            kill_latched_reg <= 1'b0;
        end else if (kill_now) begin
            q_open_reg       <= 1'b0;
            kill_latched_reg <= 1'b1;
        end else if (d_cand && pi_zero) begin
            q_open_reg       <= 1'b1;
            kill_latched_reg <= 1'b0;
        end else begin
            q_open_reg       <= 1'b0;
            kill_latched_reg <= 1'b0;
        end
    end

    assign q_open       = q_open_reg & async_kill_ok;
    assign q_open_n     = ~q_open;
    assign kill_latched = kill_latched_reg | ~async_kill_ok;
    assign dk_vec       = {kill_latched, q_open_n, q_open};
endmodule

module ky_nash_dk_sluice #(
    parameter signed [31:0] TAU_OPEN = 32'sd50,
    parameter signed [31:0] TAU_KILL = 32'sd100
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               step_en,
    input  logic               async_kill_n,
    input  logic               l01_kill_reset,
    input  logic               l01_trap_clear,
    input  logic               symmetry_peer_equal,
    input  logic               pi_zero,
    input  logic               inject_rail_fault,
    input  logic [31:0]        action_id,
    input  logic [31:0]        witness_id,
    input  logic               in_action_space,
    input  logic               medium_intact,
    input  logic               uncertainty_high,
    input  logic               cand_arith_valid,
    input  logic signed [31:0] u_local,
    input  logic signed [31:0] c_structure,
    input  logic signed [31:0] s_irreversible,
    input  logic signed [31:0] r_witness,
    input  logic signed [35:0] claimed_u_net,
    input  logic signed [35:0] current_u_net,
    input  logic signed [31:0] delta_k,

    output logic [7:0]         verdict_out,
    output logic [2:0]         dk_vec,
    output logic               q_open,
    output logic               q_open_n,
    output logic               kill_latched,
    output logic               trap_latched_out,
    output logic signed [35:0] verified_u_net,
    output logic [31:0]        wal_head,
    output logic [31:0]        wal_count
);
    localparam [7:0] GATE_KILL = 8'h00;
    localparam [7:0] GATE_HOLD = 8'h55;
    localparam [7:0] GATE_TRAP = 8'h5A;
    localparam [7:0] GATE_OPEN = 8'hA5;

    function automatic [3:0] sbox4(input [3:0] nib);
        case (nib)
            4'h0: sbox4 = 4'hC; 4'h1: sbox4 = 4'h5; 4'h2: sbox4 = 4'h6; 4'h3: sbox4 = 4'hB;
            4'h4: sbox4 = 4'h9; 4'h5: sbox4 = 4'h0; 4'h6: sbox4 = 4'hA; 4'h7: sbox4 = 4'hD;
            4'h8: sbox4 = 4'h3; 4'h9: sbox4 = 4'hE; 4'hA: sbox4 = 4'hF; 4'hB: sbox4 = 4'h8;
            4'hC: sbox4 = 4'h4; 4'hD: sbox4 = 4'h7; 4'hE: sbox4 = 4'h1; 4'hF: sbox4 = 4'h2;
        endcase
    endfunction

    function automatic [15:0] sbox16(input [15:0] v);
        sbox16 = {sbox4(v[15:12]), sbox4(v[11:8]), sbox4(v[7:4]), sbox4(v[3:0])};
    endfunction

    function automatic [31:0] perm32(input [31:0] w);
        reg [31:0] p;
        begin
            p = {sbox16(w[31:16]), sbox16(w[15:0])};
            perm32 = p ^ {p[24:0], p[31:25]} ^ {p[12:0], p[31:13]};
        end
    endfunction

    function automatic [31:0] wal_advance(
        input [31:0] prev_h,
        input [31:0] act_id,
        input [31:0] wit_id,
        input [7:0]  tag_b,
        input [23:0] low24
    );
        reg [31:0] w0;
        reg [31:0] w1;
        reg [31:0] p1;
        begin
            w0 = prev_h ^ act_id ^ 32'h9E37_79B9;
            w1 = wit_id ^ {tag_b, low24};
            p1 = perm32(w1);
            wal_advance = perm32(w0) ^ {p1[20:0], p1[31:21]};
        end
    endfunction

    /* Exact 36-bit signed payoff verification (zero overflow across all i32) */
    wire signed [35:0] ul_36 = {{4{u_local[31]}},        u_local};
    wire signed [35:0] ck_36 = {{4{c_structure[31]}},    c_structure};
    wire signed [35:0] si_36 = {{4{s_irreversible[31]}}, s_irreversible};
    wire signed [35:0] rw_36 = {{4{r_witness[31]}},      r_witness};
    assign verified_u_net = ul_36 - ck_36 - si_36 - rw_36;

    wire witness_nz = (witness_id != 32'd0);
    wire l01_reset_ok = step_en & async_kill_n & l01_kill_reset & witness_nz;

    logic trap_latched_reg;
    logic [7:0] verdict_reg;

    /* Live async/prior kill status from DK flip-flop */
    logic dk_q_open, dk_q_open_n, dk_kill_latched;
    logic [2:0] dk_vec_int;
    logic open_fire;

    wire costs_ok  = (~c_structure[31]) & (~s_irreversible[31]) & (~r_witness[31]);
    wire tau_ok    = (TAU_OPEN > 32'sd0) && (TAU_KILL > TAU_OPEN);
    wire eff_trap  = (l01_trap_clear & witness_nz & (~dk_kill_latched)) ? 1'b0 : trap_latched_reg;

    wire hard_kill = dk_kill_latched | (~symmetry_peer_equal) | (~tau_ok) |
                     (~costs_ok) | (~cand_arith_valid) | (~in_action_space) |
                     (~medium_intact) | delta_k[31] | (delta_k >= TAU_KILL);
    wire tamper    = (~hard_kill) & (verified_u_net != claimed_u_net);

    logic [7:0] omega_v;
    always_comb begin
        if (hard_kill) begin
            omega_v = GATE_KILL;
        end else if (tamper || eff_trap) begin
            omega_v = GATE_TRAP;
        end else if (uncertainty_high || (~witness_nz) ||
                     (delta_k >= TAU_OPEN) || (verified_u_net <= current_u_net)) begin
            omega_v = GATE_HOLD;
        end else begin
            omega_v = GATE_OPEN;
        end
    end

    wire d_cand   = (omega_v == GATE_OPEN);
    wire d_cand_n = inject_rail_fault ? d_cand : ~d_cand;
    wire rail_ok  = d_cand ^ d_cand_n;

    /* Gate DK-FF synchronous transitions by step_en while keeping async_kill_n live */
    logic ff_async_ok;
    always_ff @(posedge clk or negedge async_kill_n) begin
        if (!async_kill_n) begin
            ff_async_ok <= 1'b0;
        end else if (!rst_n || l01_reset_ok) begin
            ff_async_ok <= 1'b1;
        end
    end

    logic q_open_reg;
    logic kill_latched_reg;
    assign dk_kill_latched = kill_latched_reg | ~ff_async_ok;
    assign q_open          = q_open_reg & ff_async_ok;
    assign q_open_n        = ~q_open;
    assign kill_latched    = dk_kill_latched;
    assign dk_vec          = {kill_latched, q_open_n, q_open};
    assign trap_latched_out = trap_latched_reg;
    assign verdict_out     = ff_async_ok ? verdict_reg : GATE_KILL;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            q_open_reg       <= 1'b0;
            kill_latched_reg <= 1'b0;
            trap_latched_reg <= 1'b0;
            verdict_reg      <= GATE_HOLD;
            wal_head         <= 32'h811C_9DC5;
            wal_count        <= 32'd0;
        end else if (step_en) begin
            if (!async_kill_n) begin
                q_open_reg       <= 1'b0;
                kill_latched_reg <= 1'b1;
                verdict_reg      <= GATE_KILL;
            end else if (l01_kill_reset && witness_nz) begin
                q_open_reg       <= 1'b0;
                kill_latched_reg <= 1'b0;
                trap_latched_reg <= 1'b0;
                verdict_reg      <= GATE_HOLD;
                wal_head         <= wal_advance(wal_head, action_id, witness_id, GATE_HOLD, 24'hFF_FFFF);
                wal_count        <= wal_count + 32'd1;
            end else if ((omega_v == GATE_KILL) || (~rail_ok)) begin
                q_open_reg       <= 1'b0;
                kill_latched_reg <= 1'b1;
                trap_latched_reg <= eff_trap;
                verdict_reg      <= GATE_KILL;
            end else if (omega_v == GATE_TRAP) begin
                q_open_reg       <= 1'b0;
                kill_latched_reg <= 1'b0;
                trap_latched_reg <= 1'b1;
                verdict_reg      <= GATE_TRAP;
            end else if (d_cand && pi_zero) begin
                q_open_reg       <= 1'b1;
                kill_latched_reg <= 1'b0;
                trap_latched_reg <= 1'b0;
                verdict_reg      <= GATE_OPEN;
                wal_head         <= wal_advance(wal_head, action_id, witness_id, GATE_OPEN, verified_u_net[23:0]);
                wal_count        <= wal_count + 32'd1;
            end else begin
                q_open_reg       <= 1'b0;
                kill_latched_reg <= 1'b0;
                trap_latched_reg <= eff_trap;
                verdict_reg      <= GATE_HOLD;
            end
        end
    end
endmodule
