`timescale 1ns / 1ps

module tb_punkt_og_bane;
    reg               clk = 1'b0;
    reg               rst_n = 1'b0;
    reg               logic_rst_n = 1'b1;
    reg               step_en = 1'b0;

    reg        [1:0]  op_mode;
    reg       [15:0]  tick_in;
    reg signed [15:0] x0, x1, x2, x3;
    reg       [15:0]  box_limit, q_cool_max;
    reg        [1:0]  t0_shift, tau_shift;
    reg        [2:0]  delta_axes_3b, stiefel_mask_3b;
    reg signed [15:0] wave_omega, wave_k, force_n;
    reg       [15:0]  paid_diss, paid_heat_krj, w_ext_id;
    reg        [7:0]  pruned_mask, ky2_upper_leak;
    reg               wal_fsync_ack, hazard_in, req_raw_readout;
    reg               claim_zero_work, claim_work_at_rest, req_d2_undo;
    reg       [31:0]  l01_token;

    wire        [7:0]  gate_state_out;
    wire               actuate_5v_out;
    wire signed [15:0] anchor_x_out;
    wire       [15:0]  seal_cnt_out;
    wire               cand_armed_out;
    wire               kill_latched_out;
    wire       [15:0]  epoch_out;
    wire       [15:0]  last_tick_out;
    wire       [31:0]  wal_tag_out;

    always #5 clk = ~clk;

    punkt_og_bane_sluice dut (
        .clk(clk),
        .rst_n(rst_n),
        .logic_rst_n(logic_rst_n),
        .step_en(step_en),
        .op_mode(op_mode),
        .tick_in(tick_in),
        .x0(x0), .x1(x1), .x2(x2), .x3(x3),
        .box_limit(box_limit),
        .q_cool_max(q_cool_max),
        .t0_shift(t0_shift),
        .delta_axes_3b(delta_axes_3b),
        .stiefel_mask_3b(stiefel_mask_3b),
        .wave_omega(wave_omega),
        .wave_k(wave_k),
        .force_n(force_n),
        .paid_diss(paid_diss),
        .tau_shift(tau_shift),
        .pruned_mask(pruned_mask),
        .paid_heat_krj(paid_heat_krj),
        .w_ext_id(w_ext_id),
        .wal_fsync_ack(wal_fsync_ack),
        .hazard_in(hazard_in),
        .req_raw_readout(req_raw_readout),
        .claim_zero_work(claim_zero_work),
        .claim_work_at_rest(claim_work_at_rest),
        .req_d2_undo(req_d2_undo),
        .ky2_upper_leak(ky2_upper_leak),
        .l01_token(l01_token),
        .gate_state_out(gate_state_out),
        .actuate_5v_out(actuate_5v_out),
        .anchor_x_out(anchor_x_out),
        .seal_cnt_out(seal_cnt_out),
        .cand_armed_out(cand_armed_out),
        .kill_latched_out(kill_latched_out),
        .epoch_out(epoch_out),
        .last_tick_out(last_tick_out),
        .wal_tag_out(wal_tag_out)
    );

    task set_defaults(input [15:0] t, input signed [15:0] p0, input signed [15:0] p1, input signed [15:0] p2, input signed [15:0] p3);
        begin
            op_mode            = 2'd0;
            tick_in            = t;
            x0                 = p0;
            x1                 = p1;
            x2                 = p2;
            x3                 = p3;
            box_limit          = 16'd100;
            q_cool_max         = 16'd2000;
            t0_shift           = 2'd1;
            delta_axes_3b      = 3'b001;
            stiefel_mask_3b    = 3'b111;
            wave_omega         = 16'sd12;
            wave_k             = 16'sd12;
            force_n            = 16'sd5;
            paid_diss          = 16'd1200;
            tau_shift          = 2'd1;
            pruned_mask        = 8'h0F;
            paid_heat_krj      = 16'd12000;
            w_ext_id           = 16'h1001;
            wal_fsync_ack      = 1'b0;
            hazard_in          = 1'b0;
            req_raw_readout    = 1'b0;
            claim_zero_work    = 1'b0;
            claim_work_at_rest = 1'b0;
            req_d2_undo        = 1'b0;
            ky2_upper_leak     = 8'd0;
            l01_token          = 32'd0;
        end
    endtask

    task pulse_n(input integer n);
        integer k;
        begin
            for (k = 0; k < n; k = k + 1) begin
                @(negedge clk);
                step_en = 1'b1;
                @(posedge clk);
                #1;
                step_en = 1'b0;
            end
        end
    endtask

    task print_vec(input integer idx);
        integer mv;
        begin
            mv = actuate_5v_out ? 5000 : 0;
            $display(
                "V%02d state=0x%02x mv=%04d anc=%0d cnt=%03d arm=%0d kill=%0d ep=%02d wal=0x%08x",
                idx, gate_state_out, mv, anchor_x_out, seal_cnt_out,
                cand_armed_out, kill_latched_out, epoch_out, wal_tag_out
            );
        end
    endtask

    integer c;
    initial begin
        set_defaults(16'd0, 0, 0, 0, 0);
        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        #1 rst_n = 1'b1;
        @(posedge clk);

        /* V01 */ set_defaults(16'd1, 0, 8, 16, 24); pulse_n(1); print_vec(1);
        /* V02 */ set_defaults(16'd2, 0, 0, 0, 0); op_mode = 2'd1; wal_fsync_ack = 1'b1; pulse_n(398); print_vec(2);
        /* V03 */ set_defaults(16'd3, 0, 0, 0, 0); op_mode = 2'd1; wal_fsync_ack = 1'b0; pulse_n(1); print_vec(3);
        /* V04 */ set_defaults(16'd4, 0, 0, 0, 0); op_mode = 2'd1; wal_fsync_ack = 1'b1; pulse_n(1); print_vec(4);
        /* V05 */ set_defaults(16'd5, 24, 24, 24, 24); op_mode = 2'd1; hazard_in = 1'b1; pulse_n(1); print_vec(5);
        /* V06 */ set_defaults(16'd6, 24, 30, 36, 40); pulse_n(1); print_vec(6);
        /* V07 */ set_defaults(16'd7, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'hDEADBEEF; pulse_n(1); print_vec(7);
        /* V08 */ set_defaults(16'd8, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(8);
        /* V09 */ set_defaults(16'd9, 24, 24, 24, 24); pulse_n(1); print_vec(9);
        /* V10 */ set_defaults(16'd10, 24, 24, 24, 24); claim_work_at_rest = 1'b1; pulse_n(1); print_vec(10);
        /* V11 */ set_defaults(16'd11, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(11);
        /* V12 */ set_defaults(16'd12, 24, 120, 35, 40); pulse_n(1); print_vec(12);
        /* V13 */ set_defaults(16'd13, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(13);
        /* V14 */ set_defaults(16'd14, 24, 54, 54, 54); t0_shift = 2'd2; pulse_n(1); print_vec(14);
        /* V15 */ set_defaults(16'd15, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(15);
        /* V16 */ set_defaults(16'd16, 24, 30, 36, 40); delta_axes_3b = 3'b101; stiefel_mask_3b = 3'b011; pulse_n(1); print_vec(16);
        /* V17 */ set_defaults(16'd17, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(17);
        /* V18 */ set_defaults(16'd18, 24, 30, 36, 40); wave_omega = -16'sd12; wave_k = 16'sd12; pulse_n(1); print_vec(18);
        /* V19 */ set_defaults(16'd19, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(19);
        /* V20 */ set_defaults(16'd20, 24, 30, 36, 40); req_raw_readout = 1'b1; pulse_n(1); print_vec(20);
        /* V21 */ set_defaults(16'd21, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(21);
        /* V22 */ set_defaults(16'd22, 24, 30, 36, 40); paid_heat_krj = 16'd11415; pulse_n(1); print_vec(22);
        /* V23 */ set_defaults(16'd23, 24, 40, 24, 24); claim_zero_work = 1'b1; pulse_n(1); print_vec(23);
        /* V24 */ set_defaults(16'd24, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(24);
        /* V25 */ set_defaults(16'd25, 24, 40, 24, 24); pulse_n(1);
        op_mode = 2'd1; wal_fsync_ack = 1'b1;
        pulse_n(399);
        print_vec(25);
        /* V26 */ set_defaults(16'd26, 24, 32, 24, 24); force_n = 16'sd0; claim_zero_work = 1'b1; pulse_n(1); print_vec(26);
        /* V27 */ set_defaults(16'd20, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(27);
        /* V28 */ set_defaults(16'd28, 24, 24, 24, 24); op_mode = 2'd2; l01_token = 32'h5249534F; pulse_n(1); print_vec(28);

        $finish;
    end
endmodule
