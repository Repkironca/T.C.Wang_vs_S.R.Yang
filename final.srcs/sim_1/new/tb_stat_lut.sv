// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Test    : tb_stat_lut
// File    : sim/tb_stat_lut.sv
// Desc    : Exhaustive self-checking testbench for game_pkg, stat_lut, and
//           entity_stat_lut using Vivado xsim.
// ============================================================================
`timescale 1ns / 1ps

module tb_stat_lut;
  import game_pkg::*;

  // DUT 1: stat_lut
  hero_id_e    hero_id;
  level_t      level;
  hero_stats_t stats;

  stat_lut u_stat_lut (
    .hero_id (hero_id),
    .level   (level),
    .stats   (stats)
  );

  // DUT 2: entity_stat_lut
  game_min_t     game_min;
  minion_type_e  minion_type;
  logic [1:0]    tower_ramp_stack;
  minion_stats_t minion_stats;
  hp_t           boss_max_hp;
  hp_t           vanguard_max_hp;
  dmg_t          tower_hero_dmg;

  entity_stat_lut u_entity_stat_lut (
    .game_min         (game_min),
    .minion_type      (minion_type),
    .tower_ramp_stack (tower_ramp_stack),
    .minion_stats     (minion_stats),
    .boss_max_hp      (boss_max_hp),
    .vanguard_max_hp  (vanguard_max_hp),
    .tower_hero_dmg   (tower_hero_dmg)
  );

  int err_cnt = 0;

  task automatic check_eq(input string name, input int got, input int exp);
    if (got !== exp) begin
      $display("[FAIL] %s: got=%0d, expected=%0d", name, got, exp);
      err_cnt++;
    end
  endtask

  initial begin
    int lvl, d, m, mc, cum_exp;
    int exp_hp, exp_regen, exp_aa, exp_lmb, exp_rmb, exp_lmb_cd, exp_rmb_cd;

    hero_id          = HERO_WANG;
    level            = 4'd1;
    game_min         = 5'd0;
    minion_type      = MINION_MELEE;
    tower_ramp_stack = 2'd0;

    $display("============================================================");
    $display("  Running tb_stat_lut (game_pkg + stat_lut + entity_stat_lut)");
    $display("============================================================");

    // 1. Packet & Struct Bit-Width / Byte-Alignment Checks
    $display("Struct sizes:");
    $display("  input_pkt_t      = %0d bits (%0d bytes)", INPUT_PKT_BITS, INPUT_PKT_BYTES);
    $display("  hero_net_t       = %0d bits (%0d bytes)", $bits(hero_net_t), $bits(hero_net_t)/8);
    $display("  minion_net_t     = %0d bits (%0d bytes)", $bits(minion_net_t), $bits(minion_net_t)/8);
    $display("  tower_net_t      = %0d bits (%0d bytes)", $bits(tower_net_t), $bits(tower_net_t)/8);
    $display("  boss_net_t       = %0d bits (%0d bytes)", $bits(boss_net_t), $bits(boss_net_t)/8);
    $display("  vanguard_net_t   = %0d bits (%0d bytes)", $bits(vanguard_net_t), $bits(vanguard_net_t)/8);
    $display("  proj_net_t       = %0d bits (%0d bytes)", $bits(proj_net_t), $bits(proj_net_t)/8);
    $display("  aoe_net_t        = %0d bits (%0d bytes)", $bits(aoe_net_t), $bits(aoe_net_t)/8);
    $display("  game_state_pkt_t = %0d bits (%0d bytes)", STATE_PKT_BITS, STATE_PKT_BYTES);

    check_eq("input_pkt byte aligned", INPUT_PKT_BITS % 8, 0);
    check_eq("state_pkt byte aligned", STATE_PKT_BITS % 8, 0);
    check_eq("input_pkt bytes",        INPUT_PKT_BYTES, 7);
    check_eq("state_pkt bytes",        STATE_PKT_BYTES, 238);

    // 2. Fixed-Point Conversion Checks
    check_eq("px_to_fp(100)", px_to_fp(12'd100), 1600);
    check_eq("fp_to_px(1600)", fp_to_px(16'd1600), 100);
    check_eq("fp_to_px(1615)", fp_to_px(16'd1615), 100);

    // 3. Level 0 Clamping Check
    hero_id = HERO_WANG;
    level   = 4'd0;
    #1;
    check_eq("Wang Lv.0 clamped max_hp", stats.max_hp, 3400);
    check_eq("Wang Lv.0 clamped rmb_unlocked", stats.rmb_unlocked, 0);

    // 4. Exhaustive Hero 1P (Wang) Lv.1-15 Verification
    cum_exp = 0;
    for (lvl = 1; lvl <= 15; lvl++) begin
      hero_id = HERO_WANG;
      level   = lvl[3:0];
      #1;
      d         = lvl - 1;
      exp_hp    = 3400 + 420 * d;
      exp_regen = 25 + 3 * d;
      exp_aa    = 180 + 22 * d;
      exp_lmb   = 260 + 30 * d;
      exp_rmb   = 75 + 12 * d;

      if (lvl < 4)       exp_lmb_cd = 600;
      else if (lvl < 8)  exp_lmb_cd = 552;
      else if (lvl < 12) exp_lmb_cd = 504;
      else if (lvl < 15) exp_lmb_cd = 456;
      else               exp_lmb_cd = 420;

      if (lvl < 8)       exp_rmb_cd = 600;
      else if (lvl < 12) exp_rmb_cd = 540;
      else if (lvl < 15) exp_rmb_cd = 492;
      else               exp_rmb_cd = 450;

      check_eq($sformatf("Wang Lv.%0d max_hp", lvl),               stats.max_hp,               exp_hp);
      check_eq($sformatf("Wang Lv.%0d hp_regen_ps", lvl),          stats.hp_regen_ps,          exp_regen);
      check_eq($sformatf("Wang Lv.%0d aa_dmg", lvl),               stats.aa_dmg,               exp_aa);
      check_eq($sformatf("Wang Lv.%0d lmb_dmg", lvl),              stats.lmb_dmg,              exp_lmb);
      check_eq($sformatf("Wang Lv.%0d lmb_cd_ticks", lvl),         stats.lmb_cd_ticks,         exp_lmb_cd);
      check_eq($sformatf("Wang Lv.%0d rmb_unlocked", lvl),         stats.rmb_unlocked,         (lvl >= 4));
      check_eq($sformatf("Wang Lv.%0d rmb_dmg", lvl),              stats.rmb_dmg,              exp_rmb);
      check_eq($sformatf("Wang Lv.%0d rmb_cd_ticks", lvl),         stats.rmb_cd_ticks,         exp_rmb_cd);
      check_eq($sformatf("Wang Lv.%0d mmb_cd_ticks", lvl),         stats.mmb_cd_ticks,         2100);
      check_eq($sformatf("Wang Lv.%0d wang_pct4_hp", lvl),         stats.wang_pct4_hp,         (exp_hp * 4) / 100);
      check_eq($sformatf("Wang Lv.%0d wang_shield_hp", lvl),       stats.wang_shield_hp,       (exp_hp * 10) / 100);
      check_eq($sformatf("Wang Lv.%0d wang_burn_minion_dmg", lvl), stats.wang_burn_minion_dmg, (exp_rmb * 13) / 10);
      check_eq($sformatf("Wang Lv.%0d fountain_heal_ps", lvl),     stats.fountain_heal_ps,     (exp_hp * 15) / 100);
      check_eq($sformatf("Wang Lv.%0d medpack_heal", lvl),         stats.medpack_heal,         (exp_hp * 18) / 100);
      check_eq($sformatf("Wang Lv.%0d boss_kill_heal", lvl),       stats.boss_kill_heal,       (exp_hp * 25) / 100);
      check_eq($sformatf("Wang Lv.%0d kill_exp_reward", lvl),      stats.kill_exp_reward,      200 + 35 * lvl);
      check_eq($sformatf("Wang Lv.%0d respawn_ticks", lvl),        stats.respawn_ticks,        (4 + lvl) * 60);

      if (lvl == 3) check_eq("Cumulative EXP Lv.1->4", cum_exp + stats.exp_to_next, 720);
      cum_exp += stats.exp_to_next;
    end
    check_eq("Cumulative EXP Lv.1->15", cum_exp, 8000);

    // 5. Exhaustive Hero 2P (Yang) Lv.1-15 Verification
    for (lvl = 1; lvl <= 15; lvl++) begin
      hero_id = HERO_YANG;
      level   = lvl[3:0];
      #1;
      d         = lvl - 1;
      exp_hp    = 2700 + 310 * d;
      exp_regen = 18 + 2 * d;
      exp_aa    = 45 + 6 * d;
      exp_lmb   = 310 + 38 * d;
      exp_rmb   = 420 + 45 * d;

      if (lvl < 4)       exp_lmb_cd = 108;
      else if (lvl < 8)  exp_lmb_cd = 96;
      else if (lvl < 12) exp_lmb_cd = 84;
      else               exp_lmb_cd = 72;

      if (lvl < 8)       exp_rmb_cd = 840;
      else if (lvl < 12) exp_rmb_cd = 720;
      else if (lvl < 15) exp_rmb_cd = 630;
      else               exp_rmb_cd = 540;

      check_eq($sformatf("Yang Lv.%0d max_hp", lvl),           stats.max_hp,           exp_hp);
      check_eq($sformatf("Yang Lv.%0d hp_regen_ps", lvl),      stats.hp_regen_ps,      exp_regen);
      check_eq($sformatf("Yang Lv.%0d aa_dmg", lvl),           stats.aa_dmg,           exp_aa);
      check_eq($sformatf("Yang Lv.%0d lmb_dmg", lvl),          stats.lmb_dmg,          exp_lmb);
      check_eq($sformatf("Yang Lv.%0d lmb_cd_ticks", lvl),     stats.lmb_cd_ticks,     exp_lmb_cd);
      check_eq($sformatf("Yang Lv.%0d rmb_unlocked", lvl),     stats.rmb_unlocked,     (lvl >= 4));
      check_eq($sformatf("Yang Lv.%0d rmb_dmg", lvl),          stats.rmb_dmg,          exp_rmb);
      check_eq($sformatf("Yang Lv.%0d rmb_cd_ticks", lvl),     stats.rmb_cd_ticks,     exp_rmb_cd);
      check_eq($sformatf("Yang Lv.%0d mmb_cd_ticks", lvl),     stats.mmb_cd_ticks,     1800);
      check_eq($sformatf("Yang Lv.%0d wang_pct4_hp", lvl),     stats.wang_pct4_hp,     0);
      check_eq($sformatf("Yang Lv.%0d wang_shield_hp", lvl),   stats.wang_shield_hp,   0);
      check_eq($sformatf("Yang Lv.%0d fountain_heal_ps", lvl), stats.fountain_heal_ps, (exp_hp * 15) / 100);
      check_eq($sformatf("Yang Lv.%0d medpack_heal", lvl),     stats.medpack_heal,     (exp_hp * 18) / 100);
      check_eq($sformatf("Yang Lv.%0d boss_kill_heal", lvl),   stats.boss_kill_heal,   (exp_hp * 25) / 100);
    end

    // 6. Exhaustive entity_stat_lut Verification (0..31 min, all minion types, tower stacks)
    for (m = 0; m <= 31; m++) begin
      game_min = m[4:0];
      if (m > 30) mc = 30;
      else        mc = m;

      // Melee
      minion_type      = MINION_MELEE;
      tower_ramp_stack = m[1:0];
      #1;
      check_eq($sformatf("Melee min=%0d hp", m),     minion_stats.max_hp,        520 + 60 * mc);
      check_eq($sformatf("Melee min=%0d atk", m),    minion_stats.atk_dmg,       45 + 6 * mc);
      check_eq($sformatf("Melee min=%0d exp_p", m),  minion_stats.exp_passive,   45);
      check_eq($sformatf("Melee min=%0d exp_lh", m), minion_stats.exp_lasthit,   60);
      check_eq($sformatf("Boss min=%0d hp", m),      boss_max_hp,                4200 + 400 * mc);
      check_eq($sformatf("Vanguard min=%0d hp", m),  vanguard_max_hp,            2600 + 200 * mc);
      check_eq($sformatf("Tower stack=%0d dmg", m[1:0]), tower_hero_dmg,         400 + 160 * m[1:0]);

      // Ranged
      minion_type = MINION_RANGED;
      #1;
      check_eq($sformatf("Ranged min=%0d hp", m),  minion_stats.max_hp,  360 + 40 * mc);
      check_eq($sformatf("Ranged min=%0d atk", m), minion_stats.atk_dmg, 65 + 8 * mc);

      // Cannon
      minion_type = MINION_CANNON;
      #1;
      check_eq($sformatf("Cannon min=%0d hp", m),        minion_stats.max_hp,        950 + 100 * mc);
      check_eq($sformatf("Cannon min=%0d atk", m),       minion_stats.atk_dmg,       95 + 12 * mc);
      check_eq($sformatf("Cannon min=%0d tower_atk", m), minion_stats.tower_atk_dmg, (95 + 12 * mc) + ((95 + 12 * mc) / 2));
    end

    $display("============================================================");
    if (err_cnt == 0) begin
      $display("  ALL TESTS PASSED (0 errors)!");
    end else begin
      $display("  FAILED with %0d error(s)!", err_cnt);
      $fatal(1, "Verification failed");
    end
    $display("============================================================");
    $finish;
  end

endmodule : tb_stat_lut
