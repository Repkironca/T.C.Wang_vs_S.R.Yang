// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : game_pkg
// File    : final.srcs/sources_1/new/pkg/game_pkg.sv
// Author  : 高全懋 (Group 13)
// Tool    : Xilinx Vivado 2022.1+ (SystemVerilog-2012)
// Desc    : Global package defining fixed-point formats, game constants,
//           entity enums, internal engine structs, damage events, direction
//           LUT helpers, and Pmod packet formats shared by Master & Slave.
// ============================================================================
`timescale 1ns / 1ps

package game_pkg;

  // ==========================================================================
  // 1. System Timing, Display & Fixed-Point Coordinate Types
  // ==========================================================================
  localparam int unsigned SYS_CLK_HZ    = 100_000_000;
  localparam int unsigned TICK_HZ       = 60;
  localparam int unsigned CLKS_PER_TICK = SYS_CLK_HZ / TICK_HZ; // 1,666,666

  localparam int unsigned VGA_W         = 640;
  localparam int unsigned VGA_H         = 480;

  // TileMap configuration: 64 x 96 tiles of 16x16 px = 1024 x 1536 px
  localparam int unsigned TILE_SIZE_PX  = 16;
  localparam int unsigned TILE_SHIFT    = 4;
  localparam int unsigned MAP_COLS      = 64;
  localparam int unsigned MAP_ROWS      = 96;
  localparam int unsigned MAP_W_PX      = MAP_COLS * TILE_SIZE_PX; // 1024
  localparam int unsigned MAP_H_PX      = MAP_ROWS * TILE_SIZE_PX; // 1536

  // Q12.4 Fixed-Point format for sub-pixel physics (1 px = 16 units)
  localparam int unsigned FP_SHIFT      = 4;
  localparam int unsigned FP_ONE        = (1 << FP_SHIFT);

  // Common scalar typedefs
  typedef logic        [11:0] px_t;        // Unsigned integer pixel (0..4095)
  typedef logic signed [12:0] spx_t;       // Signed pixel delta (-4096..+4095)
  typedef logic        [15:0] fp_px_t;     // Q12.4 unsigned fixed-point pixel
  typedef logic signed [15:0] sfp_px_t;    // Q11.4 signed fixed-point velocity/delta

  typedef logic        [13:0] hp_t;        // Max HP up to 16,383
  typedef logic        [11:0] shield_t;    // Shield up to 4,095
  typedef logic        [11:0] dmg_t;       // Single-hit damage up to 4,095
  typedef logic        [11:0] exp_t;       // EXP value / level progress (0..4095)
  typedef logic        [3:0]  level_t;     // Hero level: 1..15
  typedef logic        [11:0] tick12_t;    // Frame counter up to 68.25s @ 60 Hz
  typedef logic        [13:0] tick14_t;    // Frame counter up to 273.05s @ 60 Hz
  typedef logic        [11:0] game_sec_t;  // Match elapsed seconds (0..4095s)
  typedef logic        [4:0]  game_min_t;  // Match elapsed minutes (0..31 min)

  // Fixed-point conversion helpers (synthesizable)
  function automatic px_t fp_to_px(input fp_px_t val);
    return val[15:FP_SHIFT];
  endfunction

  function automatic fp_px_t px_to_fp(input px_t val);
    return {val, {FP_SHIFT{1'b0}}};
  endfunction

  // Ultra-low-LUT Chebyshev range check: |x1-x2| <= r && |y1-y2| <= r (~20 LUTs vs ~150 LUTs)
  function automatic logic in_range(input px_t x1, input px_t y1,
                                    input px_t x2, input px_t y2, input px_t r);
    logic [11:0] dx, dy;
    dx = (x1 >= x2) ? (x1 - x2) : (x2 - x1);
    dy = (y1 >= y2) ? (y1 - y2) : (y2 - y1);
    return (dx <= r) && (dy <= r);
  endfunction

  // Low-LUT Euclidean distance (alpha-max-beta-min: max + 3/8*min, <2.8% error, 0 DSPs!)
  function automatic logic [12:0] oct_dist(input px_t x1, input px_t y1,
                                           input px_t x2, input px_t y2);
    logic [11:0] dx, dy, mx, mn;
    dx = (x1 >= x2) ? (x1 - x2) : (x2 - x1);
    dy = (y1 >= y2) ? (y1 - y2) : (y2 - y1);
    mx = (dx >= dy) ? dx : dy;
    mn = (dx >= dy) ? dy : dx;
    return {1'b0, mx} + {3'b0, mn[11:2]} + {4'b0, mn[11:3]};
  endfunction

  // Low-LUT Euclidean circle check (uses oct_dist <= r, 0 DSPs!)
  function automatic logic in_circle(input px_t x1, input px_t y1,
                                     input px_t x2, input px_t y2, input px_t r);
    logic [11:0] dx, dy;
    dx = (x1 >= x2) ? (x1 - x2) : (x2 - x1);
    dy = (y1 >= y2) ? (y1 - y2) : (y2 - y1);
    return (dx <= r) && (dy <= r) && (oct_dist(x1, y1, x2, y2) <= {1'b0, r});
  endfunction

  // Fixed skill-range circle radius (140 px = exact Wang LMB dash & AoV arrow length!)
  localparam px_t AIM_RING_RADIUS_PX = 12'd140;
  localparam px_t AIM_RING_TOL_PX    = 12'd12;

  function automatic logic on_aim_ring(input px_t hx, input px_t hy,
                                       input px_t ax, input px_t ay);
    logic [12:0] d;
    d = oct_dist(hx, hy, ax, ay);
    return (d >= {1'b0, AIM_RING_RADIUS_PX - AIM_RING_TOL_PX}) &&
           (d <= {1'b0, AIM_RING_RADIUS_PX + AIM_RING_TOL_PX});
  endfunction

  // Fast Chebyshev distance max(|dx|, |dy|) — zero shift-add chain!
  function automatic logic [12:0] approx_dist(input px_t x1, input px_t y1,
                                              input px_t x2, input px_t y2);
    logic [11:0] dx, dy;
    dx = (x1 >= x2) ? (x1 - x2) : (x2 - x1);
    dy = (y1 >= y2) ? (y1 - y2) : (y2 - y1);
    return {1'b0, ((dx >= dy) ? dx : dy)};
  endfunction

  // 32-direction unit vector LUT (Q1.5 signed: -32..+32, 11.25 deg/step, 0 = East)
  // Screen coordinates: +X = East, +Y = South
  function automatic logic signed [6:0] dir32_cos_q5(input logic [4:0] ang);
    case (ang)
      5'd0:  return  7'sd32;
      5'd1:  return  7'sd31;
      5'd2:  return  7'sd30;
      5'd3:  return  7'sd27;
      5'd4:  return  7'sd23;
      5'd5:  return  7'sd18;
      5'd6:  return  7'sd12;
      5'd7:  return  7'sd6;
      5'd8:  return  7'sd0;
      5'd9:  return -7'sd6;
      5'd10: return -7'sd12;
      5'd11: return -7'sd18;
      5'd12: return -7'sd23;
      5'd13: return -7'sd27;
      5'd14: return -7'sd30;
      5'd15: return -7'sd31;
      5'd16: return -7'sd32;
      5'd17: return -7'sd31;
      5'd18: return -7'sd30;
      5'd19: return -7'sd27;
      5'd20: return -7'sd23;
      5'd21: return -7'sd18;
      5'd22: return -7'sd12;
      5'd23: return -7'sd6;
      5'd24: return  7'sd0;
      5'd25: return  7'sd6;
      5'd26: return  7'sd12;
      5'd27: return  7'sd18;
      5'd28: return  7'sd23;
      5'd29: return  7'sd27;
      5'd30: return  7'sd30;
      default: return 7'sd31;
    endcase
  endfunction

  function automatic logic signed [6:0] dir32_sin_q5(input logic [4:0] ang);
    case (ang)
      5'd0:  return  7'sd0;
      5'd1:  return  7'sd6;
      5'd2:  return  7'sd12;
      5'd3:  return  7'sd18;
      5'd4:  return  7'sd23;
      5'd5:  return  7'sd27;
      5'd6:  return  7'sd30;
      5'd7:  return  7'sd31;
      5'd8:  return  7'sd32;
      5'd9:  return  7'sd31;
      5'd10: return  7'sd30;
      5'd11: return  7'sd27;
      5'd12: return  7'sd23;
      5'd13: return  7'sd18;
      5'd14: return  7'sd12;
      5'd15: return  7'sd6;
      5'd16: return  7'sd0;
      5'd17: return -7'sd6;
      5'd18: return -7'sd12;
      5'd19: return -7'sd18;
      5'd20: return -7'sd23;
      5'd21: return -7'sd27;
      5'd22: return -7'sd30;
      5'd23: return -7'sd31;
      5'd24: return -7'sd32;
      5'd25: return -7'sd31;
      5'd26: return -7'sd30;
      5'd27: return -7'sd27;
      5'd28: return -7'sd23;
      5'd29: return -7'sd18;
      5'd30: return -7'sd12;
      default: return -7'sd6;
    endcase
  endfunction

  // Quantize signed (dx, dy) vector to exact 32-direction angle (pure shift-add, <=6.2 deg error!)
  function automatic logic [4:0] vec_to_dir32(input spx_t dx, input spx_t dy);
    logic [12:0] ax, ay, mx, mn;
    logic [17:0] mn32, mx3, mx10, mx17, mx26;
    logic [2:0]  sub;
    ax = (dx < 0) ? (-dx) : dx;
    ay = (dy < 0) ? (-dy) : dy;
    if (ax == 13'd0 && ay == 13'd0) return 5'd24; // Default North

    mx   = (ax >= ay) ? ax : ay;
    mn   = (ax >= ay) ? ay : ax;
    mn32 = {mn, 5'd0};
    mx3  = {4'd0, mx, 1'b0} + {5'd0, mx};
    mx10 = {2'd0, mx, 3'd0} + {4'd0, mx, 1'b0};
    mx17 = {1'd0, mx, 4'd0} + {5'd0, mx};
    mx26 = {1'd0, mx, 4'd0} + {2'd0, mx, 3'd0} + {4'd0, mx, 1'b0};

    if (mn32 < mx3)       sub = 3'd0;
    else if (mn32 < mx10) sub = 3'd1;
    else if (mn32 < mx17) sub = 3'd2;
    else if (mn32 < mx26) sub = 3'd3;
    else                  sub = 3'd4;

    if (dx >= 0 && dy >= 0)      return (ax >= ay) ? {2'd0, sub}            : (5'd8  - {2'd0, sub});
    else if (dx < 0 && dy >= 0)  return (ax >= ay) ? (5'd16 - {2'd0, sub})  : (5'd8  + {2'd0, sub});
    else if (dx < 0 && dy < 0)   return (ax >= ay) ? (5'd16 + {2'd0, sub})  : (5'd24 - {2'd0, sub});
    else                         return (ax >= ay) ? ((sub == 3'd0) ? 5'd0 : (5'd0 - {2'd0, sub}))
                                                   : (5'd24 + {2'd0, sub});
  endfunction

  // ==========================================================================
  // 2. Entity Pool Capacities & Static Map Anchor Coordinates
  // ==========================================================================
  localparam int unsigned NUM_HEROES       = 2;
  localparam int unsigned NUM_NEXUS        = 2;
  localparam int unsigned NUM_TOWERS       = 4;
  localparam int unsigned NUM_MEDPACKS     = 2;
  localparam int unsigned NUM_BUSHES       = 7;

  // Sized for Basys 3 (xc7a35t 20,800 LUTs): 16 simultaneous minions & 8 projectiles
  localparam int unsigned MAX_MINIONS      = 16;
  localparam int unsigned MAX_PROJECTILES  = 8;
  localparam int unsigned MAX_AOE          = 4;
  localparam int unsigned MAX_DMG_POPUPS   = 3;

  // Static anchor positions (px) synced directly with map_toolkit/map_params.svh
  // 1P Base = 昆明湖 (Bottom), 2P Base = 成功湖 (Top)
  localparam px_t NEXUS_1P_X      = 12'd512;
  localparam px_t NEXUS_1P_Y      = 12'd1432;
  localparam px_t NEXUS_2P_X      = 12'd512;
  localparam px_t NEXUS_2P_Y      = 12'd104;

  // Hero spawn positions inside their fountains (from map_params.svh)
  localparam px_t HERO_1P_SPAWN_X = 12'd512;
  localparam px_t HERO_1P_SPAWN_Y = 12'd1368;
  localparam px_t HERO_2P_SPAWN_X = 12'd512;
  localparam px_t HERO_2P_SPAWN_Y = 12'd168;

  // 4 Towers (高為元): [0]=1P Left, [1]=1P Right, [2]=2P Left, [3]=2P Right
  localparam px_t TOWER_X [NUM_TOWERS] = '{12'd160, 12'd832, 12'd160, 12'd832};
  localparam px_t TOWER_Y [NUM_TOWERS] = '{12'd984, 12'd984, 12'd552, 12'd552};

  // dyy Boss spawn pocket (outside right curved lane, from map_params.svh)
  localparam px_t BOSS_SPAWN_X    = 12'd944;
  localparam px_t BOSS_SPAWN_Y    = 12'd768;

  // 2 Medpacks (草叢補包): [0]=Left lane bush area, [1]=Mid corridor center bush
  localparam px_t MEDPACK_X [NUM_MEDPACKS] = '{12'd128, 12'd512};
  localparam px_t MEDPACK_Y [NUM_MEDPACKS] = '{12'd768, 12'd768};

  // Map Toolkit Tile IDs & Bitmask Attributes (synced with map_params.svh)
  localparam logic [3:0]  T_VOID            = 4'd0;
  localparam logic [3:0]  T_LANE_L          = 4'd1;
  localparam logic [3:0]  T_LANE_R          = 4'd2;
  localparam logic [3:0]  T_MID             = 4'd3;
  localparam logic [3:0]  T_BASE            = 4'd4;
  localparam logic [3:0]  T_SPRING          = 4'd5;
  localparam logic [3:0]  T_STONE           = 4'd6;
  localparam logic [3:0]  T_BUSH            = 4'd7;

  localparam logic [15:0] TILE_BLOCKED      = 16'b0000_0000_0100_0001; // T_VOID, T_STONE
  localparam logic [15:0] TILE_BULLET_BLOCK = 16'b0000_0000_0100_0001; // T_VOID, T_STONE
  localparam logic [15:0] TILE_BUSH_MASK    = 16'b0000_0000_1000_0000; // T_BUSH
  localparam logic [15:0] TILE_HEAL_MASK    = 16'b0000_0000_0010_0000; // T_SPRING

  // Assign distinct bush_id (1..7) when standing on T_BUSH so same-bush reveal works
  function automatic logic [2:0] calc_bush_id(input logic [3:0] tid, input logic [5:0] col, input logic [6:0] row);
    if (!TILE_BUSH_MASK[tid]) return 3'd0;
    else if (col < 6'd16)     return (row < 7'd48) ? 3'd1 : 3'd2; // Left lane upper / lower
    else if (col < 6'd29)     return 3'd3;                        // Mid west
    else if (col <= 6'd35)    return 3'd4;                        // Mid center
    else if (col < 6'd48)     return 3'd5;                        // Mid east
    else                      return (row < 7'd48) ? 3'd6 : 3'd7; // Right lane upper / lower
  endfunction

  // ==========================================================================
  // 3. Game Rule Constants (Exact Match to Design Spec @ 60 Hz)
  // ==========================================================================

  // --- 01 Nexus & Victory (with Defense Turret stronger than Towers) ---
  localparam hp_t     NEXUS_MAX_HP            = 14'd1500;
  localparam px_t     FOUNTAIN_RADIUS_PX      = 12'd90;
  localparam int      FOUNTAIN_HEAL_PCT       = 15;
  localparam int      NEXUS_DR_2TOWER_PCT     = 90;
  localparam int      NEXUS_DR_1TOWER_PCT     = 40;
  localparam int      NEXUS_DR_0TOWER_PCT     = 0;
  localparam px_t     NO_MINION_RADIUS_PX     = 12'd96;   // 6 tiles backdoor radius
  localparam int      NO_MINION_DR_PCT        = 60;
  localparam px_t     NEXUS_RANGE_PX          = 12'd96;   // 6 tiles circle
  localparam tick12_t NEXUS_ATK_CD_TICKS      = 12'd54;   // 0.9s (faster than Tower)
  localparam dmg_t    NEXUS_MINION_DMG        = 12'd260;  // Higher than Tower (220)
  localparam dmg_t    NEXUS_HERO_BONUS_DMG    = 12'd100;  // +100 over Tower (500/660/820/980)

  // --- 02 Towers: 高為元 (5-tile radius circle = 80 px) ---
  localparam hp_t     TOWER_MAX_HP            = 14'd4500;
  localparam px_t     TOWER_RANGE_PX          = 12'd80;   // 5 tiles * 16 px = 80 px circle
  localparam tick12_t TOWER_ATK_CD_TICKS      = 12'd60;   // 1.0s
  localparam fp_px_t  TOWER_PROJ_SPD_FP       = 16'd160;  // 10.0 px/f
  localparam dmg_t    TOWER_MINION_DMG        = 12'd220;
  localparam tick12_t TOWER_RAMP_RESET_TICKS  = 12'd180;  // 3.0s

  // --- 03 Minions & Leveling ---
  localparam level_t  MIN_LEVEL               = 4'd1;
  localparam level_t  MAX_LEVEL               = 4'd15;
  localparam level_t  RMB_UNLOCK_LEVEL        = 4'd4;
  localparam px_t     EXP_SHARE_RADIUS_PX     = 12'd220;

  localparam tick14_t WAVE_FIRST_SPAWN_TICKS  = 14'd600;   // 10s
  localparam tick14_t WAVE_INTERVAL_TICKS     = 14'd1500;  // 25s
  localparam game_sec_t CANNON_START_SEC      = 12'd180;   // 3:00
  localparam int      WAVE_MELEE_PER_LANE     = 2;
  localparam int      WAVE_RANGED_PER_LANE    = 1;

  localparam fp_px_t  MINION_SPD_FP           = 16'd32;   // 2.0 px/f
  localparam px_t     MINION_AGGRO_RADIUS_PX  = 12'd180;

  localparam tick12_t MELEE_ATK_CD_TICKS      = 12'd72;   // 1.2s
  localparam px_t     MELEE_RANGE_PX          = 12'd32;   // 2.0 tiles (< Tower 5 tiles)
  localparam exp_t    MELEE_EXP_PASSIVE       = 12'd45;
  localparam exp_t    MELEE_EXP_LASTHIT       = 12'd60;

  localparam tick12_t RANGED_ATK_CD_TICKS     = 12'd78;   // 1.3s
  localparam px_t     RANGED_RANGE_PX         = 12'd56;   // 3.5 tiles (< Tower 5 tiles)
  localparam fp_px_t  RANGED_PROJ_SPD_FP      = 16'd128;  // 8.0 px/f
  localparam exp_t    RANGED_EXP_PASSIVE      = 12'd55;
  localparam exp_t    RANGED_EXP_LASTHIT      = 12'd75;

  localparam tick12_t CANNON_ATK_CD_TICKS     = 12'd90;   // 1.5s
  localparam px_t     CANNON_RANGE_PX         = 12'd64;   // 4.0 tiles (strictly < Tower 80 px!)
  localparam fp_px_t  CANNON_PROJ_SPD_FP      = 16'd144;  // 9.0 px/f
  localparam exp_t    CANNON_EXP_PASSIVE      = 12'd90;
  localparam exp_t    CANNON_EXP_LASTHIT      = 12'd120;

  // --- 04 1P Hero: 王廷基 (Wang Ting-Chi) ---
  localparam fp_px_t  WANG_SPD_FP             = 16'd51;   // ~3.2 px/f
  localparam tick12_t WANG_OOC_TICKS          = 12'd300;  // 5.0s
  localparam tick12_t WANG_AA_CD_TICKS        = 12'd45;   // 0.75s
  localparam px_t     WANG_AA_RANGE_PX        = 12'd55;
  localparam tick12_t WANG_AA3_CD_REDUCE      = 12'd60;   // -1.0s LMB CD

  localparam px_t     WANG_LMB_DIST_PX        = 12'd140;  // Exact match to AIM_RING_RADIUS_PX!
  localparam fp_px_t  WANG_LMB_SPD_FP         = 16'd160;  // 10.0 px/f
  localparam tick12_t WANG_LMB_DASH_TICKS     = 12'd14;   // 140 px / 10 px/f
  localparam px_t     WANG_LMB_WIDTH_PX       = 12'd44;
  localparam int      WANG_LMB_DR_PCT         = 30;
  localparam tick12_t WANG_LMB_STUN_TICKS     = 12'd45;   // 0.75s

  localparam tick12_t WANG_RMB_SHIELD_TICKS   = 12'd150;  // 2.5s
  localparam px_t     WANG_RMB_RADIUS_PX      = 12'd85;
  localparam tick12_t WANG_RMB_BURN_TICKS     = 12'd270;  // 4.5s
  localparam tick12_t WANG_RMB_BURN_PERIOD    = 12'd30;   // 0.5s

  localparam tick12_t WANG_MMB_CD_TICKS       = 12'd2100; // 35.0s
  localparam px_t     WANG_MMB_RADIUS_PX      = 12'd120;
  localparam tick12_t WANG_MMB_STUN_TICKS     = 12'd36;   // 0.6s
  localparam tick12_t WANG_MMB_BLIND_TICKS    = 12'd180;  // 3.0s
  localparam px_t     WANG_MMB_VISION_PX      = 12'd90;

  // --- 05 2P Hero: 楊舜仁 (Yang Shun-Jen) ---
  localparam fp_px_t  YANG_SPD_FP             = 16'd48;   // 3.0 px/f
  localparam tick12_t YANG_AA_CD_TICKS        = 12'd36;   // 0.60s
  localparam px_t     YANG_AA_RANGE_PX        = 12'd200;
  localparam fp_px_t  YANG_AA_SPD_FP          = 16'd144;  // 9.0 px/f

  localparam logic [2:0] YANG_MAG_SIZE        = 3'd6;     // 6 rounds on LED0-5
  localparam tick12_t YANG_LMB_CHARGE_TICKS   = 12'd27;   // 0.45s
  localparam px_t     YANG_LMB_RANGE_PX       = 12'd320;
  localparam fp_px_t  YANG_LMB_SPD_FP         = 16'd192;  // 12.0 px/f
  localparam px_t     YANG_LMB_WIDTH_PX       = 12'd14;
  localparam int      YANG_LMB_SLOW_PCT       = 20;
  localparam tick12_t YANG_LMB_SLOW_TICKS     = 12'd72;   // 1.2s
  localparam int      YANG_LMB_FRAGILE_PCT    = 15;
  localparam tick12_t YANG_LMB_FRAGILE_TICKS  = 12'd180;  // 3.0s
  localparam tick12_t YANG_RELOAD_TICKS       = 12'd72;   // 1.2s

  localparam px_t     YANG_RMB_RANGE_PX       = 12'd280;
  localparam fp_px_t  YANG_RMB_SPD_FP         = 16'd224;  // 14.0 px/f
  localparam int      YANG_RMB_SLOW_PCT       = 50;
  localparam tick12_t YANG_RMB_SLOW_TICKS     = 12'd120;  // 2.0s
  localparam px_t     YANG_RMB_BACKHOP_PX     = 12'd140;
  localparam int      YANG_RMB_HASTE_PCT      = 30;
  localparam tick12_t YANG_RMB_HASTE_TICKS    = 12'd120;  // 2.0s

  localparam tick12_t YANG_MMB_CD_TICKS       = 12'd1800; // 30.0s
  localparam px_t     YANG_MMB_BLINK_PX       = 12'd160;

  // --- 06 Jungle Boss: dyy & Vanguard ---
  localparam tick14_t BOSS_SPAWN_TICKS        = 14'd7200; // 2:00
  localparam tick12_t BOSS_OOC_TICKS          = 12'd300;  // 5.0s
  localparam hp_t     BOSS_OOC_REGEN_PS       = 14'd35;
  localparam px_t     BOSS_RANGE_PX           = 12'd60;
  localparam tick12_t BOSS_ATK_CD_TICKS       = 12'd84;   // 1.4s
  localparam dmg_t    BOSS_AA_DMG             = 12'd140;
  localparam dmg_t    BOSS_SLAM_DMG           = 12'd220;
  localparam px_t     BOSS_SLAM_RADIUS_PX     = 12'd100;
  localparam int      BOSS_SLAM_SLOW_PCT      = 30;
  localparam tick12_t BOSS_SLAM_SLOW_TICKS    = 12'd30;   // 0.5s
  localparam exp_t    BOSS_KILL_EXP           = 12'd350;
  localparam int      BOSS_KILL_HEAL_PCT      = 25;

  localparam fp_px_t  VANGUARD_SPD_FP         = 16'd29;   // ~1.8 px/f
  localparam tick12_t VANGUARD_ATK_CD_TICKS   = 12'd96;   // 1.6s
  localparam px_t     VANGUARD_RANGE_PX       = 12'd55;
  localparam px_t     VANGUARD_AGGRO_PX       = 12'd160;
  localparam dmg_t    VANGUARD_STRUCT_DMG     = 12'd180;
  localparam dmg_t    VANGUARD_MINION_DMG     = 12'd110;
  localparam px_t     VANGUARD_CLEAVE_PX      = 12'd50;
  localparam dmg_t    VANGUARD_HERO_DMG       = 12'd45;
  localparam exp_t    VANGUARD_KILL_EXP       = 12'd100;

  // --- 07 Terrain & Medpacks ---
  localparam tick14_t MEDPACK_RESPAWN_TICKS   = 14'd2700; // 45s
  localparam px_t     MEDPACK_PICKUP_PX       = 12'd24;
  localparam int      MEDPACK_HEAL_PCT        = 18;
  localparam int      MEDPACK_HASTE_PCT       = 15;
  localparam tick12_t MEDPACK_HASTE_TICKS     = 12'd120;  // 2.0s

  // ==========================================================================
  // 4. Enumerations
  // ==========================================================================
  typedef enum logic {
    TEAM_1P = 1'b0,
    TEAM_2P = 1'b1
  } team_e;

  typedef enum logic {
    HERO_WANG = 1'b0,
    HERO_YANG = 1'b1
  } hero_id_e;

  typedef enum logic {
    LANE_LEFT  = 1'b0,
    LANE_RIGHT = 1'b1
  } lane_e;

  typedef enum logic [1:0] {
    PHASE_WAIT   = 2'd0,
    PHASE_PLAY   = 2'd1,
    PHASE_WIN_1P = 2'd2,
    PHASE_WIN_2P = 2'd3
  } game_phase_e;

  typedef enum logic [2:0] {
    DIR_N  = 3'd0,
    DIR_NE = 3'd1,
    DIR_E  = 3'd2,
    DIR_SE = 3'd3,
    DIR_S  = 3'd4,
    DIR_SW = 3'd5,
    DIR_W  = 3'd6,
    DIR_NW = 3'd7
  } dir8_e;

  typedef enum logic [3:0] {
    TILE_WALKABLE   = 4'd0,
    TILE_UNOPEN     = 4'd1,
    TILE_ROCK_THICK = 4'd2,
    TILE_ROCK_THIN  = 4'd3,
    TILE_FOUNTAIN_1 = 4'd4,
    TILE_FOUNTAIN_2 = 4'd5,
    TILE_BUSH_1     = 4'd8,
    TILE_BUSH_2     = 4'd9,
    TILE_BUSH_3     = 4'd10,
    TILE_BUSH_4     = 4'd11,
    TILE_BUSH_5     = 4'd12,
    TILE_BUSH_6     = 4'd13,
    TILE_BUSH_7     = 4'd14
  } tile_type_e;

  typedef enum logic [3:0] {
    ANIM_IDLE       = 4'd0,
    ANIM_WALK       = 4'd1,
    ANIM_AA         = 4'd2,
    ANIM_LMB_CHARGE = 4'd3,
    ANIM_LMB_CAST   = 4'd4,
    ANIM_RMB_CAST   = 4'd5,
    ANIM_MMB_CAST   = 4'd6,
    ANIM_RELOAD     = 4'd7,
    ANIM_STUNNED    = 4'd8,
    ANIM_DEAD       = 4'd9
  } hero_anim_e;

  typedef enum logic [1:0] {
    MINION_MELEE  = 2'd0,
    MINION_RANGED = 2'd1,
    MINION_CANNON = 2'd2
  } minion_type_e;

  typedef enum logic [2:0] {
    PROJ_NONE       = 3'd0,
    PROJ_YANG_AA    = 3'd1,
    PROJ_YANG_LMB   = 3'd2,
    PROJ_YANG_RMB   = 3'd3,
    PROJ_MINION_RNG = 3'd4,
    PROJ_MINION_CAN = 3'd5,
    PROJ_TOWER      = 3'd6
  } proj_type_e;

  typedef enum logic [2:0] {
    AOE_NONE            = 3'd0,
    AOE_WANG_RMB_BURN   = 3'd1,
    AOE_WANG_MMB_HALT   = 3'd2,
    AOE_BOSS_SLAM       = 3'd3,
    AOE_VANGUARD_CLEAVE = 3'd4
  } aoe_type_e;

  typedef enum logic [2:0] {
    DMG_SRC_HERO_1P  = 3'd0,
    DMG_SRC_HERO_2P  = 3'd1,
    DMG_SRC_MINION_1 = 3'd2,
    DMG_SRC_MINION_2 = 3'd3,
    DMG_SRC_TOWER    = 3'd4,
    DMG_SRC_BOSS     = 3'd5,
    DMG_SRC_VANGUARD = 3'd6
  } dmg_src_e;

  // Target kinds for Combat Arbiter damage requests
  typedef enum logic [2:0] {
    TGT_NONE     = 3'd0,
    TGT_HERO_1P  = 3'd1,
    TGT_HERO_2P  = 3'd2,
    TGT_MINION   = 3'd3,
    TGT_TOWER    = 3'd4,
    TGT_NEXUS    = 3'd5,
    TGT_BOSS     = 3'd6,
    TGT_VANGUARD = 3'd7
  } target_kind_e;

  // ==========================================================================
  // 5. Stat LUT Output Structs
  // ==========================================================================
  typedef struct packed {
    hp_t        max_hp;
    logic [7:0] hp_regen_ps;
    dmg_t       aa_dmg;
    dmg_t       lmb_dmg;
    tick12_t    lmb_cd_ticks;
    logic       rmb_unlocked;
    dmg_t       rmb_dmg;
    tick12_t    rmb_cd_ticks;
    tick12_t    mmb_cd_ticks;
    dmg_t       wang_pct4_hp;
    shield_t    wang_shield_hp;
    dmg_t       wang_burn_minion_dmg;
    hp_t        fountain_heal_ps;
    hp_t        medpack_heal;
    hp_t        boss_kill_heal;
    exp_t       exp_to_next;
    exp_t       kill_exp_reward;
    tick12_t    respawn_ticks;
  } hero_stats_t;

  typedef struct packed {
    hp_t     max_hp;
    dmg_t    atk_dmg;
    dmg_t    tower_atk_dmg;
    tick12_t atk_cd_ticks;
    px_t     range_px;
    exp_t    exp_passive;
    exp_t    exp_lasthit;
  } minion_stats_t;

  // ==========================================================================
  // 6. Internal Master Game Engine Entity & Event Structs
  // ==========================================================================
  typedef struct packed {
    logic signed [1:0] move_dx;
    logic signed [1:0] move_dy;
    logic        [9:0] cursor_x;
    logic        [8:0] cursor_y;
    logic              trigger_aa;
    logic              mouse_l;
    logic              mouse_r;
    logic              mouse_m;
    logic              reload_req;
    logic              sw_all_up;
  } player_input_t;

  // Standardized Combat Event passed from Skill/Pool/Unit controllers to Combat Arbiter
  typedef struct packed {
    logic         valid;
    target_kind_e tgt_kind;
    logic [4:0]   tgt_idx;         // Minion (0..23), Tower (0..3), Nexus (0..1)
    dmg_src_e     src;
    dmg_t         raw_dmg;
    logic         is_cannon_vs_tower;
    logic         apply_stun;
    tick12_t      stun_ticks;
    logic         apply_slow;
    logic [6:0]   slow_pct;
    tick12_t      slow_ticks;
    logic         apply_blind;
    tick12_t      blind_ticks;
    logic         apply_fragile;
    tick12_t      fragile_ticks;
    logic         interrupt_channel;
  } combat_evt_t;

  // Projectile spawn request
  typedef struct packed {
    logic        valid;
    proj_type_e  ptype;
    team_e       owner_team;
    dmg_src_e    dmg_src;
    px_t         start_x;
    px_t         start_y;
    logic [4:0]  dir32;
    fp_px_t      speed_fp;
    px_t         range_px;
    px_t         half_width_px;
    dmg_t        dmg;
    logic        piercing;
  } proj_spawn_req_t;

  // AoE spawn request
  typedef struct packed {
    logic        valid;
    aoe_type_e   atype;
    team_e       owner_team;
    px_t         x;
    px_t         y;
    logic [7:0]  radius_px;
    tick12_t     ttl_ticks;
  } aoe_spawn_req_t;

  typedef struct packed {
    hero_id_e    hero_id;
    logic        alive;
    fp_px_t      x_fp;
    fp_px_t      y_fp;
    dir8_e       facing_dir;
    px_t         aim_world_x;
    px_t         aim_world_y;
    hp_t         hp;
    shield_t     shield;
    level_t      level;
    exp_t        exp;
    hero_anim_e  anim_state;
    tick12_t     respawn_timer;
    tick12_t     aa_cd;
    tick12_t     lmb_cd;
    tick12_t     rmb_cd;
    tick12_t     mmb_cd;
    tick12_t     ooc_timer;
    logic [1:0]  aa_hit_cnt;
    logic [2:0]  ammo;
    tick12_t     channel_timer;
    tick12_t     reload_timer;
    tick12_t     stun_timer;
    tick12_t     slow_timer;
    logic [6:0]  slow_pct;
    tick12_t     blind_timer;
    tick12_t     fragile_timer;
    tick12_t     shield_timer;
    tick12_t     burn_timer;
    tick12_t     haste_timer;
    logic [5:0]  haste_pct;
    logic        haste_is_rmb;
    logic        dash_dr_active;
    logic [2:0]  bush_id;
    tick12_t     reveal_timer;
  } hero_state_t;

  typedef struct packed {
    logic         active;
    team_e        team;
    lane_e        lane;
    minion_type_e mtype;
    fp_px_t       x_fp;
    fp_px_t       y_fp;
    dir8_e        facing_dir;
    hp_t          hp;
    hp_t          max_hp;
    dmg_t         atk_dmg;
    tick12_t      atk_cd;
    logic [2:0]   waypoint_idx;
  } minion_state_t;

  typedef struct packed {
    logic        alive;
    team_e       team;
    lane_e       lane;
    hp_t         hp;
    tick12_t     atk_cd;
    logic [1:0]  ramp_stack;
    tick12_t     ramp_reset_timer;
    logic        aggro_hero;
    logic        no_minion_dr;
  } tower_state_t;

  typedef struct packed {
    logic        alive;
    team_e       team;
    hp_t         hp;
    logic [1:0]  alive_towers;
    logic        no_minion_dr;
    tick12_t     atk_cd;
    logic [1:0]  ramp_stack;
    tick12_t     ramp_reset_timer;
    logic        aggro_hero;
  } nexus_state_t;

  typedef struct packed {
    logic        alive;
    fp_px_t      x_fp;
    fp_px_t      y_fp;
    hp_t         hp;
    hp_t         max_hp;
    tick14_t     respawn_timer;
    tick12_t     atk_cd;
    tick12_t     ooc_timer;
    logic [1:0]  hit_cnt;
    logic        target_valid;
    team_e       target_hero;
  } boss_state_t;

  typedef struct packed {
    logic        active;
    team_e       team;
    fp_px_t      x_fp;
    fp_px_t      y_fp;
    dir8_e       facing_dir;
    hp_t         hp;
    hp_t         max_hp;
    tick12_t     atk_cd;
    logic [2:0]  waypoint_idx;
  } vanguard_state_t;

  typedef struct packed {
    logic        active;
    proj_type_e  ptype;
    team_e       owner_team;
    dmg_src_e    dmg_src;
    fp_px_t      x_fp;
    fp_px_t      y_fp;
    sfp_px_t     vx_fp;
    sfp_px_t     vy_fp;
    px_t         dist_left_px;
    px_t         half_width_px;
    dmg_t        dmg;
    logic        piercing;
    logic        hit_hero_mask;
    logic [4:0]  dir_angle;
  } proj_state_t;

  typedef struct packed {
    logic        active;
    aoe_type_e   atype;
    team_e       owner_team;
    px_t         x;
    px_t         y;
    logic [7:0]  radius_px;
    tick12_t     ttl_ticks;
  } aoe_state_t;

  typedef struct packed {
    logic        active;
    tick14_t     respawn_timer;
  } medpack_state_t;

  // ==========================================================================
  // 7. Pmod Communication Packet Formats (Dual-Board Link @ 60 Hz)
  // ==========================================================================
  localparam logic [7:0] PKT_SYNC_INPUT = 8'hA5;
  localparam logic [7:0] PKT_SYNC_STATE = 8'h5A;

  // Slave -> Master: 2P Input Packet (56 bits = 7 bytes exact)
  typedef struct packed {
    logic        [7:0] sync;
    logic        [3:0] seq;
    logic signed [1:0] move_dx;
    logic signed [1:0] move_dy;
    logic        [9:0] cursor_x;
    logic        [8:0] cursor_y;
    logic              trigger_aa;
    logic              mouse_l;
    logic              mouse_r;
    logic              mouse_m;
    logic              reload_req;
    logic              sw_all_up;
    logic        [6:0] rsvd;
    logic        [7:0] checksum;
  } input_pkt_t;

  // Hero snapshot (112 bits = 14 bytes exact)
  typedef struct packed {
    logic        alive;
    px_t         x;
    px_t         y;
    dir8_e       facing_dir;
    px_t         aim_x;
    px_t         aim_y;
    hp_t         hp;
    shield_t     shield;
    level_t      level;
    hero_anim_e  anim_state;
    logic [4:0]  respawn_sec;
    logic [2:0]  bush_id;
    logic        revealed;
    logic        blinded;
    logic        stunned;
    logic        slowed;
    logic        fragile;
    logic        reloading;
    logic        hasted;
    logic [2:0]  ammo;
    logic [2:0]  skill_ready_mask;
    logic [3:0]  exp_ratio_q4;
    logic        rsvd;
  } hero_net_t;

  // Minion snapshot (48 bits = 6 bytes exact)
  typedef struct packed {
    logic         active;
    team_e        team;
    minion_type_e mtype;
    dir8_e        facing_dir;
    logic         knocked_up;
    px_t          x;
    px_t          y;
    logic [11:0]  hp;
    logic [3:0]   hp_ratio_q4;
  } minion_net_t;

  // Tower snapshot (16 bits = 2 bytes exact)
  typedef struct packed {
    logic        alive;
    logic        no_minion_dr;
    logic [1:0]  ramp_stack;
    logic [11:0] hp_div2;
  } tower_net_t;

  // Boss snapshot (56 bits = 7 bytes exact)
  typedef struct packed {
    logic        alive;
    logic        slam_telegraph;
    logic [1:0]  hit_cnt;
    px_t         x;
    px_t         y;
    hp_t         hp;
    logic [6:0]  respawn_sec;
    logic [3:0]  hp_ratio_q4;
    logic [2:0]  rsvd;
  } boss_net_t;

  // Vanguard snapshot (48 bits = 6 bytes exact)
  typedef struct packed {
    logic        active;
    team_e       team;
    dir8_e       facing_dir;
    logic        rsvd;
    px_t         x;
    px_t         y;
    hp_t         hp;
    logic [3:0]  hp_ratio_q4;
  } vanguard_net_t;

  // Projectile snapshot (40 bits = 5 bytes exact)
  typedef struct packed {
    logic        active;
    team_e       owner_team;
    proj_type_e  ptype;
    logic [4:0]  dir_angle;
    logic [5:0]  rsvd;
    px_t         x;
    px_t         y;
  } proj_net_t;

  // AoE snapshot (40 bits = 5 bytes exact)
  typedef struct packed {
    logic        active;
    aoe_type_e   atype;
    team_e       owner_team;
    logic [2:0]  rsvd;
    px_t         x;
    px_t         y;
    logic [7:0]  radius_px;
  } aoe_net_t;

  // Floating red damage number snapshot (40 bits = 5 bytes exact)
  typedef struct packed {
    logic        active;
    logic [2:0]  age;
    px_t         x;
    px_t         y;
    dmg_t        dmg;
  } dmg_popup_net_t;

  // Per-player top-center attacked target info HUD (40 bits = 5 bytes exact)
  typedef struct packed {
    target_kind_e kind;
    logic [1:0]   sub_idx;
    logic         team;
    logic [1:0]   rsvd;
    hp_t          hp;
    hp_t          max_hp;
    logic [3:0]   hp_q4;
  } target_hud_t;

  // Full 60 Hz Master -> Slave Game State Packet (2064 bits = 258 bytes exact)
  typedef struct packed {
    logic [7:0]                         sync;
    logic [7:0]                         frame_seq;
    game_phase_e                        phase;
    logic [1:0]                         medpack_active;
    game_sec_t                          game_sec;
    logic [NUM_NEXUS-1:0][11:0]         nexus_hp;
    tower_net_t     [NUM_TOWERS-1:0]    towers;
    hero_net_t      [NUM_HEROES-1:0]    heroes;
    boss_net_t                          boss;
    vanguard_net_t                      vanguard;
    minion_net_t    [MAX_MINIONS-1:0]   minions;
    proj_net_t      [MAX_PROJECTILES-1:0] projs;
    aoe_net_t       [MAX_AOE-1:0]       aoes;
    target_hud_t    [NUM_HEROES-1:0]    target_hud;
    dmg_popup_net_t [MAX_DMG_POPUPS-1:0] dmg_popups;
    logic [7:0]                         checksum;
  } game_state_pkt_t;

  localparam int unsigned INPUT_PKT_BITS  = $bits(input_pkt_t);
  localparam int unsigned INPUT_PKT_BYTES = (INPUT_PKT_BITS + 7) / 8;
  localparam int unsigned STATE_PKT_BITS  = $bits(game_state_pkt_t);
  localparam int unsigned STATE_PKT_BYTES = (STATE_PKT_BITS + 7) / 8;

  // Helper: compute 4-bit HP bar ratio (0..15) without hardware divider
  function automatic logic [3:0] calc_ratio_q4(input hp_t cur_hp, input hp_t max_hp);
    if (cur_hp == 0 || max_hp == 0)     return 4'd0;
    else if (cur_hp >= max_hp)          return 4'd15;
    else if ({cur_hp, 1'b0} >= max_hp) begin
      if (cur_hp >= (max_hp - (max_hp >> 3)))      return 4'd14;
      else if (cur_hp >= (max_hp - (max_hp >> 2))) return 4'd12;
      else if (cur_hp >= ((max_hp >> 1) + (max_hp >> 3))) return 4'd10;
      else                                         return 4'd8;
    end else begin
      if (cur_hp >= ((max_hp >> 2) + (max_hp >> 3))) return 4'd6;
      else if (cur_hp >= (max_hp >> 2))              return 4'd4;
      else if (cur_hp >= (max_hp >> 3))              return 4'd2;
      else                                           return 4'd1;
    end
  endfunction

endpackage : game_pkg
