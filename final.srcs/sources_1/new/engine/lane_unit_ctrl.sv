// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : lane_unit_ctrl
// File    : final.srcs/sources_1/new/engine/lane_unit_ctrl.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : Low-LUT lane waypoint + AI decision helper for Minions, 4 高為元
//           Towers (5-tile = 80 px circle), and 2 Nexus defense turrets
//           (6-tile = 96 px circle, stronger than Towers).
//           Shares a single 16-minion scanner across Minion & Structure loops
//           to save ~1,600 LUTs on Basys 3, and honors bush invisibility.
// ============================================================================
`timescale 1ns / 1ps

module lane_unit_ctrl (
  input  logic                      is_struct_mode, // 0: Minion loop, 1: Tower/Nexus loop
  input  logic [1:0]                hero_visible_to_enemy,
  input  game_pkg::minion_state_t   m_in,
  input  game_pkg::hero_state_t     heroes  [game_pkg::NUM_HEROES],
  input  game_pkg::minion_state_t   minions [game_pkg::MAX_MINIONS],
  input  game_pkg::tower_state_t    towers  [game_pkg::NUM_TOWERS],
  input  game_pkg::nexus_state_t    nexus   [game_pkg::NUM_NEXUS],
  input  game_pkg::vanguard_state_t vanguard,
  output game_pkg::fp_px_t          m_next_x_fp,
  output game_pkg::fp_px_t          m_next_y_fp,
  output game_pkg::dir8_e           m_next_dir,
  output logic [2:0]                m_next_wp,
  output logic                      m_attack_fired,
  output game_pkg::combat_evt_t     m_melee_evt,
  output game_pkg::proj_spawn_req_t m_proj_req,

  input  logic [2:0]                t_idx,          // 0..3: Towers, 4: Nexus 1P, 5: Nexus 2P
  input  game_pkg::tower_state_t    t_in,
  input  game_pkg::dmg_t            t_hero_dmg,
  output logic                      t_no_minion_dr,
  output logic                      t_hero_in_rng_out,
  output logic                      t_fire_shot,
  output logic                      t_shot_is_hero,
  output game_pkg::proj_spawn_req_t t_proj_req,
  input  logic [4:0]                shared_dir32_in,
  output game_pkg::px_t             aim_sx_out,
  output game_pkg::px_t             aim_sy_out,
  output game_pkg::px_t             aim_tx_out,
  output game_pkg::px_t             aim_ty_out
);
  import game_pkg::*;

  // Exact 8-waypoint road-centerline coordinates synced to map_tiles.mem (0..7)
  function automatic px_t wp_x(input team_e team, input lane_e lane, input logic [2:0] idx);
    if (lane == LANE_LEFT) begin
      case (idx)
        3'd0, 3'd1, 3'd2, 3'd3, 3'd4, 3'd5, 3'd6: return 12'd160;
        default:                                  return NEXUS_2P_X; // 512 (same X for both Nexuses)
      endcase
    end else begin
      if (team == TEAM_1P) begin
        case (idx)
          3'd0:    return 12'd736;
          3'd1:    return 12'd784;
          3'd2:    return 12'd848;
          3'd3:    return 12'd856;
          3'd4:    return 12'd848;
          3'd5:    return 12'd784;
          3'd6:    return 12'd728;
          default: return NEXUS_2P_X;
        endcase
      end else begin
        case (idx)
          3'd0:    return 12'd736;
          3'd1:    return 12'd784;
          3'd2:    return 12'd848;
          3'd3:    return 12'd856;
          3'd4:    return 12'd848;
          3'd5:    return 12'd784;
          3'd6:    return 12'd728;
          default: return NEXUS_1P_X;
        endcase
      end
    end
  endfunction

  function automatic px_t wp_y(input team_e team, input lane_e lane, input logic [2:0] idx);
    if (lane == LANE_LEFT) begin
      if (team == TEAM_1P) begin
        case (idx)
          3'd0:    return 12'd1160;
          3'd1:    return 12'd984;
          3'd2:    return 12'd768;
          3'd3:    return 12'd552;
          3'd4:    return 12'd328;
          3'd5:    return 12'd200;
          3'd6:    return NEXUS_2P_Y; // 104: turn 90 deg along base centerline!
          default: return NEXUS_2P_Y;
        endcase
      end else begin
        case (idx)
          3'd0:    return 12'd328;
          3'd1:    return 12'd552;
          3'd2:    return 12'd768;
          3'd3:    return 12'd984;
          3'd4:    return 12'd1160;
          3'd5:    return 12'd1352;
          3'd6:    return NEXUS_1P_Y; // 1432: turn 90 deg along base centerline!
          default: return NEXUS_1P_Y;
        endcase
      end
    end else begin
      if (team == TEAM_1P) begin
        case (idx)
          3'd0:    return 12'd1288;
          3'd1:    return 12'd1160;
          3'd2:    return 12'd984;
          3'd3:    return 12'd768;
          3'd4:    return 12'd552;
          3'd5:    return 12'd360;
          3'd6:    return NEXUS_2P_Y; // 104: turn cleanly along base centerline!
          default: return NEXUS_2P_Y;
        endcase
      end else begin
        case (idx)
          3'd0:    return 12'd264;
          3'd1:    return 12'd360;
          3'd2:    return 12'd552;
          3'd3:    return 12'd768;
          3'd4:    return 12'd984;
          3'd5:    return 12'd1160;
          3'd6:    return NEXUS_1P_Y; // 1432: turn cleanly along base centerline!
          default: return NEXUS_1P_Y;
        endcase
      end
    end
  endfunction

  // --------------------------------------------------------------------------
  // 0. Shared 16-Minion Scanner (Muxed between Minion AI & Tower/Nexus AI!)
  // --------------------------------------------------------------------------
  logic  is_nexus_w;
  px_t   mx, my, tx, ty, t_rng_w;
  team_e m_enemy_t, t_enemy_t;
  px_t   scan_x, scan_y, scan_rad;
  team_e scan_enemy_t;
  logic  scan_hit_atk, scan_hit_dr;
  logic [4:0] scan_hit_idx;
  px_t   scan_hit_x, scan_hit_y;
  logic [11:0] sc_mx, sc_my, sc_dx, sc_dy;
  logic [6:0]  sc_max7, sc_min7;
  logic [7:0]  sc_oct8;
  logic        sc_in_circ;

  always_comb begin
    mx         = fp_to_px(m_in.x_fp);
    my         = fp_to_px(m_in.y_fp);
    m_enemy_t  = (m_in.team == TEAM_1P) ? TEAM_2P : TEAM_1P;

    is_nexus_w = t_idx[2];
    tx         = is_nexus_w ? (t_idx[0] ? NEXUS_2P_X : NEXUS_1P_X) : TOWER_X[t_idx[1:0]];
    ty         = is_nexus_w ? (t_idx[0] ? NEXUS_2P_Y : NEXUS_1P_Y) : TOWER_Y[t_idx[1:0]];
    t_rng_w    = is_nexus_w ? NEXUS_RANGE_PX : TOWER_RANGE_PX;
    t_enemy_t  = (t_in.team == TEAM_1P) ? TEAM_2P : TEAM_1P;

    scan_x       = is_struct_mode ? tx        : mx;
    scan_y       = is_struct_mode ? ty        : my;
    scan_enemy_t = is_struct_mode ? t_enemy_t : m_enemy_t;
    scan_rad     = is_struct_mode ? t_rng_w   : MINION_AGGRO_RADIUS_PX;

    scan_hit_atk = 1'b0;
    scan_hit_dr  = 1'b0;
    scan_hit_idx = 5'd0;
    scan_hit_x   = 12'd0;
    scan_hit_y   = 12'd0;
    sc_mx        = 12'd0;
    sc_my        = 12'd0;
    sc_dx        = 12'd0;
    sc_dy        = 12'd0;
    sc_max7      = 7'd0;
    sc_min7      = 7'd0;
    sc_oct8      = 8'd0;
    sc_in_circ   = 1'b0;

    for (int i = 0; i < MAX_MINIONS; i++) begin
      if (minions[i].active && minions[i].team == scan_enemy_t) begin
        sc_mx = fp_to_px(minions[i].x_fp);
        sc_my = fp_to_px(minions[i].y_fp);
        sc_dx = (scan_x >= sc_mx) ? (scan_x - sc_mx) : (sc_mx - scan_x);
        sc_dy = (scan_y >= sc_my) ? (scan_y - sc_my) : (sc_my - scan_y);

        if (is_struct_mode) begin
          if (sc_dx <= NO_MINION_RADIUS_PX && sc_dy <= NO_MINION_RADIUS_PX)
            scan_hit_dr = 1'b1;
          sc_max7    = (sc_dx[6:0] >= sc_dy[6:0]) ? sc_dx[6:0] : sc_dy[6:0];
          sc_min7    = (sc_dx[6:0] >= sc_dy[6:0]) ? sc_dy[6:0] : sc_dx[6:0];
          sc_oct8    = {1'b0, sc_max7} + {3'b0, sc_min7[6:2]} + {4'b0, sc_min7[6:3]};
          sc_in_circ = (sc_dx <= scan_rad) && (sc_dy <= scan_rad) && (sc_oct8 <= scan_rad[7:0]);
          if (!scan_hit_atk && sc_in_circ) begin
            scan_hit_atk = 1'b1;
            scan_hit_idx = i[4:0];
            scan_hit_x   = sc_mx;
            scan_hit_y   = sc_my;
          end
        end else begin
          if (!scan_hit_atk && sc_dx <= MINION_AGGRO_RADIUS_PX && sc_dy <= MINION_AGGRO_RADIUS_PX) begin
            scan_hit_atk = 1'b1;
            scan_hit_idx = i[4:0];
            scan_hit_x   = sc_mx;
            scan_hit_y   = sc_my;
          end
        end
      end
    end
  end

  // --------------------------------------------------------------------------
  // 1. Minion Target Acquisition & Movement
  // --------------------------------------------------------------------------
  px_t          m_range_px, m_best_x, m_best_y, m_nx_x, m_nx_y;
  logic         m_tgt_found, m_in_atk_rng;
  target_kind_e m_best_kind;
  logic [4:0]   m_best_idx;
  spx_t         m_dx, m_dy;
  logic [11:0]  m_adx, m_ady;
  fp_px_t       m_sx_fp, m_sy_fp;

  always_comb begin
    m_range_px   = (m_in.mtype == MINION_MELEE)  ? MELEE_RANGE_PX  :
                   (m_in.mtype == MINION_RANGED) ? RANGED_RANGE_PX : CANNON_RANGE_PX;
    m_nx_x       = (m_enemy_t == TEAM_1P) ? NEXUS_1P_X : NEXUS_2P_X;
    m_nx_y       = (m_enemy_t == TEAM_1P) ? NEXUS_1P_Y : NEXUS_2P_Y;

    m_tgt_found  = 1'b0;
    m_in_atk_rng = 1'b0;
    m_best_kind  = TGT_NONE;
    m_best_idx   = 5'd0;
    m_best_x     = (m_in.waypoint_idx >= 3'd7) ? m_nx_x : wp_x(m_in.team, m_in.lane, m_in.waypoint_idx);
    m_best_y     = (m_in.waypoint_idx >= 3'd7) ? m_nx_y : wp_y(m_in.team, m_in.lane, m_in.waypoint_idx);
    m_dx         = 13'sd0;
    m_dy         = 13'sd0;
    m_adx        = 12'd0;
    m_ady        = 12'd0;
    m_sx_fp      = 16'd0;
    m_sy_fp      = 16'd0;

    m_next_x_fp    = m_in.x_fp;
    m_next_y_fp    = m_in.y_fp;
    m_next_dir     = m_in.facing_dir;
    m_next_wp      = m_in.waypoint_idx;
    m_attack_fired = 1'b0;
    m_melee_evt    = '0;
    m_proj_req     = '0;

    if (!is_struct_mode && m_in.active) begin
      // Priority 1: Enemy Minion from shared scanner
      if (scan_hit_atk) begin
        m_tgt_found = 1'b1;
        m_best_kind = TGT_MINION;
        m_best_idx  = scan_hit_idx;
        m_best_x    = scan_hit_x;
        m_best_y    = scan_hit_y;
      end

      // Priority 2: Enemy Vanguard
      if (!m_tgt_found && vanguard.active && vanguard.team == m_enemy_t &&
          in_range(mx, my, fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp), MINION_AGGRO_RADIUS_PX)) begin
        m_tgt_found = 1'b1;
        m_best_kind = TGT_VANGUARD;
        m_best_x    = fp_to_px(vanguard.x_fp);
        m_best_y    = fp_to_px(vanguard.y_fp);
      end

      // Priority 3: Enemy Towers
      for (int t = 0; t < NUM_TOWERS; t++) begin
        if (!m_tgt_found && towers[t].alive && towers[t].team == m_enemy_t &&
            in_range(mx, my, TOWER_X[t], TOWER_Y[t], MINION_AGGRO_RADIUS_PX)) begin
          m_tgt_found = 1'b1;
          m_best_kind = TGT_TOWER;
          m_best_idx  = t[4:0];
          m_best_x    = TOWER_X[t];
          m_best_y    = TOWER_Y[t];
        end
      end

      // Priority 4: Enemy Hero (strictly respects bush invisibility!)
      if (!m_tgt_found && heroes[m_enemy_t].alive && hero_visible_to_enemy[m_enemy_t] &&
          in_range(mx, my, fp_to_px(heroes[m_enemy_t].x_fp), fp_to_px(heroes[m_enemy_t].y_fp), MINION_AGGRO_RADIUS_PX)) begin
        m_tgt_found = 1'b1;
        m_best_kind = (m_enemy_t == TEAM_1P) ? TGT_HERO_1P : TGT_HERO_2P;
        m_best_x    = fp_to_px(heroes[m_enemy_t].x_fp);
        m_best_y    = fp_to_px(heroes[m_enemy_t].y_fp);
      end

      // Priority 5: Enemy Nexus
      if (!m_tgt_found && nexus[m_enemy_t].alive &&
          in_range(mx, my, m_nx_x, m_nx_y, MINION_AGGRO_RADIUS_PX)) begin
        m_tgt_found = 1'b1;
        m_best_kind = TGT_NEXUS;
        m_best_idx  = {4'd0, m_enemy_t};
        m_best_x    = m_nx_x;
        m_best_y    = m_nx_y;
      end

      // Strict attack range check: Cannon (64 px) & Ranged (56 px) < Tower 5-tile (80 px) circle!
      m_in_atk_rng = m_tgt_found && in_circle(mx, my, m_best_x, m_best_y, m_range_px);

      if (m_in_atk_rng) begin
        if (m_in.atk_cd == 12'd0) begin
          m_attack_fired = 1'b1;
          if (m_in.mtype == MINION_MELEE) begin
            m_melee_evt.valid    = 1'b1;
            m_melee_evt.tgt_kind = m_best_kind;
            m_melee_evt.tgt_idx  = m_best_idx;
            m_melee_evt.src      = (m_in.team == TEAM_1P) ? DMG_SRC_MINION_1 : DMG_SRC_MINION_2;
            m_melee_evt.raw_dmg  = m_in.atk_dmg;
          end else begin
            m_proj_req.valid         = 1'b1;
            m_proj_req.ptype         = (m_in.mtype == MINION_CANNON) ? PROJ_MINION_CAN : PROJ_MINION_RNG;
            m_proj_req.owner_team    = m_in.team;
            m_proj_req.dmg_src       = (m_in.team == TEAM_1P) ? DMG_SRC_MINION_1 : DMG_SRC_MINION_2;
            m_proj_req.start_x       = mx;
            m_proj_req.start_y       = my;
            m_proj_req.dir32         = shared_dir32_in;
            m_proj_req.speed_fp      = (m_in.mtype == MINION_CANNON) ? CANNON_PROJ_SPD_FP : RANGED_PROJ_SPD_FP;
            m_proj_req.range_px      = m_range_px + 12'd32;
            m_proj_req.half_width_px = 12'd6;
            m_proj_req.dmg           = m_in.atk_dmg;
            m_proj_req.piercing      = 1'b0;
          end
        end
      end else begin
        // Proportional centerline steering (walks straight down exact road center, never cuts corners!)
        m_dx  = $signed({1'b0, m_best_x}) - $signed({1'b0, mx});
        m_dy  = $signed({1'b0, m_best_y}) - $signed({1'b0, my});
        m_adx = (m_dx < 13'sd0) ? (-m_dx[11:0]) : m_dx[11:0];
        m_ady = (m_dy < 13'sd0) ? (-m_dy[11:0]) : m_dy[11:0];

        if ({1'b0, m_adx} > {m_ady, 1'b0}) begin
          m_sx_fp = (m_adx > 12'd4) ? MINION_SPD_FP : 16'd0;
          m_sy_fp = (m_ady > 12'd4) ? (MINION_SPD_FP >> 2) : 16'd0;
        end else if ({1'b0, m_ady} > {m_adx, 1'b0}) begin
          m_sy_fp = (m_ady > 12'd4) ? MINION_SPD_FP : 16'd0;
          m_sx_fp = (m_adx > 12'd4) ? (MINION_SPD_FP >> 2) : 16'd0;
        end else begin
          m_sx_fp = (m_adx > 12'd4) ? 16'd24 : 16'd0;
          m_sy_fp = (m_ady > 12'd4) ? 16'd24 : 16'd0;
        end

        if (m_sx_fp > 16'd0) begin
          if (m_dx > 13'sd0) begin m_next_x_fp = m_in.x_fp + m_sx_fp; m_next_dir = DIR_E; end
          else               begin m_next_x_fp = m_in.x_fp - m_sx_fp; m_next_dir = DIR_W; end
        end
        if (m_sy_fp > 16'd0) begin
          if (m_dy > 13'sd0) begin m_next_y_fp = m_in.y_fp + m_sy_fp; m_next_dir = DIR_S; end
          else               begin m_next_y_fp = m_in.y_fp - m_sy_fp; m_next_dir = DIR_N; end
        end

        if (!m_tgt_found && m_in.waypoint_idx < 3'd7 &&
            in_range(mx, my, wp_x(m_in.team, m_in.lane, m_in.waypoint_idx), wp_y(m_in.team, m_in.lane, m_in.waypoint_idx), 12'd16)) begin
          m_next_wp = m_in.waypoint_idx + 3'd1;
        end
      end
    end
  end

  // --------------------------------------------------------------------------
  // 2. Tower (5-tile circle = 80 px) & Nexus (6-tile circle = 96 px, stronger)
  // --------------------------------------------------------------------------
  px_t  t_hx, t_hy, t_min_x, t_min_y;
  logic t_min_in_rng, t_hero_in_rng, t_vang_in_dr;
  dmg_t t_eff_hero_dmg, t_eff_min_dmg;

  always_comb begin
    t_hx           = fp_to_px(heroes[t_enemy_t].x_fp);
    t_hy           = fp_to_px(heroes[t_enemy_t].y_fp);
    // Respects bush invisibility AND circular attack range!
    t_hero_in_rng  = heroes[t_enemy_t].alive && hero_visible_to_enemy[t_enemy_t] &&
                     in_circle(tx, ty, t_hx, t_hy, t_rng_w);
    t_vang_in_dr   = vanguard.active && vanguard.team == t_enemy_t &&
                     in_range(tx, ty, fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp), NO_MINION_RADIUS_PX);
    t_eff_hero_dmg = is_nexus_w ? (t_hero_dmg + NEXUS_HERO_BONUS_DMG) : t_hero_dmg;
    t_eff_min_dmg  = is_nexus_w ? NEXUS_MINION_DMG : TOWER_MINION_DMG;

    t_min_in_rng      = 1'b0;
    t_min_x           = 12'd0;
    t_min_y           = 12'd0;
    t_no_minion_dr    = 1'b1;
    t_hero_in_rng_out = t_hero_in_rng;
    t_fire_shot       = 1'b0;
    t_shot_is_hero    = 1'b0;
    t_proj_req        = '0;

    if (is_struct_mode && t_in.alive) begin
      if (scan_hit_dr || t_vang_in_dr) t_no_minion_dr = 1'b0;

      if (scan_hit_atk) begin
        t_min_in_rng = 1'b1;
        t_min_x      = scan_hit_x;
        t_min_y      = scan_hit_y;
      end else if (vanguard.active && vanguard.team == t_enemy_t &&
                   in_circle(tx, ty, fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp), t_rng_w)) begin
        t_min_in_rng = 1'b1;
        t_min_x      = fp_to_px(vanguard.x_fp);
        t_min_y      = fp_to_px(vanguard.y_fp);
      end

      if (t_in.atk_cd == 12'd0) begin
        if (t_hero_in_rng && (t_in.aggro_hero || !t_min_in_rng)) begin
          t_fire_shot              = 1'b1;
          t_shot_is_hero           = 1'b1;
          t_proj_req.valid         = 1'b1;
          t_proj_req.ptype         = PROJ_TOWER;
          t_proj_req.owner_team    = t_in.team;
          t_proj_req.dmg_src       = DMG_SRC_TOWER;
          t_proj_req.start_x       = tx;
          t_proj_req.start_y       = ty;
          t_proj_req.dir32         = shared_dir32_in;
          t_proj_req.speed_fp      = TOWER_PROJ_SPD_FP;
          t_proj_req.range_px      = t_rng_w + 12'd24;
          t_proj_req.half_width_px = 12'd10;
          t_proj_req.dmg           = t_eff_hero_dmg;
          t_proj_req.piercing      = 1'b0;
        end else if (t_min_in_rng) begin
          t_fire_shot              = 1'b1;
          t_shot_is_hero           = 1'b0;
          t_proj_req.valid         = 1'b1;
          t_proj_req.ptype         = PROJ_TOWER;
          t_proj_req.owner_team    = t_in.team;
          t_proj_req.dmg_src       = DMG_SRC_TOWER;
          t_proj_req.start_x       = tx;
          t_proj_req.start_y       = ty;
          t_proj_req.dir32         = shared_dir32_in;
          t_proj_req.speed_fp      = TOWER_PROJ_SPD_FP;
          t_proj_req.range_px      = t_rng_w + 12'd24;
          t_proj_req.half_width_px = 12'd10;
          t_proj_req.dmg           = t_eff_min_dmg;
          t_proj_req.piercing      = 1'b0;
        end
      end
    end
  end

  // Export active aim endpoints so game_engine shares 1 single vec_to_dir32 across all units!
  always_comb begin
    if (is_struct_mode) begin
      aim_sx_out = tx;
      aim_sy_out = ty;
      if (t_hero_in_rng && (t_in.aggro_hero || !t_min_in_rng)) begin
        aim_tx_out = t_hx;
        aim_ty_out = t_hy;
      end else begin
        aim_tx_out = t_min_x;
        aim_ty_out = t_min_y;
      end
    end else begin
      aim_sx_out = mx;
      aim_sy_out = my;
      aim_tx_out = m_best_x;
      aim_ty_out = m_best_y;
    end
  end

endmodule : lane_unit_ctrl
