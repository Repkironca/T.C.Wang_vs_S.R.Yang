// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : stat_lut
// File    : rtl/pkg/stat_lut.sv
// Author  : 高全懋 (Group 13)
// Tool    : Xilinx Vivado 2022.1+ (SystemVerilog-2012)
// Desc    : Pure combinational Lv.1-15 Hero Stat, Skill Cooldown, EXP Curve,
//           and Precomputed Percentage Heal/Shield LUT.
//           Zero latency, zero DSP dividers — synthesizes to small Artix-7 LUTs.
// ============================================================================

`timescale 1ns / 1ps

module stat_lut (
  input  game_pkg::hero_id_e    hero_id, // HERO_WANG (1P) or HERO_YANG (2P)
  input  game_pkg::level_t      level,   // 1..15 (0 is safely clamped to 1)
  output game_pkg::hero_stats_t stats    // Full packed stat bundle for requested hero/level
);
  import game_pkg::*;

  // Clamp invalid level 0 to Lv.1 to guarantee safe combinational outputs
  level_t lvl_safe;
  always_comb begin
    lvl_safe = (level == 4'd0) ? MIN_LEVEL : level;
  end

  // --------------------------------------------------------------------------
  // Shared Lv.1-15 Progression Tables (EXP curve, Kill EXP, Respawn Ticks)
  // --------------------------------------------------------------------------
  // EXP curve tuned to 25s wave cadence (145-195 EXP/wave/lane):
  //   Lv.1->4 cumulative = 720 EXP (~1:50-2:00, aligns with 2:00 dyy Boss spawn)
  //   Lv.1->15 cumulative = 8000 EXP
  exp_t    exp_next_val;
  exp_t    kill_exp_val;
  tick12_t respawn_val;

  always_comb begin
    unique case (lvl_safe)
      4'd1:  begin exp_next_val = 12'd180; kill_exp_val = 12'd235; respawn_val = 12'd300;  end // 5s
      4'd2:  begin exp_next_val = 12'd240; kill_exp_val = 12'd270; respawn_val = 12'd360;  end // 6s
      4'd3:  begin exp_next_val = 12'd300; kill_exp_val = 12'd305; respawn_val = 12'd420;  end // 7s
      4'd4:  begin exp_next_val = 12'd360; kill_exp_val = 12'd340; respawn_val = 12'd480;  end // 8s
      4'd5:  begin exp_next_val = 12'd420; kill_exp_val = 12'd375; respawn_val = 12'd540;  end // 9s
      4'd6:  begin exp_next_val = 12'd480; kill_exp_val = 12'd410; respawn_val = 12'd600;  end // 10s
      4'd7:  begin exp_next_val = 12'd540; kill_exp_val = 12'd445; respawn_val = 12'd660;  end // 11s
      4'd8:  begin exp_next_val = 12'd600; kill_exp_val = 12'd480; respawn_val = 12'd720;  end // 12s
      4'd9:  begin exp_next_val = 12'd660; kill_exp_val = 12'd515; respawn_val = 12'd780;  end // 13s
      4'd10: begin exp_next_val = 12'd720; kill_exp_val = 12'd550; respawn_val = 12'd840;  end // 14s
      4'd11: begin exp_next_val = 12'd780; kill_exp_val = 12'd585; respawn_val = 12'd900;  end // 15s
      4'd12: begin exp_next_val = 12'd840; kill_exp_val = 12'd620; respawn_val = 12'd960;  end // 16s
      4'd13: begin exp_next_val = 12'd900; kill_exp_val = 12'd655; respawn_val = 12'd1020; end // 17s
      4'd14: begin exp_next_val = 12'd980; kill_exp_val = 12'd690; respawn_val = 12'd1080; end // 18s
      4'd15: begin exp_next_val = 12'd0;   kill_exp_val = 12'd725; respawn_val = 12'd1140; end // 19s (MAX)
      default: begin exp_next_val = 12'd180; kill_exp_val = 12'd235; respawn_val = 12'd300; end
    endcase
  end

  // --------------------------------------------------------------------------
  // Hero-Specific Lv.1-15 Stat & Skill Cooldown Lookup Tables
  // --------------------------------------------------------------------------
  // All per-level linear formulas use d = (lvl - 1):
  //   Wang: HP=3400+420*d (3400..9280), Regen=25+3*d, AA=180+22*d,
  //         LMB=260+30*d, RMB_burn=75+12*d
  //   Yang: HP=2700+310*d (2700..7040), Regen=18+2*d, AA=45+6*d,
  //         LMB=310+38*d, RMB=420+45*d
  //
  // CD Reduction Milestones (Lv.4 / 8 / 12 / 15):
  //   Wang LMB (5 tiers): 10.0 / 9.2 / 8.4 / 7.6 / 7.0s -> Lv.1 / 4 / 8 / 12 / 15
  //   Wang RMB (4 tiers): 10.0 / 9.0 / 8.2 / 7.5s       -> Lv.4 / 8 / 12 / 15
  //   Yang LMB (4 tiers):  1.8 / 1.6 / 1.4 / 1.2s       -> Lv.1 / 4 / 8 / 12+
  //   Yang RMB (4 tiers): 14.0 / 12.0 / 10.5 / 9.0s     -> Lv.4 / 8 / 12 / 15
  // --------------------------------------------------------------------------
  always_comb begin
    // Default zero initialization (prevents inferred latches)
    stats = '0;

    // Shared progression & unlock fields
    stats.rmb_unlocked    = (lvl_safe >= RMB_UNLOCK_LEVEL);
    stats.exp_to_next     = exp_next_val;
    stats.kill_exp_reward = kill_exp_val;
    stats.respawn_ticks   = respawn_val;

    if (hero_id == HERO_WANG) begin
      // ======================================================================
      // 1P Hero: 王廷基 (Wang Ting-Chi)
      // ======================================================================
      stats.mmb_cd_ticks = WANG_MMB_CD_TICKS; // 35.0s = 2100 ticks

      unique case (lvl_safe)
        4'd1: begin
          stats.max_hp               = 14'd3400;
          stats.hp_regen_ps          = 8'd25;
          stats.aa_dmg               = 12'd180;
          stats.lmb_dmg              = 12'd260;
          stats.lmb_cd_ticks         = 12'd600; // 10.0s
          stats.rmb_dmg              = 12'd75;
          stats.rmb_cd_ticks         = 12'd600; // Locked
          stats.wang_pct4_hp         = 12'd136; // 4% of 3400
          stats.wang_shield_hp       = 12'd340; // 10% of 3400
          stats.wang_burn_minion_dmg = 12'd97;  // 1.3x of 75
          stats.fountain_heal_ps     = 14'd510; // 15% of 3400
          stats.medpack_heal         = 14'd612; // 18% of 3400
          stats.boss_kill_heal       = 14'd850; // 25% of 3400
        end
        4'd2: begin
          stats.max_hp               = 14'd3820;
          stats.hp_regen_ps          = 8'd28;
          stats.aa_dmg               = 12'd202;
          stats.lmb_dmg              = 12'd290;
          stats.lmb_cd_ticks         = 12'd600;
          stats.rmb_dmg              = 12'd87;
          stats.rmb_cd_ticks         = 12'd600;
          stats.wang_pct4_hp         = 12'd152;
          stats.wang_shield_hp       = 12'd382;
          stats.wang_burn_minion_dmg = 12'd113;
          stats.fountain_heal_ps     = 14'd573;
          stats.medpack_heal         = 14'd687;
          stats.boss_kill_heal       = 14'd955;
        end
        4'd3: begin
          stats.max_hp               = 14'd4240;
          stats.hp_regen_ps          = 8'd31;
          stats.aa_dmg               = 12'd224;
          stats.lmb_dmg              = 12'd320;
          stats.lmb_cd_ticks         = 12'd600;
          stats.rmb_dmg              = 12'd99;
          stats.rmb_cd_ticks         = 12'd600;
          stats.wang_pct4_hp         = 12'd169;
          stats.wang_shield_hp       = 12'd424;
          stats.wang_burn_minion_dmg = 12'd128;
          stats.fountain_heal_ps     = 14'd636;
          stats.medpack_heal         = 14'd763;
          stats.boss_kill_heal       = 14'd1060;
        end
        4'd4: begin
          stats.max_hp               = 14'd4660;
          stats.hp_regen_ps          = 8'd34;
          stats.aa_dmg               = 12'd246;
          stats.lmb_dmg              = 12'd350;
          stats.lmb_cd_ticks         = 12'd552; // 9.2s
          stats.rmb_dmg              = 12'd111;
          stats.rmb_cd_ticks         = 12'd600; // 10.0s (Unlocked)
          stats.wang_pct4_hp         = 12'd186;
          stats.wang_shield_hp       = 12'd466;
          stats.wang_burn_minion_dmg = 12'd144;
          stats.fountain_heal_ps     = 14'd699;
          stats.medpack_heal         = 14'd838;
          stats.boss_kill_heal       = 14'd1165;
        end
        4'd5: begin
          stats.max_hp               = 14'd5080;
          stats.hp_regen_ps          = 8'd37;
          stats.aa_dmg               = 12'd268;
          stats.lmb_dmg              = 12'd380;
          stats.lmb_cd_ticks         = 12'd552;
          stats.rmb_dmg              = 12'd123;
          stats.rmb_cd_ticks         = 12'd600;
          stats.wang_pct4_hp         = 12'd203;
          stats.wang_shield_hp       = 12'd508;
          stats.wang_burn_minion_dmg = 12'd159;
          stats.fountain_heal_ps     = 14'd762;
          stats.medpack_heal         = 14'd914;
          stats.boss_kill_heal       = 14'd1270;
        end
        4'd6: begin
          stats.max_hp               = 14'd5500;
          stats.hp_regen_ps          = 8'd40;
          stats.aa_dmg               = 12'd290;
          stats.lmb_dmg              = 12'd410;
          stats.lmb_cd_ticks         = 12'd552;
          stats.rmb_dmg              = 12'd135;
          stats.rmb_cd_ticks         = 12'd600;
          stats.wang_pct4_hp         = 12'd220;
          stats.wang_shield_hp       = 12'd550;
          stats.wang_burn_minion_dmg = 12'd175;
          stats.fountain_heal_ps     = 14'd825;
          stats.medpack_heal         = 14'd990;
          stats.boss_kill_heal       = 14'd1375;
        end
        4'd7: begin
          stats.max_hp               = 14'd5920;
          stats.hp_regen_ps          = 8'd43;
          stats.aa_dmg               = 12'd312;
          stats.lmb_dmg              = 12'd440;
          stats.lmb_cd_ticks         = 12'd552;
          stats.rmb_dmg              = 12'd147;
          stats.rmb_cd_ticks         = 12'd600;
          stats.wang_pct4_hp         = 12'd236;
          stats.wang_shield_hp       = 12'd592;
          stats.wang_burn_minion_dmg = 12'd191;
          stats.fountain_heal_ps     = 14'd888;
          stats.medpack_heal         = 14'd1065;
          stats.boss_kill_heal       = 14'd1480;
        end
        4'd8: begin
          stats.max_hp               = 14'd6340;
          stats.hp_regen_ps          = 8'd46;
          stats.aa_dmg               = 12'd334;
          stats.lmb_dmg              = 12'd470;
          stats.lmb_cd_ticks         = 12'd504; // 8.4s
          stats.rmb_dmg              = 12'd159;
          stats.rmb_cd_ticks         = 12'd540; // 9.0s
          stats.wang_pct4_hp         = 12'd253;
          stats.wang_shield_hp       = 12'd634;
          stats.wang_burn_minion_dmg = 12'd206;
          stats.fountain_heal_ps     = 14'd951;
          stats.medpack_heal         = 14'd1141;
          stats.boss_kill_heal       = 14'd1585;
        end
        4'd9: begin
          stats.max_hp               = 14'd6760;
          stats.hp_regen_ps          = 8'd49;
          stats.aa_dmg               = 12'd356;
          stats.lmb_dmg              = 12'd500;
          stats.lmb_cd_ticks         = 12'd504;
          stats.rmb_dmg              = 12'd171;
          stats.rmb_cd_ticks         = 12'd540;
          stats.wang_pct4_hp         = 12'd270;
          stats.wang_shield_hp       = 12'd676;
          stats.wang_burn_minion_dmg = 12'd222;
          stats.fountain_heal_ps     = 14'd1014;
          stats.medpack_heal         = 14'd1216;
          stats.boss_kill_heal       = 14'd1690;
        end
        4'd10: begin
          stats.max_hp               = 14'd7180;
          stats.hp_regen_ps          = 8'd52;
          stats.aa_dmg               = 12'd378;
          stats.lmb_dmg              = 12'd530;
          stats.lmb_cd_ticks         = 12'd504;
          stats.rmb_dmg              = 12'd183;
          stats.rmb_cd_ticks         = 12'd540;
          stats.wang_pct4_hp         = 12'd287;
          stats.wang_shield_hp       = 12'd718;
          stats.wang_burn_minion_dmg = 12'd237;
          stats.fountain_heal_ps     = 14'd1077;
          stats.medpack_heal         = 14'd1292;
          stats.boss_kill_heal       = 14'd1795;
        end
        4'd11: begin
          stats.max_hp               = 14'd7600;
          stats.hp_regen_ps          = 8'd55;
          stats.aa_dmg               = 12'd400;
          stats.lmb_dmg              = 12'd560;
          stats.lmb_cd_ticks         = 12'd504;
          stats.rmb_dmg              = 12'd195;
          stats.rmb_cd_ticks         = 12'd540;
          stats.wang_pct4_hp         = 12'd304;
          stats.wang_shield_hp       = 12'd760;
          stats.wang_burn_minion_dmg = 12'd253;
          stats.fountain_heal_ps     = 14'd1140;
          stats.medpack_heal         = 14'd1368;
          stats.boss_kill_heal       = 14'd1900;
        end
        4'd12: begin
          stats.max_hp               = 14'd8020;
          stats.hp_regen_ps          = 8'd58;
          stats.aa_dmg               = 12'd422;
          stats.lmb_dmg              = 12'd590;
          stats.lmb_cd_ticks         = 12'd456; // 7.6s
          stats.rmb_dmg              = 12'd207;
          stats.rmb_cd_ticks         = 12'd492; // 8.2s
          stats.wang_pct4_hp         = 12'd320;
          stats.wang_shield_hp       = 12'd802;
          stats.wang_burn_minion_dmg = 12'd269;
          stats.fountain_heal_ps     = 14'd1203;
          stats.medpack_heal         = 14'd1443;
          stats.boss_kill_heal       = 14'd2005;
        end
        4'd13: begin
          stats.max_hp               = 14'd8440;
          stats.hp_regen_ps          = 8'd61;
          stats.aa_dmg               = 12'd444;
          stats.lmb_dmg              = 12'd620;
          stats.lmb_cd_ticks         = 12'd456;
          stats.rmb_dmg              = 12'd219;
          stats.rmb_cd_ticks         = 12'd492;
          stats.wang_pct4_hp         = 12'd337;
          stats.wang_shield_hp       = 12'd844;
          stats.wang_burn_minion_dmg = 12'd284;
          stats.fountain_heal_ps     = 14'd1266;
          stats.medpack_heal         = 14'd1519;
          stats.boss_kill_heal       = 14'd2110;
        end
        4'd14: begin
          stats.max_hp               = 14'd8860;
          stats.hp_regen_ps          = 8'd64;
          stats.aa_dmg               = 12'd466;
          stats.lmb_dmg              = 12'd650;
          stats.lmb_cd_ticks         = 12'd456;
          stats.rmb_dmg              = 12'd231;
          stats.rmb_cd_ticks         = 12'd492;
          stats.wang_pct4_hp         = 12'd354;
          stats.wang_shield_hp       = 12'd886;
          stats.wang_burn_minion_dmg = 12'd300;
          stats.fountain_heal_ps     = 14'd1329;
          stats.medpack_heal         = 14'd1594;
          stats.boss_kill_heal       = 14'd2215;
        end
        4'd15: begin
          stats.max_hp               = 14'd9280;
          stats.hp_regen_ps          = 8'd67;
          stats.aa_dmg               = 12'd488;
          stats.lmb_dmg              = 12'd680;
          stats.lmb_cd_ticks         = 12'd420; // 7.0s
          stats.rmb_dmg              = 12'd243;
          stats.rmb_cd_ticks         = 12'd450; // 7.5s
          stats.wang_pct4_hp         = 12'd371;
          stats.wang_shield_hp       = 12'd928;
          stats.wang_burn_minion_dmg = 12'd315;
          stats.fountain_heal_ps     = 14'd1392;
          stats.medpack_heal         = 14'd1670;
          stats.boss_kill_heal       = 14'd2320;
        end
        default: begin
          stats.max_hp               = 14'd3400;
          stats.hp_regen_ps          = 8'd25;
          stats.aa_dmg               = 12'd180;
          stats.lmb_dmg              = 12'd260;
          stats.lmb_cd_ticks         = 12'd600;
          stats.rmb_dmg              = 12'd75;
          stats.rmb_cd_ticks         = 12'd600;
          stats.wang_pct4_hp         = 12'd136;
          stats.wang_shield_hp       = 12'd340;
          stats.wang_burn_minion_dmg = 12'd97;
          stats.fountain_heal_ps     = 14'd510;
          stats.medpack_heal         = 14'd612;
          stats.boss_kill_heal       = 14'd850;
        end
      endcase
    end else begin
      // ======================================================================
      // 2P Hero: 楊舜仁 (Yang Shun-Jen)
      // ======================================================================
      stats.mmb_cd_ticks = YANG_MMB_CD_TICKS; // 30.0s = 1800 ticks

      unique case (lvl_safe)
        4'd1: begin
          stats.max_hp           = 14'd2700;
          stats.hp_regen_ps      = 8'd18;
          stats.aa_dmg           = 12'd45;
          stats.lmb_dmg          = 12'd310;
          stats.lmb_cd_ticks     = 12'd108; // 1.8s
          stats.rmb_dmg          = 12'd420;
          stats.rmb_cd_ticks     = 12'd840; // Locked
          stats.fountain_heal_ps = 14'd405; // 15% of 2700
          stats.medpack_heal     = 14'd486; // 18% of 2700
          stats.boss_kill_heal   = 14'd675; // 25% of 2700
        end
        4'd2: begin
          stats.max_hp           = 14'd3010;
          stats.hp_regen_ps      = 8'd20;
          stats.aa_dmg           = 12'd51;
          stats.lmb_dmg          = 12'd348;
          stats.lmb_cd_ticks     = 12'd108;
          stats.rmb_dmg          = 12'd465;
          stats.rmb_cd_ticks     = 12'd840;
          stats.fountain_heal_ps = 14'd451;
          stats.medpack_heal     = 14'd541;
          stats.boss_kill_heal   = 14'd752;
        end
        4'd3: begin
          stats.max_hp           = 14'd3320;
          stats.hp_regen_ps      = 8'd22;
          stats.aa_dmg           = 12'd57;
          stats.lmb_dmg          = 12'd386;
          stats.lmb_cd_ticks     = 12'd108;
          stats.rmb_dmg          = 12'd510;
          stats.rmb_cd_ticks     = 12'd840;
          stats.fountain_heal_ps = 14'd498;
          stats.medpack_heal     = 14'd597;
          stats.boss_kill_heal   = 14'd830;
        end
        4'd4: begin
          stats.max_hp           = 14'd3630;
          stats.hp_regen_ps      = 8'd24;
          stats.aa_dmg           = 12'd63;
          stats.lmb_dmg          = 12'd424;
          stats.lmb_cd_ticks     = 12'd96;  // 1.6s
          stats.rmb_dmg          = 12'd555;
          stats.rmb_cd_ticks     = 12'd840; // 14.0s (Unlocked)
          stats.fountain_heal_ps = 14'd544;
          stats.medpack_heal     = 14'd653;
          stats.boss_kill_heal   = 14'd907;
        end
        4'd5: begin
          stats.max_hp           = 14'd3940;
          stats.hp_regen_ps      = 8'd26;
          stats.aa_dmg           = 12'd69;
          stats.lmb_dmg          = 12'd462;
          stats.lmb_cd_ticks     = 12'd96;
          stats.rmb_dmg          = 12'd600;
          stats.rmb_cd_ticks     = 12'd840;
          stats.fountain_heal_ps = 14'd591;
          stats.medpack_heal     = 14'd709;
          stats.boss_kill_heal   = 14'd985;
        end
        4'd6: begin
          stats.max_hp           = 14'd4250;
          stats.hp_regen_ps      = 8'd28;
          stats.aa_dmg           = 12'd75;
          stats.lmb_dmg          = 12'd500;
          stats.lmb_cd_ticks     = 12'd96;
          stats.rmb_dmg          = 12'd645;
          stats.rmb_cd_ticks     = 12'd840;
          stats.fountain_heal_ps = 14'd637;
          stats.medpack_heal     = 14'd765;
          stats.boss_kill_heal   = 14'd1062;
        end
        4'd7: begin
          stats.max_hp           = 14'd4560;
          stats.hp_regen_ps      = 8'd30;
          stats.aa_dmg           = 12'd81;
          stats.lmb_dmg          = 12'd538;
          stats.lmb_cd_ticks     = 12'd96;
          stats.rmb_dmg          = 12'd690;
          stats.rmb_cd_ticks     = 12'd840;
          stats.fountain_heal_ps = 14'd684;
          stats.medpack_heal     = 14'd820;
          stats.boss_kill_heal   = 14'd1140;
        end
        4'd8: begin
          stats.max_hp           = 14'd4870;
          stats.hp_regen_ps      = 8'd32;
          stats.aa_dmg           = 12'd87;
          stats.lmb_dmg          = 12'd576;
          stats.lmb_cd_ticks     = 12'd84;  // 1.4s
          stats.rmb_dmg          = 12'd735;
          stats.rmb_cd_ticks     = 12'd720; // 12.0s
          stats.fountain_heal_ps = 14'd730;
          stats.medpack_heal     = 14'd876;
          stats.boss_kill_heal   = 14'd1217;
        end
        4'd9: begin
          stats.max_hp           = 14'd5180;
          stats.hp_regen_ps      = 8'd34;
          stats.aa_dmg           = 12'd93;
          stats.lmb_dmg          = 12'd614;
          stats.lmb_cd_ticks     = 12'd84;
          stats.rmb_dmg          = 12'd780;
          stats.rmb_cd_ticks     = 12'd720;
          stats.fountain_heal_ps = 14'd777;
          stats.medpack_heal     = 14'd932;
          stats.boss_kill_heal   = 14'd1295;
        end
        4'd10: begin
          stats.max_hp           = 14'd5490;
          stats.hp_regen_ps      = 8'd36;
          stats.aa_dmg           = 12'd99;
          stats.lmb_dmg          = 12'd652;
          stats.lmb_cd_ticks     = 12'd84;
          stats.rmb_dmg          = 12'd825;
          stats.rmb_cd_ticks     = 12'd720;
          stats.fountain_heal_ps = 14'd823;
          stats.medpack_heal     = 14'd988;
          stats.boss_kill_heal   = 14'd1372;
        end
        4'd11: begin
          stats.max_hp           = 14'd5800;
          stats.hp_regen_ps      = 8'd38;
          stats.aa_dmg           = 12'd105;
          stats.lmb_dmg          = 12'd690;
          stats.lmb_cd_ticks     = 12'd84;
          stats.rmb_dmg          = 12'd870;
          stats.rmb_cd_ticks     = 12'd720;
          stats.fountain_heal_ps = 14'd870;
          stats.medpack_heal     = 14'd1044;
          stats.boss_kill_heal   = 14'd1450;
        end
        4'd12: begin
          stats.max_hp           = 14'd6110;
          stats.hp_regen_ps      = 8'd40;
          stats.aa_dmg           = 12'd111;
          stats.lmb_dmg          = 12'd728;
          stats.lmb_cd_ticks     = 12'd72;  // 1.2s
          stats.rmb_dmg          = 12'd915;
          stats.rmb_cd_ticks     = 12'd630; // 10.5s
          stats.fountain_heal_ps = 14'd916;
          stats.medpack_heal     = 14'd1099;
          stats.boss_kill_heal   = 14'd1527;
        end
        4'd13: begin
          stats.max_hp           = 14'd6420;
          stats.hp_regen_ps      = 8'd42;
          stats.aa_dmg           = 12'd117;
          stats.lmb_dmg          = 12'd766;
          stats.lmb_cd_ticks     = 12'd72;
          stats.rmb_dmg          = 12'd960;
          stats.rmb_cd_ticks     = 12'd630;
          stats.fountain_heal_ps = 14'd963;
          stats.medpack_heal     = 14'd1155;
          stats.boss_kill_heal   = 14'd1605;
        end
        4'd14: begin
          stats.max_hp           = 14'd6730;
          stats.hp_regen_ps      = 8'd44;
          stats.aa_dmg           = 12'd123;
          stats.lmb_dmg          = 12'd804;
          stats.lmb_cd_ticks     = 12'd72;
          stats.rmb_dmg          = 12'd1005;
          stats.rmb_cd_ticks     = 12'd630;
          stats.fountain_heal_ps = 14'd1009;
          stats.medpack_heal     = 14'd1211;
          stats.boss_kill_heal   = 14'd1682;
        end
        4'd15: begin
          stats.max_hp           = 14'd7040;
          stats.hp_regen_ps      = 8'd46;
          stats.aa_dmg           = 12'd129;
          stats.lmb_dmg          = 12'd842;
          stats.lmb_cd_ticks     = 12'd72;  // 1.2s
          stats.rmb_dmg          = 12'd1050;
          stats.rmb_cd_ticks     = 12'd540; // 9.0s
          stats.fountain_heal_ps = 14'd1056;
          stats.medpack_heal     = 14'd1267;
          stats.boss_kill_heal   = 14'd1760;
        end
        default: begin
          stats.max_hp           = 14'd2700;
          stats.hp_regen_ps      = 8'd18;
          stats.aa_dmg           = 12'd45;
          stats.lmb_dmg          = 12'd310;
          stats.lmb_cd_ticks     = 12'd108;
          stats.rmb_dmg          = 12'd420;
          stats.rmb_cd_ticks     = 12'd840;
          stats.fountain_heal_ps = 14'd405;
          stats.medpack_heal     = 14'd486;
          stats.boss_kill_heal   = 14'd675;
        end
      endcase
    end
  end

endmodule : stat_lut
