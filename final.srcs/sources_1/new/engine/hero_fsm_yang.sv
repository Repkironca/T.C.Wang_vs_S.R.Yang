// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : hero_fsm_yang
// File    : final.srcs/sources_1/new/engine/hero_fsm_yang.sv
// Author  : 高全懋 (Group 13)
// Desc    : 2P Hero Skill FSM — 楊舜仁 (Yang Shun-Jen).
//           - Trigger AA: 0.60s CD, 200 px ranged shot @ 9 px/f
//           - LMB 新官上任: 6-round magazine (LED0-5), 0.45s root + warning line,
//                           piercing shot (320 px, 12 px/f, w=14, 20% slow, 15% fragile)
//           - 排隊理論 Reload: SW0-7 UP->DOWN gesture, 1.2s lock, supports proactive reload
//           - RMB 指數退避 (Lv.4): 280 px shot (50% slow 2.0s) + 140 px backhop
//                                  + 30% haste 2.0s (cancelled on attack/cast)
//           - MMB 舜人: 30s CD, 160 px instant blink toward cursor
// ============================================================================
`timescale 1ns / 1ps

module hero_fsm_yang (
  input  logic                      clk,
  input  logic                      rst_n,
  input  logic                      eng_ce,
  input  logic                      step_en,
  input  game_pkg::hero_state_t     yang,
  input  game_pkg::hero_stats_t     yang_stats,
  input  game_pkg::player_input_t   p2_in,
  input  logic [4:0]                aim_dir32_in,
  input  logic                      interrupt_pulse,
  output logic                      backhop_pulse,
  output logic [4:0]                backhop_dir32,
  output logic                      blink_pulse,
  output logic [4:0]                blink_dir32,
  output logic                      rmb_haste_pulse,
  output logic                      cancel_rmb_haste,
  output logic                      start_reload_pulse,
  output logic                      consume_ammo_pulse,
  output logic                      set_aa_cd,
  output logic                      set_lmb_cd,
  output logic                      set_rmb_cd,
  output logic                      set_mmb_cd,
  output logic                      reveal_pulse,
  output game_pkg::hero_anim_e      skill_anim_override,
  output logic                      skill_anim_valid,
  output game_pkg::proj_spawn_req_t proj_req
);
  import game_pkg::*;

  logic       charging_r;
  logic [4:0] charge_ticks_r;
  logic [4:0] charge_dir_r;

  px_t yx, yy;

  always_comb begin
    yx = fp_to_px(yang.x_fp);
    yy = fp_to_px(yang.y_fp);
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      charging_r          <= 1'b0;
      charge_ticks_r      <= 5'd0;
      charge_dir_r        <= 5'd8;
      backhop_pulse       <= 1'b0;
      backhop_dir32       <= 5'd24;
      blink_pulse         <= 1'b0;
      blink_dir32         <= 5'd8;
      rmb_haste_pulse     <= 1'b0;
      cancel_rmb_haste    <= 1'b0;
      start_reload_pulse  <= 1'b0;
      consume_ammo_pulse  <= 1'b0;
      set_aa_cd           <= 1'b0;
      set_lmb_cd          <= 1'b0;
      set_rmb_cd          <= 1'b0;
      set_mmb_cd          <= 1'b0;
      reveal_pulse        <= 1'b0;
      skill_anim_override <= ANIM_IDLE;
      skill_anim_valid    <= 1'b0;
      proj_req            <= '0;
    end else if (eng_ce) begin
      backhop_pulse       <= 1'b0;
      blink_pulse         <= 1'b0;
      rmb_haste_pulse     <= 1'b0;
      cancel_rmb_haste    <= 1'b0;
      start_reload_pulse  <= 1'b0;
      consume_ammo_pulse  <= 1'b0;
      set_aa_cd           <= 1'b0;
      set_lmb_cd          <= 1'b0;
      set_rmb_cd          <= 1'b0;
      set_mmb_cd          <= 1'b0;
      reveal_pulse        <= 1'b0;
      skill_anim_valid    <= 1'b0;
      proj_req            <= '0;

      // Asynchronous interrupt (Wang LMB knockup / MMB stun) cancels LMB charge
      if (interrupt_pulse) begin
        charging_r     <= 1'b0;
        charge_ticks_r <= 5'd0;
      end else if (step_en) begin
        if (!yang.alive || yang.stun_timer > 12'd0) begin
          charging_r     <= 1'b0;
          charge_ticks_r <= 5'd0;
        end else begin
          // ------------------------------------------------------------------
          // 1. SW0-SW7 Queueing Theory Reload (allowed anytime ammo < 6)
          // ------------------------------------------------------------------
          if (p2_in.reload_req && yang.reload_timer == 12'd0 && yang.ammo < YANG_MAG_SIZE) begin
            start_reload_pulse <= 1'b1;
            charging_r         <= 1'b0;
            charge_ticks_r     <= 5'd0;
          end

          // ------------------------------------------------------------------
          // 2. Ongoing LMB Charge (0.45s root + warning line -> fire piercing shot)
          // ------------------------------------------------------------------
          if (charging_r) begin
            skill_anim_override <= ANIM_LMB_CHARGE;
            skill_anim_valid    <= 1'b1;

            if (charge_ticks_r <= 5'd1) begin
              charging_r         <= 1'b0;
              charge_ticks_r     <= 5'd0;
              consume_ammo_pulse <= 1'b1;
              set_lmb_cd         <= 1'b1;
              reveal_pulse       <= 1'b1;
              cancel_rmb_haste   <= 1'b1;

              proj_req.valid         <= 1'b1;
              proj_req.ptype         <= PROJ_YANG_LMB;
              proj_req.owner_team    <= TEAM_2P;
              proj_req.dmg_src       <= DMG_SRC_HERO_2P;
              proj_req.start_x       <= yx;
              proj_req.start_y       <= yy;
              proj_req.dir32         <= charge_dir_r;
              proj_req.speed_fp      <= YANG_LMB_SPD_FP;
              proj_req.range_px      <= YANG_LMB_RANGE_PX;
              proj_req.half_width_px <= (YANG_LMB_WIDTH_PX >> 1);
              proj_req.dmg           <= yang_stats.lmb_dmg;
              proj_req.piercing      <= 1'b1;

              skill_anim_override    <= ANIM_LMB_CAST;
            end else begin
              charge_ticks_r <= charge_ticks_r - 5'd1;
            end
          end else begin
            // ----------------------------------------------------------------
            // 3. New Skill Casts & Auto-Attack (Immediate Press-to-Cast)
            //    AA (trigger_aa): Auto-aims nearest enemy automatically!
            // ----------------------------------------------------------------
            if (p2_in.mouse_m && yang.mmb_cd == 12'd0) begin
              // MMB: 舜人 (direction-only cast -> fixed 160 px instant blink)
              set_mmb_cd          <= 1'b1;
              blink_pulse         <= 1'b1;
              blink_dir32         <= aim_dir32_in;
              reveal_pulse        <= 1'b1;
              cancel_rmb_haste    <= 1'b1;
              skill_anim_override <= ANIM_MMB_CAST;
              skill_anim_valid    <= 1'b1;
            end else if (p2_in.mouse_r && yang_stats.rmb_unlocked && yang.rmb_cd == 12'd0) begin
              // RMB: 指數退避 (direction-only cast -> fixed shot + 140 px backhop + 30% haste 2.0s)
              set_rmb_cd          <= 1'b1;
              backhop_pulse       <= 1'b1;
              backhop_dir32       <= aim_dir32_in ^ 5'd16; // Opposite 180 deg direction
              rmb_haste_pulse     <= 1'b1;
              reveal_pulse        <= 1'b1;
              skill_anim_override <= ANIM_RMB_CAST;
              skill_anim_valid    <= 1'b1;

              proj_req.valid         <= 1'b1;
              proj_req.ptype         <= PROJ_YANG_RMB;
              proj_req.owner_team    <= TEAM_2P;
              proj_req.dmg_src       <= DMG_SRC_HERO_2P;
              proj_req.start_x       <= yx;
              proj_req.start_y       <= yy;
              proj_req.dir32         <= aim_dir32_in;
              proj_req.speed_fp      <= YANG_RMB_SPD_FP;
              proj_req.range_px      <= YANG_RMB_RANGE_PX;
              proj_req.half_width_px <= 12'd8;
              proj_req.dmg           <= yang_stats.rmb_dmg;
              proj_req.piercing      <= 1'b0;
            end else if (p2_in.mouse_l && yang.lmb_cd == 12'd0 &&
                         yang.reload_timer == 12'd0 && yang.ammo > 3'd0) begin
              // LMB: 新官上任 (begin 0.45s root + warning line -> fire piercing shot)
              charging_r          <= 1'b1;
              charge_ticks_r      <= YANG_LMB_CHARGE_TICKS[4:0];
              charge_dir_r        <= aim_dir32_in;
              reveal_pulse        <= 1'b1;
              cancel_rmb_haste    <= 1'b1;
              skill_anim_override <= ANIM_LMB_CHARGE;
              skill_anim_valid    <= 1'b1;
            end else if (p2_in.trigger_aa && yang.aa_cd == 12'd0) begin
              // Trigger AA: 200 px auto-aim single-target shot @ 9 px/f
              set_aa_cd           <= 1'b1;
              reveal_pulse        <= 1'b1;
              cancel_rmb_haste    <= 1'b1;
              skill_anim_override <= ANIM_AA;
              skill_anim_valid    <= 1'b1;

              proj_req.valid         <= 1'b1;
              proj_req.ptype         <= PROJ_YANG_AA;
              proj_req.owner_team    <= TEAM_2P;
              proj_req.dmg_src       <= DMG_SRC_HERO_2P;
              proj_req.start_x       <= yx;
              proj_req.start_y       <= yy;
              proj_req.dir32         <= aim_dir32_in;
              proj_req.speed_fp      <= YANG_AA_SPD_FP;
              proj_req.range_px      <= YANG_AA_RANGE_PX;
              proj_req.half_width_px <= 12'd6;
              proj_req.dmg           <= yang_stats.aa_dmg;
              proj_req.piercing      <= 1'b0;
            end
          end
        end
      end
    end
  end

endmodule : hero_fsm_yang
