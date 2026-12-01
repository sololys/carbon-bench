/* ============================================================================
 * carbon-bench // Cell 23 — etor_rawpacket_bram_sluice.sv
 * Synthesizable iCE40UP5K 512-Byte RawPacket v0.2 Sluice + Hardware SHA-256
 *
 * Architecture:
 *   - Stores the incoming 512-byte (256 x 16-bit LE) ETOR_RawPacket_v02 inside
 *     a synchronous SB_RAM40_4K EBR (pkt_bram[0:255]) + synchronous SHA-256
 *     round-constant ROM (sha_k_rom[0:63]).
 *   - Pass 1 (SHA-256): Computes full 8-block x 64-round FIPS 180-4 SHA-256
 *     over bytes [0..479] straight out of BRAM (pipelined W_t + K_t, <= 32-bit
 *     carry chains, 0 SB_MAC16 DSPs).
 *   - Pass 2 (Forensic Scan): Streams words [0..255] sequentially, auditing
 *     all 12 constitutional rules with zero 64-bit carry chains (split 32+32
 *     monotonicity checks, 35-bit shift-add 5*R >= 4*R_max curvature guard,
 *     zero gate wires from wall_time_ns, and full prev_hash/frame_hash check).
 * ============================================================================ */

`timescale 1ns / 1ps
`default_nettype none

