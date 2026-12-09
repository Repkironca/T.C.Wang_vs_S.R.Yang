// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : game_engine
// File    : final.srcs/sources_1/new/engine/game_engine.sv
// Author  : 高全懋 / 蘇昱亘 (Group 13)
// Desc    : Master 60 Hz Authoritative Game Engine.
//           Executes a deterministic ~65-cycle sequential micro-FSM every
//           60 Hz tick so all entities share a single Combat Arbiter, single
//           entity_stat_lut, and low-LUT sequential loops, then packs the
//           258-byte game_state_pkt_t for local 1P VGA and Pmod TX to Slave.
// ============================================================================
`timescale 1ns / 1ps

module game_engine (
  input  logic                      clk,
  input  logic                      rst_n,
  input  logic                      tick_60hz,
  input  logic                      start_match_btn,
  input  game_pkg::player_input_t   p1_in,
  input  game_pkg::player_input_t   p2_in,
  output game_pkg::game_state_pkt_t state_pkt,
  output logic                      state_pkt_ready,
  output logic                      sfx_attack_pulse,
  output logic                      sfx_skill_pulse,
  output logic                      sfx_kill_pulse
);
  import game_pkg::*;

  // ==========================================================================
  // 1. Authoritative World State Registers (Master Only)
  // ==========================================================================
  game_phase_e     phase;
  logic [7:0]      frame_seq;
  logic [5:0]      subsec_cnt;  // 0..59 frames per second
  game_sec_t       game_sec;
  game_min_t       game_min;
  logic [5:0]      sec_in_min;  // 0..59 seconds per minute

  hero_state_t     heroes   [NUM_HEROES];
  minion_state_t   minions  [MAX_MINIONS];
  logic [2:0]      m_knock_timer [MAX_MINIONS]; // 0..7 (~0.75s @ /8 subsec) knock-up / stun for minions
  tower_state_t    towers   [NUM_TOWERS];
  nexus_state_t    nexus    [NUM_NEXUS];
  boss_state_t     boss;
  vanguard_state_t vanguard;
  medpack_state_t  medpacks [NUM_MEDPACKS];

  // Wave spawn timer (10s initial, then 25s interval; cannon every 2nd wave >= 3:00)
  tick14_t         wave_timer;
  logic [7:0]      wave_num;
  logic            spawn_wave_pending;
  logic [3:0]      spawn_sub_idx;

  // Bush stealth exposure, skill animation hold, damage popups & per-player target HUD
  logic [1:0]      bush_exposed;
  logic [4:0]      anim_hold_timer [NUM_HEROES];
  hero_anim_e      anim_hold_state [NUM_HEROES];
  dmg_popup_net_t  dmg_popups      [MAX_DMG_POPUPS];
  logic [5:0]      popup_ttl       [MAX_DMG_POPUPS];
  logic [1:0]      popup_wr_ptr;
  target_kind_e    last_tgt_kind   [NUM_HEROES];
  logic [3:0]      last_tgt_idx    [NUM_HEROES];
  logic [8:0]      last_tgt_ttl    [NUM_HEROES];

  // ==========================================================================
  // 2. LUT Instances (Lv.1-15 Hero Stats & Minute-Scaled Entity Stats)
  // ==========================================================================
  hero_stats_t   wang_stats, yang_stats;
  minion_type_e  lut_mtype;
  logic [1:0]    lut_tower_stack;
  minion_stats_t lut_mstats;
  hp_t           lut_boss_max_hp, lut_vang_max_hp;
  dmg_t          lut_tower_hero_dmg;

  stat_lut u_stat_wang (.hero_id(HERO_WANG), .level(heroes[0].level), .stats(wang_stats));
  stat_lut u_stat_yang (.hero_id(HERO_YANG), .level(heroes[1].level), .stats(yang_stats));

  entity_stat_lut u_ent_lut (
    .game_min         (game_min),
    .minion_type      (lut_mtype),
    .tower_ramp_stack (lut_tower_stack),
    .minion_stats     (lut_mstats),
    .boss_max_hp      (lut_boss_max_hp),
    .vanguard_max_hp  (lut_vang_max_hp),
    .tower_hero_dmg   (lut_tower_hero_dmg)
  );

  // ==========================================================================
  // 3. Micro-FSM State & Sub-Module Connections
  // ==========================================================================
  typedef enum logic [3:0] {
    MF_IDLE,
    MF_TIMERS_REGEN,
    MF_HERO_PHYS,
    MF_WANG_FSM,
    MF_WANG_SETTLE,
    MF_WANG_BURN,
    MF_YANG_FSM,
    MF_YANG_SETTLE,
    MF_WAVE_SPAWN,
    MF_MINION_LOOP,
    MF_MINION_SPLASH,
    MF_TOWER_LOOP,
    MF_BOSS_VANG,
    MF_BOSS_EXTRA,
    MF_PROJ_LOOP,
    MF_PACK_OUT
  } micro_fsm_e;

  micro_fsm_e  mf_state;
  logic [4:0]  loop_idx;
  logic        wang_burn_active_frame;
  logic        wang_aa_missed_struct;
  logic        wang_mmb_emp_frame;
  logic [MAX_MINIONS-1:0] dash_hit_min_mask;
  logic        vang_cleave_frame;
  logic        boss_slam_second_valid;
  team_e       boss_slam_second_hero;
  combat_evt_t vang_evt_latched;
  combat_evt_t splash_evt;
  combat_evt_t burn_evt;
  combat_evt_t boss_extra_evt;

  // 1-in-8 Engine Clock Enable (12.5 MHz = 80 ns/step) + 100 MHz boundary handshake
  logic [2:0]    eng_div_cnt;
  logic          eng_ce_r;
  logic          tick_pending_r;
  player_input_t p1_in_eng, p2_in_eng;

  // Shared Single Dual-Port BRAM Map ROM (map_tiles.mem) for ALL Engine Physics
  logic [12:0] phys_map_addr_a, phys_map_addr_b;
  logic [3:0]  phys_map_tile_a, phys_map_tile_b;
  map_tile_rom #(.ADDR_BITS(13), .FILE("map_tiles.mem")) u_phys_map (
    .clk    (clk),
    .ce     (eng_ce_r),
    .addr_a (phys_map_addr_a),
    .tile_a (phys_map_tile_a),
    .addr_b (phys_map_addr_b),
    .tile_b (phys_map_tile_b)
  );

  // Hero Physics (1P Wang & 2P Yang)
  logic        wang_dash_active, wang_dash_start;
  logic [4:0]  wang_dash_dir32;
  logic        yang_backhop_pulse, yang_blink_pulse;
  logic [4:0]  yang_backhop_dir32, yang_blink_dir32;
  logic        yang_jump_backhop_r, yang_jump_blink_r;
  logic [4:0]  yang_jump_dir_r;
  logic [4:0]  proj_sub_r;
  logic        proj_cur_active;
  logic [1:0]  m_bram_sub_r;
  logic        vang_m_found_r;
  logic [4:0]  vang_m_idx_r;
  px_t         vang_m_x_r, vang_m_y_r;
  logic        yang_m_found_r;
  px_t         yang_m_x_r, yang_m_y_r;
  logic        yang_auto_valid;
  px_t         yang_aa_tx_w, yang_aa_ty_w;
  px_t         m_cx_px_w, m_cy_px_w, m_nx_px_w, m_ny_px_w;
  px_t         lane_aim_sx_w, lane_aim_sy_w, lane_aim_tx_w, lane_aim_ty_w;
  px_t         sh_dir_sx_w, sh_dir_sy_w, sh_dir_tx_w, sh_dir_ty_w;
  logic        y_use_auto_w;
  logic [4:0]  shared_dir32_w;
  logic        m_cur_ku_w;
  logic [2:0]  m_cur_kt_w;

  logic [12:0] p1_addr_xy, p1_addr_xonly, p1_addr_yonly, p1_addr_mid;
  logic [12:0] p2_addr_xy, p2_addr_xonly, p2_addr_yonly, p2_addr_mid;
  logic [3:0]  p1_tile_xy, p1_tile_xonly, p1_tile_yonly, p1_tile_mid;
  logic [3:0]  p2_tile_xy, p2_tile_xonly, p2_tile_yonly, p2_tile_mid;
  logic [12:0] proj_probe_addr;

  fp_px_t      p1_nx_fp, p1_ny_fp, p2_nx_fp, p2_ny_fp;
  dir8_e       p1_ndir, p2_ndir;
  logic [2:0]  p1_nbush, p2_nbush;
  logic        p1_in_fnt, p2_in_fnt;

  // Multiplex the single shared dual-port BRAM across Hero Physics, Minions & Projectiles
  always_comb begin
    phys_map_addr_a = p1_addr_xy;
    phys_map_addr_b = p1_addr_xonly;
    if (mf_state == MF_HERO_PHYS) begin
      case (loop_idx)
        5'd0: begin phys_map_addr_a = p1_addr_xy;    phys_map_addr_b = p1_addr_xonly; end
        5'd1: begin phys_map_addr_a = p1_addr_yonly; phys_map_addr_b = p1_addr_mid;   end
        5'd2: begin phys_map_addr_a = p2_addr_xy;    phys_map_addr_b = p2_addr_xonly; end
        default: begin phys_map_addr_a = p2_addr_yonly; phys_map_addr_b = p2_addr_mid; end
      endcase
    end else if (mf_state == MF_YANG_SETTLE) begin
      phys_map_addr_a = p2_addr_xy;
      phys_map_addr_b = p2_addr_mid;
    end else if (mf_state == MF_MINION_LOOP) begin
      if (m_bram_sub_r == 2'd0) begin
        phys_map_addr_a = {m_ny_px_w[10:4], m_nx_px_w[9:4]}; // (nx, ny)
        phys_map_addr_b = {m_ny_px_w[10:4], m_cx_px_w[9:4]}; // (cur_x, ny) Y-slide
      end else begin
        phys_map_addr_a = {m_cy_px_w[10:4], m_nx_px_w[9:4]}; // (nx, cur_y) X-slide
        phys_map_addr_b = {m_cy_px_w[10:4], m_cx_px_w[9:4]};
      end
    end else if (mf_state == MF_PROJ_LOOP) begin
      phys_map_addr_a = proj_probe_addr;
      phys_map_addr_b = proj_probe_addr;
    end
  end

  hero_physics u_phys_p1 (
    .hero_in         (heroes[0]),
    .p_in            (p1_in_eng),
    .dash_active     (wang_dash_active),
    .dash_dir32      (wang_dash_dir32),
    .backhop_pulse   (1'b0),
    .backhop_dir32   (5'd0),
    .blink_pulse     (1'b0),
    .blink_dir32     (5'd0),
    .addr_xy         (p1_addr_xy),
    .addr_xonly      (p1_addr_xonly),
    .addr_yonly      (p1_addr_yonly),
    .addr_mid        (p1_addr_mid),
    .tile_xy         (p1_tile_xy),
    .tile_xonly      (p1_tile_xonly),
    .tile_yonly      (p1_tile_yonly),
    .tile_mid        (p1_tile_mid),
    .next_x_fp       (p1_nx_fp),
    .next_y_fp       (p1_ny_fp),
    .next_facing     (p1_ndir),
    .next_bush_id    (p1_nbush),
    .in_own_fountain (p1_in_fnt),
    .hit_wall        ()
  );

  hero_physics u_phys_p2 (
    .hero_in         (heroes[1]),
    .p_in            (p2_in_eng),
    .dash_active     (1'b0),
    .dash_dir32      (5'd0),
    .backhop_pulse   (yang_jump_backhop_r),
    .backhop_dir32   (yang_jump_dir_r),
    .blink_pulse     (yang_jump_blink_r),
    .blink_dir32     (yang_jump_dir_r),
    .addr_xy         (p2_addr_xy),
    .addr_xonly      (p2_addr_xonly),
    .addr_yonly      (p2_addr_yonly),
    .addr_mid        (p2_addr_mid),
    .tile_xy         (p2_tile_xy),
    .tile_xonly      (p2_tile_xonly),
    .tile_yonly      (p2_tile_yonly),
    .tile_mid        (p2_tile_mid),
    .next_x_fp       (p2_nx_fp),
    .next_y_fp       (p2_ny_fp),
    .next_facing     (p2_ndir),
    .next_bush_id    (p2_nbush),
    .in_own_fountain (p2_in_fnt),
    .hit_wall        ()
  );

  // Wang & Yang Skill FSMs
  logic           w_rmb_shield, w_rmb_burn_tick, w_lmb_cd_red, w_mmb_emp;
  logic           w_set_aa, w_set_lmb, w_set_rmb, w_set_mmb, w_reveal;
  logic [1:0]     w_next_aa_cnt;
  hero_anim_e     w_anim_ovr;
  logic           w_anim_val;
  combat_evt_t    w_evt;
  aoe_spawn_req_t w_aoe_req;

  hero_fsm_wang u_fsm_wang (
    .clk                 (clk),
    .rst_n               (rst_n),
    .eng_ce              (eng_ce_r),
    .step_en             (mf_state == MF_WANG_FSM),
    .wang                (heroes[0]),
    .wang_stats          (wang_stats),
    .p1_in               (p1_in_eng),
    .aim_dir32_in        (shared_dir32_w),
    .yang                (heroes[1]),
    .boss                (boss),
    .vanguard            (vanguard),
    .towers              (towers),
    .nexus_2p            (nexus[1]),
    .dash_active         (wang_dash_active),
    .dash_dir32          (wang_dash_dir32),
    .dash_start_pulse    (wang_dash_start),
    .rmb_shield_pulse    (w_rmb_shield),
    .rmb_burn_tick_pulse (w_rmb_burn_tick),
    .lmb_cd_reduce_pulse (w_lmb_cd_red),
    .mmb_emp_pulse       (w_mmb_emp),
    .set_aa_cd           (w_set_aa),
    .set_lmb_cd          (w_set_lmb),
    .set_rmb_cd          (w_set_rmb),
    .set_mmb_cd          (w_set_mmb),
    .reveal_pulse        (w_reveal),
    .next_aa_hit_cnt     (w_next_aa_cnt),
    .skill_anim_override (w_anim_ovr),
    .skill_anim_valid    (w_anim_val),
    .evt_out             (w_evt),
    .aoe_req             (w_aoe_req)
  );

  logic            y_rmb_haste, y_cancel_haste, y_start_reload, y_consume_ammo;
  logic            y_set_aa, y_set_lmb, y_set_rmb, y_set_mmb, y_reveal;
  hero_anim_e      y_anim_ovr;
  logic            y_anim_val;
  proj_spawn_req_t y_proj_req;
  logic            yang_interrupt_pulse;

  hero_fsm_yang u_fsm_yang (
    .clk                 (clk),
    .rst_n               (rst_n),
    .eng_ce              (eng_ce_r),
    .step_en             (mf_state == MF_YANG_FSM),
    .yang                (heroes[1]),
    .yang_stats          (yang_stats),
    .p2_in               (p2_in_eng),
    .aim_dir32_in        (shared_dir32_w),
    .interrupt_pulse     (yang_interrupt_pulse),
    .backhop_pulse       (yang_backhop_pulse),
    .backhop_dir32       (yang_backhop_dir32),
    .blink_pulse         (yang_blink_pulse),
    .blink_dir32         (yang_blink_dir32),
    .rmb_haste_pulse     (y_rmb_haste),
    .cancel_rmb_haste    (y_cancel_haste),
    .start_reload_pulse  (y_start_reload),
    .consume_ammo_pulse  (y_consume_ammo),
    .set_aa_cd           (y_set_aa),
    .set_lmb_cd          (y_set_lmb),
    .set_rmb_cd          (y_set_rmb),
    .set_mmb_cd          (y_set_mmb),
    .reveal_pulse        (y_reveal),
    .skill_anim_override (y_anim_ovr),
    .skill_anim_valid    (y_anim_val),
    .proj_req            (y_proj_req)
  );

  // Lane Unit Controller (Minions + 4 Towers + 2 Nexus Defense Turrets)
  fp_px_t          m_nx_fp, m_ny_fp;
  dir8_e           m_ndir;
  logic [2:0]      m_nwp;
  logic            m_atk_fired;
  combat_evt_t     m_melee_evt;
  proj_spawn_req_t m_proj_req, t_proj_req;
  logic            t_no_minion_dr, t_hero_in_rng_w, t_fire_shot, t_shot_is_hero;
  logic [1:0]      hero_visible_to_enemy;
  tower_state_t    struct_in_w;

  always_comb begin
    if (!loop_idx[2]) begin
      struct_in_w = towers[loop_idx[1:0]];
    end else begin
      struct_in_w                  = '0;
      struct_in_w.alive            = nexus[loop_idx[0]].alive;
      struct_in_w.team             = nexus[loop_idx[0]].team;
      struct_in_w.hp               = nexus[loop_idx[0]].hp;
      struct_in_w.atk_cd           = nexus[loop_idx[0]].atk_cd;
      struct_in_w.ramp_stack       = nexus[loop_idx[0]].ramp_stack;
      struct_in_w.ramp_reset_timer = nexus[loop_idx[0]].ramp_reset_timer;
      struct_in_w.aggro_hero       = nexus[loop_idx[0]].aggro_hero;
      struct_in_w.no_minion_dr     = nexus[loop_idx[0]].no_minion_dr;
    end
  end

  lane_unit_ctrl u_lane_ctrl (
    .is_struct_mode        (mf_state == MF_TOWER_LOOP),
    .hero_visible_to_enemy (hero_visible_to_enemy),
    .m_in                  (minions[loop_idx[3:0]]),
    .heroes                (heroes),
    .minions               (minions),
    .towers                (towers),
    .nexus                 (nexus),
    .vanguard              (vanguard),
    .m_next_x_fp           (m_nx_fp),
    .m_next_y_fp           (m_ny_fp),
    .m_next_dir            (m_ndir),
    .m_next_wp             (m_nwp),
    .m_attack_fired        (m_atk_fired),
    .m_melee_evt           (m_melee_evt),
    .m_proj_req            (m_proj_req),
    .t_idx                 (loop_idx[2:0]),
    .t_in                  (struct_in_w),
    .t_hero_dmg            (lut_tower_hero_dmg),
    .t_no_minion_dr        (t_no_minion_dr),
    .t_hero_in_rng_out     (t_hero_in_rng_w),
    .t_fire_shot           (t_fire_shot),
    .t_shot_is_hero        (t_shot_is_hero),
    .t_proj_req            (t_proj_req),
    .shared_dir32_in       (shared_dir32_w),
    .aim_sx_out            (lane_aim_sx_w),
    .aim_sy_out            (lane_aim_sy_w),
    .aim_tx_out            (lane_aim_tx_w),
    .aim_ty_out            (lane_aim_ty_w)
  );

  // Boss & Vanguard Controller
  logic            boss_atk_fired, boss_is_slam;
  combat_evt_t     boss_evt, vang_evt;
  aoe_spawn_req_t  boss_aoe_req, vang_aoe_req;
  fp_px_t          v_nx_fp, v_ny_fp;
  dir8_e           v_ndir;
  logic [2:0]      v_nwp;
  logic            v_atk_fired, v_cleave_pulse;

  boss_vanguard_ctrl u_boss_vang (
    .boss                  (boss),
    .vanguard              (vanguard),
    .heroes                (heroes),
    .vang_m_found          (vang_m_found_r),
    .vang_m_idx            (vang_m_idx_r),
    .vang_m_x              (vang_m_x_r),
    .vang_m_y              (vang_m_y_r),
    .towers                (towers),
    .nexus                 (nexus),
    .hero_visible_to_enemy (hero_visible_to_enemy),
    .boss_atk_fired        (boss_atk_fired),
    .boss_is_slam      (boss_is_slam),
    .boss_evt          (boss_evt),
    .boss_aoe_req      (boss_aoe_req),
    .vang_next_x_fp    (v_nx_fp),
    .vang_next_y_fp    (v_ny_fp),
    .vang_next_dir     (v_ndir),
    .vang_next_wp      (v_nwp),
    .vang_atk_fired    (v_atk_fired),
    .vang_cleave_pulse (v_cleave_pulse),
    .vang_evt          (vang_evt),
    .vang_aoe_req      (vang_aoe_req)
  );

  // Projectile & AoE Pool
  proj_spawn_req_t pool_proj_spawn;
  aoe_spawn_req_t  pool_aoe_spawn;
  proj_state_t     projs [MAX_PROJECTILES];
  aoe_state_t      aoes  [MAX_AOE];
  combat_evt_t     proj_hit_evt;

  always_comb begin
    pool_proj_spawn = '0;
    pool_aoe_spawn  = '0;

    if (y_proj_req.valid)                                                                        pool_proj_spawn = y_proj_req;
    else if (mf_state == MF_MINION_LOOP && m_bram_sub_r == 2'd0 && !m_cur_ku_w && m_proj_req.valid) pool_proj_spawn = m_proj_req;
    else if (mf_state == MF_TOWER_LOOP  && t_proj_req.valid)                                     pool_proj_spawn = t_proj_req;

    if (w_aoe_req.valid)                             pool_aoe_spawn = w_aoe_req;
    else if (mf_state == MF_BOSS_VANG && boss_aoe_req.valid) pool_aoe_spawn = boss_aoe_req;
    else if (mf_state == MF_BOSS_VANG && vang_aoe_req.valid) pool_aoe_spawn = vang_aoe_req;
  end

  logic [3:0] proj_min_idx_w;
  assign proj_min_idx_w = proj_sub_r[3:0] - 4'd2;

  proj_aoe_pool u_proj_aoe (
    .clk             (clk),
    .rst_n           (rst_n),
    .eng_ce          (eng_ce_r),
    .proj_spawn          (pool_proj_spawn),
    .proj_tower_tgt_hero (t_shot_is_hero),
    .aoe_spawn           (pool_aoe_spawn),
    .proj_step_en    (mf_state == MF_PROJ_LOOP && proj_sub_r == 5'd1),
    .proj_min_chk_en (mf_state == MF_PROJ_LOOP && proj_sub_r >= 5'd2),
    .proj_step_idx   (loop_idx[3:0]),
    .proj_min_idx    (proj_min_idx_w),
    .proj_min_in     (minions[proj_min_idx_w]),
    .aoe_tick_en     (mf_state == MF_TIMERS_REGEN),
    .proj_cur_active (proj_cur_active),
    .proj_probe_addr (proj_probe_addr),
    .proj_probe_tile (phys_map_tile_a),
    .heroes          (heroes),
    .towers          (towers),
    .nexus           (nexus),
    .boss            (boss),
    .vanguard        (vanguard),
    .projs           (projs),
    .aoes            (aoes),
    .hit_evt         (proj_hit_evt)
  );

  // Combat Arbiter (Single Damage / Shield / DR Settlement Pipeline)
  combat_evt_t active_evt;
  shield_t     arb_new_shield;
  hp_t         arb_new_hero_hp, arb_new_struct_hp;
  dmg_t        arb_eff_dmg, arb_struct_eff_dmg;
  logic        arb_killed_hero, arb_killed_struct;

  logic        arb_tgt_fragile, arb_tgt_dash_dr;
  shield_t     arb_cur_shield;
  hp_t         arb_cur_hero_hp, arb_cur_struct_hp;
  logic        arb_is_nexus, arb_no_minion_dr;
  logic [1:0]  arb_alive_towers;

  always_comb begin
    // Generate Wang RMB Burn event (Hero / Boss / Vanguard within 85 px)
    burn_evt = '0;
    if (mf_state == MF_WANG_BURN && wang_burn_active_frame && heroes[0].alive) begin
      if (loop_idx == 5'd0 && heroes[1].alive &&
          in_range(fp_to_px(heroes[0].x_fp), fp_to_px(heroes[0].y_fp),
                   fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp), WANG_RMB_RADIUS_PX)) begin
        burn_evt.valid    = 1'b1;
        burn_evt.tgt_kind = TGT_HERO_2P;
        burn_evt.src      = DMG_SRC_HERO_1P;
        burn_evt.raw_dmg  = wang_stats.rmb_dmg;
      end else if (loop_idx == 5'd1 && boss.alive &&
                   in_range(fp_to_px(heroes[0].x_fp), fp_to_px(heroes[0].y_fp),
                            fp_to_px(boss.x_fp), fp_to_px(boss.y_fp), WANG_RMB_RADIUS_PX)) begin
        burn_evt.valid    = 1'b1;
        burn_evt.tgt_kind = TGT_BOSS;
        burn_evt.src      = DMG_SRC_HERO_1P;
        burn_evt.raw_dmg  = wang_stats.rmb_dmg;
      end else if (loop_idx == 5'd2 && vanguard.active && vanguard.team == TEAM_2P &&
                   in_range(fp_to_px(heroes[0].x_fp), fp_to_px(heroes[0].y_fp),
                            fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp), WANG_RMB_RADIUS_PX)) begin
        burn_evt.valid    = 1'b1;
        burn_evt.tgt_kind = TGT_VANGUARD;
        burn_evt.src      = DMG_SRC_HERO_1P;
        burn_evt.raw_dmg  = wang_stats.rmb_dmg;
      end
    end

    // Generate Minion Splash / AA / Dash / EMP / Vanguard Cleave event (routed via Combat Arbiter for EXP!)
    splash_evt = '0;
    if (mf_state == MF_MINION_SPLASH && minions[loop_idx[3:0]].active) begin
      if (wang_aa_missed_struct && minions[loop_idx[3:0]].team == TEAM_2P &&
          in_range(fp_to_px(heroes[0].x_fp), fp_to_px(heroes[0].y_fp),
                   fp_to_px(minions[loop_idx[3:0]].x_fp), fp_to_px(minions[loop_idx[3:0]].y_fp), WANG_AA_RANGE_PX + 12'd12)) begin
        splash_evt.valid    = 1'b1;
        splash_evt.tgt_kind = TGT_MINION;
        splash_evt.tgt_idx  = loop_idx;
        splash_evt.src      = DMG_SRC_HERO_1P;
        splash_evt.raw_dmg  = wang_stats.aa_dmg;
      end else if (wang_dash_active && !dash_hit_min_mask[loop_idx[3:0]] && minions[loop_idx[3:0]].team == TEAM_2P &&
                   in_range(fp_to_px(heroes[0].x_fp), fp_to_px(heroes[0].y_fp),
                            fp_to_px(minions[loop_idx[3:0]].x_fp), fp_to_px(minions[loop_idx[3:0]].y_fp), 12'd34)) begin
        splash_evt.valid      = 1'b1;
        splash_evt.tgt_kind   = TGT_MINION;
        splash_evt.tgt_idx    = loop_idx;
        splash_evt.src        = DMG_SRC_HERO_1P;
        splash_evt.raw_dmg    = wang_stats.lmb_dmg;
        splash_evt.apply_stun = 1'b1;
        splash_evt.stun_ticks = WANG_LMB_STUN_TICKS; // 0.75s Knock-up!
      end else if (wang_mmb_emp_frame && minions[loop_idx[3:0]].team == TEAM_2P &&
                   in_range(fp_to_px(heroes[0].x_fp), fp_to_px(heroes[0].y_fp),
                            fp_to_px(minions[loop_idx[3:0]].x_fp), fp_to_px(minions[loop_idx[3:0]].y_fp), WANG_MMB_RADIUS_PX)) begin
        splash_evt.valid      = 1'b1;
        splash_evt.tgt_kind   = TGT_MINION;
        splash_evt.tgt_idx    = loop_idx;
        splash_evt.src        = DMG_SRC_HERO_1P;
        splash_evt.raw_dmg    = 12'd100;
        splash_evt.apply_stun = 1'b1;
        splash_evt.stun_ticks = WANG_MMB_STUN_TICKS; // 0.60s EMP Stun!
      end else if (wang_burn_active_frame && minions[loop_idx[3:0]].team == TEAM_2P &&
                   in_range(fp_to_px(heroes[0].x_fp), fp_to_px(heroes[0].y_fp),
                            fp_to_px(minions[loop_idx[3:0]].x_fp), fp_to_px(minions[loop_idx[3:0]].y_fp), WANG_RMB_RADIUS_PX)) begin
        splash_evt.valid    = 1'b1;
        splash_evt.tgt_kind = TGT_MINION;
        splash_evt.tgt_idx  = loop_idx;
        splash_evt.src      = DMG_SRC_HERO_1P;
        splash_evt.raw_dmg  = wang_stats.wang_burn_minion_dmg;
      end else if (vang_cleave_frame && vanguard.active && (minions[loop_idx[3:0]].team != vanguard.team) &&
                   in_range(fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp),
                            fp_to_px(minions[loop_idx[3:0]].x_fp), fp_to_px(minions[loop_idx[3:0]].y_fp), VANGUARD_CLEAVE_PX)) begin
        splash_evt.valid    = 1'b1;
        splash_evt.tgt_kind = TGT_MINION;
        splash_evt.tgt_idx  = loop_idx;
        splash_evt.src      = DMG_SRC_VANGUARD;
        splash_evt.raw_dmg  = VANGUARD_MINION_DMG;
      end
    end

    // Generate Boss 2nd-hero Slam or deferred Vanguard attack event
    boss_extra_evt = '0;
    if (mf_state == MF_BOSS_EXTRA) begin
      if (loop_idx == 5'd0 && boss_slam_second_valid) begin
        boss_extra_evt.valid      = 1'b1;
        boss_extra_evt.tgt_kind   = (boss_slam_second_hero == TEAM_1P) ? TGT_HERO_1P : TGT_HERO_2P;
        boss_extra_evt.src        = DMG_SRC_BOSS;
        boss_extra_evt.raw_dmg    = BOSS_SLAM_DMG;
        boss_extra_evt.apply_slow = 1'b1;
        boss_extra_evt.slow_pct   = BOSS_SLAM_SLOW_PCT[6:0];
        boss_extra_evt.slow_ticks = BOSS_SLAM_SLOW_TICKS;
      end else if (loop_idx == 5'd1 && vang_evt_latched.valid) begin
        boss_extra_evt = vang_evt_latched;
      end
    end

    // Select which single event enters the Combat Arbiter on this cycle
    active_evt = '0;
    if (mf_state == MF_WANG_SETTLE && w_evt.valid)
      active_evt = w_evt;
    else if (mf_state == MF_WANG_BURN && burn_evt.valid)
      active_evt = burn_evt;
    else if (mf_state == MF_MINION_LOOP && m_bram_sub_r == 2'd0 && !m_cur_ku_w && m_melee_evt.valid)
      active_evt = m_melee_evt;
    else if (mf_state == MF_MINION_SPLASH && splash_evt.valid)
      active_evt = splash_evt;
    else if (mf_state == MF_BOSS_VANG && boss_evt.valid)
      active_evt = boss_evt;
    else if (mf_state == MF_BOSS_EXTRA && boss_extra_evt.valid)
      active_evt = boss_extra_evt;
    else if (proj_hit_evt.valid)
      active_evt = proj_hit_evt;

    // Mux target defense parameters
    arb_tgt_fragile   = 1'b0;
    arb_tgt_dash_dr   = 1'b0;
    arb_cur_shield    = 12'd0;
    arb_cur_hero_hp   = 14'd0;
    arb_is_nexus      = 1'b0;
    arb_alive_towers  = 2'd0;
    arb_no_minion_dr  = 1'b0;
    arb_cur_struct_hp = 14'd0;

    if (active_evt.tgt_kind == TGT_HERO_1P) begin
      arb_tgt_fragile = (heroes[0].fragile_timer > 12'd0);
      arb_tgt_dash_dr = heroes[0].dash_dr_active;
      arb_cur_shield  = heroes[0].shield;
      arb_cur_hero_hp = heroes[0].hp;
    end else if (active_evt.tgt_kind == TGT_HERO_2P) begin
      arb_tgt_fragile = (heroes[1].fragile_timer > 12'd0);
      arb_tgt_dash_dr = 1'b0;
      arb_cur_shield  = heroes[1].shield;
      arb_cur_hero_hp = heroes[1].hp;
    end else if (active_evt.tgt_kind == TGT_TOWER) begin
      arb_is_nexus      = 1'b0;
      arb_no_minion_dr  = towers[active_evt.tgt_idx[1:0]].no_minion_dr;
      arb_cur_struct_hp = towers[active_evt.tgt_idx[1:0]].hp;
    end else if (active_evt.tgt_kind == TGT_NEXUS) begin
      arb_is_nexus      = 1'b1;
      arb_alive_towers  = nexus[active_evt.tgt_idx[0]].alive_towers;
      arb_no_minion_dr  = nexus[active_evt.tgt_idx[0]].no_minion_dr;
      arb_cur_struct_hp = nexus[active_evt.tgt_idx[0]].hp;
    end
  end

  combat_arbiter u_arbiter (
    .raw_dmg            (active_evt.raw_dmg),
    .target_fragile     (arb_tgt_fragile),
    .target_dash_dr     (arb_tgt_dash_dr),
    .cur_shield         (arb_cur_shield),
    .cur_hp             (arb_cur_hero_hp),
    .new_shield         (arb_new_shield),
    .new_hp             (arb_new_hero_hp),
    .eff_dmg_out        (arb_eff_dmg),
    .killed_hero        (arb_killed_hero),
    .struct_raw_dmg     (active_evt.is_cannon_vs_tower ? (active_evt.raw_dmg + (active_evt.raw_dmg >> 1)) : active_evt.raw_dmg),
    .is_nexus           (arb_is_nexus),
    .nexus_alive_towers (arb_alive_towers),
    .no_minion_dr       (arb_no_minion_dr),
    .struct_cur_hp      (arb_cur_struct_hp),
    .struct_new_hp      (arb_new_struct_hp),
    .struct_eff_dmg_out (arb_struct_eff_dmg),
    .killed_struct      (arb_killed_struct)
  );

  // LUT mux for wave spawn & tower/nexus ramp queries
  always_comb begin
    lut_tower_stack = loop_idx[2] ? nexus[loop_idx[0]].ramp_stack : towers[loop_idx[1:0]].ramp_stack;
    if (spawn_sub_idx == 4'd0 || spawn_sub_idx == 4'd1 ||
        spawn_sub_idx == 4'd4 || spawn_sub_idx == 4'd5 ||
        spawn_sub_idx == 4'd8 || spawn_sub_idx == 4'd9 ||
        spawn_sub_idx == 4'd12 || spawn_sub_idx == 4'd13)
      lut_mtype = MINION_MELEE;
    else if (spawn_sub_idx == 4'd2 || spawn_sub_idx == 4'd6 ||
             spawn_sub_idx == 4'd10 || spawn_sub_idx == 4'd14)
      lut_mtype = MINION_RANGED;
    else
      lut_mtype = MINION_CANNON;
  end

  assign yang_interrupt_pulse = active_evt.valid &&
                                (active_evt.tgt_kind == TGT_HERO_2P) &&
                                active_evt.interrupt_channel;

  // ==========================================================================
  // 4. Helper Task: Award EXP & Automatic Lv.1-15 Level-Up
  // ==========================================================================
  // (Executed inline inside the single authoritative always_ff block)

  // Camera helper to map screen cursor (640x480) -> world aim coordinate
  function automatic px_t screen_to_world_x(input px_t hero_x, input logic [9:0] cur_x);
    logic signed [13:0] cam_x, wx;
    cam_x = $signed({2'b0, hero_x}) - 14'sd320;
    if (cam_x < 14'sd0) cam_x = 14'sd0;
    else if (cam_x > $signed(MAP_W_PX - VGA_W)) cam_x = $signed(MAP_W_PX - VGA_W);
    wx = cam_x + $signed({4'b0, cur_x});
    return wx[11:0];
  endfunction

  function automatic px_t screen_to_world_y(input px_t hero_y, input logic [8:0] cur_y);
    logic signed [13:0] cam_y, wy;
    cam_y = $signed({2'b0, hero_y}) - 14'sd240;
    if (cam_y < 14'sd0) cam_y = 14'sd0;
    else if (cam_y > $signed(MAP_H_PX - VGA_H)) cam_y = $signed(MAP_H_PX - VGA_H);
    wy = cam_y + $signed({5'b0, cur_y});
    return wy[11:0];
  endfunction

  // ==========================================================================
  // 5. Module-Scope Combinational Helpers (Zero inline 'automatic' for Vivado GUI)
  // ==========================================================================
  logic        evt_hi, evt_ki, evt_ni, evt_boss_ki, evt_vang_ki;
  logic [3:0]  evt_mi;
  logic [1:0]  evt_ti;
  hero_stats_t evt_vic_st, evt_kil_st, evt_min_hst, evt_boss_kst, evt_vang_kst;
  logic        evt_opp_h, evt_is_lh, evt_in_xp;
  exp_t        evt_min_gained;
  logic [12:0] evt_hero_new_exp, evt_min_new_exp, evt_boss_new_exp, evt_vang_new_exp;
  hp_t         evt_boss_healed_hp;

  logic        sec_pulse_w;
  hero_stats_t hst_arr [NUM_HEROES];
  logic        in_fnt_arr [NUM_HEROES];
  hp_t         reg_add_arr [NUM_HEROES];
  logic        same_bush_w;

  logic        sp_is_cannon_w, sp_want_cannon_w;
  team_e       sp_team_w;
  lane_e       sp_lane_w;
  logic        sp_placed_tmp;
  logic [1:0]  tower_loop_ti_w;
  team_e       boss_other_h_w;

  // Shared single calc_ratio_q4 mux for MF_PACK_OUT (cycles 0..21 -> 1 instance total!)
  hp_t         pack_num_w, pack_den_w;
  logic [3:0]  pack_q4_w;

  // Damage popup coordinates/amount & shared per-player target HUD pack helper
  px_t         pop_x_w, pop_y_w;
  dmg_t        pop_dmg_w;
  logic        pop_valid_w;
  target_hud_t pack_thud_w;
  logic        thud_pi_w;
  target_kind_e thud_kind_w;
  logic [3:0]  thud_idx_w;
  hp_t         thud_hp_w, thud_max_w;
  logic [1:0]  thud_sub_w;
  logic        thud_team_w;

  always_comb begin
    evt_hi           = (active_evt.tgt_kind == TGT_HERO_2P);
    evt_ki           = ~evt_hi;
    evt_vic_st       = evt_hi ? yang_stats : wang_stats;
    evt_kil_st       = evt_ki ? yang_stats : wang_stats;
    evt_hero_new_exp = {1'b0, heroes[evt_ki].exp} + {1'b0, evt_vic_st.kill_exp_reward};

    evt_mi           = active_evt.tgt_idx[3:0];
    evt_opp_h        = (minions[evt_mi].team == TEAM_1P) ? 1'b1 : 1'b0;
    evt_is_lh        = (evt_opp_h == 1'b0 && active_evt.src == DMG_SRC_HERO_1P) ||
                       (evt_opp_h == 1'b1 && active_evt.src == DMG_SRC_HERO_2P);
    evt_in_xp        = heroes[evt_opp_h].alive &&
                       in_range(fp_to_px(minions[evt_mi].x_fp), fp_to_px(minions[evt_mi].y_fp),
                                fp_to_px(heroes[evt_opp_h].x_fp), fp_to_px(heroes[evt_opp_h].y_fp), EXP_SHARE_RADIUS_PX);
    evt_min_gained   = (minions[evt_mi].mtype == MINION_MELEE)  ? (evt_is_lh ? MELEE_EXP_LASTHIT  : MELEE_EXP_PASSIVE)  :
                       (minions[evt_mi].mtype == MINION_RANGED) ? (evt_is_lh ? RANGED_EXP_LASTHIT : RANGED_EXP_PASSIVE) :
                                                                  (evt_is_lh ? CANNON_EXP_LASTHIT : CANNON_EXP_PASSIVE);
    evt_min_hst      = evt_opp_h ? yang_stats : wang_stats;
    evt_min_new_exp  = {1'b0, heroes[evt_opp_h].exp} + {1'b0, evt_min_gained};

    evt_ti           = active_evt.tgt_idx[1:0];
    evt_ni           = active_evt.tgt_idx[0];

    evt_boss_ki      = (active_evt.src == DMG_SRC_HERO_2P) ? 1'b1 : 1'b0;
    evt_boss_kst     = evt_boss_ki ? yang_stats : wang_stats;
    evt_boss_healed_hp = heroes[evt_boss_ki].hp + evt_boss_kst.boss_kill_heal;
    evt_boss_new_exp = {1'b0, heroes[evt_boss_ki].exp} + {1'b0, BOSS_KILL_EXP};

    evt_vang_ki      = (vanguard.team == TEAM_1P) ? 1'b1 : 1'b0;
    evt_vang_kst     = evt_vang_ki ? yang_stats : wang_stats;
    evt_vang_new_exp = {1'b0, heroes[evt_vang_ki].exp} + {1'b0, VANGUARD_KILL_EXP};

    sec_pulse_w      = (subsec_cnt == 6'd59);
    hst_arr[0]       = wang_stats;
    hst_arr[1]       = yang_stats;
    in_fnt_arr[0]    = p1_in_fnt;
    in_fnt_arr[1]    = p2_in_fnt;

    reg_add_arr[0]   = ({6'd0, wang_stats.hp_regen_ps} << ((heroes[0].ooc_timer >= WANG_OOC_TICKS) ? 1 : 0))
                     + (p1_in_fnt ? wang_stats.fountain_heal_ps : 14'd0);
    reg_add_arr[1]   = {6'd0, yang_stats.hp_regen_ps}
                     + (p2_in_fnt ? yang_stats.fountain_heal_ps : 14'd0);

    same_bush_w              = (heroes[0].bush_id != 3'd0) && (heroes[0].bush_id == heroes[1].bush_id);
    hero_visible_to_enemy[0] = (heroes[0].bush_id == 3'd0) || same_bush_w || bush_exposed[0];
    hero_visible_to_enemy[1] = (heroes[1].bush_id == 3'd0) || same_bush_w || bush_exposed[1];

    // Minion pixel coordinates & single shared knock-up lookup for loop_idx
    m_cx_px_w  = fp_to_px(minions[loop_idx[3:0]].x_fp);
    m_cy_px_w  = fp_to_px(minions[loop_idx[3:0]].y_fp);
    m_nx_px_w  = fp_to_px(m_nx_fp);
    m_ny_px_w  = fp_to_px(m_ny_fp);
    m_cur_kt_w = m_knock_timer[loop_idx[3:0]];
    m_cur_ku_w = (m_cur_kt_w != 3'd0);

    // 2P Yang AA Auto-Aim Target (Hero > Vanguard > Boss > 1P Minion > 1P Towers > 1P Nexus)
    yang_auto_valid = 1'b0;
    yang_aa_tx_w    = heroes[1].aim_world_x;
    yang_aa_ty_w    = heroes[1].aim_world_y;
    if (heroes[1].alive) begin
      if (heroes[0].alive && hero_visible_to_enemy[0] &&
          in_range(fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp),
                   fp_to_px(heroes[0].x_fp), fp_to_px(heroes[0].y_fp), YANG_AA_RANGE_PX)) begin
        yang_auto_valid = 1'b1;
        yang_aa_tx_w    = fp_to_px(heroes[0].x_fp);
        yang_aa_ty_w    = fp_to_px(heroes[0].y_fp);
      end else if (vanguard.active && vanguard.team == TEAM_1P &&
                   in_range(fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp),
                            fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp), YANG_AA_RANGE_PX)) begin
        yang_auto_valid = 1'b1;
        yang_aa_tx_w    = fp_to_px(vanguard.x_fp);
        yang_aa_ty_w    = fp_to_px(vanguard.y_fp);
      end else if (boss.alive &&
                   in_range(fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp),
                            fp_to_px(boss.x_fp), fp_to_px(boss.y_fp), YANG_AA_RANGE_PX)) begin
        yang_auto_valid = 1'b1;
        yang_aa_tx_w    = fp_to_px(boss.x_fp);
        yang_aa_ty_w    = fp_to_px(boss.y_fp);
      end else if (yang_m_found_r) begin
        yang_auto_valid = 1'b1;
        yang_aa_tx_w    = yang_m_x_r;
        yang_aa_ty_w    = yang_m_y_r;
      end else if (towers[0].alive &&
                   in_range(fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp), TOWER_X[0], TOWER_Y[0], YANG_AA_RANGE_PX)) begin
        yang_auto_valid = 1'b1;
        yang_aa_tx_w    = TOWER_X[0];
        yang_aa_ty_w    = TOWER_Y[0];
      end else if (towers[1].alive &&
                   in_range(fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp), TOWER_X[1], TOWER_Y[1], YANG_AA_RANGE_PX)) begin
        yang_auto_valid = 1'b1;
        yang_aa_tx_w    = TOWER_X[1];
        yang_aa_ty_w    = TOWER_Y[1];
      end else if (nexus[0].alive &&
                   in_range(fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp), NEXUS_1P_X, NEXUS_1P_Y, YANG_AA_RANGE_PX)) begin
        yang_auto_valid = 1'b1;
        yang_aa_tx_w    = NEXUS_1P_X;
        yang_aa_ty_w    = NEXUS_1P_Y;
      end
    end

    // Single Shared vec_to_dir32 across Wang, Yang, Minions & Towers (saves ~900 LUTs!)
    y_use_auto_w = yang_auto_valid && p2_in_eng.trigger_aa && !(p2_in_eng.mouse_l || p2_in_eng.mouse_r || p2_in_eng.mouse_m);
    if (mf_state == MF_WANG_FSM) begin
      sh_dir_sx_w = fp_to_px(heroes[0].x_fp);
      sh_dir_sy_w = fp_to_px(heroes[0].y_fp);
      sh_dir_tx_w = heroes[0].aim_world_x;
      sh_dir_ty_w = heroes[0].aim_world_y;
    end else if (mf_state == MF_YANG_FSM) begin
      sh_dir_sx_w = fp_to_px(heroes[1].x_fp);
      sh_dir_sy_w = fp_to_px(heroes[1].y_fp);
      sh_dir_tx_w = y_use_auto_w ? yang_aa_tx_w : heroes[1].aim_world_x;
      sh_dir_ty_w = y_use_auto_w ? yang_aa_ty_w : heroes[1].aim_world_y;
    end else begin
      sh_dir_sx_w = lane_aim_sx_w;
      sh_dir_sy_w = lane_aim_sy_w;
      sh_dir_tx_w = lane_aim_tx_w;
      sh_dir_ty_w = lane_aim_ty_w;
    end
    shared_dir32_w = vec_to_dir32(
      $signed({1'b0, sh_dir_tx_w}) - $signed({1'b0, sh_dir_sx_w}),
      $signed({1'b0, sh_dir_ty_w}) - $signed({1'b0, sh_dir_sy_w})
    );

    sp_is_cannon_w   = (spawn_sub_idx[1:0] == 2'd3);
    sp_want_cannon_w = (game_sec >= CANNON_START_SEC) && (wave_num[0] == 1'b0);
    sp_team_w        = spawn_sub_idx[3] ? TEAM_2P : TEAM_1P;
    sp_lane_w        = spawn_sub_idx[2] ? LANE_RIGHT : LANE_LEFT;

    tower_loop_ti_w  = loop_idx[1:0];
    boss_other_h_w   = (boss_evt.tgt_kind == TGT_HERO_1P) ? TEAM_2P : TEAM_1P;

    // Damage popup coordinates & actual post-DR damage
    pop_x_w     = 12'd0;
    pop_y_w     = 12'd0;
    pop_dmg_w   = 12'd0;
    pop_valid_w = 1'b0;
    case (active_evt.tgt_kind)
      TGT_HERO_1P, TGT_HERO_2P: begin
        pop_x_w     = fp_to_px(heroes[evt_hi].x_fp);
        pop_y_w     = fp_to_px(heroes[evt_hi].y_fp);
        pop_dmg_w   = arb_eff_dmg;
        pop_valid_w = heroes[evt_hi].alive && (arb_eff_dmg > 12'd0);
      end
      TGT_MINION: begin
        pop_x_w     = fp_to_px(minions[evt_mi].x_fp);
        pop_y_w     = fp_to_px(minions[evt_mi].y_fp);
        pop_dmg_w   = active_evt.raw_dmg;
        pop_valid_w = minions[evt_mi].active && (active_evt.raw_dmg > 12'd0);
      end
      TGT_TOWER: begin
        pop_x_w     = TOWER_X[evt_ti];
        pop_y_w     = TOWER_Y[evt_ti];
        pop_dmg_w   = arb_struct_eff_dmg;
        pop_valid_w = towers[evt_ti].alive && (arb_struct_eff_dmg > 12'd0);
      end
      TGT_NEXUS: begin
        pop_x_w     = evt_ni ? NEXUS_2P_X : NEXUS_1P_X;
        pop_y_w     = evt_ni ? NEXUS_2P_Y : NEXUS_1P_Y;
        pop_dmg_w   = arb_struct_eff_dmg;
        pop_valid_w = nexus[evt_ni].alive && (arb_struct_eff_dmg > 12'd0);
      end
      TGT_BOSS: begin
        pop_x_w     = fp_to_px(boss.x_fp);
        pop_y_w     = fp_to_px(boss.y_fp);
        pop_dmg_w   = active_evt.raw_dmg;
        pop_valid_w = boss.alive && (active_evt.raw_dmg > 12'd0);
      end
      TGT_VANGUARD: begin
        pop_x_w     = fp_to_px(vanguard.x_fp);
        pop_y_w     = fp_to_px(vanguard.y_fp);
        pop_dmg_w   = active_evt.raw_dmg;
        pop_valid_w = vanguard.active && (active_evt.raw_dmg > 12'd0);
      end
      default: ;
    endcase

    // Shared Target Info HUD builder (packed on MF_PACK_OUT loop_idx 0 & 1)
    thud_pi_w   = loop_idx[0];
    thud_kind_w = (last_tgt_ttl[thud_pi_w] > 9'd0) ? last_tgt_kind[thud_pi_w] : TGT_NONE;
    thud_idx_w  = last_tgt_idx[thud_pi_w];
    thud_hp_w   = 14'd0;
    thud_max_w  = 14'd1;
    thud_sub_w  = 2'd0;
    thud_team_w = 1'b0;
    case (thud_kind_w)
      TGT_HERO_1P: begin
        thud_hp_w   = heroes[0].alive ? heroes[0].hp : 14'd0;
        thud_max_w  = wang_stats.max_hp;
        thud_team_w = 1'b0;
      end
      TGT_HERO_2P: begin
        thud_hp_w   = heroes[1].alive ? heroes[1].hp : 14'd0;
        thud_max_w  = yang_stats.max_hp;
        thud_team_w = 1'b1;
      end
      TGT_MINION: begin
        thud_hp_w   = minions[thud_idx_w].active ? minions[thud_idx_w].hp : 14'd0;
        thud_max_w  = minions[thud_idx_w].max_hp;
        thud_sub_w  = minions[thud_idx_w].mtype;
        thud_team_w = minions[thud_idx_w].team;
      end
      TGT_TOWER: begin
        thud_hp_w   = towers[thud_idx_w[1:0]].alive ? towers[thud_idx_w[1:0]].hp : 14'd0;
        thud_max_w  = TOWER_MAX_HP;
        thud_sub_w  = thud_idx_w[1:0];
        thud_team_w = towers[thud_idx_w[1:0]].team;
      end
      TGT_NEXUS: begin
        thud_hp_w   = nexus[thud_idx_w[0]].alive ? nexus[thud_idx_w[0]].hp : 14'd0;
        thud_max_w  = NEXUS_MAX_HP;
        thud_team_w = thud_idx_w[0];
      end
      TGT_BOSS: begin
        thud_hp_w   = boss.alive ? boss.hp : 14'd0;
        thud_max_w  = (boss.max_hp > 14'd0) ? boss.max_hp : 14'd4200;
        thud_team_w = 1'b1;
      end
      TGT_VANGUARD: begin
        thud_hp_w   = vanguard.active ? vanguard.hp : 14'd0;
        thud_max_w  = (vanguard.max_hp > 14'd0) ? vanguard.max_hp : 14'd2600;
        thud_team_w = vanguard.team;
      end
      default: ;
    endcase

    pack_thud_w.kind    = thud_kind_w;
    pack_thud_w.sub_idx = thud_sub_w;
    pack_thud_w.team    = thud_team_w;
    pack_thud_w.rsvd    = 2'd0;
    pack_thud_w.hp      = thud_hp_w;
    pack_thud_w.max_hp  = thud_max_w;
    pack_thud_w.hp_q4   = pack_q4_w;

    // Single shared calc_ratio_q4 input mux for MF_PACK_OUT (loop_idx 0..21)
    case (loop_idx)
      5'd16:   begin pack_num_w = {2'd0, heroes[0].exp}; pack_den_w = {2'd0, wang_stats.exp_to_next}; end
      5'd17:   begin pack_num_w = {2'd0, heroes[1].exp}; pack_den_w = {2'd0, yang_stats.exp_to_next}; end
      5'd18:   begin pack_num_w = boss.hp;               pack_den_w = boss.max_hp; end
      5'd19:   begin pack_num_w = vanguard.hp;           pack_den_w = vanguard.max_hp; end
      5'd20,
      5'd21:   begin pack_num_w = thud_hp_w;             pack_den_w = thud_max_w; end
      default: begin pack_num_w = minions[loop_idx[3:0]].hp; pack_den_w = minions[loop_idx[3:0]].max_hp; end
    endcase
    pack_q4_w = calc_ratio_q4(pack_num_w, pack_den_w);
  end

  // ==========================================================================
  // 6a. 100 MHz Boundary Divider & Handshake (8-cycle multicycle eng_ce_r)
  // ==========================================================================
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n || start_match_btn) begin
      eng_div_cnt     <= 3'd0;
      eng_ce_r        <= 1'b0;
      tick_pending_r  <= 1'b0;
      state_pkt_ready <= 1'b0;
    end else begin
      eng_div_cnt     <= eng_div_cnt + 3'd1;
      eng_ce_r        <= (eng_div_cnt == 3'd6);
      state_pkt_ready <= eng_ce_r && (mf_state == MF_PACK_OUT) && (loop_idx == 5'd21);
      if (tick_60hz)
        tick_pending_r <= 1'b1;
      else if (eng_ce_r && (mf_state == MF_IDLE) && tick_pending_r)
        tick_pending_r <= 1'b0;
    end
  end

  // ==========================================================================
  // 6b. Main Sequential Authoritative Update FSM (12.5 MHz eng_ce_r domain)
  // ==========================================================================
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n || start_match_btn) begin
      p1_in_eng          <= '0;
      p2_in_eng          <= '0;
      p1_in_eng.cursor_x <= 10'd320;
      p1_in_eng.cursor_y <= 9'd240;
      p2_in_eng.cursor_x <= 10'd320;
      p2_in_eng.cursor_y <= 9'd240;
      phase              <= PHASE_PLAY;
      frame_seq          <= 8'd0;
      subsec_cnt         <= 6'd0;
      game_sec           <= 12'd0;
      game_min           <= 5'd0;
      sec_in_min         <= 6'd0;
      mf_state           <= MF_IDLE;
      loop_idx           <= 5'd0;
      wave_timer         <= WAVE_FIRST_SPAWN_TICKS; // 10s first wave
      wave_num           <= 8'd0;
      spawn_wave_pending <= 1'b0;
      spawn_sub_idx      <= 4'd0;
      wang_burn_active_frame <= 1'b0;
      wang_aa_missed_struct  <= 1'b0;
      wang_mmb_emp_frame     <= 1'b0;
      dash_hit_min_mask      <= '0;
      vang_cleave_frame      <= 1'b0;
      bush_exposed           <= 2'b00;
      for (int h = 0; h < NUM_HEROES; h++) begin
        anim_hold_timer[h] <= 5'd0;
        anim_hold_state[h] <= ANIM_IDLE;
        last_tgt_kind[h]   <= TGT_NONE;
        last_tgt_idx[h]    <= 4'd0;
        last_tgt_ttl[h]    <= 9'd0;
      end
      for (int k = 0; k < MAX_DMG_POPUPS; k++) begin
        dmg_popups[k] <= '0;
        popup_ttl[k]  <= 6'd0;
      end
      popup_wr_ptr           <= 2'd0;
      boss_slam_second_valid <= 1'b0;
      boss_slam_second_hero  <= TEAM_1P;
      vang_evt_latched       <= '0;
      yang_jump_backhop_r    <= 1'b0;
      yang_jump_blink_r      <= 1'b0;
      yang_jump_dir_r        <= 5'd0;
      proj_sub_r             <= 5'd0;
      m_bram_sub_r           <= 2'd0;
      vang_m_found_r         <= 1'b0;
      vang_m_idx_r           <= 5'd0;
      vang_m_x_r             <= 12'd0;
      vang_m_y_r             <= 12'd0;
      yang_m_found_r         <= 1'b0;
      yang_m_x_r             <= 12'd0;
      yang_m_y_r             <= 12'd0;
      p1_tile_xy             <= T_BASE;
      p1_tile_xonly          <= T_BASE;
      p1_tile_yonly          <= T_BASE;
      p1_tile_mid            <= T_BASE;
      p2_tile_xy             <= T_BASE;
      p2_tile_xonly          <= T_BASE;
      p2_tile_yonly          <= T_BASE;
      p2_tile_mid            <= T_BASE;
      state_pkt          <= '0;
      sfx_attack_pulse   <= 1'b0;
      sfx_skill_pulse    <= 1'b0;
      sfx_kill_pulse     <= 1'b0;

      // Initialize 1P Hero (王廷基) at 昆明湖
      heroes[0]            <= '0;
      heroes[0].hero_id    <= HERO_WANG;
      heroes[0].alive      <= 1'b1;
      heroes[0].x_fp       <= px_to_fp(HERO_1P_SPAWN_X);
      heroes[0].y_fp       <= px_to_fp(HERO_1P_SPAWN_Y);
      heroes[0].facing_dir <= DIR_N;
      heroes[0].hp         <= 14'd3400;
      heroes[0].level      <= MIN_LEVEL;

      // Initialize 2P Hero (楊舜仁) at 成功湖
      heroes[1]            <= '0;
      heroes[1].hero_id    <= HERO_YANG;
      heroes[1].alive      <= 1'b1;
      heroes[1].x_fp       <= px_to_fp(HERO_2P_SPAWN_X);
      heroes[1].y_fp       <= px_to_fp(HERO_2P_SPAWN_Y);
      heroes[1].facing_dir <= DIR_S;
      heroes[1].hp         <= 14'd2700;
      heroes[1].level      <= MIN_LEVEL;
      heroes[1].ammo       <= YANG_MAG_SIZE; // 6 rounds

      // Initialize 2 Nexuses (with defense turrets stronger than Towers)
      nexus[0] <= '{alive: 1'b1, team: TEAM_1P, hp: NEXUS_MAX_HP, alive_towers: 2'd2, no_minion_dr: 1'b1, atk_cd: 12'd0, ramp_stack: 2'd0, ramp_reset_timer: 12'd0, aggro_hero: 1'b0};
      nexus[1] <= '{alive: 1'b1, team: TEAM_2P, hp: NEXUS_MAX_HP, alive_towers: 2'd2, no_minion_dr: 1'b1, atk_cd: 12'd0, ramp_stack: 2'd0, ramp_reset_timer: 12'd0, aggro_hero: 1'b0};

      // Initialize 4 Towers (高為元)
      towers[0] <= '{alive: 1'b1, team: TEAM_1P, lane: LANE_LEFT,  hp: TOWER_MAX_HP, atk_cd: 12'd0, ramp_stack: 2'd0, ramp_reset_timer: 12'd0, aggro_hero: 1'b0, no_minion_dr: 1'b1};
      towers[1] <= '{alive: 1'b1, team: TEAM_1P, lane: LANE_RIGHT, hp: TOWER_MAX_HP, atk_cd: 12'd0, ramp_stack: 2'd0, ramp_reset_timer: 12'd0, aggro_hero: 1'b0, no_minion_dr: 1'b1};
      towers[2] <= '{alive: 1'b1, team: TEAM_2P, lane: LANE_LEFT,  hp: TOWER_MAX_HP, atk_cd: 12'd0, ramp_stack: 2'd0, ramp_reset_timer: 12'd0, aggro_hero: 1'b0, no_minion_dr: 1'b1};
      towers[3] <= '{alive: 1'b1, team: TEAM_2P, lane: LANE_RIGHT, hp: TOWER_MAX_HP, atk_cd: 12'd0, ramp_stack: 2'd0, ramp_reset_timer: 12'd0, aggro_hero: 1'b0, no_minion_dr: 1'b1};

      // Initialize Minions
      for (int m = 0; m < MAX_MINIONS; m++) begin
        minions[m]       <= '0;
        m_knock_timer[m] <= 3'd0;
      end

      // Initialize dyy Boss (spawns at 2:00 = 7200 ticks) & Vanguard
      boss               <= '0;
      boss.alive         <= 1'b0;
      boss.x_fp          <= px_to_fp(BOSS_SPAWN_X);
      boss.y_fp          <= px_to_fp(BOSS_SPAWN_Y);
      boss.respawn_timer <= BOSS_SPAWN_TICKS;
      vanguard           <= '0;

      // Initialize 2 Medpacks (spawn at 45s = 2700 ticks)
      medpacks[0] <= '{active: 1'b0, respawn_timer: MEDPACK_RESPAWN_TICKS};
      medpacks[1] <= '{active: 1'b0, respawn_timer: MEDPACK_RESPAWN_TICKS};
    end else if (eng_ce_r) begin
      p1_in_eng        <= p1_in;
      p2_in_eng        <= p2_in;
      sfx_attack_pulse <= 1'b0;
      sfx_skill_pulse  <= 1'b0;
      sfx_kill_pulse   <= 1'b0;

      // ======================================================================
      // Always settle any valid Combat Arbiter event arriving on this cycle
      // ======================================================================
      if (active_evt.valid && phase == PHASE_PLAY) begin
        // Spawn floating red damage popup next to the damaged target
        if (pop_valid_w) begin
          dmg_popups[popup_wr_ptr].active <= 1'b1;
          dmg_popups[popup_wr_ptr].age    <= 3'd0;
          dmg_popups[popup_wr_ptr].x      <= pop_x_w;
          dmg_popups[popup_wr_ptr].y      <= pop_y_w;
          dmg_popups[popup_wr_ptr].dmg    <= pop_dmg_w;
          popup_ttl[popup_wr_ptr]         <= 6'd36;
          popup_wr_ptr                    <= (popup_wr_ptr == 2'd2) ? 2'd0 : (popup_wr_ptr + 2'd1);
        end

        // Track last attacked target per player for top-center Target Info HUD
        if (active_evt.src == DMG_SRC_HERO_1P && active_evt.tgt_kind != TGT_NONE && active_evt.tgt_kind != TGT_HERO_1P) begin
          last_tgt_kind[0] <= active_evt.tgt_kind;
          last_tgt_idx[0]  <= active_evt.tgt_idx[3:0];
          last_tgt_ttl[0]  <= 9'd300;
        end else if (active_evt.src == DMG_SRC_HERO_2P && active_evt.tgt_kind != TGT_NONE && active_evt.tgt_kind != TGT_HERO_2P) begin
          last_tgt_kind[1] <= active_evt.tgt_kind;
          last_tgt_idx[1]  <= active_evt.tgt_idx[3:0];
          last_tgt_ttl[1]  <= 9'd300;
        end

        // Bush stealth reveal rule: damaging enemy hero OR enemy minion exposes attacker in bush
        if (active_evt.src == DMG_SRC_HERO_1P && heroes[0].bush_id != 3'd0 &&
            (active_evt.tgt_kind == TGT_HERO_2P || (active_evt.tgt_kind == TGT_MINION && minions[evt_mi].team == TEAM_2P))) begin
          bush_exposed[0] <= 1'b1;
        end
        if (active_evt.src == DMG_SRC_HERO_2P && heroes[1].bush_id != 3'd0 &&
            (active_evt.tgt_kind == TGT_HERO_1P || (active_evt.tgt_kind == TGT_MINION && minions[evt_mi].team == TEAM_1P))) begin
          bush_exposed[1] <= 1'b1;
        end

        case (active_evt.tgt_kind)
          TGT_HERO_1P, TGT_HERO_2P: begin
            if (heroes[evt_hi].alive) begin
              heroes[evt_hi].shield    <= arb_new_shield;
              heroes[evt_hi].hp        <= arb_new_hero_hp;
              heroes[evt_hi].ooc_timer <= 12'd0;

              if (active_evt.apply_stun && active_evt.stun_ticks > heroes[evt_hi].stun_timer)
                heroes[evt_hi].stun_timer <= active_evt.stun_ticks;
              if (active_evt.apply_slow && active_evt.slow_ticks > heroes[evt_hi].slow_timer) begin
                heroes[evt_hi].slow_timer <= active_evt.slow_ticks;
                heroes[evt_hi].slow_pct   <= active_evt.slow_pct;
              end
              if (active_evt.apply_blind && active_evt.blind_ticks > heroes[evt_hi].blind_timer)
                heroes[evt_hi].blind_timer <= active_evt.blind_ticks;
              if (active_evt.apply_fragile)
                heroes[evt_hi].fragile_timer <= active_evt.fragile_ticks;

              if (arb_eff_dmg > 12'd0 &&
                  ((active_evt.src == DMG_SRC_HERO_1P && evt_hi == 1'b1) ||
                   (active_evt.src == DMG_SRC_HERO_2P && evt_hi == 1'b0))) begin
                for (int t = 0; t < NUM_TOWERS; t++) begin
                  if (towers[t].alive && towers[t].team == (evt_hi ? TEAM_2P : TEAM_1P) &&
                      in_circle(fp_to_px(heroes[evt_ki].x_fp), fp_to_px(heroes[evt_ki].y_fp), TOWER_X[t], TOWER_Y[t], TOWER_RANGE_PX)) begin
                    towers[t].aggro_hero <= 1'b1;
                  end
                end
                if (nexus[evt_hi].alive &&
                    in_circle(fp_to_px(heroes[evt_ki].x_fp), fp_to_px(heroes[evt_ki].y_fp),
                              evt_hi ? NEXUS_2P_X : NEXUS_1P_X, evt_hi ? NEXUS_2P_Y : NEXUS_1P_Y, NEXUS_RANGE_PX)) begin
                  nexus[evt_hi].aggro_hero <= 1'b1;
                end
              end

              if (arb_killed_hero) begin
                sfx_kill_pulse               <= 1'b1;
                heroes[evt_hi].alive         <= 1'b0;
                heroes[evt_hi].anim_state    <= ANIM_DEAD;
                heroes[evt_hi].respawn_timer <= evt_vic_st.respawn_ticks;
                heroes[evt_hi].stun_timer    <= 12'd0;
                heroes[evt_hi].blind_timer   <= 12'd0;
                heroes[evt_hi].burn_timer    <= 12'd0;
                bush_exposed[evt_hi]         <= 1'b0;
                anim_hold_timer[evt_hi]      <= 5'd0;

                if (heroes[evt_ki].level < MAX_LEVEL) begin
                  if (evt_kil_st.exp_to_next > 12'd0 && evt_hero_new_exp >= {1'b0, evt_kil_st.exp_to_next}) begin
                    heroes[evt_ki].level <= heroes[evt_ki].level + 4'd1;
                    heroes[evt_ki].exp   <= evt_hero_new_exp - {1'b0, evt_kil_st.exp_to_next};
                    heroes[evt_ki].hp    <= heroes[evt_ki].hp + (evt_ki ? 14'd310 : 14'd420);
                  end else begin
                    heroes[evt_ki].exp   <= evt_hero_new_exp[11:0];
                  end
                end
              end
            end
          end

          TGT_MINION: begin
            if (minions[evt_mi].active) begin
              if (minions[evt_mi].hp > {2'd0, active_evt.raw_dmg}) begin
                minions[evt_mi].hp <= minions[evt_mi].hp - {2'd0, active_evt.raw_dmg};
                if (active_evt.apply_stun)
                  m_knock_timer[evt_mi] <= 3'd6; // ~0.75s knock-up / stun!
              end else begin
                minions[evt_mi].active <= 1'b0;
                minions[evt_mi].hp     <= 14'd0;
                m_knock_timer[evt_mi]  <= 3'd0;

                if ((evt_is_lh || evt_in_xp) && heroes[evt_opp_h].level < MAX_LEVEL) begin
                  if (evt_min_hst.exp_to_next > 12'd0 && evt_min_new_exp >= {1'b0, evt_min_hst.exp_to_next}) begin
                    heroes[evt_opp_h].level <= heroes[evt_opp_h].level + 4'd1;
                    heroes[evt_opp_h].exp   <= evt_min_new_exp - {1'b0, evt_min_hst.exp_to_next};
                    heroes[evt_opp_h].hp    <= heroes[evt_opp_h].hp + (evt_opp_h ? 14'd310 : 14'd420);
                  end else begin
                    heroes[evt_opp_h].exp   <= evt_min_new_exp[11:0];
                  end
                end
              end
            end
          end

          TGT_TOWER: begin
            if (towers[evt_ti].alive) begin
              towers[evt_ti].hp <= arb_new_struct_hp;
              if (arb_killed_struct) begin
                sfx_kill_pulse       <= 1'b1;
                towers[evt_ti].alive <= 1'b0;
              end
            end
          end

          TGT_NEXUS: begin
            if (nexus[evt_ni].alive) begin
              nexus[evt_ni].hp <= arb_new_struct_hp;
              if (arb_killed_struct) begin
                sfx_kill_pulse      <= 1'b1;
                nexus[evt_ni].alive <= 1'b0;
                phase <= evt_ni ? PHASE_WIN_1P : PHASE_WIN_2P;
              end
            end
          end

          TGT_BOSS: begin
            if (boss.alive) begin
              boss.ooc_timer <= 12'd0;
              if (boss.hp > {2'd0, active_evt.raw_dmg}) begin
                boss.hp <= boss.hp - {2'd0, active_evt.raw_dmg};
              end else begin
                sfx_kill_pulse     <= 1'b1;
                boss.alive         <= 1'b0;
                boss.hp            <= 14'd0;
                boss.respawn_timer <= BOSS_SPAWN_TICKS;

                if (heroes[evt_boss_ki].alive) begin
                  heroes[evt_boss_ki].hp <= (evt_boss_healed_hp > evt_boss_kst.max_hp) ? evt_boss_kst.max_hp : evt_boss_healed_hp;
                end
                if (heroes[evt_boss_ki].level < MAX_LEVEL) begin
                  if (evt_boss_kst.exp_to_next > 12'd0 && evt_boss_new_exp >= {1'b0, evt_boss_kst.exp_to_next}) begin
                    heroes[evt_boss_ki].level <= heroes[evt_boss_ki].level + 4'd1;
                    heroes[evt_boss_ki].exp   <= evt_boss_new_exp - {1'b0, evt_boss_kst.exp_to_next};
                  end else begin
                    heroes[evt_boss_ki].exp   <= evt_boss_new_exp[11:0];
                  end
                end

                vanguard.active       <= 1'b1;
                vanguard.team         <= evt_boss_ki ? TEAM_2P : TEAM_1P;
                vanguard.x_fp         <= px_to_fp(12'd728);
                vanguard.y_fp         <= px_to_fp(evt_boss_ki ? 12'd184 : 12'd1352);
                vanguard.facing_dir   <= evt_boss_ki ? DIR_S : DIR_N;
                vanguard.hp           <= lut_vang_max_hp;
                vanguard.max_hp       <= lut_vang_max_hp;
                vanguard.atk_cd       <= 12'd0;
                vanguard.waypoint_idx <= 3'd0;
              end
            end
          end

          TGT_VANGUARD: begin
            if (vanguard.active) begin
              if (vanguard.hp > {2'd0, active_evt.raw_dmg}) begin
                vanguard.hp <= vanguard.hp - {2'd0, active_evt.raw_dmg};
              end else begin
                vanguard.active <= 1'b0;
                vanguard.hp     <= 14'd0;
                if (heroes[evt_vang_ki].level < MAX_LEVEL) begin
                  if (evt_vang_kst.exp_to_next > 12'd0 && evt_vang_new_exp >= {1'b0, evt_vang_kst.exp_to_next}) begin
                    heroes[evt_vang_ki].level <= heroes[evt_vang_ki].level + 4'd1;
                    heroes[evt_vang_ki].exp   <= evt_vang_new_exp - {1'b0, evt_vang_kst.exp_to_next};
                  end else begin
                    heroes[evt_vang_ki].exp   <= evt_vang_new_exp[11:0];
                  end
                end
              end
            end
          end

          default: ;
        endcase
      end

      // ======================================================================
      // Micro-FSM: Runs once per 60 Hz frame (~65 clocks total)
      // ======================================================================
      case (mf_state)
        MF_IDLE: begin
          if (tick_pending_r) begin
            frame_seq <= frame_seq + 8'd1;
            loop_idx  <= 5'd0;
            if (phase == PHASE_PLAY)
              mf_state <= MF_TIMERS_REGEN;
            else
              mf_state <= MF_PACK_OUT;
          end
        end

        // --------------------------------------------------------------------
        // Step 1: Global clock, cooldown decrements, passive regen, respawns, medpacks
        // --------------------------------------------------------------------
        MF_TIMERS_REGEN: begin
          if (sec_pulse_w) begin
            subsec_cnt <= 6'd0;
            game_sec   <= game_sec + 12'd1;
            if (sec_in_min == 6'd59) begin
              sec_in_min <= 6'd0;
              if (game_min < 5'd30) game_min <= game_min + 5'd1;
            end else begin
              sec_in_min <= sec_in_min + 6'd1;
            end
          end else begin
            subsec_cnt <= subsec_cnt + 6'd1;
          end

          nexus[0].alive_towers <= {1'b0, towers[0].alive} + {1'b0, towers[1].alive};
          nexus[1].alive_towers <= {1'b0, towers[2].alive} + {1'b0, towers[3].alive};

          if (wave_timer <= 14'd1) begin
            wave_timer         <= WAVE_INTERVAL_TICKS;
            wave_num           <= wave_num + 8'd1;
            spawn_wave_pending <= 1'b1;
            spawn_sub_idx      <= 4'd0;
          end else begin
            wave_timer <= wave_timer - 14'd1;
          end

          for (int h = 0; h < NUM_HEROES; h++) begin
            if (heroes[h].level < MAX_LEVEL && hst_arr[h].exp_to_next > 12'd0 &&
                heroes[h].exp >= hst_arr[h].exp_to_next) begin
              heroes[h].level <= heroes[h].level + 4'd1;
              heroes[h].exp   <= heroes[h].exp - hst_arr[h].exp_to_next;
              if (heroes[h].alive)
                heroes[h].hp  <= heroes[h].hp + ((h == 0) ? 14'd420 : 14'd310);
            end

            heroes[h].aim_world_x <= screen_to_world_x(fp_to_px(heroes[h].x_fp), (h == 0) ? p1_in_eng.cursor_x : p2_in_eng.cursor_x);
            heroes[h].aim_world_y <= screen_to_world_y(fp_to_px(heroes[h].y_fp), (h == 0) ? p1_in_eng.cursor_y : p2_in_eng.cursor_y);

            if (heroes[h].aa_cd  > 12'd0) heroes[h].aa_cd  <= heroes[h].aa_cd  - 12'd1;
            if (heroes[h].lmb_cd > 12'd0) heroes[h].lmb_cd <= heroes[h].lmb_cd - 12'd1;
            if (heroes[h].rmb_cd > 12'd0) heroes[h].rmb_cd <= heroes[h].rmb_cd - 12'd1;
            if (heroes[h].mmb_cd > 12'd0) heroes[h].mmb_cd <= heroes[h].mmb_cd - 12'd1;
            if (anim_hold_timer[h] > 5'd0) anim_hold_timer[h] <= anim_hold_timer[h] - 5'd1;
            if (last_tgt_ttl[h] > 9'd0) begin
              last_tgt_ttl[h] <= last_tgt_ttl[h] - 9'd1;
              if (last_tgt_ttl[h] == 9'd1) last_tgt_kind[h] <= TGT_NONE;
            end

            if (heroes[h].stun_timer    > 12'd0) heroes[h].stun_timer    <= heroes[h].stun_timer    - 12'd1;
            if (heroes[h].slow_timer    > 12'd0) heroes[h].slow_timer    <= heroes[h].slow_timer    - 12'd1;
            if (heroes[h].blind_timer   > 12'd0) heroes[h].blind_timer   <= heroes[h].blind_timer   - 12'd1;
            if (heroes[h].fragile_timer > 12'd0) heroes[h].fragile_timer <= heroes[h].fragile_timer - 12'd1;
            if (heroes[h].haste_timer   > 12'd0) heroes[h].haste_timer   <= heroes[h].haste_timer   - 12'd1;
            if (heroes[h].burn_timer    > 12'd0) heroes[h].burn_timer    <= heroes[h].burn_timer    - 12'd1;
            if (heroes[h].reveal_timer  > 12'd0) heroes[h].reveal_timer  <= heroes[h].reveal_timer  - 12'd1;
            if (heroes[h].ooc_timer     < 12'd600) heroes[h].ooc_timer   <= heroes[h].ooc_timer     + 12'd1;

            if (heroes[h].shield_timer > 12'd0) begin
              heroes[h].shield_timer <= heroes[h].shield_timer - 12'd1;
              if (heroes[h].shield_timer == 12'd1) heroes[h].shield <= 12'd0;
            end

            if (heroes[h].reload_timer > 12'd0) begin
              heroes[h].reload_timer <= heroes[h].reload_timer - 12'd1;
              if (heroes[h].reload_timer == 12'd1) heroes[h].ammo <= YANG_MAG_SIZE;
            end

            if (!heroes[h].alive) begin
              if (heroes[h].respawn_timer <= 12'd1) begin
                heroes[h].alive         <= 1'b1;
                heroes[h].hp            <= hst_arr[h].max_hp;
                heroes[h].shield        <= 12'd0;
                heroes[h].x_fp          <= px_to_fp((h == 0) ? HERO_1P_SPAWN_X : HERO_2P_SPAWN_X);
                heroes[h].y_fp          <= px_to_fp((h == 0) ? HERO_1P_SPAWN_Y : HERO_2P_SPAWN_Y);
                heroes[h].ammo          <= YANG_MAG_SIZE;
                heroes[h].anim_state    <= ANIM_IDLE;
                heroes[h].respawn_timer <= 12'd0;
              end else begin
                heroes[h].respawn_timer <= heroes[h].respawn_timer - 12'd1;
              end
            end else if (sec_pulse_w) begin
              if (heroes[h].hp + reg_add_arr[h] >= hst_arr[h].max_hp)
                heroes[h].hp <= hst_arr[h].max_hp;
              else
                heroes[h].hp <= heroes[h].hp + reg_add_arr[h];
            end
          end

          if (!boss.alive) begin
            if (boss.respawn_timer <= 14'd1) begin
              boss.alive         <= 1'b1;
              boss.x_fp          <= px_to_fp(BOSS_SPAWN_X);
              boss.y_fp          <= px_to_fp(BOSS_SPAWN_Y);
              boss.hp            <= lut_boss_max_hp;
              boss.max_hp        <= lut_boss_max_hp;
              boss.hit_cnt       <= 2'd0;
              boss.atk_cd        <= 12'd0;
              boss.ooc_timer     <= 12'd0;
              boss.respawn_timer <= 14'd0;
            end else begin
              boss.respawn_timer <= boss.respawn_timer - 14'd1;
            end
          end else begin
            if (boss.atk_cd > 12'd0) boss.atk_cd <= boss.atk_cd - 12'd1;
            if (boss.ooc_timer < 12'd600) boss.ooc_timer <= boss.ooc_timer + 12'd1;
            if (sec_pulse_w && boss.ooc_timer >= BOSS_OOC_TICKS) begin
              boss.hp <= (boss.hp + BOSS_OOC_REGEN_PS >= boss.max_hp) ? boss.max_hp : (boss.hp + BOSS_OOC_REGEN_PS);
            end
          end

          if (vanguard.active && vanguard.atk_cd > 12'd0)
            vanguard.atk_cd <= vanguard.atk_cd - 12'd1;

          for (int mp = 0; mp < NUM_MEDPACKS; mp++) begin
            if (!medpacks[mp].active) begin
              if (medpacks[mp].respawn_timer <= 14'd1) begin
                medpacks[mp].active        <= 1'b1;
                medpacks[mp].respawn_timer <= 14'd0;
              end else begin
                medpacks[mp].respawn_timer <= medpacks[mp].respawn_timer - 14'd1;
              end
            end else begin
              for (int h = 0; h < NUM_HEROES; h++) begin
                if (heroes[h].alive &&
                    in_range(fp_to_px(heroes[h].x_fp), fp_to_px(heroes[h].y_fp), MEDPACK_X[mp], MEDPACK_Y[mp], MEDPACK_PICKUP_PX)) begin
                  medpacks[mp].active        <= 1'b0;
                  medpacks[mp].respawn_timer <= MEDPACK_RESPAWN_TICKS;
                  heroes[h].hp               <= (heroes[h].hp + hst_arr[h].medpack_heal >= hst_arr[h].max_hp) ? hst_arr[h].max_hp : (heroes[h].hp + hst_arr[h].medpack_heal);
                  heroes[h].haste_timer      <= MEDPACK_HASTE_TICKS;
                  heroes[h].haste_pct        <= MEDPACK_HASTE_PCT[5:0];
                  heroes[h].haste_is_rmb     <= 1'b0;
                end
              end
            end
          end

          // Tick down floating red damage popups (rise smoothly upward for 0.6s)
          for (int k = 0; k < MAX_DMG_POPUPS; k++) begin
            if (popup_ttl[k] > 6'd0) begin
              popup_ttl[k] <= popup_ttl[k] - 6'd1;
              if (popup_ttl[k] == 6'd1) begin
                dmg_popups[k].active <= 1'b0;
              end else begin
                dmg_popups[k].age <= (6'd36 - popup_ttl[k]) >> 2;
              end
            end
          end

          loop_idx <= 5'd0;
          mf_state <= MF_HERO_PHYS;
        end

        // --------------------------------------------------------------------
        // Step 2: Fetch 8 Hero Tiles from Shared map_tiles.mem BRAM -> Apply Physics
        // --------------------------------------------------------------------
        MF_HERO_PHYS: begin
          case (loop_idx)
            5'd0: begin
              loop_idx <= 5'd1;
            end
            5'd1: begin
              p1_tile_xy    <= phys_map_tile_a;
              p1_tile_xonly <= phys_map_tile_b;
              loop_idx      <= 5'd2;
            end
            5'd2: begin
              p1_tile_yonly <= phys_map_tile_a;
              p1_tile_mid   <= phys_map_tile_b;
              loop_idx      <= 5'd3;
            end
            5'd3: begin
              p2_tile_xy    <= phys_map_tile_a;
              p2_tile_xonly <= phys_map_tile_b;
              loop_idx      <= 5'd4;
            end
            5'd4: begin
              p2_tile_yonly <= phys_map_tile_a;
              p2_tile_mid   <= phys_map_tile_b;
              loop_idx      <= 5'd5;
            end
            default: begin
              heroes[0].x_fp           <= p1_nx_fp;
              heroes[0].y_fp           <= p1_ny_fp;
              heroes[0].facing_dir     <= p1_ndir;
              heroes[0].bush_id        <= p1_nbush;
              heroes[0].dash_dr_active <= wang_dash_active;
              if (p1_nbush == 3'd0 || p1_nbush != heroes[0].bush_id)
                bush_exposed[0] <= 1'b0;

              heroes[1].x_fp           <= p2_nx_fp;
              heroes[1].y_fp           <= p2_ny_fp;
              heroes[1].facing_dir     <= p2_ndir;
              heroes[1].bush_id        <= p2_nbush;
              if (p2_nbush == 3'd0 || p2_nbush != heroes[1].bush_id)
                bush_exposed[1] <= 1'b0;

              if (heroes[0].alive) begin
                if (heroes[0].stun_timer > 12'd0) heroes[0].anim_state <= ANIM_STUNNED;
                else if (anim_hold_timer[0] > 5'd0) heroes[0].anim_state <= anim_hold_state[0];
                else if (p1_in_eng.move_dx != 0 || p1_in_eng.move_dy != 0) heroes[0].anim_state <= ANIM_WALK;
                else heroes[0].anim_state <= ANIM_IDLE;
              end
              if (heroes[1].alive) begin
                if (heroes[1].stun_timer > 12'd0) heroes[1].anim_state <= ANIM_STUNNED;
                else if (heroes[1].reload_timer > 12'd0) heroes[1].anim_state <= ANIM_RELOAD;
                else if (anim_hold_timer[1] > 5'd0) heroes[1].anim_state <= anim_hold_state[1];
                else if (p2_in_eng.move_dx != 0 || p2_in_eng.move_dy != 0) heroes[1].anim_state <= ANIM_WALK;
                else heroes[1].anim_state <= ANIM_IDLE;
              end

              loop_idx <= 5'd0;
              mf_state <= MF_WANG_FSM;
            end
          endcase
        end

        // --------------------------------------------------------------------
        // Step 3: Trigger Wang Skill FSM -> Settle outputs
        // --------------------------------------------------------------------
        MF_WANG_FSM: begin
          mf_state <= MF_WANG_SETTLE;
        end

        MF_WANG_SETTLE: begin
          heroes[0].aa_hit_cnt <= w_next_aa_cnt;
          if (w_set_aa) begin
            heroes[0].aa_cd  <= WANG_AA_CD_TICKS;
            sfx_attack_pulse <= 1'b1;
          end
          if (w_set_lmb) begin
            heroes[0].lmb_cd <= wang_stats.lmb_cd_ticks;
            sfx_skill_pulse  <= 1'b1;
          end else if (w_lmb_cd_red) begin
            heroes[0].lmb_cd <= (heroes[0].lmb_cd > WANG_AA3_CD_REDUCE) ? (heroes[0].lmb_cd - WANG_AA3_CD_REDUCE) : 12'd0;
          end
          if (w_set_rmb) begin
            heroes[0].rmb_cd <= wang_stats.rmb_cd_ticks;
            sfx_skill_pulse  <= 1'b1;
          end
          if (w_set_mmb) begin
            heroes[0].mmb_cd <= wang_stats.mmb_cd_ticks;
            sfx_skill_pulse  <= 1'b1;
          end
          if (w_rmb_shield) begin
            heroes[0].shield       <= wang_stats.wang_shield_hp;
            heroes[0].shield_timer <= WANG_RMB_SHIELD_TICKS;
            heroes[0].burn_timer   <= WANG_RMB_BURN_TICKS;
          end
          if (w_anim_val) begin
            heroes[0].anim_state <= w_anim_ovr;
            anim_hold_state[0]   <= w_anim_ovr;
            anim_hold_timer[0]   <= 5'd16;
          end

          if (wang_dash_start)
            dash_hit_min_mask <= '0;
          wang_burn_active_frame <= w_rmb_burn_tick;
          wang_aa_missed_struct  <= w_set_aa && !w_evt.valid;
          wang_mmb_emp_frame     <= w_mmb_emp;

          loop_idx <= 5'd0;
          if (w_rmb_burn_tick)
            mf_state <= MF_WANG_BURN;
          else
            mf_state <= MF_YANG_FSM;
        end

        // --------------------------------------------------------------------
        // Step 3b: Wang RMB Burn Aura on Hero / Boss / Vanguard via Combat Arbiter
        // --------------------------------------------------------------------
        MF_WANG_BURN: begin
          if (loop_idx == 5'd2) begin
            loop_idx <= 5'd0;
            mf_state <= MF_YANG_FSM;
          end else begin
            loop_idx <= loop_idx + 5'd1;
          end
        end

        // --------------------------------------------------------------------
        // Step 4: Trigger Yang Skill FSM -> Settle outputs + Apply backhop/blink
        // --------------------------------------------------------------------
        MF_YANG_FSM: begin
          loop_idx <= 5'd0;
          mf_state <= MF_YANG_SETTLE;
        end

        MF_YANG_SETTLE: begin
          if (loop_idx == 5'd0) begin
            if (y_set_aa) begin
              heroes[1].aa_cd  <= YANG_AA_CD_TICKS;
              sfx_attack_pulse <= 1'b1;
            end
            if (y_set_lmb) begin
              heroes[1].lmb_cd <= yang_stats.lmb_cd_ticks;
              sfx_skill_pulse  <= 1'b1;
            end
            if (y_set_rmb) begin
              heroes[1].rmb_cd <= yang_stats.rmb_cd_ticks;
              sfx_skill_pulse  <= 1'b1;
            end
            if (y_set_mmb) begin
              heroes[1].mmb_cd <= yang_stats.mmb_cd_ticks;
              sfx_skill_pulse  <= 1'b1;
            end
            if (y_consume_ammo && heroes[1].ammo > 3'd0)
              heroes[1].ammo <= heroes[1].ammo - 3'd1;
            if (y_start_reload)
              heroes[1].reload_timer <= YANG_RELOAD_TICKS;
            if (y_rmb_haste) begin
              heroes[1].haste_timer  <= YANG_RMB_HASTE_TICKS;
              heroes[1].haste_pct    <= YANG_RMB_HASTE_PCT[5:0];
              heroes[1].haste_is_rmb <= 1'b1;
            end else if (y_cancel_haste && heroes[1].haste_is_rmb) begin
              heroes[1].haste_timer  <= 12'd0;
              heroes[1].haste_is_rmb <= 1'b0;
            end
            if (y_anim_val) begin
              heroes[1].anim_state <= y_anim_ovr;
              anim_hold_state[1]   <= y_anim_ovr;
              anim_hold_timer[1]   <= (y_anim_ovr == ANIM_LMB_CHARGE) ? 5'd2 : 5'd16;
            end

            if (yang_backhop_pulse || yang_blink_pulse) begin
              yang_jump_backhop_r <= yang_backhop_pulse;
              yang_jump_blink_r   <= yang_blink_pulse;
              yang_jump_dir_r     <= yang_blink_pulse ? yang_blink_dir32 : yang_backhop_dir32;
              loop_idx            <= 5'd1;
            end else begin
              loop_idx     <= 5'd0;
              m_bram_sub_r <= 2'd0;
              if (spawn_wave_pending) mf_state <= MF_WAVE_SPAWN;
              else                    mf_state <= MF_MINION_LOOP;
            end
          end else if (loop_idx == 5'd1) begin
            // 1 cycle wait for BRAM addr_xy & addr_mid
            loop_idx <= 5'd2;
          end else if (loop_idx == 5'd2) begin
            p2_tile_xy  <= phys_map_tile_a;
            p2_tile_mid <= phys_map_tile_b;
            loop_idx    <= 5'd3;
          end else begin
            // Commit Yang backhop / blink with exact map_tiles.mem wall check!
            heroes[1].x_fp      <= p2_nx_fp;
            heroes[1].y_fp      <= p2_ny_fp;
            heroes[1].bush_id   <= p2_nbush;
            if (p2_nbush == 3'd0 || p2_nbush != heroes[1].bush_id)
              bush_exposed[1] <= 1'b0;
            yang_jump_backhop_r <= 1'b0;
            yang_jump_blink_r   <= 1'b0;
            loop_idx            <= 5'd0;
            m_bram_sub_r        <= 2'd0;
            if (spawn_wave_pending) mf_state <= MF_WAVE_SPAWN;
            else                    mf_state <= MF_MINION_LOOP;
          end
        end

        // --------------------------------------------------------------------
        // Step 5: Wave Spawner (2 Melee + 1 Ranged [+ Cannon >=3:00 every 2 waves])
        // --------------------------------------------------------------------
        MF_WAVE_SPAWN: begin
          if (!sp_is_cannon_w || sp_want_cannon_w) begin
            sp_placed_tmp = 1'b0;
            for (int m = 0; m < MAX_MINIONS; m++) begin
              if (!sp_placed_tmp && !minions[m].active) begin
                minions[m].active       <= 1'b1;
                minions[m].team         <= sp_team_w;
                minions[m].lane         <= sp_lane_w;
                minions[m].mtype        <= lut_mtype;
                minions[m].x_fp         <= px_to_fp((sp_lane_w == LANE_LEFT) ? 12'd160 : 12'd728);
                minions[m].y_fp         <= px_to_fp((sp_team_w == TEAM_1P) ? (12'd1352 + {10'd0, spawn_sub_idx[1:0]} * 12'd10)
                                                                           : (12'd184  - {10'd0, spawn_sub_idx[1:0]} * 12'd10));
                minions[m].facing_dir   <= (sp_team_w == TEAM_1P) ? DIR_N : DIR_S;
                minions[m].hp           <= lut_mstats.max_hp;
                minions[m].max_hp       <= lut_mstats.max_hp;
                minions[m].atk_dmg      <= lut_mstats.atk_dmg;
                minions[m].atk_cd       <= 12'd0;
                minions[m].waypoint_idx <= 3'd0;
                m_knock_timer[m]        <= 3'd0;
                sp_placed_tmp            = 1'b1;
              end
            end
          end

          if (spawn_sub_idx == 4'd15) begin
            spawn_wave_pending <= 1'b0;
            loop_idx           <= 5'd0;
            m_bram_sub_r       <= 2'd0;
            mf_state           <= MF_MINION_LOOP;
          end else begin
            spawn_sub_idx <= spawn_sub_idx + 4'd1;
          end
        end

        MF_MINION_LOOP: begin
          // Sub-cycle 0: latch Vanguard/Yang minion search, commit attacks/CD, and issue BRAM wall probe if moving
          if (m_bram_sub_r == 2'd0) begin
            // Sequentially find first enemy minion for Vanguard (eliminates 16-way loop in u_boss_vang!)
            if (loop_idx == 5'd0) begin
              if (vanguard.active && minions[0].active && (minions[0].team != vanguard.team) &&
                  in_range(fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp),
                           fp_to_px(minions[0].x_fp), fp_to_px(minions[0].y_fp), VANGUARD_AGGRO_PX)) begin
                vang_m_found_r <= 1'b1;
                vang_m_idx_r   <= 5'd0;
                vang_m_x_r     <= fp_to_px(minions[0].x_fp);
                vang_m_y_r     <= fp_to_px(minions[0].y_fp);
              end else begin
                vang_m_found_r <= 1'b0;
              end
              if (heroes[1].alive && minions[0].active && (minions[0].team == TEAM_1P) &&
                  in_range(fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp),
                           fp_to_px(minions[0].x_fp), fp_to_px(minions[0].y_fp), YANG_AA_RANGE_PX)) begin
                yang_m_found_r <= 1'b1;
                yang_m_x_r     <= fp_to_px(minions[0].x_fp);
                yang_m_y_r     <= fp_to_px(minions[0].y_fp);
              end else begin
                yang_m_found_r <= 1'b0;
              end
            end else begin
              if (!vang_m_found_r && vanguard.active && minions[loop_idx[3:0]].active &&
                  (minions[loop_idx[3:0]].team != vanguard.team) &&
                  in_range(fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp),
                           fp_to_px(minions[loop_idx[3:0]].x_fp), fp_to_px(minions[loop_idx[3:0]].y_fp), VANGUARD_AGGRO_PX)) begin
                vang_m_found_r <= 1'b1;
                vang_m_idx_r   <= loop_idx;
                vang_m_x_r     <= fp_to_px(minions[loop_idx[3:0]].x_fp);
                vang_m_y_r     <= fp_to_px(minions[loop_idx[3:0]].y_fp);
              end
              if (!yang_m_found_r && heroes[1].alive && minions[loop_idx[3:0]].active &&
                  (minions[loop_idx[3:0]].team == TEAM_1P) &&
                  in_range(fp_to_px(heroes[1].x_fp), fp_to_px(heroes[1].y_fp),
                           fp_to_px(minions[loop_idx[3:0]].x_fp), fp_to_px(minions[loop_idx[3:0]].y_fp), YANG_AA_RANGE_PX)) begin
                yang_m_found_r <= 1'b1;
                yang_m_x_r     <= fp_to_px(minions[loop_idx[3:0]].x_fp);
                yang_m_y_r     <= fp_to_px(minions[loop_idx[3:0]].y_fp);
              end
            end

            if (minions[loop_idx[3:0]].active) begin
              if (m_cur_ku_w) begin
                // Knocked up / stunned: freeze movement & attacks while airborne (~0.75s)!
                if (subsec_cnt[2:0] == 3'd0)
                  m_knock_timer[loop_idx[3:0]] <= m_cur_kt_w - 3'd1;
              end else begin
                minions[loop_idx[3:0]].facing_dir   <= m_ndir;
                minions[loop_idx[3:0]].waypoint_idx <= m_nwp;
                if (m_atk_fired) begin
                  minions[loop_idx[3:0]].atk_cd <= (minions[loop_idx[3:0]].mtype == MINION_MELEE)  ? MELEE_ATK_CD_TICKS  :
                                                   (minions[loop_idx[3:0]].mtype == MINION_RANGED) ? RANGED_ATK_CD_TICKS : CANNON_ATK_CD_TICKS;
                end else if (minions[loop_idx[3:0]].atk_cd > 12'd0) begin
                  minions[loop_idx[3:0]].atk_cd <= minions[loop_idx[3:0]].atk_cd - 12'd1;
                end
              end
            end

            // If active, NOT knocked up, AND moving -> wait 1 cycle for shared BRAM wall check!
            if (minions[loop_idx[3:0]].active && !m_cur_ku_w &&
                (m_nx_fp != minions[loop_idx[3:0]].x_fp || m_ny_fp != minions[loop_idx[3:0]].y_fp)) begin
              m_bram_sub_r <= 2'd1;
            end else begin
              if (loop_idx == MAX_MINIONS[4:0] - 5'd1) begin
                loop_idx <= 5'd0;
                if (wang_burn_active_frame || wang_aa_missed_struct || vang_cleave_frame ||
                    wang_dash_active || wang_mmb_emp_frame)
                  mf_state <= MF_MINION_SPLASH;
                else
                  mf_state <= MF_TOWER_LOOP;
              end else begin
                loop_idx <= loop_idx + 5'd1;
              end
            end
          end else if (m_bram_sub_r == 2'd1) begin
            // BRAM returns tile_a=(nx,ny) and tile_b=(cur_x,ny); meanwhile addr_a probes (nx,cur_y)
            if (!TILE_BLOCKED[phys_map_tile_a]) begin
              minions[loop_idx[3:0]].x_fp <= m_nx_fp;
              minions[loop_idx[3:0]].y_fp <= m_ny_fp;
              m_bram_sub_r <= 2'd0;
              if (loop_idx == MAX_MINIONS[4:0] - 5'd1) begin
                loop_idx <= 5'd0;
                if (wang_burn_active_frame || wang_aa_missed_struct || vang_cleave_frame ||
                    wang_dash_active || wang_mmb_emp_frame)
                  mf_state <= MF_MINION_SPLASH;
                else
                  mf_state <= MF_TOWER_LOOP;
              end else begin
                loop_idx <= loop_idx + 5'd1;
              end
            end else if (!TILE_BLOCKED[phys_map_tile_b]) begin
              // Slide cleanly along Y (never enter wall tile!)
              minions[loop_idx[3:0]].y_fp <= m_ny_fp;
              m_bram_sub_r <= 2'd0;
              if (loop_idx == MAX_MINIONS[4:0] - 5'd1) begin
                loop_idx <= 5'd0;
                if (wang_burn_active_frame || wang_aa_missed_struct || vang_cleave_frame ||
                    wang_dash_active || wang_mmb_emp_frame)
                  mf_state <= MF_MINION_SPLASH;
                else
                  mf_state <= MF_TOWER_LOOP;
              end else begin
                loop_idx <= loop_idx + 5'd1;
              end
            end else begin
              // Both (nx,ny) and (cur_x,ny) blocked -> check X-slide (nx,cur_y) on next cycle
              m_bram_sub_r <= 2'd2;
            end
          end else begin
            // Sub-cycle 2: try X-slide (nx,cur_y), else hold position (zero wall clipping!)
            if (!TILE_BLOCKED[phys_map_tile_a]) begin
              minions[loop_idx[3:0]].x_fp <= m_nx_fp;
            end
            m_bram_sub_r <= 2'd0;
            if (loop_idx == MAX_MINIONS[4:0] - 5'd1) begin
              loop_idx <= 5'd0;
              if (wang_burn_active_frame || wang_aa_missed_struct || vang_cleave_frame ||
                  wang_dash_active || wang_mmb_emp_frame)
                mf_state <= MF_MINION_SPLASH;
              else
                mf_state <= MF_TOWER_LOOP;
            end else begin
              loop_idx <= loop_idx + 5'd1;
            end
          end
        end

        MF_MINION_SPLASH: begin
          if (wang_aa_missed_struct && splash_evt.valid && splash_evt.src == DMG_SRC_HERO_1P &&
              splash_evt.raw_dmg == wang_stats.aa_dmg) begin
            wang_aa_missed_struct <= 1'b0;
          end else if (wang_dash_active && !dash_hit_min_mask[loop_idx[3:0]] && splash_evt.valid &&
                       splash_evt.src == DMG_SRC_HERO_1P && splash_evt.raw_dmg == wang_stats.lmb_dmg) begin
            dash_hit_min_mask[loop_idx[3:0]] <= 1'b1;
          end

          if (loop_idx == MAX_MINIONS[4:0] - 5'd1) begin
            vang_cleave_frame  <= 1'b0;
            wang_mmb_emp_frame <= 1'b0;
            loop_idx           <= 5'd0;
            mf_state           <= MF_TOWER_LOOP;
          end else begin
            loop_idx <= loop_idx + 5'd1;
          end
        end

        MF_TOWER_LOOP: begin
          if (!loop_idx[2]) begin
            // 0..3: 4 高為元 Towers (5-tile = 80 px circle)
            if (towers[tower_loop_ti_w].alive) begin
              towers[tower_loop_ti_w].no_minion_dr <= t_no_minion_dr;
              if (!t_hero_in_rng_w)
                towers[tower_loop_ti_w].aggro_hero <= 1'b0;

              if (t_fire_shot) begin
                towers[tower_loop_ti_w].atk_cd <= TOWER_ATK_CD_TICKS;
                if (t_shot_is_hero) begin
                  towers[tower_loop_ti_w].ramp_reset_timer <= TOWER_RAMP_RESET_TICKS;
                  if (towers[tower_loop_ti_w].ramp_stack < 2'd3)
                    towers[tower_loop_ti_w].ramp_stack <= towers[tower_loop_ti_w].ramp_stack + 2'd1;
                end
              end else if (towers[tower_loop_ti_w].atk_cd > 12'd0) begin
                towers[tower_loop_ti_w].atk_cd <= towers[tower_loop_ti_w].atk_cd - 12'd1;
              end

              if (towers[tower_loop_ti_w].ramp_reset_timer > 12'd0) begin
                towers[tower_loop_ti_w].ramp_reset_timer <= towers[tower_loop_ti_w].ramp_reset_timer - 12'd1;
                if (towers[tower_loop_ti_w].ramp_reset_timer == 12'd1) begin
                  towers[tower_loop_ti_w].ramp_stack <= 2'd0;
                  towers[tower_loop_ti_w].aggro_hero <= 1'b0;
                end
              end
            end
          end else begin
            // 4..5: 1P & 2P Nexus Defense Turrets (6-tile = 96 px circle, stronger than Towers!)
            if (nexus[loop_idx[0]].alive) begin
              nexus[loop_idx[0]].no_minion_dr <= t_no_minion_dr;
              if (!t_hero_in_rng_w)
                nexus[loop_idx[0]].aggro_hero <= 1'b0;

              if (t_fire_shot) begin
                nexus[loop_idx[0]].atk_cd <= NEXUS_ATK_CD_TICKS;
                if (t_shot_is_hero) begin
                  nexus[loop_idx[0]].ramp_reset_timer <= TOWER_RAMP_RESET_TICKS;
                  if (nexus[loop_idx[0]].ramp_stack < 2'd3)
                    nexus[loop_idx[0]].ramp_stack <= nexus[loop_idx[0]].ramp_stack + 2'd1;
                end
              end else if (nexus[loop_idx[0]].atk_cd > 12'd0) begin
                nexus[loop_idx[0]].atk_cd <= nexus[loop_idx[0]].atk_cd - 12'd1;
              end

              if (nexus[loop_idx[0]].ramp_reset_timer > 12'd0) begin
                nexus[loop_idx[0]].ramp_reset_timer <= nexus[loop_idx[0]].ramp_reset_timer - 12'd1;
                if (nexus[loop_idx[0]].ramp_reset_timer == 12'd1) begin
                  nexus[loop_idx[0]].ramp_stack <= 2'd0;
                  nexus[loop_idx[0]].aggro_hero <= 1'b0;
                end
              end
            end
          end

          if (loop_idx == 5'd5) begin
            loop_idx <= 5'd0;
            mf_state <= MF_BOSS_VANG;
          end else begin
            loop_idx <= loop_idx + 5'd1;
          end
        end

        MF_BOSS_VANG: begin
          boss_slam_second_valid <= 1'b0;
          vang_evt_latched       <= vang_evt;

          if (boss.alive && boss_atk_fired) begin
            boss.atk_cd  <= BOSS_ATK_CD_TICKS;
            boss.hit_cnt <= boss_is_slam ? 2'd0 : (boss.hit_cnt + 2'd1);

            if (boss_is_slam) begin
              if (heroes[boss_other_h_w].alive &&
                  in_range(fp_to_px(boss.x_fp), fp_to_px(boss.y_fp),
                           fp_to_px(heroes[boss_other_h_w].x_fp), fp_to_px(heroes[boss_other_h_w].y_fp), BOSS_SLAM_RADIUS_PX)) begin
                boss_slam_second_valid <= 1'b1;
                boss_slam_second_hero  <= boss_other_h_w;
              end
            end
          end

          if (vanguard.active) begin
            vanguard.x_fp         <= v_nx_fp;
            vanguard.y_fp         <= v_ny_fp;
            vanguard.facing_dir   <= v_ndir;
            vanguard.waypoint_idx <= v_nwp;
            if (v_atk_fired) vanguard.atk_cd <= VANGUARD_ATK_CD_TICKS;
            if (v_cleave_pulse) vang_cleave_frame <= 1'b1;
          end

          loop_idx <= 5'd0;
          mf_state <= MF_BOSS_EXTRA;
        end

        MF_BOSS_EXTRA: begin
          if (loop_idx == 5'd1) begin
            vang_evt_latched       <= '0;
            boss_slam_second_valid <= 1'b0;
            loop_idx               <= 5'd0;
            proj_sub_r             <= 5'd0;
            mf_state               <= MF_PROJ_LOOP;
          end else begin
            loop_idx <= loop_idx + 5'd1;
          end
        end

        // --------------------------------------------------------------------
        // Step 9: Step 12 Projectiles sequentially (0=BRAM, 1=step, 2..17=minions)
        // --------------------------------------------------------------------
        MF_PROJ_LOOP: begin
          if (proj_sub_r == 5'd0) begin
            if (!proj_cur_active) begin
              if (loop_idx == MAX_PROJECTILES[4:0] - 5'd1) begin
                loop_idx <= 5'd0;
                mf_state <= MF_PACK_OUT;
              end else begin
                loop_idx <= loop_idx + 5'd1;
              end
            end else begin
              proj_sub_r <= 5'd1;
            end
          end else if (proj_sub_r == 5'd1) begin
            proj_sub_r <= 5'd2;
          end else begin
            if (!proj_cur_active || proj_sub_r == (MAX_MINIONS[4:0] + 5'd1)) begin
              proj_sub_r <= 5'd0;
              if (loop_idx == MAX_PROJECTILES[4:0] - 5'd1) begin
                loop_idx <= 5'd0;
                mf_state <= MF_PACK_OUT;
              end else begin
                loop_idx <= loop_idx + 5'd1;
              end
            end else begin
              proj_sub_r <= proj_sub_r + 5'd1;
            end
          end
        end

        // --------------------------------------------------------------------
        // Step 10: Pack 233-byte game_state_pkt_t sequentially (1 minion/clk
        //          so only 1 shared calc_ratio_q4 is synthesized!)
        // --------------------------------------------------------------------
        MF_PACK_OUT: begin
          if (loop_idx == 5'd0) begin
            state_pkt.sync              <= PKT_SYNC_STATE;
            state_pkt.frame_seq         <= frame_seq;
            state_pkt.phase             <= phase;
            state_pkt.medpack_active    <= {medpacks[1].active, medpacks[0].active};
            state_pkt.game_sec          <= game_sec;
            state_pkt.nexus_hp[0]       <= nexus[0].hp[11:0];
            state_pkt.nexus_hp[1]       <= nexus[1].hp[11:0];

            for (int t = 0; t < NUM_TOWERS; t++) begin
              state_pkt.towers[t].alive        <= towers[t].alive;
              state_pkt.towers[t].no_minion_dr <= towers[t].no_minion_dr;
              state_pkt.towers[t].ramp_stack   <= towers[t].ramp_stack;
              state_pkt.towers[t].hp_div2      <= towers[t].hp[12:1];
            end

            for (int h = 0; h < NUM_HEROES; h++) begin
              state_pkt.heroes[h].alive            <= heroes[h].alive;
              state_pkt.heroes[h].x                <= fp_to_px(heroes[h].x_fp);
              // Visual knock-up bounce upward when stunned/knocked-up by Wang LMB!
              state_pkt.heroes[h].y                <= (heroes[h].stun_timer > 12'd15 && fp_to_px(heroes[h].y_fp) > 12'd12) ?
                                                      (fp_to_px(heroes[h].y_fp) - 12'd10) : fp_to_px(heroes[h].y_fp);
              state_pkt.heroes[h].facing_dir       <= heroes[h].facing_dir;
              state_pkt.heroes[h].aim_x            <= heroes[h].aim_world_x;
              state_pkt.heroes[h].aim_y            <= heroes[h].aim_world_y;
              state_pkt.heroes[h].hp               <= heroes[h].hp;
              state_pkt.heroes[h].shield           <= heroes[h].shield;
              state_pkt.heroes[h].level            <= heroes[h].level;
              state_pkt.heroes[h].anim_state       <= heroes[h].anim_state;
              state_pkt.heroes[h].respawn_sec      <= heroes[h].respawn_timer[10:6];
              state_pkt.heroes[h].bush_id          <= heroes[h].bush_id;
              state_pkt.heroes[h].revealed         <= hero_visible_to_enemy[h];
              state_pkt.heroes[h].blinded          <= (heroes[h].blind_timer > 12'd0);
              state_pkt.heroes[h].stunned          <= (heroes[h].stun_timer > 12'd0);
              state_pkt.heroes[h].slowed           <= (heroes[h].slow_timer > 12'd0);
              state_pkt.heroes[h].fragile          <= (heroes[h].fragile_timer > 12'd0);
              state_pkt.heroes[h].reloading        <= (heroes[h].reload_timer > 12'd0);
              state_pkt.heroes[h].hasted           <= (heroes[h].haste_timer > 12'd0);
              state_pkt.heroes[h].ammo             <= heroes[h].ammo;
              state_pkt.heroes[h].skill_ready_mask <= {(heroes[h].mmb_cd == 12'd0),
                                                       (hst_arr[h].rmb_unlocked && heroes[h].rmb_cd == 12'd0),
                                                       (heroes[h].lmb_cd == 12'd0)};
              state_pkt.heroes[h].rsvd             <= 1'b0;
            end

            state_pkt.boss.alive          <= boss.alive;
            state_pkt.boss.slam_telegraph <= (boss.hit_cnt == 2'd2);
            state_pkt.boss.hit_cnt        <= boss.hit_cnt;
            state_pkt.boss.x              <= fp_to_px(boss.x_fp);
            state_pkt.boss.y              <= fp_to_px(boss.y_fp);
            state_pkt.boss.hp             <= boss.hp;
            state_pkt.boss.respawn_sec    <= boss.respawn_timer[12:6];
            state_pkt.boss.rsvd           <= 3'd0;

            state_pkt.vanguard.active      <= vanguard.active;
            state_pkt.vanguard.team        <= vanguard.team;
            state_pkt.vanguard.facing_dir  <= vanguard.facing_dir;
            state_pkt.vanguard.rsvd        <= 1'b0;
            state_pkt.vanguard.x           <= fp_to_px(vanguard.x_fp);
            state_pkt.vanguard.y           <= fp_to_px(vanguard.y_fp);
            state_pkt.vanguard.hp          <= vanguard.hp;

            for (int p = 0; p < MAX_PROJECTILES; p++) begin
              state_pkt.projs[p].active     <= projs[p].active;
              state_pkt.projs[p].owner_team <= projs[p].owner_team;
              state_pkt.projs[p].ptype      <= projs[p].ptype;
              state_pkt.projs[p].dir_angle  <= projs[p].dir_angle;
              state_pkt.projs[p].rsvd       <= 6'd0;
              state_pkt.projs[p].x          <= fp_to_px(projs[p].x_fp);
              state_pkt.projs[p].y          <= fp_to_px(projs[p].y_fp);
            end

            for (int a = 0; a < MAX_AOE; a++) begin
              state_pkt.aoes[a].active     <= aoes[a].active;
              state_pkt.aoes[a].atype      <= aoes[a].atype;
              state_pkt.aoes[a].owner_team <= aoes[a].owner_team;
              state_pkt.aoes[a].rsvd       <= 3'd0;
              state_pkt.aoes[a].x          <= aoes[a].x;
              state_pkt.aoes[a].y          <= aoes[a].y;
              state_pkt.aoes[a].radius_px  <= aoes[a].radius_px;
            end

            for (int k = 0; k < MAX_DMG_POPUPS; k++) begin
              state_pkt.dmg_popups[k] <= dmg_popups[k];
            end

            state_pkt.checksum <= 8'h00; // Computed live by pmod_comm_master
          end

          // Time-multiplex ONE shared calc_ratio_q4 across cycles 0..21
          if (loop_idx < MAX_MINIONS[4:0]) begin
            state_pkt.minions[loop_idx[3:0]].active      <= minions[loop_idx[3:0]].active;
            state_pkt.minions[loop_idx[3:0]].team        <= minions[loop_idx[3:0]].team;
            state_pkt.minions[loop_idx[3:0]].mtype       <= minions[loop_idx[3:0]].mtype;
            state_pkt.minions[loop_idx[3:0]].facing_dir  <= minions[loop_idx[3:0]].facing_dir;
            state_pkt.minions[loop_idx[3:0]].knocked_up  <= m_cur_ku_w;
            state_pkt.minions[loop_idx[3:0]].x           <= fp_to_px(minions[loop_idx[3:0]].x_fp);
            // Smooth parabolic knock-up hop upward when launched by Wang LMB!
            state_pkt.minions[loop_idx[3:0]].y           <= fp_to_px(minions[loop_idx[3:0]].y_fp) -
                                                            ((m_cur_kt_w >= 3'd4) ? 12'd12 : (m_cur_ku_w ? 12'd6 : 12'd0));
            state_pkt.minions[loop_idx[3:0]].hp          <= minions[loop_idx[3:0]].hp[11:0];
            state_pkt.minions[loop_idx[3:0]].hp_ratio_q4 <= pack_q4_w;
          end else if (loop_idx == 5'd16) begin
            state_pkt.heroes[0].exp_ratio_q4 <= pack_q4_w;
          end else if (loop_idx == 5'd17) begin
            state_pkt.heroes[1].exp_ratio_q4 <= pack_q4_w;
          end else if (loop_idx == 5'd18) begin
            state_pkt.boss.hp_ratio_q4 <= pack_q4_w;
          end else if (loop_idx == 5'd19) begin
            state_pkt.vanguard.hp_ratio_q4 <= pack_q4_w;
          end else if (loop_idx == 5'd20 || loop_idx == 5'd21) begin
            state_pkt.target_hud[loop_idx[0]] <= pack_thud_w;
          end

          if (loop_idx == 5'd21) begin
            loop_idx        <= 5'd0;
            mf_state        <= MF_IDLE;
          end else begin
            loop_idx <= loop_idx + 5'd1;
          end
        end

        default: mf_state <= MF_IDLE;
      endcase
    end
  end

endmodule : game_engine
