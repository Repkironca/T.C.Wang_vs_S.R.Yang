// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : combat_arbiter
// File    : final.srcs/sources_1/new/engine/combat_arbiter.sv
// Author  : 高全懋 (Group 13)
// Desc    : Pure combinational Damage Reduction, Shield Absorption, Fragile
//           amplification, and Structure DR Calculator.
// ============================================================================
`timescale 1ns / 1ps

module combat_arbiter (
  input  game_pkg::dmg_t    raw_dmg,
  input  logic              target_fragile,
  input  logic              target_dash_dr,
  input  game_pkg::shield_t cur_shield,
  input  game_pkg::hp_t     cur_hp,
  output game_pkg::shield_t new_shield,
  output game_pkg::hp_t     new_hp,
  output game_pkg::dmg_t    eff_dmg_out,
  output logic              killed_hero,

  input  game_pkg::dmg_t    struct_raw_dmg,
  input  logic              is_nexus,
  input  logic [1:0]        nexus_alive_towers,
  input  logic              no_minion_dr,
  input  game_pkg::hp_t     struct_cur_hp,
  output game_pkg::hp_t     struct_new_hp,
  output game_pkg::dmg_t    struct_eff_dmg_out,
  output logic              killed_struct
);
  import game_pkg::*;

  logic [12:0] dmg_s1, dmg_s2;
  logic [20:0] dmg_p1, dmg_p2;
  dmg_t        eff_dmg;
  dmg_t        rem_dmg;

  always_comb begin
    dmg_p1  = {9'd0, raw_dmg} * 21'd147;
    dmg_s1  = target_fragile ? dmg_p1[19:7] : {1'b0, raw_dmg};
    dmg_p2  = {8'd0, dmg_s1} * 21'd90;
    dmg_s2  = target_dash_dr ? dmg_p2[19:7] : dmg_s1;
    eff_dmg     = dmg_s2[12] ? 12'd4095 : dmg_s2[11:0];
    eff_dmg_out = eff_dmg;
    rem_dmg     = 12'd0;

    if (cur_shield >= eff_dmg) begin
      new_shield  = cur_shield - eff_dmg;
      new_hp      = cur_hp;
      killed_hero = 1'b0;
    end else begin
      rem_dmg    = eff_dmg - cur_shield;
      new_shield = 12'd0;
      if (cur_hp > {2'd0, rem_dmg}) begin
        new_hp      = cur_hp - {2'd0, rem_dmg};
        killed_hero = 1'b0;
      end else begin
        new_hp      = 14'd0;
        killed_hero = 1'b1;
      end
    end
  end

  logic [11:0] sdmg_s1, sdmg_s2;
  logic [18:0] sdmg_p1, sdmg_p2;
  logic [6:0]  nex_mul;
  dmg_t        seff_dmg;

  always_comb begin
    nex_mul = (nexus_alive_towers >= 2'd2) ? 7'd13 : 7'd77;
    sdmg_p1 = {7'd0, struct_raw_dmg} * {12'd0, nex_mul};
    sdmg_s1 = (is_nexus && nexus_alive_towers != 2'd0) ? sdmg_p1[18:7] : struct_raw_dmg;
    sdmg_p2 = {7'd0, sdmg_s1} * 19'd51;
    sdmg_s2 = no_minion_dr ? sdmg_p2[18:7] : sdmg_s1;

    if (struct_raw_dmg > 12'd0 && sdmg_s2 == 12'd0) seff_dmg = 12'd1;
    else                                            seff_dmg = sdmg_s2;
    struct_eff_dmg_out = seff_dmg;

    if (struct_cur_hp > {2'd0, seff_dmg}) begin
      struct_new_hp = struct_cur_hp - {2'd0, seff_dmg};
      killed_struct = 1'b0;
    end else begin
      struct_new_hp = 14'd0;
      killed_struct = 1'b1;
    end
  end

endmodule : combat_arbiter
