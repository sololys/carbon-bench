`timescale 1ns / 1ps

module iks_rfm_etor_ifm_sluice (
    input  logic               clk,
    input  logic               rst_n,       /* Power-on cold reset (POR) */
    input  logic               logic_rst_n, /* General logic reset (RESET_logic != RESET_safety) */
    input  logic               step_en,

    input  logic        [15:0] tick_in,
    input  logic        [15:0] s_a,
    input  logic        [15:0] s_b,
    input  logic        [15:0] m_ab,
    input  logic        [15:0] m_ba,
    input  logic        [31:0] rfm_fault_xor,
    input  logic        [15:0] tag_sym,
    input  logic        [15:0] tag_ctl,
    input  logic        [15:0] tag_hw,
    input  logic        [15:0] cand_ifm_mask,
    input  logic        [15:0] ifm_clear_mask,
    input  logic signed [15:0] g_barrier,
    input  logic        [15:0] pi_risk,
    input  logic        [15:0] tau_limit,
    input  logic        [15:0] latency_ticks,
    input  logic        [15:0] paid_heat_krj,
    input  logic        [15:0] w_ext_id,
    input  logic               claim_d2_reversible,
    input  logic               req_raw_export,
    input  logic               ext_hazard_in,
    input  logic               l01_reset_stb,
    input  logic        [31:0] l01_token,

    output logic        [7:0]  gate_state_out,
    output logic               actuate_5v_out,
    output logic               rfm_p_out,
    output logic        [15:0] ifm_fuse_out,
    output logic               kill_latched_out,
    output logic               trap_latched_out,
    output logic        [15:0] commit_count_out,
    output logic        [15:0] last_tick_out,
    output logic        [31:0] wal_tag_out
);
    localparam logic [7:0]  IREI_GATE_KILL      = 8'h00;
    localparam logic [7:0]  IREI_GATE_HOLD      = 8'h3C;
    localparam logic [7:0]  IREI_GATE_TRAP      = 8'h5A;
    localparam logic [7:0]  IREI_GATE_OPEN      = 8'hA5;
    localparam logic [15:0] IREI_LAT_ACTIVE_MAX = 16'd25000;
    localparam logic [15:0] IREI_LAT_LOCKED_MAX = 16'd30000;
    localparam logic [31:0] IREI_L01_MAGIC      = 32'h5249534F;
    localparam logic [31:0] IREI_WAL_GENESIS    = 32'h811C9DC5;

    (* keep = "true" *) logic [31:0] rfm_a;
    (* keep = "true" *) logic [31:0] rfm_b;
    (* keep = "true" *) logic [15:0] m_ab_q;
    (* keep = "true" *) logic [15:0] m_ba_q;
    (* keep = "true" *) logic        rfm_p;
    (* keep = "true" *) logic [15:0] ifm_fuse_q;

    logic [15:0] last_tick;
    logic [15:0] rosetta_tag_q;
    logic [15:0] cand_ifm_q;
    logic        kill_latched;
    logic        trap_latched;
    logic [15:0] commit_count;
    logic [31:0] wal_tag;

    /* Forward Feistel (Beat P=0) */
    wire [15:0] sb_masked = s_b & m_ba;
    wire [15:0] rot_sb    = {sb_masked[10:0], sb_masked[15:11]};
    wire [15:0] t_a       = s_a ^ rot_sb;
    wire [15:0] ta_masked = t_a & m_ab;
    wire [15:0] rot_ta    = {ta_masked[4:0], ta_masked[15:5]};
    wire [15:0] t_b       = s_b ^ rot_ta;
    wire [31:0] fwd_word  = {t_a, t_b};

    /* Inverse Feistel (Beat P=1) using latched (m_ab_q, m_ba_q) */
    wire [31:0] rx_b      = rfm_b ^ rfm_fault_xor;
    wire [15:0] r_a       = rx_b[31:16];
    wire [15:0] r_b       = rx_b[15:0];
    wire [15:0] ra_masked = r_a & m_ab_q;
    wire [15:0] rot_ra    = {ra_masked[4:0], ra_masked[15:5]};
    wire [15:0] u_b       = r_b ^ rot_ra;
    wire [15:0] ub_masked = u_b & m_ba_q;
    wire [15:0] rot_ub    = {ub_masked[10:0], ub_masked[15:11]};
    wire [15:0] u_a       = r_a ^ rot_ub;
    wire [31:0] rec_word  = {u_a, u_b};
    wire        mask_tamper = (m_ab != m_ab_q) || (m_ba != m_ba_q);

    /* Monotonic IFM OR-fuse delta, 1-LUT4 nibble popcount & 0-carry 17-entry Landauer LUT (n * 2854 <= 45664) */
    function automatic [2:0] pop4(input [3:0] x);
        case (x)
            4'h0: pop4 = 3'd0;
            4'h1, 4'h2, 4'h4, 4'h8: pop4 = 3'd1;
            4'h3, 4'h5, 4'h6, 4'h9, 4'hA, 4'hC: pop4 = 3'd2;
            4'h7, 4'hB, 4'hD, 4'hE: pop4 = 3'd3;
            4'hF: pop4 = 3'd4;
        endcase
    endfunction

    wire [15:0] delta_ifm = cand_ifm_q & (~ifm_fuse_q);
    wire [3:0]  p01       = {1'b0, pop4(delta_ifm[3:0])}  + {1'b0, pop4(delta_ifm[7:4])};
    wire [3:0]  p23       = {1'b0, pop4(delta_ifm[11:8])} + {1'b0, pop4(delta_ifm[15:12])};
    wire [4:0]  delta_pop = {1'b0, p01} + {1'b0, p23};

    logic [15:0] req_heat16;
    always_comb begin
        case (delta_pop)
            5'd0:    req_heat16 = 16'd0;
            5'd1:    req_heat16 = 16'd2854;
            5'd2:    req_heat16 = 16'd5708;
            5'd3:    req_heat16 = 16'd8562;
            5'd4:    req_heat16 = 16'd11416;
            5'd5:    req_heat16 = 16'd14270;
            5'd6:    req_heat16 = 16'd17124;
            5'd7:    req_heat16 = 16'd19978;
            5'd8:    req_heat16 = 16'd22832;
            5'd9:    req_heat16 = 16'd25686;
            5'd10:   req_heat16 = 16'd28540;
            5'd11:   req_heat16 = 16'd31394;
            5'd12:   req_heat16 = 16'd34248;
            5'd13:   req_heat16 = 16'd37102;
            5'd14:   req_heat16 = 16'd39956;
            5'd15:   req_heat16 = 16'd42810;
            default: req_heat16 = 16'd45664;
        endcase
    end

    wire [15:0] fuse_next    = ifm_fuse_q | delta_ifm;
    wire [31:0] mix_open     = wal_tag ^ rfm_a ^ {rosetta_tag_q, fuse_next};
    wire [31:0] mix_l01      = wal_tag ^ IREI_L01_MAGIC ^ {commit_count, tick_in};
    wire [31:0] wal_open_nxt = {mix_open[24:0], mix_open[31:25]} + {16'd0, w_ext_id};
    wire [31:0] wal_l01_nxt  = {mix_l01[24:0],  mix_l01[31:25]}  + {16'd0, ifm_fuse_q};

    /* Hard-kill & L01 re-epoch guards */
    wire l01_ok        = l01_reset_stb && (l01_token == IREI_L01_MAGIC);
    wire bad_ros       = (tag_sym != tag_ctl) || (tag_ctl != tag_hw) || (rfm_p && (tag_sym != rosetta_tag_q));
    wire bad_ifm       = ((ifm_clear_mask & ifm_fuse_q) != 16'd0);
    wire bad_p1_k      = rfm_p && ((g_barrier >= 16'sd0) || (latency_ticks > IREI_LAT_LOCKED_MAX));
    wire non_tick_kill = ext_hazard_in || claim_d2_reversible || req_raw_export || bad_ros || bad_ifm || bad_p1_k;
    wire l01_tick_ok   = (tick_in > last_tick) || ((last_tick == 16'hFFFF) && (tick_in == 16'd1));
    wire l01_reepoch   = l01_ok && (!non_tick_kill) && l01_tick_ok &&
                         (kill_latched || trap_latched || (last_tick == 16'hFFFF));
    wire bad_tick      = (!l01_reepoch) && (tick_in <= last_tick);
    wire hard_kill     = non_tick_kill || bad_tick;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            last_tick        <= 16'd0;
            rfm_a            <= 32'd0;
            rfm_b            <= 32'd0;
            m_ab_q           <= 16'd0;
            m_ba_q           <= 16'd0;
            rfm_p            <= 1'b0;
            rosetta_tag_q    <= 16'd0;
            cand_ifm_q       <= 16'd0;
            ifm_fuse_q       <= 16'd0;
            kill_latched     <= 1'b0;
            trap_latched     <= 1'b0;
            commit_count     <= 16'd0;
            wal_tag          <= IREI_WAL_GENESIS;
            gate_state_out   <= IREI_GATE_HOLD;
            actuate_5v_out   <= 1'b0;
        end else if (!logic_rst_n) begin
            /* RESET_logic != RESET_safety: clear D1 phase & 5.00 V actuation; preserve D2 scars & latches */
            rfm_a            <= 32'd0;
            rfm_b            <= 32'd0;
            m_ab_q           <= 16'd0;
            m_ba_q           <= 16'd0;
            rfm_p            <= 1'b0;
            rosetta_tag_q    <= 16'd0;
            cand_ifm_q       <= 16'd0;
            actuate_5v_out   <= 1'b0;
            gate_state_out   <= kill_latched ? IREI_GATE_KILL :
                                (trap_latched ? IREI_GATE_TRAP : IREI_GATE_HOLD);
        end else if (step_en) begin
            if (l01_reepoch) begin
                wal_tag        <= wal_l01_nxt;
                last_tick      <= tick_in;
                kill_latched   <= 1'b0;
                trap_latched   <= 1'b0;
                rfm_p          <= 1'b0;
                gate_state_out <= IREI_GATE_HOLD;
                actuate_5v_out <= 1'b0;
            end else begin
                if ((!bad_tick) && (!ext_hazard_in)) begin
                    last_tick <= tick_in;
                end

                if (hard_kill) begin
                    kill_latched   <= 1'b1;
                    rfm_p          <= 1'b0;
                    gate_state_out <= IREI_GATE_KILL;
                    actuate_5v_out <= 1'b0;
                end else if (kill_latched) begin
                    gate_state_out <= IREI_GATE_KILL;
                    actuate_5v_out <= 1'b0;
                end else if (trap_latched) begin
                    gate_state_out <= IREI_GATE_TRAP;
                    actuate_5v_out <= 1'b0;
                end else if (!rfm_p) begin
                    rfm_a          <= {s_a, s_b};
                    rfm_b          <= fwd_word;
                    m_ab_q         <= m_ab;
                    m_ba_q         <= m_ba;
                    rosetta_tag_q  <= tag_sym;
                    cand_ifm_q     <= cand_ifm_mask;
                    rfm_p          <= 1'b1;
                    gate_state_out <= IREI_GATE_HOLD;
                    actuate_5v_out <= 1'b0;
                end else begin
                    rfm_p <= 1'b0;
                    if (mask_tamper || (rec_word != rfm_a)) begin
                        trap_latched   <= 1'b1;
                        gate_state_out <= IREI_GATE_TRAP;
                        actuate_5v_out <= 1'b0;
                    end else if ((latency_ticks > IREI_LAT_ACTIVE_MAX) || (pi_risk >= tau_limit)) begin
                        trap_latched   <= 1'b1;
                        gate_state_out <= IREI_GATE_TRAP;
                        actuate_5v_out <= 1'b0;
                    end else if ((w_ext_id == 16'd0) || (paid_heat_krj < req_heat16) || (commit_count == 16'hFFFF)) begin
                        gate_state_out <= IREI_GATE_HOLD;
                        actuate_5v_out <= 1'b0;
                    end else begin
                        ifm_fuse_q     <= fuse_next;
                        commit_count   <= commit_count + 16'd1;
                        wal_tag        <= wal_open_nxt;
                        gate_state_out <= IREI_GATE_OPEN;
                        actuate_5v_out <= 1'b1;
                    end
                end
            end
        end
    end

    assign rfm_p_out        = rfm_p;
    assign ifm_fuse_out     = ifm_fuse_q;
    assign kill_latched_out = kill_latched;
    assign trap_latched_out = trap_latched;
    assign commit_count_out = commit_count;
    assign last_tick_out    = last_tick;
    assign wal_tag_out      = wal_tag;
endmodule
