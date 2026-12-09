// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : proj_aoe_pool
// File    : final.srcs/sources_1/new/engine/proj_aoe_pool.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : Manages fixed-size Projectile Pool (12 entries) and AoE Pool (4 entries).
// ============================================================================
`timescale 1ns / 1ps

module proj_aoe_pool (
  input  logic                      clk,
  input  logic                      rst_n,
  input  logic                      eng_ce,
  input  game_pkg::proj_spawn_req_t proj_spawn,
  input  logic                      proj_tower_tgt_hero,
  input  game_pkg::aoe_spawn_req_t  aoe_spawn,
  input  logic                      proj_step_en,
  input  logic                      proj_min_chk_en,
  input  logic [3:0]                proj_step_idx,
  input  logic [3:0]                proj_min_idx,
  input  game_pkg::minion_state_t   proj_min_in,
  input  logic                      aoe_tick_en,
  output logic                      proj_cur_active,
  output logic [12:0]               proj_probe_addr,
  input  logic [3:0]                proj_probe_tile,
  input  game_pkg::hero_state_t     heroes  [game_pkg::NUM_HEROES],
  input  game_pkg::tower_state_t    towers  [game_pkg::NUM_TOWERS],
  input  game_pkg::nexus_state_t    nexus   [game_pkg::NUM_NEXUS],
  input  game_pkg::boss_state_t     boss,
  input  game_pkg::vanguard_state_t vanguard,
  output game_pkg::proj_state_t     projs [game_pkg::MAX_PROJECTILES],
  output game_pkg::aoe_state_t      aoes  [game_pkg::MAX_AOE],
  output game_pkg::combat_evt_t     hit_evt
);
  import game_pkg::*;

  proj_state_t          cur_p;
  fp_px_t               next_x_fp, next_y_fp;
  px_t                  nx, ny;
  logic                 wall_blocked;
  logic signed [22:0]   spawn_vx_full, spawn_vy_full;
  px_t                  step_px_w, hit_r_w, nex_x_w, nex_y_w;
  team_e                enemy_t_w;
  logic                 alloc_found, aoe_alloc_found, hit_found;

  logic [2:0]           step_i_w;
  assign step_i_w = proj_step_idx[2:0];

  always_comb begin
    cur_p           = projs[step_i_w];
    next_x_fp       = $signed({1'b0, cur_p.x_fp}) + cur_p.vx_fp;
    next_y_fp       = $signed({1'b0, cur_p.y_fp}) + cur_p.vy_fp;
    nx              = fp_to_px(next_x_fp);
    ny              = fp_to_px(next_y_fp);
    proj_probe_addr = {ny[10:TILE_SHIFT], nx[9:TILE_SHIFT]};

    spawn_vx_full   = $signed({1'b0, proj_spawn.speed_fp}) * $signed(dir32_cos_q5(proj_spawn.dir32));
    spawn_vy_full   = $signed({1'b0, proj_spawn.speed_fp}) * $signed(dir32_sin_q5(proj_spawn.dir32));

    step_px_w       = (cur_p.ptype == PROJ_YANG_RMB) ? 12'd14 :
                      (cur_p.ptype == PROJ_YANG_LMB) ? 12'd12 :
                      (cur_p.ptype == PROJ_TOWER)    ? 12'd10 : 12'd9;
    enemy_t_w       = (cur_p.owner_team == TEAM_1P) ? TEAM_2P : TEAM_1P;
    hit_r_w         = cur_p.half_width_px + 12'd14;
    nex_x_w         = (enemy_t_w == TEAM_1P) ? NEXUS_1P_X : NEXUS_2P_X;
    nex_y_w         = (enemy_t_w == TEAM_1P) ? NEXUS_1P_Y : NEXUS_2P_Y;
  end

  assign proj_cur_active = cur_p.active;
  assign wall_blocked    = (cur_p.ptype != PROJ_TOWER) && TILE_BULLET_BLOCK[proj_probe_tile];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 0; i < MAX_PROJECTILES; i++) projs[i] <= '0;
      for (int j = 0; j < MAX_AOE; j++)         aoes[j]  <= '0;
      hit_evt <= '0;
    end else if (eng_ce) begin
      hit_evt <= '0;

      // 1. Spawn new projectile into first free slot
      if (proj_spawn.valid) begin
        alloc_found = 1'b0;
        for (int i = 0; i < MAX_PROJECTILES; i++) begin
          if (!alloc_found && !projs[i].active) begin
            projs[i].active        <= 1'b1;
            projs[i].ptype         <= proj_spawn.ptype;
            projs[i].owner_team    <= proj_spawn.owner_team;
            projs[i].dmg_src       <= proj_spawn.dmg_src;
            projs[i].x_fp          <= px_to_fp(proj_spawn.start_x);
            projs[i].y_fp          <= px_to_fp(proj_spawn.start_y);
            projs[i].vx_fp         <= spawn_vx_full[20:5];
            projs[i].vy_fp         <= spawn_vy_full[20:5];
            projs[i].dist_left_px  <= proj_spawn.range_px;
            projs[i].half_width_px <= proj_spawn.half_width_px;
            projs[i].dmg           <= proj_spawn.dmg;
            projs[i].piercing      <= proj_spawn.piercing;
            // For PROJ_TOWER: hit_hero_mask=1 means minion-targeted (ignores Hero);
            //                 hit_hero_mask=0 means hero-targeted (ignores Minions/Vanguard).
            projs[i].hit_hero_mask <= (proj_spawn.ptype == PROJ_TOWER) ? ~proj_tower_tgt_hero : 1'b0;
            projs[i].dir_angle     <= proj_spawn.dir32;
            alloc_found             = 1'b1;
          end
        end
      end

      // 2. Spawn / tick AoE pool
      if (aoe_tick_en) begin
        for (int j = 0; j < MAX_AOE; j++) begin
          if (aoes[j].active) begin
            if (aoes[j].ttl_ticks <= 12'd1) begin
              aoes[j].active    <= 1'b0;
              aoes[j].ttl_ticks <= 12'd0;
            end else begin
              aoes[j].ttl_ticks <= aoes[j].ttl_ticks - 12'd1;
            end
          end
        end
      end

      if (aoe_spawn.valid) begin
        aoe_alloc_found = 1'b0;
        for (int j = 0; j < MAX_AOE; j++) begin
          if (!aoe_alloc_found && (!aoes[j].active || aoes[j].atype == aoe_spawn.atype)) begin
            aoes[j].active     <= 1'b1;
            aoes[j].atype      <= aoe_spawn.atype;
            aoes[j].owner_team <= aoe_spawn.owner_team;
            aoes[j].x          <= aoe_spawn.x;
            aoes[j].y          <= aoe_spawn.y;
            aoes[j].radius_px  <= aoe_spawn.radius_px;
            aoes[j].ttl_ticks  <= aoe_spawn.ttl_ticks;
            aoe_alloc_found     = 1'b1;
          end
        end
      end

      // 3. Step one projectile (proj_step_idx) & check collision
      if (proj_step_en && cur_p.active) begin
        hit_found = 1'b0;

        if (wall_blocked || cur_p.dist_left_px <= step_px_w ||
            nx < 12'd48 || nx > 12'd1000 || ny < 12'd24 || ny > 12'd1512) begin
          projs[step_i_w].active <= 1'b0;
        end else begin
          projs[step_i_w].x_fp         <= next_x_fp;
          projs[step_i_w].y_fp         <= next_y_fp;
          projs[step_i_w].dist_left_px <= cur_p.dist_left_px - step_px_w;

          // Priority 1: Enemy Hero collision
          if (!cur_p.hit_hero_mask && heroes[enemy_t_w].alive &&
              in_range(nx, ny, fp_to_px(heroes[enemy_t_w].x_fp), fp_to_px(heroes[enemy_t_w].y_fp), hit_r_w)) begin
            hit_found        = 1'b1;
            hit_evt.valid    <= 1'b1;
            hit_evt.tgt_kind <= (enemy_t_w == TEAM_1P) ? TGT_HERO_1P : TGT_HERO_2P;
            hit_evt.src      <= cur_p.dmg_src;
            hit_evt.raw_dmg  <= cur_p.dmg;
            if (cur_p.ptype == PROJ_YANG_LMB) begin
              hit_evt.apply_slow    <= 1'b1;
              hit_evt.slow_pct      <= YANG_LMB_SLOW_PCT[6:0];
              hit_evt.slow_ticks    <= YANG_LMB_SLOW_TICKS;
              hit_evt.apply_fragile <= 1'b1;
              hit_evt.fragile_ticks <= YANG_LMB_FRAGILE_TICKS;
            end else if (cur_p.ptype == PROJ_YANG_RMB) begin
              hit_evt.apply_slow <= 1'b1;
              hit_evt.slow_pct   <= YANG_RMB_SLOW_PCT[6:0];
              hit_evt.slow_ticks <= YANG_RMB_SLOW_TICKS;
            end
            if (cur_p.piercing)
              projs[step_i_w].hit_hero_mask <= 1'b1;
            else
              projs[step_i_w].active <= 1'b0;
          end

          // Priority 2: dyy Boss collision
          if (!hit_found && (cur_p.dmg_src == DMG_SRC_HERO_1P || cur_p.dmg_src == DMG_SRC_HERO_2P) &&
              boss.alive && in_range(nx, ny, fp_to_px(boss.x_fp), fp_to_px(boss.y_fp), hit_r_w + 12'd10)) begin
            hit_found        = 1'b1;
            hit_evt.valid    <= 1'b1;
            hit_evt.tgt_kind <= TGT_BOSS;
            hit_evt.src      <= cur_p.dmg_src;
            hit_evt.raw_dmg  <= cur_p.dmg;
            if (!cur_p.piercing) projs[step_i_w].active <= 1'b0;
          end

          // Priority 3: Enemy Vanguard collision (skipped by hero-targeted tower shots)
          if (!hit_found && (cur_p.ptype != PROJ_TOWER || cur_p.hit_hero_mask) &&
              vanguard.active && vanguard.team == enemy_t_w &&
              in_range(nx, ny, fp_to_px(vanguard.x_fp), fp_to_px(vanguard.y_fp), hit_r_w + 12'd6)) begin
            hit_found        = 1'b1;
            hit_evt.valid    <= 1'b1;
            hit_evt.tgt_kind <= TGT_VANGUARD;
            hit_evt.src      <= cur_p.dmg_src;
            hit_evt.raw_dmg  <= cur_p.dmg;
            if (!cur_p.piercing) projs[step_i_w].active <= 1'b0;
          end

          // Priority 4: Enemy Towers (Minions checked sequentially on proj_min_chk_en -> saves ~2,200 LUTs!)
          if (!hit_found && cur_p.ptype != PROJ_TOWER) begin
            for (int t = 0; t < NUM_TOWERS; t++) begin
              if (!hit_found && towers[t].alive && towers[t].team == enemy_t_w &&
                  in_range(nx, ny, TOWER_X[t], TOWER_Y[t], hit_r_w + 12'd14)) begin
                hit_found                  = 1'b1;
                hit_evt.valid              <= 1'b1;
                hit_evt.tgt_kind           <= TGT_TOWER;
                hit_evt.tgt_idx            <= t[4:0];
                hit_evt.src                <= cur_p.dmg_src;
                hit_evt.raw_dmg            <= cur_p.dmg;
                hit_evt.is_cannon_vs_tower <= (cur_p.ptype == PROJ_MINION_CAN);
                if (!cur_p.piercing) projs[step_i_w].active <= 1'b0;
              end
            end
          end

          // Priority 5: Enemy Nexus
          if (!hit_found && cur_p.ptype != PROJ_TOWER && nexus[enemy_t_w].alive) begin
            if (in_range(nx, ny, nex_x_w, nex_y_w, hit_r_w + 12'd20)) begin
              hit_found        = 1'b1;
              hit_evt.valid    <= 1'b1;
              hit_evt.tgt_kind <= TGT_NEXUS;
              hit_evt.tgt_idx  <= {4'd0, enemy_t_w};
              hit_evt.src      <= cur_p.dmg_src;
              hit_evt.raw_dmg  <= cur_p.dmg;
              if (!cur_p.piercing) projs[step_i_w].active <= 1'b0;
            end
          end
        end
      end else if (proj_min_chk_en && cur_p.active) begin
        // Sequential 1-minion-per-cycle collision check (skipped by hero-targeted tower shots)
        if ((cur_p.ptype != PROJ_TOWER || cur_p.hit_hero_mask) &&
            proj_min_in.active && proj_min_in.team == enemy_t_w &&
            in_range(fp_to_px(cur_p.x_fp), fp_to_px(cur_p.y_fp),
                     fp_to_px(proj_min_in.x_fp), fp_to_px(proj_min_in.y_fp), hit_r_w)) begin
          hit_evt.valid    <= 1'b1;
          hit_evt.tgt_kind <= TGT_MINION;
          hit_evt.tgt_idx  <= {1'b0, proj_min_idx};
          hit_evt.src      <= cur_p.dmg_src;
          hit_evt.raw_dmg  <= cur_p.dmg;
          if (!cur_p.piercing) projs[step_i_w].active <= 1'b0;
        end
      end
    end
  end

endmodule : proj_aoe_pool
