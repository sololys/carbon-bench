// kora_sylvester_hw_gate_sg48_top.sv
//
// Sluse-revidert Lattice iCE40UP5K-SG48 toppmodul for kora_sylvester_hw_gate:
//   - Eksplisitt SB_GB global klokkebuffer og ren por_rst_n uten kombinatorisk
//     LUT på asynkron reset-linje.
//   - Dedikerte 2-FF CDC-synkroniserere (fanout = 1) på SAMTLIGE asynkrone
//     inngangspinner inkludert ser_in og ser_shift_en (ingen torn writes).
//   - Obligatorisk oppstarts-HOLD under 2-syklus CDC-tømming (cdc_ready).
//   - Direkte 0-ns råkobber nød-inhibit (!hw_fault_async) på hpis_actuator_en
//     uten død boolsk logikk eller dobbel vifte på hw_line_active_async.

`default_nettype none

module kora_sylvester_hw_gate_sg48_top (
    input  wire clk_in,
    input  wire por_rst_n,
    input  wire frame_start_async,
    input  wire hw_fault_async,
    input  wire hw_line_active_async,
    input  wire wal_pre_committed_async,
    input  wire operator_ack_async,
    input  wire l01_reset_async,
    input  wire ser_in_async,
    input  wire ser_shift_en_async,
    output wire ser_out,
    output wire hpis_actuator_en
);

    wire clk_glb;
    SB_GB u_clk_gb (
        .USER_SIGNAL_TO_GLOBAL_BUFFER (clk_in),
        .GLOBAL_BUFFER_OUTPUT         (clk_glb)
    );

    logic       st_ff1,   st_sync, st_prev;
    logic       flt_ff1,  flt_sync;
    logic       line_ff1, line_sync;
    logic       wal_ff1,  wal_sync;
    logic       ack_ff1,  ack_sync;
    logic       rst_ff1,  rst_sync;
    logic       sin_ff1,  sin_sync;
    logic       sen_ff1,  sen_sync;
    logic [1:0] cdc_cnt;

    wire cdc_ready       = (cdc_cnt == 2'd2);
    wire frame_start_pls = cdc_ready && st_sync && (!st_prev);

    always_ff @(posedge clk_glb or negedge por_rst_n) begin
        if (!por_rst_n) begin
            st_ff1    <= 1'b0;
            st_sync   <= 1'b0;
            st_prev   <= 1'b0;
            flt_ff1   <= 1'b0;
            flt_sync  <= 1'b0;
            line_ff1  <= 1'b0;
            line_sync <= 1'b0;
            wal_ff1   <= 1'b0;
            wal_sync  <= 1'b0;
            ack_ff1   <= 1'b0;
            ack_sync  <= 1'b0;
            rst_ff1   <= 1'b0;
            rst_sync  <= 1'b0;
            sin_ff1   <= 1'b0;
            sin_sync  <= 1'b0;
            sen_ff1   <= 1'b0;
            sen_sync  <= 1'b0;
            cdc_cnt   <= 2'd0;
        end else begin
            st_ff1    <= frame_start_async;
            st_sync   <= st_ff1;
            st_prev   <= st_sync;
            flt_ff1   <= hw_fault_async;
            flt_sync  <= flt_ff1;
            line_ff1  <= hw_line_active_async;
            line_sync <= line_ff1;
            wal_ff1   <= wal_pre_committed_async;
            wal_sync  <= wal_ff1;
            ack_ff1   <= operator_ack_async;
            ack_sync  <= ack_ff1;
            rst_ff1   <= l01_reset_async;
            rst_sync  <= rst_ff1;
            sin_ff1   <= ser_in_async;
            sin_sync  <= sin_ff1;
            sen_ff1   <= ser_shift_en_async;
            sen_sync  <= sen_ff1;
            if (!cdc_ready) begin
                cdc_cnt <= cdc_cnt + 2'd1;
            end
        end
    end

    // 336-bit input scan frame + 32-bit lossless reduction-parity output scan frame
    logic [335:0] in_shift;
    logic  [31:0] out_shift;

    wire        [7:0]  verdict;
    wire signed [31:0] u_out_safe;
    wire        [2:0]  pipe_stage;
    wire               frame_done;
    wire signed [31:0] p11_post, p12_post, p13_post, p22_post, p23_post, p33_post;
    wire signed [15:0] delta1;
    wire signed [31:0] delta2;
    wire signed [51:0] delta3;
    wire               sylvester_pd_ok;
    wire               sabotage_latched;
    wire               hw_open_fault;
    wire        [7:0]  open_debounce;
    wire        [7:0]  sabotage_count;

    kora_sylvester_hw_gate u_core (
        .clk               (clk_glb),
        .rst_n             (por_rst_n),
        .frame_start       (frame_start_pls),
        .tick              (in_shift[31:0]),
        .p11_in            ($signed(in_shift[47:32])),
        .p12_in            ($signed(in_shift[63:48])),
        .p13_in            ($signed(in_shift[79:64])),
        .p22_in            ($signed(in_shift[95:80])),
        .p23_in            ($signed(in_shift[111:96])),
        .p33_in            ($signed(in_shift[127:112])),
        .k1_q12            ($signed(in_shift[143:128])),
        .k2_q12            ($signed(in_shift[159:144])),
        .k3_q12            ($signed(in_shift[175:160])),
        .h1_q12            ($signed(in_shift[191:176])),
        .h2_q12            ($signed(in_shift[207:192])),
        .h3_q12            ($signed(in_shift[223:208])),
        .r_q12             ($signed(in_shift[239:224])),
        .u_classical       ($signed(in_shift[271:240])),
        .u_quantum         ($signed(in_shift[287:272])),
        .eps_q_q12         (in_shift[303:288]),
        .u_clamp_max       ($signed(in_shift[335:304])),
        .wal_pre_committed (cdc_ready && wal_sync),
        .hw_line_active    (cdc_ready && line_sync),
        .hw_fault_async    (cdc_ready && flt_sync),
        .operator_ack      (cdc_ready && ack_sync),
        .l01_reset         (cdc_ready && rst_sync),
        .verdict           (verdict),
        .u_out_safe        (u_out_safe),
        .pipe_stage        (pipe_stage),
        .frame_done        (frame_done),
        .p11_post          (p11_post),
        .p12_post          (p12_post),
        .p13_post          (p13_post),
        .p22_post          (p22_post),
        .p23_post          (p23_post),
        .p33_post          (p33_post),
        .delta1            (delta1),
        .delta2            (delta2),
        .delta3            (delta3),
        .sylvester_pd_ok   (sylvester_pd_ok),
        .sabotage_latched  (sabotage_latched),
        .hw_open_fault     (hw_open_fault),
        .open_debounce     (open_debounce),
        .sabotage_count    (sabotage_count)
    );

    wire alive_parity = (^u_out_safe) ^ (^p11_post) ^ (^p12_post) ^ (^p13_post) ^
                        (^p22_post) ^ (^p23_post) ^ (^p33_post) ^
                        (^delta1) ^ (^delta2) ^ (^delta3);

    // Synchronized TOCTOU-locked scan frame: in_shift freezes while pipe_stage != 0
    always_ff @(posedge clk_glb) begin
        if (cdc_ready && sen_sync && (pipe_stage == 3'd0)) begin
            in_shift  <= {in_shift[334:0], sin_sync};
            out_shift <= {out_shift[30:0], 1'b0};
        end else begin
            out_shift <= {
                verdict,
                pipe_stage,
                frame_done,
                sylvester_pd_ok,
                sabotage_latched,
                hw_open_fault,
                alive_parity,
                open_debounce,
                sabotage_count
            };
        end
    end

    // Direct 0-ns raw-copper emergency fault inhibit on HPIS power line
    assign hpis_actuator_en = (!hw_fault_async) && cdc_ready &&
                              (!sabotage_latched) && sylvester_pd_ok &&
                              (verdict == 8'hA5);
    assign ser_out          = out_shift[31];

endmodule

`default_nettype wire
