// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : hero_physics
// File    : final.srcs/sources_1/new/engine/hero_physics.sv
// Author  : 高全懋 (Group 13)
// Desc    : Combinational hero kinematics & map_tiles.mem terrain resolution.
//           Computes candidate positions & tile addresses for game_engine's
//           shared dual-port map_tile_rom BRAM, then applies sliding rock
//           collision, backhop/blink stone-crossing, 7-bush ID, and fountain.
// ============================================================================
`timescale 1ns / 1ps

module hero_physics (
  input  game_pkg::hero_state_t   hero_in,
  input  game_pkg::player_input_t p_in,
  input  logic                    dash_active,
  input  logic [4:0]              dash_dir32,
  input  logic                    backhop_pulse,
  input  logic [4:0]              backhop_dir32,
  input  logic                    blink_pulse,
  input  logic [4:0]              blink_dir32,
  output logic [12:0]             addr_xy,
  output logic [12:0]             addr_xonly,
  output logic [12:0]             addr_yonly,
  output logic [12:0]             addr_mid,
  input  logic [3:0]              tile_xy,
  input  logic [3:0]              tile_xonly,
  input  logic [3:0]              tile_yonly,
  input  logic [3:0]              tile_mid,
  output game_pkg::fp_px_t        next_x_fp,
  output game_pkg::fp_px_t        next_y_fp,
  output game_pkg::dir8_e         next_facing,
  output logic [2:0]              next_bush_id,
  output logic                    in_own_fountain,
  output logic                    hit_wall
);
  import game_pkg::*;

  function automatic logic is_walkable(input logic [3:0] tid);
    return ~TILE_BLOCKED[tid];
  endfunction

  fp_px_t             base_spd_fp, eff_spd_fp;
  logic signed [16:0] cand_x_fp, cand_y_fp;
  px_t                cur_x, cur_y, try_x, try_y, mid_x, mid_y;
  logic [3:0]         final_tid;

  always_comb begin
    cur_x = fp_to_px(hero_in.x_fp);
    cur_y = fp_to_px(hero_in.y_fp);

    base_spd_fp = (hero_in.hero_id == HERO_WANG) ? WANG_SPD_FP : YANG_SPD_FP;
    eff_spd_fp  = base_spd_fp;

    // Apply haste (+15% or +30%)
    if (hero_in.haste_timer > 12'd0) begin
      if (hero_in.haste_pct >= 6'd30)
        eff_spd_fp = eff_spd_fp + (eff_spd_fp >> 2) + (eff_spd_fp >> 4);
      else
        eff_spd_fp = eff_spd_fp + (eff_spd_fp >> 3) + (eff_spd_fp >> 5);
    end

    // Apply slow (20%, 30%, 50%)
    if (hero_in.slow_timer > 12'd0) begin
      if (hero_in.slow_pct >= 7'd50)
        eff_spd_fp = eff_spd_fp >> 1;
      else if (hero_in.slow_pct >= 7'd30)
        eff_spd_fp = eff_spd_fp - (eff_spd_fp >> 2) - (eff_spd_fp >> 4);
      else
        eff_spd_fp = eff_spd_fp - (eff_spd_fp >> 2) + (eff_spd_fp >> 4);
    end

    // Diagonal normalization (~0.707x = 11/16)
    if (p_in.move_dx != 2'sd0 && p_in.move_dy != 2'sd0) begin
      eff_spd_fp = (eff_spd_fp >> 1) + (eff_spd_fp >> 3) + (eff_spd_fp >> 4);
    end

    cand_x_fp = $signed({1'b0, hero_in.x_fp});
    cand_y_fp = $signed({1'b0, hero_in.y_fp});

    if (!hero_in.alive) begin
      cand_x_fp = $signed({1'b0, hero_in.x_fp});
      cand_y_fp = $signed({1'b0, hero_in.y_fp});
    end else if (blink_pulse) begin
      cand_x_fp = $signed({1'b0, hero_in.x_fp}) + ($signed(17'sd80) * $signed(dir32_cos_q5(blink_dir32)));
      cand_y_fp = $signed({1'b0, hero_in.y_fp}) + ($signed(17'sd80) * $signed(dir32_sin_q5(blink_dir32)));
    end else if (backhop_pulse) begin
      cand_x_fp = $signed({1'b0, hero_in.x_fp}) + ($signed(17'sd70) * $signed(dir32_cos_q5(backhop_dir32)));
      cand_y_fp = $signed({1'b0, hero_in.y_fp}) + ($signed(17'sd70) * $signed(dir32_sin_q5(backhop_dir32)));
    end else if (dash_active) begin
      cand_x_fp = $signed({1'b0, hero_in.x_fp}) + ($signed(17'sd5) * $signed(dir32_cos_q5(dash_dir32)));
      cand_y_fp = $signed({1'b0, hero_in.y_fp}) + ($signed(17'sd5) * $signed(dir32_sin_q5(dash_dir32)));
    end else if (hero_in.stun_timer == 12'd0 && hero_in.anim_state != ANIM_LMB_CHARGE) begin
      if (p_in.move_dx > 0)      cand_x_fp = $signed({1'b0, hero_in.x_fp}) + $signed({1'b0, eff_spd_fp});
      else if (p_in.move_dx < 0) cand_x_fp = $signed({1'b0, hero_in.x_fp}) - $signed({1'b0, eff_spd_fp});

      if (p_in.move_dy > 0)      cand_y_fp = $signed({1'b0, hero_in.y_fp}) + $signed({1'b0, eff_spd_fp});
      else if (p_in.move_dy < 0) cand_y_fp = $signed({1'b0, hero_in.y_fp}) - $signed({1'b0, eff_spd_fp});
    end

    // Clamp to valid 1024x1536 map bounds
    if (cand_x_fp < $signed({1'b0, px_to_fp(12'd64)}))       cand_x_fp = $signed({1'b0, px_to_fp(12'd64)});
    else if (cand_x_fp > $signed({1'b0, px_to_fp(12'd992)})) cand_x_fp = $signed({1'b0, px_to_fp(12'd992)});

    if (cand_y_fp < $signed({1'b0, px_to_fp(12'd32)}))       cand_y_fp = $signed({1'b0, px_to_fp(12'd32)});
    else if (cand_y_fp > $signed({1'b0, px_to_fp(12'd1504)})) cand_y_fp = $signed({1'b0, px_to_fp(12'd1504)});

    try_x = cand_x_fp[15:FP_SHIFT];
    try_y = cand_y_fp[15:FP_SHIFT];
    mid_x = (cur_x + try_x) >> 1;
    mid_y = (cur_y + try_y) >> 1;

    // Tile addresses for BRAM lookup: {row[6:0], col[5:0]}
    addr_xy    = {try_y[10:TILE_SHIFT], try_x[9:TILE_SHIFT]};
    addr_xonly = {cur_y[10:TILE_SHIFT], try_x[9:TILE_SHIFT]};
    addr_yonly = {try_y[10:TILE_SHIFT], cur_x[9:TILE_SHIFT]};
    addr_mid   = {mid_y[10:TILE_SHIFT], mid_x[9:TILE_SHIFT]};

    // Resolve movement using fetched map_tiles.mem tile IDs
    next_x_fp = hero_in.x_fp;
    next_y_fp = hero_in.y_fp;
    hit_wall  = 1'b0;
    final_tid = tile_xy;

    if (blink_pulse || backhop_pulse) begin
      // Blink & Backhop can jump across T_STONE barriers if landing is walkable
      // Backhop cannot cross deep T_VOID unopen area
      if (is_walkable(tile_xy) && !(backhop_pulse && tile_mid == T_VOID)) begin
        next_x_fp = cand_x_fp[15:0];
        next_y_fp = cand_y_fp[15:0];
        final_tid = tile_xy;
      end else if (is_walkable(tile_mid)) begin
        // Wall-landing correction: snap back to nearest passable midpoint
        next_x_fp = px_to_fp(mid_x);
        next_y_fp = px_to_fp(mid_y);
        final_tid = tile_mid;
        hit_wall  = 1'b1;
      end else begin
        hit_wall  = 1'b1;
        final_tid = T_BASE;
      end
    end else begin
      if (is_walkable(tile_xy)) begin
        next_x_fp = cand_x_fp[15:0];
        next_y_fp = cand_y_fp[15:0];
        final_tid = tile_xy;
      end else begin
        hit_wall = 1'b1;
        if (is_walkable(tile_xonly)) begin
          next_x_fp = cand_x_fp[15:0];
          final_tid = tile_xonly;
        end else if (is_walkable(tile_yonly)) begin
          next_y_fp = cand_y_fp[15:0];
          final_tid = tile_yonly;
        end else begin
          final_tid = T_BASE;
        end
      end
    end

    // Facing direction update
    next_facing = hero_in.facing_dir;
    if (p_in.move_dx != 2'sd0 || p_in.move_dy != 2'sd0) begin
      case ({p_in.move_dy, p_in.move_dx})
        {2'sd1,  2'sd0}: next_facing = DIR_S;
        {-2'sd1, 2'sd0}: next_facing = DIR_N;
        {2'sd0,  2'sd1}: next_facing = DIR_E;
        {2'sd0, -2'sd1}: next_facing = DIR_W;
        {-2'sd1, 2'sd1}: next_facing = DIR_NE;
        {2'sd1,  2'sd1}: next_facing = DIR_SE;
        {2'sd1, -2'sd1}: next_facing = DIR_SW;
        {-2'sd1,-2'sd1}: next_facing = DIR_NW;
        default:         next_facing = hero_in.facing_dir;
      endcase
    end

    // Distinct 7-bush stealth ID from T_BUSH + map quadrant
    next_bush_id = calc_bush_id(final_tid, next_x_fp[13:TILE_SHIFT+FP_SHIFT], next_y_fp[14:TILE_SHIFT+FP_SHIFT]);

    // Fountain heal check: either standing on T_SPRING or within 90 px of own Nexus
    if (hero_in.hero_id == HERO_WANG)
      in_own_fountain = (approx_dist(fp_to_px(next_x_fp), fp_to_px(next_y_fp), NEXUS_1P_X, NEXUS_1P_Y) <= FOUNTAIN_RADIUS_PX) ||
                        (TILE_HEAL_MASK[final_tid] && fp_to_px(next_y_fp) > 12'd768);
    else
      in_own_fountain = (approx_dist(fp_to_px(next_x_fp), fp_to_px(next_y_fp), NEXUS_2P_X, NEXUS_2P_Y) <= FOUNTAIN_RADIUS_PX) ||
                        (TILE_HEAL_MASK[final_tid] && fp_to_px(next_y_fp) < 12'd768);
  end

endmodule : hero_physics
