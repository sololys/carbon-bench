`timescale 1ns/1ps
`default_nettype none

/*
 * Cell 47 — Motherboard Space Geometry: MMU Page Boundary, cgroups v2 Collar,
 *              Durable fsync() Hysteresis & HPIS Copper Override Sluice
 * ==============================================================================
 * Lattice iCE40UP5K-SG48: 0 float, 0 SB_MAC16 DSP, 0 4D props, 0 t+1 lookahead.
 */

module motherboard_mmu_sluice (
    input  wire               clk, rst_n, logic_rst_n, ext_kill_in, eval_start,
    input  wire        [31:0] seq_tick_in, act_id_in, wit_id_in, l01_token_in,
    input  wire        [31:0] candidate_x_in, mirror_key_in, fwd_bus_y_in,
    input  wire        [31:0] addr_offset_in, page_bytes_in,
    input  wire        [31:0] mem_cur_pages_in, mem_high_pages_in, mem_max_pages_in,
    input  wire        [15:0] n_erased_bits_in, landauer_min_uj_in,
    input  wire        [31:0] q_diss_uj_in,
    input  wire        [15:0] hyst_area_pdq_in, hyst_min_pdq_in,
    input  wire        [15:0] dstate_wait_ticks_in, watchdog_max_ticks_in,
    input  wire        [7:0]  sigkill_sent_in, os_proc_reaped_in,
    input  wire signed [15:0] u_cmd_in, u_max_in,
    input  wire        [15:0] weir_pressure_in, weir_geom_max_in,
    input  wire        [7:0]  cand_scar_in, flags_in,
    output wire               busy_out, eval_done_out, actuate_5v, weir_dump_out,
    output wire        [7:0]  state_out, scar_mask_out, fault_code_out, cooldown_out, cgroup_zone_out,
    output wire               roundtrip_ok_out, wal_appended_out,
    output wire        [15:0] voltage_mv_out, pi_comb_out, wal_count_out,
    output wire signed [15:0] u_out,
    output wire        [31:0] margin_pages_out, landauer_req_uj_out, wal_head_out
);

    localparam [7:0] STATE_KILL = 8'h00;
    localparam [7:0] STATE_HOLD = 8'h3C;
    localparam [7:0] STATE_TRAP = 8'h5A;
    localparam [7:0] STATE_OPEN = 8'hA5;
    localparam [7:0] CGROUP_CANDIDATE = 8'h01;

    localparam [7:0] FAULT_NONE              = 8'h00;
    localparam [7:0] FAULT_EXT_KILL          = 8'h01;
    localparam [7:0] FAULT_HPIS_SABOTAGE     = 8'h02;
    localparam [7:0] FAULT_WEIR_OVERFLOW     = 8'h03;
    localparam [7:0] FAULT_NON_MONOTONIC     = 8'h04;
    localparam [7:0] FAULT_POISON_INT16      = 8'h05;
    localparam [7:0] FAULT_BAD_PARAMS        = 8'h06;
    localparam [7:0] FAULT_RAIL_SHORT        = 8'h07;
    localparam [7:0] FAULT_MMU_PAGE_XOUT     = 8'h08;
    localparam [7:0] FAULT_CGROUP_MEM_MAX    = 8'h09;
    localparam [7:0] FAULT_DSTATE_WATCHDOG   = 8'h0A;
    localparam [7:0] FAULT_THERMO_HYSTERESIS = 8'h0B;

    localparam [7:0]  COOLDOWN_STEPS = 8'd2;
    localparam [31:0] L01_MAGIC      = 32'h52495331;
    localparam signed [15:0] POISON_I16 = -16'sd32768;

    localparam [1:0] FSM_IDLE    = 2'd0;
    localparam [1:0] FSM_CALC16  = 2'd1;
    localparam [1:0] FSM_PRE_WAL = 2'd2;
    localparam [1:0] FSM_COMMIT  = 2'd3;

    function automatic signed [15:0] clamp_i16(input signed [15:0] v, input signed [15:0] lim);
        reg signed [15:0] nlim;
        begin
            nlim = -lim;
            if (v < nlim)      clamp_i16 = nlim;
            else if (v > lim)  clamp_i16 = lim;
            else               clamp_i16 = v;
        end
    endfunction

    function automatic [31:0] wal_mix32(
        input [31:0] prev_head,
        input [31:0] seq_tick,
        input [31:0] wit_id,
        input [7:0]  verdict,
        input [15:0] u_bits,
        input [31:0] payload
    );
        reg [31:0] v0, v1, r1, v2, v3, r2, v4;
        begin
            v0 = prev_head ^ 32'h9E3779B9;
            v1 = v0 ^ seq_tick;
            r1 = {v1[24:0], v1[31:25]};
            v2 = r1 + wit_id;
            v3 = v2 ^ payload;
            r2 = {v3[18:0], v3[31:19]};
            v4 = r2 + {8'd0, verdict, u_bits};
            wal_mix32 = v4 ^ {16'd0, v4[31:16]};
        end
    endfunction

    reg        [1:0]  fsm_q;
    reg        [3:0]  step_cnt_q;
    reg               eval_done_q, wal_app_q, boot_verified_q, prev_l01_req_q, seq_started_q, rtrip_ok_q;
    reg        [7:0]  state_q, scar_mask_q, fault_code_q, cooldown_q, cgroup_zone_q;
    reg        [31:0] last_seq_tick_q, margin_pages_q, landauer_req_q, wal_head_q;
    reg        [15:0] pi_comb_q, wal_count_q;
    reg signed [15:0] u_out_q;

    /* Latched frame registers */
    reg        [31:0] seq_tick_r, act_id_r, wit_id_r, l01_token_r;
    reg        [31:0] candidate_x_r, mirror_key_r, fwd_bus_y_r, addr_offset_r, page_bytes_r;
    reg        [31:0] mem_cur_r, mem_high_r, mem_max_r, q_diss_r;
    reg        [15:0] hyst_area_r, hyst_min_r, dstate_wait_r, watchdog_max_r;
    reg        [15:0] weir_pressure_r, weir_geom_max_r;
    reg signed [15:0] u_cmd_r, u_max_r;
    reg        [7:0]  sigkill_sent_r, os_reaped_r, cand_scar_r, flags_r;
    reg               ext_kill_r, poison_in_r, bad_lmin_zero_r;

    /* 16-step shift-add Landauer accumulator (0 SB_MAC16 DSP!) */
    reg [31:0] mc_q, landauer_acc_q;
    reg [15:0] mp_q;

    /* Pipelined registers inside FSM_CALC16 */
    reg               bad_params_q, non_mono_q, weir_hit_q, self_wit_q, rtrip_pipe_q;
    reg               mmu_fault_q, dstate_kill_q, sigkill_wait_q, hyst_weak_q;
    reg        [7:0]  cg_zone_pipe_q;
    reg        [31:0] margin_pipe_q;
    reg signed [15:0] u_clmp_q;

    /* Pre-WAL staging registers */
    reg        [7:0]  st_next_q, scar_next_q, fault_next_q, cool_next_q, cg_next_q;
    reg               boot_next_q, non_mono_pre_q, rtrip_next_q, wal_l01_done_q, wal_open_do_q;
    reg        [15:0] pi_pre_q, wal_cnt_mid_q;
    reg signed [15:0] u_next_q;
    reg        [31:0] margin_next_q, lreq_next_q, wal_head_mid_q;

    wire poison_live_w = (u_cmd_in == POISON_I16) || (u_max_in == POISON_I16);

    wire claim_open_w     = flags_r[0];
    wire rail_p_w         = flags_r[1];
    wire rail_n_w         = flags_r[2];
    wire l01_req_w        = flags_r[3];
    wire l01_clrtrap_w    = flags_r[4];
    wire hpis_permit_w    = flags_r[5];
    wire hpis_bypass_w    = flags_r[6];
    wire sigsegv_caught_w = flags_r[7];
    wire l01_rising_w     = (!prev_l01_req_q) && l01_req_w;
    wire l01_auth_w       = l01_rising_w && (l01_token_r == L01_MAGIC);

    wire [31:0] recovered_x_w = {fwd_bus_y_r[15:0], fwd_bus_y_r[31:16]} ^ mirror_key_r;
    wire        thermo_viol_w = (q_diss_r < landauer_acc_q);
    wire        rail_short_w  = (rail_p_w == rail_n_w);

    wire [7:0] new_fault_w =
        ext_kill_r                         ? FAULT_EXT_KILL :
        (hpis_bypass_w || self_wit_q)      ? FAULT_HPIS_SABOTAGE :
        weir_hit_q                         ? FAULT_WEIR_OVERFLOW :
        non_mono_q                         ? FAULT_NON_MONOTONIC :
        poison_in_r                        ? FAULT_POISON_INT16 :
        bad_params_q                       ? FAULT_BAD_PARAMS :
        rail_short_w                       ? FAULT_RAIL_SHORT :
        mmu_fault_q                        ? FAULT_MMU_PAGE_XOUT :
        (cg_zone_pipe_q == STATE_KILL)     ? FAULT_CGROUP_MEM_MAX :
        dstate_kill_q                      ? FAULT_DSTATE_WATCHDOG :
        (claim_open_w && thermo_viol_w)    ? FAULT_THERMO_HYSTERESIS :
                                             FAULT_NONE;

    wire       trap_trig_w = (!rtrip_pipe_q) || sigsegv_caught_w;
    wire [7:0] eff_scar_w  = (cand_scar_r != 8'd0) ? cand_scar_r : 8'h01;
    wire [7:0] new_scars_w = trap_trig_w ? eff_scar_w : 8'h00;

    /* SLUSE-13: bitwise OR residual aggregation */
    wire [15:0] pi_comb_w =
        ((cg_zone_pipe_q == STATE_HOLD)                                               ? 16'h0001 : 16'h0000) |
        ((hyst_weak_q || ((!claim_open_w) && thermo_viol_w))                          ? 16'h0002 : 16'h0000) |
        (sigkill_wait_q                                                               ? 16'h0004 : 16'h0000) |
        ((!boot_verified_q)                                                           ? 16'h0040 : 16'h0000) |
        ((claim_open_w && ((act_id_r == 32'd0) || (wit_id_r == 32'd0) || (!hpis_permit_w))) ? 16'h0080 : 16'h0000);

    /* SLUSE-12: scar_mask evaluated strictly BEFORE pi_comb != 0 */
    wire [7:0] accum_scars_w = scar_mask_q | new_scars_w;
    wire       clr_trap_ok_w = l01_auth_w && l01_clrtrap_w && (new_scars_w == 8'd0);
    wire       has_fault_w   = (new_fault_w != FAULT_NONE);
    wire       in_kill_w     = (!has_fault_w) && (state_q == STATE_KILL);
    wire       kill_cool_w   = in_kill_w && (cooldown_q > 8'd0);
    wire       kill_recov_w  = in_kill_w && (cooldown_q == 8'd0) && l01_auth_w;
    wire       trap_active_w = (!has_fault_w) && (!in_kill_w) && (accum_scars_w != 8'd0) && (!clr_trap_ok_w);
    wire       norm_branch_w = (!has_fault_w) && (!in_kill_w) && (!trap_active_w);

    wire [7:0] next_scar_w =
        ((kill_recov_w && clr_trap_ok_w) || (norm_branch_w && clr_trap_ok_w)) ? 8'd0 : accum_scars_w;

    wire [15:0] cal_mask_w    = pi_comb_w & 16'hFFBF;
    wire        cal_clean_w   = (!claim_open_w) && (cal_mask_w == 16'd0) && (next_scar_w == 8'd0);
    wire        open_ok_w     = norm_branch_w && claim_open_w && (pi_comb_w == 16'd0) && rail_p_w && (!rail_n_w) && hpis_permit_w;
    wire [7:0]  kill_rec_st_w = ((accum_scars_w != 8'd0) && (!l01_clrtrap_w)) ? STATE_TRAP : STATE_HOLD;

    wire [7:0] next_state_w =
        has_fault_w   ? STATE_KILL :
        in_kill_w     ? (kill_recov_w ? kill_rec_st_w : STATE_KILL) :
        trap_active_w ? STATE_TRAP :
        open_ok_w     ? STATE_OPEN :
                        STATE_HOLD;

    wire [7:0] next_fault_w =
        has_fault_w  ? new_fault_w :
        kill_recov_w ? FAULT_NONE :
                       fault_code_q;

    wire [7:0] next_cool_w =
        has_fault_w ? COOLDOWN_STEPS :
        kill_cool_w ? (cooldown_q - 8'd1) :
                      cooldown_q;

    wire next_boot_w =
        (has_fault_w || in_kill_w)       ? 1'b0 :
        trap_active_w                    ? boot_verified_q :
        (norm_branch_w && clr_trap_ok_w) ? cal_clean_w :
        (norm_branch_w && cal_clean_w)   ? 1'b1 :
                                           boot_verified_q;

    wire signed [15:0] next_u_w = open_ok_w ? u_clmp_q : 16'sd0;
    wire wal_l01_ev_w           = kill_recov_w || (norm_branch_w && clr_trap_ok_w);

    wire [31:0] wal_l01_h_w = wal_mix32(
        wal_head_q, seq_tick_r, l01_token_r,
        kill_recov_w ? kill_rec_st_w : STATE_HOLD,
        16'd0, margin_pipe_q
    );
    wire [15:0] wal_cnt_inc1_w = (wal_count_q == 16'hFFFF) ? 16'hFFFF : (wal_count_q + 16'd1);
    wire [31:0] wal_open_h_w = wal_mix32(
        wal_head_mid_q, seq_tick_r, wit_id_r,
        STATE_OPEN, $unsigned(u_next_q), candidate_x_r
    );
    wire [15:0] wal_cnt_inc2_w = (wal_cnt_mid_q == 16'hFFFF) ? 16'hFFFF : (wal_cnt_mid_q + 16'd1);

    /* Live sub-cycle combinational safety mask (< 1 clk, SLUSE-09) */
    wire weir_live_hit_w   = (weir_geom_max_in == 16'd0) || (weir_pressure_in > weir_geom_max_in);
    wire rail_short_live_w = (state_q == STATE_OPEN) && (flags_in[1] == flags_in[2]);
    wire hpis_byp_live_w   = flags_in[6];
    wire immediate_fault   = ext_kill_in || weir_live_hit_w || rail_short_live_w || hpis_byp_live_w;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fsm_q <= FSM_IDLE; step_cnt_q <= 4'd0; eval_done_q <= 1'b0; wal_app_q <= 1'b0;
            boot_verified_q <= 1'b0; prev_l01_req_q <= 1'b0; seq_started_q <= 1'b0; rtrip_ok_q <= 1'b0;
            state_q <= STATE_HOLD; scar_mask_q <= 8'd0; fault_code_q <= FAULT_NONE; cooldown_q <= 8'd0; cgroup_zone_q <= 8'd0;
            last_seq_tick_q <= 32'd0; margin_pages_q <= 32'd0; landauer_req_q <= 32'd0; wal_head_q <= 32'd0;
            pi_comb_q <= 16'd0; wal_count_q <= 16'd0; u_out_q <= 16'sd0;

            seq_tick_r <= 32'd0; act_id_r <= 32'd0; wit_id_r <= 32'd0; l01_token_r <= 32'd0;
            candidate_x_r <= 32'd0; mirror_key_r <= 32'd0; fwd_bus_y_r <= 32'd0;
            addr_offset_r <= 32'd0; page_bytes_r <= 32'd0;
            mem_cur_r <= 32'd0; mem_high_r <= 32'd0; mem_max_r <= 32'd0; q_diss_r <= 32'd0;
            hyst_area_r <= 16'd0; hyst_min_r <= 16'd0; dstate_wait_r <= 16'd0; watchdog_max_r <= 16'd0;
            weir_pressure_r <= 16'd0; weir_geom_max_r <= 16'd0; u_cmd_r <= 16'sd0; u_max_r <= 16'sd0;
            sigkill_sent_r <= 8'd0; os_reaped_r <= 8'd0; cand_scar_r <= 8'd0; flags_r <= 8'd0;
            ext_kill_r <= 1'b0; poison_in_r <= 1'b0; bad_lmin_zero_r <= 1'b0;

            mc_q <= 32'd0; mp_q <= 16'd0; landauer_acc_q <= 32'd0;

            bad_params_q <= 1'b0; non_mono_q <= 1'b0; weir_hit_q <= 1'b0; self_wit_q <= 1'b0; rtrip_pipe_q <= 1'b0;
            mmu_fault_q <= 1'b0; dstate_kill_q <= 1'b0; sigkill_wait_q <= 1'b0; hyst_weak_q <= 1'b0;
            cg_zone_pipe_q <= 8'd0; margin_pipe_q <= 32'd0; u_clmp_q <= 16'sd0;

            st_next_q <= STATE_HOLD; scar_next_q <= 8'd0; fault_next_q <= FAULT_NONE; cool_next_q <= 8'd0; cg_next_q <= 8'd0;
            boot_next_q <= 1'b0; non_mono_pre_q <= 1'b0; rtrip_next_q <= 1'b0; wal_l01_done_q <= 1'b0; wal_open_do_q <= 1'b0;
            pi_pre_q <= 16'd0; wal_cnt_mid_q <= 16'd0; u_next_q <= 16'sd0;
            margin_next_q <= 32'd0; lreq_next_q <= 32'd0; wal_head_mid_q <= 32'd0;
        end else begin
            eval_done_q <= 1'b0;
            wal_app_q   <= 1'b0;

            if (!logic_rst_n) begin
                fsm_q   <= FSM_IDLE;
                u_out_q <= 16'sd0;
                if (state_q == STATE_OPEN) begin
                    state_q <= STATE_HOLD;
                end
            end else if (fsm_q == FSM_IDLE) begin
                if (eval_start) begin
                    if (state_q == STATE_OPEN) begin
                        state_q <= STATE_HOLD;
                    end
                    u_out_q <= 16'sd0;

                    seq_tick_r <= seq_tick_in; act_id_r <= act_id_in;
                    wit_id_r <= wit_id_in; l01_token_r <= l01_token_in;
                    candidate_x_r <= candidate_x_in; mirror_key_r <= mirror_key_in; fwd_bus_y_r <= fwd_bus_y_in;
                    addr_offset_r <= addr_offset_in; page_bytes_r <= page_bytes_in;
                    mem_cur_r <= mem_cur_pages_in; mem_high_r <= mem_high_pages_in;
                    mem_max_r <= mem_max_pages_in; q_diss_r <= q_diss_uj_in;
                    hyst_area_r <= hyst_area_pdq_in; hyst_min_r <= hyst_min_pdq_in;
                    dstate_wait_r <= dstate_wait_ticks_in; watchdog_max_r <= watchdog_max_ticks_in;
                    weir_pressure_r <= weir_pressure_in; weir_geom_max_r <= weir_geom_max_in;
                    u_cmd_r <= u_cmd_in; u_max_r <= u_max_in;
                    sigkill_sent_r <= sigkill_sent_in; os_reaped_r <= os_proc_reaped_in;
                    cand_scar_r <= cand_scar_in; flags_r <= flags_in;
                    ext_kill_r <= ext_kill_in; poison_in_r <= poison_live_w;
                    bad_lmin_zero_r <= (landauer_min_uj_in == 16'd0);

                    mc_q <= {16'd0, landauer_min_uj_in};
                    mp_q <= n_erased_bits_in;
                    landauer_acc_q <= 32'd0;
                    step_cnt_q     <= 4'd0;
                    fsm_q          <= FSM_CALC16;
                end else if (immediate_fault) begin
                    state_q         <= STATE_KILL;
                    fault_code_q    <= ext_kill_in     ? FAULT_EXT_KILL :
                                       hpis_byp_live_w ? FAULT_HPIS_SABOTAGE :
                                       weir_live_hit_w ? FAULT_WEIR_OVERFLOW :
                                                         FAULT_RAIL_SHORT;
                    cooldown_q      <= COOLDOWN_STEPS;
                    boot_verified_q <= 1'b0;
                    u_out_q         <= 16'sd0;
                end
            end else if (fsm_q == FSM_CALC16) begin
                ext_kill_r     <= ext_kill_r | ext_kill_in;
                landauer_acc_q <= landauer_acc_q + (mp_q[0] ? mc_q : 32'd0);
                mc_q           <= {mc_q[30:0], 1'b0};
                mp_q           <= {1'b0, mp_q[15:1]};

                bad_params_q <=
                    (page_bytes_r == 32'd0) || (mem_high_r == 32'd0) || (mem_max_r == 32'd0) ||
                    (mem_high_r > mem_max_r) || bad_lmin_zero_r || (hyst_min_r == 16'd0) ||
                    (watchdog_max_r == 16'd0) || (u_max_r <= 16'sd0);
                non_mono_q   <= seq_started_q && (seq_tick_r <= last_seq_tick_q);
                weir_hit_q   <= (weir_geom_max_r == 16'd0) || (weir_pressure_r > weir_geom_max_r);
                self_wit_q   <= claim_open_w && (act_id_r != 32'd0) && (act_id_r == wit_id_r);
                rtrip_pipe_q <= (recovered_x_w == candidate_x_r);
                mmu_fault_q  <= (!bad_params_q) && (addr_offset_r >= page_bytes_r);
                cg_zone_pipe_q <=
                    ((mem_high_r == 32'd0) || (mem_max_r == 32'd0) || (mem_high_r > mem_max_r)) ? STATE_KILL :
                    (mem_cur_r >= mem_max_r)                                                    ? STATE_KILL :
                    (mem_cur_r >= mem_high_r)                                                   ? STATE_HOLD :
                                                                                                  CGROUP_CANDIDATE;
                margin_pipe_q  <= (mem_cur_r < mem_max_r) ? (mem_max_r - mem_cur_r) : 32'd0;
                hyst_weak_q    <= (hyst_area_r < hyst_min_r);
                dstate_kill_q  <= (!bad_params_q) && (dstate_wait_r > watchdog_max_r);
                sigkill_wait_q <= (sigkill_sent_r != 8'd0) && (os_reaped_r == 8'd0) && (!dstate_kill_q);
                u_clmp_q       <= bad_params_q ? 16'sd0 : clamp_i16(u_cmd_r, u_max_r);

                if (step_cnt_q == 4'd15) begin
                    fsm_q <= FSM_PRE_WAL;
                end else begin
                    step_cnt_q <= step_cnt_q + 4'd1;
                end
            end else if (fsm_q == FSM_PRE_WAL) begin
                ext_kill_r     <= ext_kill_r | ext_kill_in;
                st_next_q      <= next_state_w;
                scar_next_q    <= next_scar_w;
                fault_next_q   <= next_fault_w;
                cool_next_q    <= next_cool_w;
                cg_next_q      <= cg_zone_pipe_q;
                boot_next_q    <= next_boot_w;
                non_mono_pre_q <= non_mono_q;
                rtrip_next_q   <= rtrip_pipe_q;
                u_next_q       <= next_u_w;
                pi_pre_q       <= pi_comb_w;
                margin_next_q  <= margin_pipe_q;
                lreq_next_q    <= landauer_acc_q;
                wal_l01_done_q <= wal_l01_ev_w;
                wal_open_do_q  <= open_ok_w;
                wal_head_mid_q <= wal_l01_ev_w ? wal_l01_h_w : wal_head_q;
                wal_cnt_mid_q  <= wal_l01_ev_w ? wal_cnt_inc1_w : wal_count_q;
                fsm_q          <= FSM_COMMIT;
            end else begin
                prev_l01_req_q <= l01_req_w;
                if (!non_mono_pre_q) begin
                    last_seq_tick_q <= seq_tick_r;
                    seq_started_q   <= 1'b1;
                end
                if (ext_kill_r || ext_kill_in) begin
                    state_q         <= STATE_KILL;
                    fault_code_q    <= FAULT_EXT_KILL;
                    cooldown_q      <= COOLDOWN_STEPS;
                    boot_verified_q <= 1'b0;
                    u_out_q         <= 16'sd0;
                    scar_mask_q     <= scar_next_q;
                    cgroup_zone_q   <= cg_next_q;
                    rtrip_ok_q      <= rtrip_next_q;
                    pi_comb_q       <= pi_pre_q;
                    margin_pages_q  <= margin_next_q;
                    landauer_req_q  <= lreq_next_q;
                end else begin
                    state_q         <= st_next_q;
                    scar_mask_q     <= scar_next_q;
                    fault_code_q    <= fault_next_q;
                    cooldown_q      <= cool_next_q;
                    cgroup_zone_q   <= cg_next_q;
                    boot_verified_q <= boot_next_q;
                    rtrip_ok_q      <= rtrip_next_q;
                    u_out_q         <= u_next_q;
                    pi_comb_q       <= pi_pre_q;
                    margin_pages_q  <= margin_next_q;
                    landauer_req_q  <= lreq_next_q;
                    wal_head_q      <= wal_open_do_q ? wal_open_h_w : wal_head_mid_q;
                    wal_count_q     <= wal_open_do_q ? wal_cnt_inc2_w : wal_cnt_mid_q;
                    wal_app_q       <= wal_l01_done_q || wal_open_do_q;
                end
                eval_done_q <= 1'b1;
                fsm_q       <= FSM_IDLE;
            end
        end
    end

    assign busy_out            = (fsm_q != FSM_IDLE);
    assign eval_done_out       = eval_done_q;
    assign state_out           = immediate_fault ? STATE_KILL : state_q;
    assign actuate_5v          = (!immediate_fault) && (state_q == STATE_OPEN);
    assign weir_dump_out       = weir_live_hit_w || (fault_code_q == FAULT_WEIR_OVERFLOW);
    assign voltage_mv_out      = ((!immediate_fault) && (state_q == STATE_OPEN)) ? 16'd5000 : 16'd0;
    assign u_out               = immediate_fault ? 16'sd0 : u_out_q;
    assign scar_mask_out       = scar_mask_q;
    assign fault_code_out      = ext_kill_in       ? FAULT_EXT_KILL :
                                 hpis_byp_live_w   ? FAULT_HPIS_SABOTAGE :
                                 weir_live_hit_w   ? FAULT_WEIR_OVERFLOW :
                                 rail_short_live_w ? FAULT_RAIL_SHORT :
                                                     fault_code_q;
    assign cooldown_out        = cooldown_q;
    assign cgroup_zone_out     = cgroup_zone_q;
    assign roundtrip_ok_out    = rtrip_ok_q;
    assign pi_comb_out         = pi_comb_q;
    assign margin_pages_out    = margin_pages_q;
    assign landauer_req_uj_out = landauer_req_q;
    assign wal_count_out       = wal_count_q;
    assign wal_head_out        = wal_head_q;
    assign wal_appended_out    = wal_app_q;

endmodule

`default_nettype wire
