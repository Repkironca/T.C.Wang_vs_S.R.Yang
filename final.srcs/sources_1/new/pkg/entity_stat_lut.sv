// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : entity_stat_lut
// File    : rtl/pkg/entity_stat_lut.sv
// Author  : 高全懋 (Group 13)
// Tool    : Xilinx Vivado 2022.1+ (SystemVerilog-2012)
// Desc    : Pure combinational stat lookup for minute-scaled Minions
//           (Melee / Ranged / Cannon), dyy Boss, dyy Vanguard, and Tower
//           (高為元) ramping hero damage.
// ============================================================================

`timescale 1ns / 1ps

module entity_stat_lut (
  input  game_pkg::game_min_t     game_min,         // Elapsed match minutes (clamped at 30)
  input  game_pkg::minion_type_e  minion_type,      // MINION_MELEE / RANGED / CANNON
  input  logic [1:0]              tower_ramp_stack, // 0..3 consecutive hero hits
  output game_pkg::minion_stats_t minion_stats,     // Minute-scaled minion stats
  output game_pkg::hp_t           boss_max_hp,      // dyy Boss: 4200 + 400 * min
  output game_pkg::hp_t           vanguard_max_hp,  // dyy Vanguard: 2600 + 200 * min
  output game_pkg::dmg_t          tower_hero_dmg    // 高為元: 400 / 560 / 720 / 880
);
  import game_pkg::*;

  // Clamp game_min to 30 so boss_max_hp (4200 + 400*30 = 16200) fits in 14-bit hp_t
  // and cannon_max_hp (950 + 100*30 = 3950) fits in 12-bit minion_net_t.hp.
  logic [4:0] min_c;
  logic [13:0] min_u14;
  logic [11:0] min_u12;

  always_comb begin
    min_c   = (game_min > 5'd30) ? 5'd30 : game_min;
    min_u14 = {9'd0, min_c};
    min_u12 = {7'd0, min_c};
  end

  // --------------------------------------------------------------------------
  // Minion Stats by Type & Game Minute
  // --------------------------------------------------------------------------
  // Melee  : HP = 520 +  60*min, ATK = 45 +  6*min, CD 1.2s, Range  35 px, EXP 45/60
  // Ranged : HP = 360 +  40*min, ATK = 65 +  8*min, CD 1.3s, Range 130 px, EXP 55/75
  // Cannon : HP = 950 + 100*min, ATK = 95 + 12*min (1.5x vs Tower), CD 1.5s,
  //          Range 150 px, EXP 90/120
  always_comb begin
    minion_stats = '0;

    unique case (minion_type)
      MINION_MELEE: begin
        minion_stats.max_hp        = 14'd520 + (min_u14 * 14'd60);
        minion_stats.atk_dmg       = 12'd45  + (min_u12 * 12'd6);
        minion_stats.tower_atk_dmg = 12'd45  + (min_u12 * 12'd6);
        minion_stats.atk_cd_ticks  = MELEE_ATK_CD_TICKS;
        minion_stats.range_px      = MELEE_RANGE_PX;
        minion_stats.exp_passive   = MELEE_EXP_PASSIVE;
        minion_stats.exp_lasthit   = MELEE_EXP_LASTHIT;
      end

      MINION_RANGED: begin
        minion_stats.max_hp        = 14'd360 + (min_u14 * 14'd40);
        minion_stats.atk_dmg       = 12'd65  + (min_u12 * 12'd8);
        minion_stats.tower_atk_dmg = 12'd65  + (min_u12 * 12'd8);
        minion_stats.atk_cd_ticks  = RANGED_ATK_CD_TICKS;
        minion_stats.range_px      = RANGED_RANGE_PX;
        minion_stats.exp_passive   = RANGED_EXP_PASSIVE;
        minion_stats.exp_lasthit   = RANGED_EXP_LASTHIT;
      end

      MINION_CANNON: begin
        minion_stats.max_hp        = 14'd950 + (min_u14 * 14'd100);
        minion_stats.atk_dmg       = 12'd95  + (min_u12 * 12'd12);
        // 1.5x tower damage = atk + (atk >> 1): exact shift-add, no divider
        minion_stats.tower_atk_dmg = (12'd95 + (min_u12 * 12'd12))
                                   + ((12'd95 + (min_u12 * 12'd12)) >> 1);
        minion_stats.atk_cd_ticks  = CANNON_ATK_CD_TICKS;
        minion_stats.range_px      = CANNON_RANGE_PX;
        minion_stats.exp_passive   = CANNON_EXP_PASSIVE;
        minion_stats.exp_lasthit   = CANNON_EXP_LASTHIT;
      end

      default: begin
        minion_stats.max_hp        = 14'd520;
        minion_stats.atk_dmg       = 12'd45;
        minion_stats.tower_atk_dmg = 12'd45;
        minion_stats.atk_cd_ticks  = MELEE_ATK_CD_TICKS;
        minion_stats.range_px      = MELEE_RANGE_PX;
        minion_stats.exp_passive   = MELEE_EXP_PASSIVE;
        minion_stats.exp_lasthit   = MELEE_EXP_LASTHIT;
      end
    endcase
  end

  // --------------------------------------------------------------------------
  // dyy Boss & dyy Vanguard Max HP by Game Minute
  // --------------------------------------------------------------------------
  always_comb begin
    boss_max_hp     = 14'd4200 + (min_u14 * 14'd400);
    vanguard_max_hp = 14'd2600 + (min_u14 * 14'd200);
  end

  // --------------------------------------------------------------------------
  // Tower (高為元) Ramping Hero Damage LUT: 400 -> 560 -> 720 -> 880
  // --------------------------------------------------------------------------
  always_comb begin
    unique case (tower_ramp_stack)
      2'd0: tower_hero_dmg = 12'd400;
      2'd1: tower_hero_dmg = 12'd560;
      2'd2: tower_hero_dmg = 12'd720;
      2'd3: tower_hero_dmg = 12'd880;
      default: tower_hero_dmg = 12'd400;
    endcase
  end

endmodule : entity_stat_lut