module etor_rawpacket_bram_sluice (
    input  wire        clk,
    input  wire        rst_n,

    /* Synchronous 16-bit LE BRAM packet loader (256 words = 512 bytes) */
    input  wire        pkt_wr_en,
    input  wire [7:0]  pkt_wr_addr,
    input  wire [15:0] pkt_wr_data,

    /* Audit trigger, external copper/frame kill & physical Level 01 key-switch recovery */
    input  wire        audit_start,
    input  wire        ext_kill_in,
    input  wire        l01_physical_reset,

    /* Outputs */
    output reg         busy,
    output reg         audit_done,
    output reg  [7:0]  verdict_out,
    output reg  [15:0] fault_mask_out,
    output reg         kill_latched_out,
    output reg         trap_latched_out
);

    localparam [7:0] PHASE_KILL = 8'h00;
    localparam [7:0] PHASE_HOLD = 8'h3C;
    localparam [7:0] PHASE_TRAP = 8'h5A;
    localparam [7:0] PHASE_REV  = 8'h66;
    localparam [7:0] PHASE_OPEN = 8'hA5;
    localparam [7:0] PHASE_COLD = 8'hC3;

    /* ---- 1x SB_RAM40_4K: 256 x 16-bit = 4,096-bit = 512-byte RawPacket ---- */
    reg [15:0] pkt_bram [0:255];
    reg [7:0]  bram_raddr;
    reg [15:0] bram_rdata;

    always_ff @(posedge clk) begin
        if (pkt_wr_en) begin
            pkt_bram[pkt_wr_addr] <= pkt_wr_data;
        end
        bram_rdata <= pkt_bram[bram_raddr];
    end

    /* ---- Synchronous FIPS 180-4 K[0..63] ROM (inferred EBR on iCE40UP5K) ---- */
    reg [31:0] sha_k_rom [0:63];
    initial begin
        sha_k_rom[ 0]=32'h428a2f98; sha_k_rom[ 1]=32'h71374491; sha_k_rom[ 2]=32'hb5c0fbcf; sha_k_rom[ 3]=32'he9b5dba5;
        sha_k_rom[ 4]=32'h3956c25b; sha_k_rom[ 5]=32'h59f111f1; sha_k_rom[ 6]=32'h923f82a4; sha_k_rom[ 7]=32'hab1c5ed5;
        sha_k_rom[ 8]=32'hd807aa98; sha_k_rom[ 9]=32'h12835b01; sha_k_rom[10]=32'h243185be; sha_k_rom[11]=32'h550c7dc3;
        sha_k_rom[12]=32'h72be5d74; sha_k_rom[13]=32'h80deb1fe; sha_k_rom[14]=32'h9bdc06a7; sha_k_rom[15]=32'hc19bf174;
        sha_k_rom[16]=32'he49b69c1; sha_k_rom[17]=32'hefbe4786; sha_k_rom[18]=32'h0fc19dc6; sha_k_rom[19]=32'h240ca1cc;
        sha_k_rom[20]=32'h2de92c6f; sha_k_rom[21]=32'h4a7484aa; sha_k_rom[22]=32'h5cb0a9dc; sha_k_rom[23]=32'h76f988da;
        sha_k_rom[24]=32'h983e5152; sha_k_rom[25]=32'ha831c66d; sha_k_rom[26]=32'hb00327c8; sha_k_rom[27]=32'hbf597fc7;
        sha_k_rom[28]=32'hc6e00bf3; sha_k_rom[29]=32'hd5a79147; sha_k_rom[30]=32'h06ca6351; sha_k_rom[31]=32'h14292967;
        sha_k_rom[32]=32'h27b70a85; sha_k_rom[33]=32'h2e1b2138; sha_k_rom[34]=32'h4d2c6dfc; sha_k_rom[35]=32'h53380d13;
        sha_k_rom[36]=32'h650a7354; sha_k_rom[37]=32'h766a0abb; sha_k_rom[38]=32'h81c2c92e; sha_k_rom[39]=32'h92722c85;
        sha_k_rom[40]=32'ha2bfe8a1; sha_k_rom[41]=32'ha81a664b; sha_k_rom[42]=32'hc24b8b70; sha_k_rom[43]=32'hc76c51a3;
        sha_k_rom[44]=32'hd192e819; sha_k_rom[45]=32'hd6990624; sha_k_rom[46]=32'hf40e3585; sha_k_rom[47]=32'h106aa070;
        sha_k_rom[48]=32'h19a4c116; sha_k_rom[49]=32'h1e376c08; sha_k_rom[50]=32'h2748774c; sha_k_rom[51]=32'h34b0bcb5;
        sha_k_rom[52]=32'h391c0cb3; sha_k_rom[53]=32'h4ed8aa4a; sha_k_rom[54]=32'h5b9cca4f; sha_k_rom[55]=32'h682e6ff3;
        sha_k_rom[56]=32'h748f82ee; sha_k_rom[57]=32'h78a5636f; sha_k_rom[58]=32'h84c87814; sha_k_rom[59]=32'h8cc70208;
        sha_k_rom[60]=32'h90befffa; sha_k_rom[61]=32'ha4506ceb; sha_k_rom[62]=32'hbef9a3f7; sha_k_rom[63]=32'hc67178f2;
    end

    reg [5:0]  k_raddr;
    reg [31:0] k_rdata;
    always_ff @(posedge clk) begin
        k_rdata <= sha_k_rom[k_raddr];
    end

    /* ---- SHA-256 helper functions (pure wire permutations + XOR) ---- */
    function automatic [31:0] s0_fn(input [31:0] x);
        s0_fn = {x[6:0], x[31:7]} ^ {x[17:0], x[31:18]} ^ (x >> 3);
    endfunction

    function automatic [31:0] s1_fn(input [31:0] x);
        s1_fn = {x[16:0], x[31:17]} ^ {x[18:0], x[31:19]} ^ (x >> 10);
    endfunction

    function automatic [31:0] big_s0_fn(input [31:0] x);
        big_s0_fn = {x[1:0], x[31:2]} ^ {x[12:0], x[31:13]} ^ {x[21:0], x[31:22]};
    endfunction

    function automatic [31:0] big_s1_fn(input [31:0] x);
        big_s1_fn = {x[5:0], x[31:6]} ^ {x[10:0], x[31:11]} ^ {x[24:0], x[31:25]};
    endfunction

    /* ---- Persistent forensic chain state ---- */
    reg        chain_initialized;
    reg [31:0] last_seq;
    reg [31:0] last_mono_lo;
    reg [31:0] last_mono_hi;
    reg [31:0] last_frame_hash [0:7];

    /* ---- Per-audit working registers ---- */
    reg        l01_latched;
    reg [2:0]  sha_blk;
    reg [5:0]  sha_rnd;
    reg [31:0] sha_h [0:7];
    reg [31:0] sha_a, sha_b, sha_c, sha_d, sha_e, sha_f, sha_g, sha_hh;
    reg [31:0] w_sr  [0:15];
    reg [31:0] wk_sum_reg;
    reg [15:0] fetch_lo16;

    /* Combinational schedule expansion (2 adder levels max) */
    wire [31:0] w_exp_a  = w_sr[0] + w_sr[9];
    wire [31:0] w_exp_b  = s0_fn(w_sr[1]) + s1_fn(w_sr[14]);
    wire [31:0] w_exp_32 = w_exp_a + w_exp_b;

    /* Combinational SHA-256 compression round (registered wk_sum_reg) */
    wire [31:0] ch_val  = (sha_e & sha_f) ^ ((~sha_e) & sha_g);
    wire [31:0] maj_val = (sha_a & sha_b) ^ (sha_a & sha_c) ^ (sha_b & sha_c);
    wire [31:0] t1_a    = sha_hh + wk_sum_reg;
    wire [31:0] t1_b    = big_s1_fn(sha_e) + ch_val;
    wire [31:0] t1_val  = t1_a + t1_b;
    wire [31:0] t2_val  = big_s0_fn(sha_a) + maj_val;

    /* ---- Pass 2 streaming scan registers ---- */
    reg [7:0]  scan_idx;
    reg [15:0] lo_16;
    wire [31:0] u32_le = {bram_rdata, lo_16};
    wire [31:0] u32_be = {lo_16[7:0], lo_16[15:8], bram_rdata[7:0], bram_rdata[15:8]};

    reg [31:0] cur_mono_lo;
    reg [31:0] cur_mono_hi;
    reg [31:0] cur_seq;
    reg        mono_lo_le;
    reg        mono_lo_z;

    reg [31:0]        scratch32;
    reg [31:0]        r_reg;
    reg signed [34:0] r_times_5_reg;
    reg [31:0]        dr_reg;
    reg               d2r_pos;
    reg               rmax_nonpos;
    reg               r_breach_tmp;
    reg [15:0]        conf_bp_reg;
    reg [7:0]         hw_en_reg;
    reg [7:0]         commit_flag_reg;
    reg               c_lo_gt;
    reg               c_lo_z;
    reg               heat_lo_nz;

    /* Individual fault latches (bits 0..12) */
    reg f_hdr_pad;
    reg f_seq_mono;
    reg f_hash_chain;
    reg f_undecl_r;
    reg f_irrev_breach;
    reg f_hw_mismatch;
    reg f_thermal_rail;
    reg f_est_trap;
    reg f_commit_tamper;
    reg f_adc_clip;
    reg f_sensor_drift;
    reg f_curv_hold;
    reg f_missing_wext;

    /* 35-bit DSP-free shift-add curvature helper: 5 * r_reg vs 4 * u32_le */
    wire signed [34:0] r_times_5_comb = $signed({r_reg[31], r_reg, 2'b00}) +
                                        $signed({{3{r_reg[31]}}, r_reg});
    wire signed [34:0] rmax_times_4   = $signed({u32_le[31], u32_le, 2'b00});

    /* Parallel 33-bit dual-sensor difference (pipelined into scratch32 at scan_idx 31 -> 32) */
    wire [32:0] diff_ab = {1'b0, scratch32} - {1'b0, u32_le};
    wire [32:0] diff_ba = {1'b0, u32_le} - {1'b0, scratch32};

    /* Assembled fault vector in ST_FINAL */
    wire [15:0] base_faults = {
        3'b000,
        f_missing_wext,
        f_curv_hold,
        f_sensor_drift,
        f_adc_clip,
        f_commit_tamper,
        f_est_trap,
        f_thermal_rail,
        f_hw_mismatch,
        f_irrev_breach,
        f_undecl_r,
        f_hash_chain,
        f_seq_mono,
        f_hdr_pad
    };
    wire        final_hw_mm  = f_hw_mismatch || ((hw_en_reg == 8'd1) && (base_faults != 16'h0000));
    wire [15:0] faults_final = {base_faults[15:6], final_hw_mm, base_faults[4:0]};
    wire        kill_hit     = |(faults_final & 16'h007F);
    wire        trap_hit     = |(faults_final & 16'h0180);

    typedef enum logic [3:0] {
        ST_IDLE       = 4'd0,
        ST_SHA_INIT_B = 4'd1,
        ST_SHA_W_REQ0 = 4'd2,
        ST_SHA_W_REQ1 = 4'd3,
        ST_SHA_W_PREP = 4'd4,
        ST_SHA_RND_EX = 4'd5,
        ST_SHA_ADD_H  = 4'd6,
        ST_SCAN_PRIME = 4'd7,
        ST_SCAN_STEP  = 4'd8,
        ST_FINAL      = 4'd9
    } state_t;

    state_t state;
    integer idx_i;

    /* Helper: padded message word for block 7 rounds 8..15 */
    wire is_pad_word = (sha_blk == 3'd7) && (sha_rnd[3] == 1'b1);
    wire [31:0] pad_word_val = (sha_rnd[3:0] == 4'd8)  ? 32'h8000_0000 :
                               (sha_rnd[3:0] == 4'd15) ? 32'h0000_0F00 : 32'h0000_0000;
    wire [31:0] fetched_be32 = is_pad_word ? pad_word_val :
                               {fetch_lo16[7:0], fetch_lo16[15:8], bram_rdata[7:0], bram_rdata[15:8]};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state             <= ST_IDLE;
            busy              <= 1'b0;
            audit_done        <= 1'b0;
            verdict_out       <= PHASE_HOLD;
            fault_mask_out    <= 16'h0000;
            kill_latched_out  <= 1'b0;
            trap_latched_out  <= 1'b0;
            chain_initialized <= 1'b0;
            last_seq          <= 32'd0;
            last_mono_lo      <= 32'd0;
            last_mono_hi      <= 32'd0;
            for (idx_i = 0; idx_i < 8; idx_i = idx_i + 1) begin
                last_frame_hash[idx_i] <= 32'd0;
                sha_h[idx_i]           <= 32'd0;
            end
            for (idx_i = 0; idx_i < 16; idx_i = idx_i + 1) begin
                w_sr[idx_i] <= 32'd0;
            end
            bram_raddr      <= 8'd0;
            k_raddr         <= 6'd0;
            l01_latched     <= 1'b0;
            sha_blk         <= 3'd0;
            sha_rnd         <= 6'd0;
            sha_a           <= 32'd0; sha_b <= 32'd0; sha_c <= 32'd0; sha_d  <= 32'd0;
            sha_e           <= 32'd0; sha_f <= 32'd0; sha_g <= 32'd0; sha_hh <= 32'd0;
            wk_sum_reg      <= 32'd0;
            fetch_lo16      <= 16'd0;
            scan_idx        <= 8'd0;
            lo_16           <= 16'd0;
            cur_mono_lo     <= 32'd0;
            cur_mono_hi     <= 32'd0;
            cur_seq         <= 32'd0;
            mono_lo_le      <= 1'b0;
            mono_lo_z       <= 1'b0;
            scratch32       <= 32'd0;
            r_reg           <= 32'd0;
            r_times_5_reg   <= 35'sd0;
            dr_reg          <= 32'd0;
            d2r_pos         <= 1'b0;
            rmax_nonpos     <= 1'b0;
            r_breach_tmp    <= 1'b0;
            conf_bp_reg     <= 16'd0;
            hw_en_reg       <= 8'd0;
            commit_flag_reg <= 8'd0;
            c_lo_gt         <= 1'b0;
            c_lo_z          <= 1'b0;
            heat_lo_nz      <= 1'b0;
            f_hdr_pad       <= 1'b0;
            f_seq_mono      <= 1'b0;
            f_hash_chain    <= 1'b0;
            f_undecl_r      <= 1'b0;
            f_irrev_breach  <= 1'b0;
            f_hw_mismatch   <= 1'b0;
            f_thermal_rail  <= 1'b0;
            f_est_trap      <= 1'b0;
            f_commit_tamper <= 1'b0;
            f_adc_clip      <= 1'b0;
            f_sensor_drift  <= 1'b0;
            f_curv_hold     <= 1'b0;
            f_missing_wext  <= 1'b0;
        end else begin
            audit_done <= 1'b0;

            case (state)
                ST_IDLE: begin
                    busy <= 1'b0;
                    if (audit_start) begin
                        busy            <= 1'b1;
                        l01_latched     <= l01_physical_reset;
                        sha_blk         <= 3'd0;
                        sha_h[0]        <= 32'h6a09e667;
                        sha_h[1]        <= 32'hbb67ae85;
                        sha_h[2]        <= 32'h3c6ef372;
                        sha_h[3]        <= 32'ha54ff53a;
                        sha_h[4]        <= 32'h510e527f;
                        sha_h[5]        <= 32'h9b05688c;
                        sha_h[6]        <= 32'h1f83d9ab;
                        sha_h[7]        <= 32'h5be0cd19;
                        f_hdr_pad       <= 1'b0;
                        f_seq_mono      <= 1'b0;
                        f_hash_chain    <= 1'b0;
                        f_undecl_r      <= 1'b0;
                        f_irrev_breach  <= 1'b0;
                        f_hw_mismatch   <= 1'b0;
                        f_thermal_rail  <= 1'b0;
                        f_est_trap      <= 1'b0;
                        f_commit_tamper <= 1'b0;
                        f_adc_clip      <= 1'b0;
                        f_sensor_drift  <= 1'b0;
                        f_curv_hold     <= 1'b0;
                        f_missing_wext  <= 1'b0;
                        state           <= ST_SHA_INIT_B;
                    end
                end

                ST_SHA_INIT_B: begin
                    sha_a   <= sha_h[0];
                    sha_b   <= sha_h[1];
                    sha_c   <= sha_h[2];
                    sha_d   <= sha_h[3];
                    sha_e   <= sha_h[4];
                    sha_f   <= sha_h[5];
                    sha_g   <= sha_h[6];
                    sha_hh  <= sha_h[7];
                    sha_rnd <= 6'd0;
                    bram_raddr <= {sha_blk, 4'd0, 1'b0};
                    k_raddr    <= 6'd0;
                    state      <= ST_SHA_W_REQ0;
                end

                /* Rounds 0..15: fetch lo16, hi16, and K[rnd] synchronously */
                ST_SHA_W_REQ0: begin
                    /* bram_raddr = even word issued in previous cycle -> arrives next cycle */
                    bram_raddr <= {sha_blk, sha_rnd[3:0], 1'b1};
                    state      <= ST_SHA_W_REQ1;
                end

                ST_SHA_W_REQ1: begin
                    /* bram_rdata holds lo16; k_rdata will latch K[rnd] on this posedge */
                    fetch_lo16 <= bram_rdata;
                    k_raddr    <= sha_rnd + 6'd1;
                    state      <= ST_SHA_W_PREP;
                end

                ST_SHA_W_PREP: begin
                    /* bram_rdata holds hi16; k_rdata holds K[rnd]; k_raddr requests K[rnd+2] */
                    for (idx_i = 0; idx_i < 15; idx_i = idx_i + 1) begin
                        w_sr[idx_i] <= w_sr[idx_i + 1];
                    end
                    w_sr[15]   <= fetched_be32;
                    wk_sum_reg <= fetched_be32 + k_rdata;
                    k_raddr    <= sha_rnd + 6'd2;
                    state      <= ST_SHA_RND_EX;
                end

                ST_SHA_RND_EX: begin
                    /* Execute 1 SHA-256 compression round using registered wk_sum_reg */
                    sha_hh <= sha_g;
                    sha_g  <= sha_f;
                    sha_f  <= sha_e;
                    sha_e  <= sha_d + t1_val;
                    sha_d  <= sha_c;
                    sha_c  <= sha_b;
                    sha_b  <= sha_a;
                    sha_a  <= t1_val + t2_val;

                    if (sha_rnd == 6'd63) begin
                        state <= ST_SHA_ADD_H;
                    end else if (sha_rnd < 6'd15) begin
                        sha_rnd    <= sha_rnd + 6'd1;
                        bram_raddr <= {sha_blk, sha_rnd[3:0] + 4'd1, 1'b0};
                        k_raddr    <= sha_rnd + 6'd1;
                        state      <= ST_SHA_W_REQ0;
                    end else begin
                        /* Rounds 16..63: 1 clock per round! k_rdata holds K[sha_rnd + 1] */
                        sha_rnd <= sha_rnd + 6'd1;
                        k_raddr <= sha_rnd + 6'd3;
                        for (idx_i = 0; idx_i < 15; idx_i = idx_i + 1) begin
                            w_sr[idx_i] <= w_sr[idx_i + 1];
                        end
                        w_sr[15]   <= w_exp_32;
                        wk_sum_reg <= w_exp_32 + k_rdata;
                        state      <= ST_SHA_RND_EX;
                    end
                end

                ST_SHA_ADD_H: begin
                    sha_h[0] <= sha_h[0] + sha_a;
                    sha_h[1] <= sha_h[1] + sha_b;
                    sha_h[2] <= sha_h[2] + sha_c;
                    sha_h[3] <= sha_h[3] + sha_d;
                    sha_h[4] <= sha_h[4] + sha_e;
                    sha_h[5] <= sha_h[5] + sha_f;
                    sha_h[6] <= sha_h[6] + sha_g;
                    sha_h[7] <= sha_h[7] + sha_hh;
                    if (sha_blk == 3'd7) begin
                        bram_raddr <= 8'd0;
                        scan_idx   <= 8'd0;
                        state      <= ST_SCAN_PRIME;
                    end else begin
                        sha_blk <= sha_blk + 3'd1;
                        state   <= ST_SHA_INIT_B;
                    end
                end

                /* Prime synchronous BRAM pipeline: addr 0 issued -> request addr 1 */
                ST_SCAN_PRIME: begin
                    bram_raddr <= 8'd1;
                    scan_idx   <= 8'd0;
                    state      <= ST_SCAN_STEP;
                end

                /* Stream all 256 16-bit LE words (bram_rdata corresponds to scan_idx) */
                ST_SCAN_STEP: begin
                    if (scan_idx[0] == 1'b0) begin
                        lo_16 <= bram_rdata;
                    end

                    /* 1. Header & zero-padding [0..19] */
                    if (scan_idx == 8'd1 && u32_le != 32'h5241_5732) f_hdr_pad <= 1'b1;
                    if (scan_idx == 8'd2 && bram_rdata != 16'h0002)  f_hdr_pad <= 1'b1;
                    if (scan_idx == 8'd3 && bram_rdata != 16'd512)   f_hdr_pad <= 1'b1;
                    if (scan_idx == 8'd5) begin
                        cur_mono_lo <= u32_le;
                        mono_lo_le  <= (u32_le <= last_mono_lo);
                        mono_lo_z   <= (u32_le == 32'd0);
                    end
                    if (scan_idx == 8'd7) begin
                        cur_mono_hi <= u32_le;
                        if (!chain_initialized) begin
                            if ((u32_le == 32'd0) && mono_lo_z) f_seq_mono <= 1'b1;
                        end else begin
                            if ((u32_le < last_mono_hi) || ((u32_le == last_mono_hi) && mono_lo_le)) begin
                                f_seq_mono <= 1'b1;
                            end
                        end
                    end
                    /* scan_idx 8..11 = wall_time_ns -> QUARANTINED (zero gate wires!) */
                    if (scan_idx == 8'd13 && u32_le == 32'd0) f_hdr_pad <= 1'b1;
                    if (scan_idx == 8'd15) begin
                        cur_seq <= u32_le;
                        if (!chain_initialized) begin
                            if (u32_le != 32'd1) f_seq_mono <= 1'b1;
                        end else begin
                            if (u32_le != (last_seq + 32'd1)) f_seq_mono <= 1'b1;
                        end
                    end
                    if (scan_idx == 8'd16) begin
                        if (!(bram_rdata[15:8] == PHASE_KILL ||
                              bram_rdata[15:8] == PHASE_HOLD ||
                              bram_rdata[15:8] == PHASE_TRAP ||
                              bram_rdata[15:8] == PHASE_REV  ||
                              bram_rdata[15:8] == PHASE_OPEN ||
                              bram_rdata[15:8] == PHASE_COLD)) begin
                            f_hdr_pad <= 1'b1;
                        end
                    end
                    if ((scan_idx == 8'd17 || scan_idx == 8'd18 || scan_idx == 8'd19) && bram_rdata != 16'd0) begin
                        f_hdr_pad <= 1'b1;
                    end

                    /* 2. Sensors: 16-bit ETTR ADC [20..27] & Dual Temperature [29, 31] */
                    if (scan_idx >= 8'd20 && scan_idx <= 8'd27) begin
                        if (bram_rdata == 16'h0000 || bram_rdata >= 16'hFFF0) begin
                            f_adc_clip <= 1'b1;
                        end
                    end
                    if (scan_idx == 8'd29) begin
                        scratch32 <= u32_le;
                        if (u32_le > 32'd358150) f_thermal_rail <= 1'b1;
                    end
                    if (scan_idx == 8'd31) begin
                        scratch32 <= diff_ab[32] ? diff_ba[31:0] : diff_ab[31:0];
                        if (u32_le > 32'd358150) f_thermal_rail <= 1'b1;
                    end
                    if (scan_idx == 8'd32) begin
                        if (scratch32 > 32'd5000) f_sensor_drift <= 1'b1;
                    end

                    /* 3. Estimator: P_diag [68..83] & NIS [101, 103] */
                    if (scan_idx >= 8'd68 && scan_idx <= 8'd83 && scan_idx[0] == 1'b1) begin
                        if (u32_le == 32'd0) f_est_trap <= 1'b1;
                    end
                    if (scan_idx == 8'd101) begin
                        scratch32 <= u32_le;
                    end
                    if (scan_idx == 8'd103) begin
                        if (u32_le == 32'd0 || scratch32 > u32_le) f_est_trap <= 1'b1;
                    end

                    /* 4. Irreversibility [104..115] */
                    if (scan_idx == 8'd105) r_reg         <= u32_le;
                    if (scan_idx == 8'd106) r_times_5_reg <= r_times_5_comb;
                    if (scan_idx == 8'd107) dr_reg        <= u32_le;
                    if (scan_idx == 8'd109) d2r_pos       <= ($signed(u32_le) > 32'sd0);
                    if (scan_idx == 8'd111) begin
                        rmax_nonpos  <= ($signed(u32_le) <= 32'sd0);
                        r_breach_tmp <= ($signed(r_reg) < 32'sd0) || ($signed(r_reg) >= $signed(u32_le));
                        if (($signed(u32_le) > 32'sd0) && d2r_pos && (r_times_5_reg >= rmax_times_4)) begin
                            f_curv_hold <= 1'b1;
                        end
                    end
                    if (scan_idx == 8'd113) begin
                        if (rmax_nonpos || ($signed(u32_le) <= 32'sd0)) begin
                            f_undecl_r <= 1'b1;
                        end else if (r_breach_tmp || ($signed(dr_reg) > $signed(u32_le))) begin
                            f_irrev_breach <= 1'b1;
                        end
                    end

                    /* 5. Epistemic [116..123] */
                    if (scan_idx == 8'd116) conf_bp_reg <= bram_rdata;
                    if (scan_idx == 8'd121 && conf_bp_reg < bram_rdata) f_sensor_drift <= 1'b1;
                    if ((scan_idx == 8'd122 || scan_idx == 8'd123) && bram_rdata != 16'd0) f_hdr_pad <= 1'b1;

                    /* 7. Hardware Channel Truth [204..211] */
                    if (scan_idx == 8'd204) begin
                        hw_en_reg <= bram_rdata[7:0];
                        if (bram_rdata[7:0] > 8'd1 ||
                            bram_rdata[15:8] > 8'd1 ||
                            (bram_rdata[7:0] == 8'd1 && bram_rdata[15:8] == 8'd0)) begin
                            f_hw_mismatch <= 1'b1;
                        end
                    end
                    if (scan_idx == 8'd205 && bram_rdata[7:0] != 8'd0) begin
                        f_hw_mismatch <= 1'b1;
                    end
                    if (scan_idx == 8'd207) begin
                        if ((hw_en_reg == 8'd0 && $signed(u32_le) > 32'sd80) ||
                            (hw_en_reg == 8'd1 && $signed(u32_le) < 32'sd4750)) begin
                            f_hw_mismatch <= 1'b1;
                        end
                    end
                    if (scan_idx == 8'd208) begin
                        if (bram_rdata < 16'd4750 || bram_rdata > 16'd5250) f_thermal_rail <= 1'b1;
                    end
                    if (scan_idx == 8'd209 && bram_rdata > 16'd150) f_thermal_rail <= 1'b1;
                    if ((scan_idx == 8'd210 || scan_idx == 8'd211) && bram_rdata != 16'd0) f_hdr_pad <= 1'b1;

                    /* 8. Commit Capture [212..223] */
                    if (scan_idx == 8'd212) begin
                        commit_flag_reg <= bram_rdata[7:0];
                        if (bram_rdata[7:0] > 8'd1)  f_commit_tamper <= 1'b1;
                        if (bram_rdata[7:0] != 8'd1) f_missing_wext  <= 1'b1;
                    end
                    if (scan_idx == 8'd213) begin
                        if (commit_flag_reg == 8'd1 && bram_rdata[7:0] != 8'd1) f_commit_tamper <= 1'b1;
                        if (!f_undecl_r && bram_rdata[15:8] != 8'd0) f_irrev_breach <= 1'b1;
                    end
                    if (scan_idx == 8'd215 && u32_le == 32'd0) f_missing_wext <= 1'b1;
                    if (scan_idx == 8'd217) begin
                        c_lo_gt <= (u32_le > cur_mono_lo);
                        c_lo_z  <= (u32_le == 32'd0);
                    end
                    if (scan_idx == 8'd219) begin
                        if (commit_flag_reg == 8'd1) begin
                            if (((u32_le == 32'd0) && c_lo_z) ||
                                (u32_le > cur_mono_hi) ||
                                ((u32_le == cur_mono_hi) && c_lo_gt)) begin
                                f_commit_tamper <= 1'b1;
                            end
                        end
                    end
                    if (scan_idx == 8'd221) heat_lo_nz <= (u32_le != 32'd0);
                    if (scan_idx == 8'd223) begin
                        if (commit_flag_reg == 8'd1 && !heat_lo_nz && u32_le == 32'd0) begin
                            f_commit_tamper <= 1'b1;
                        end
                    end

                    /* 9. Cryptographic SHA-256 Anchor [224..255] */
                    if (scan_idx >= 8'd224 && scan_idx <= 8'd239 && scan_idx[0] == 1'b1) begin
                        if (u32_be != last_frame_hash[scan_idx[3:1]]) begin
                            f_hash_chain <= 1'b1;
                        end
                    end
                    if (scan_idx >= 8'd240 && scan_idx <= 8'd255 && scan_idx[0] == 1'b1) begin
                        if (u32_be != sha_h[scan_idx[3:1]]) begin
                            f_hash_chain <= 1'b1;
                        end
                    end

                    if (scan_idx == 8'd255) begin
                        state <= ST_FINAL;
                    end else begin
                        scan_idx   <= scan_idx + 8'd1;
                        bram_raddr <= scan_idx + 8'd2;
                    end
                end

                ST_FINAL: begin
                    fault_mask_out <= faults_final;

                    if (!ext_kill_in && (faults_final & 16'h0007) == 16'h0000) begin
                        chain_initialized <= 1'b1;
                        last_seq          <= cur_seq;
                        last_mono_lo      <= cur_mono_lo;
                        last_mono_hi      <= cur_mono_hi;
                        for (idx_i = 0; idx_i < 8; idx_i = idx_i + 1) begin
                            /* When f_hash_chain == 0, frame_hash == sha_h identically! */
                            last_frame_hash[idx_i] <= sha_h[idx_i];
                        end
                    end

                    if (kill_hit) begin
                        kill_latched_out <= 1'b1;
                        verdict_out      <= PHASE_KILL;
                    end else if (l01_latched) begin
                        if (trap_hit) begin
                            trap_latched_out <= 1'b1;
                            verdict_out      <= PHASE_TRAP;
                        end else begin
                            kill_latched_out <= 1'b0;
                            trap_latched_out <= 1'b0;
                            verdict_out      <= PHASE_HOLD;
                        end
                    end else if (kill_latched_out) begin
                        verdict_out      <= PHASE_KILL;
                    end else if (trap_hit || trap_latched_out) begin
                        trap_latched_out <= 1'b1;
                        verdict_out      <= PHASE_TRAP;
                    end else if (faults_final != 16'h0000) begin
                        verdict_out      <= PHASE_HOLD;
                    end else begin
                        verdict_out      <= PHASE_OPEN;
                    end

                    audit_done <= 1'b1;
                    busy       <= 1'b0;
                    state      <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase

            /* Sever control state & latch inner KILL without 1,800-FF SHA datapath CE fanout */
            if (ext_kill_in) begin
                state            <= ST_IDLE;
                busy             <= 1'b0;
                audit_done       <= 1'b0;
                verdict_out      <= PHASE_KILL;
                kill_latched_out <= 1'b1;
            end
        end
    end

endmodule

`default_nettype wire
