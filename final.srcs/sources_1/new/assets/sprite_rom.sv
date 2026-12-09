// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : sprite_rom
// File    : final.srcs/sources_1/new/assets/sprite_rom.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : Palette-indexed 16x16 Sprite & RGB444 Color Palette ROM.
//           Color index 0 = transparent. Supports team accent recoloring.
// ============================================================================
`timescale 1ns / 1ps

module sprite_rom (
  input  logic [3:0]      sprite_id,
  input  logic [3:0]      px_x,
  input  logic [3:0]      px_y,
  input  game_pkg::team_e team,
  output logic            opaque,
  output logic [11:0]     rgb444
);
  import game_pkg::*;

  // Sprite ID constants
  localparam logic [3:0] SPR_WANG     = 4'd0;
  localparam logic [3:0] SPR_YANG     = 4'd1;
  localparam logic [3:0] SPR_MELEE    = 4'd2;
  localparam logic [3:0] SPR_RANGED   = 4'd3;
  localparam logic [3:0] SPR_CANNON   = 4'd4;
  localparam logic [3:0] SPR_TOWER    = 4'd5;
  localparam logic [3:0] SPR_NEXUS    = 4'd6;
  localparam logic [3:0] SPR_BOSS     = 4'd7;
  localparam logic [3:0] SPR_VANGUARD = 4'd8;
  localparam logic [3:0] SPR_MEDPACK  = 4'd9;
  localparam logic [3:0] SPR_PROJ     = 4'd10;

  logic [3:0] color_idx;

  // Compact procedural 16x16 pixel-art masks (zero BRAM pressure, crisp VGA sprites)
  logic signed [4:0] dx, dy;
  logic [7:0] r2;

  always_comb begin
    dx = $signed({1'b0, px_x}) - 5'sd8;
    dy = $signed({1'b0, px_y}) - 5'sd8;
    r2 = (dx * dx) + (dy * dy);
    color_idx = 4'd0; // transparent

    unique case (sprite_id)
      // 0: 1P 王廷基 (Armored tank hero with visor & bus shield crest)
      SPR_WANG: begin
        if (px_y >= 4'd1 && px_y <= 4'd5 && px_x >= 4'd5 && px_x <= 4'd10)
          color_idx = (px_y == 4'd3 && (px_x == 4'd6 || px_x == 4'd9)) ? 4'd7 : 4'd3; // Head + eyes
        else if (px_y >= 4'd6 && px_y <= 4'd12 && px_x >= 4'd3 && px_x <= 4'd12)
          color_idx = (px_x >= 4'd6 && px_x <= 4'd9 && px_y >= 4'd7 && px_y <= 4'd10) ? 4'd6 : 4'd1; // Armor + gold crest
        else if (px_y >= 4'd13 && px_y <= 4'd15 && ((px_x >= 4'd4 && px_x <= 4'd6) || (px_x >= 4'd9 && px_x <= 4'd11)))
          color_idx = 4'd2; // Boots
      end

      // 1: 2P 楊舜仁 (Ranged sniper/chair hero with cape & long rifle)
      SPR_YANG: begin
        if (px_y >= 4'd1 && px_y <= 4'd5 && px_x >= 4'd5 && px_x <= 4'd10)
          color_idx = (px_y == 4'd3 && (px_x == 4'd6 || px_x == 4'd9)) ? 4'd7 : 4'd3;
        else if (px_y >= 4'd6 && px_y <= 4'd11 && px_x >= 4'd4 && px_x <= 4'd11)
          color_idx = 4'd1; // Robe/coat (recolored red for 2P)
        else if (px_y >= 4'd7 && px_y <= 4'd8 && px_x >= 4'd11 && px_x <= 4'd15)
          color_idx = 4'd6; // Golden rifle barrel
        else if (px_y >= 4'd12 && px_y <= 4'd15 && ((px_x >= 4'd5 && px_x <= 4'd6) || (px_x >= 4'd9 && px_x <= 4'd10)))
          color_idx = 4'd2;
      end

      // 2: Melee Minion (compact round knight)
      SPR_MELEE: begin
        if (r2 <= 8'd25) color_idx = (r2 <= 8'd9) ? 4'd2 : 4'd1;
      end

      // 3: Ranged Minion (diamond mage)
      SPR_RANGED: begin
        if (((dx < 0 ? -dx : dx) + (dy < 0 ? -dy : dy)) <= 5'd6)
          color_idx = (r2 <= 8'd4) ? 4'd7 : 4'd1;
      end

      // 4: Cannon Minion (armored wheeled siege unit)
      SPR_CANNON: begin
        if (px_y >= 4'd3 && px_y <= 4'd12 && px_x >= 4'd2 && px_x <= 4'd13)
          color_idx = (px_y >= 4'd6 && px_y <= 4'd9) ? 4'd6 : 4'd1;
        else if ((px_y == 4'd13 || px_y == 4'd14) && (px_x <= 4'd5 || px_x >= 4'd10))
          color_idx = 4'd8; // Wheels
      end

      // 5: Tower 高為元 (tall fortified turret with glowing core)
      SPR_TOWER: begin
        if (px_y >= 4'd1 && px_y <= 4'd4 && px_x >= 4'd3 && px_x <= 4'd12)
          color_idx = (px_x[0] == 1'b0) ? 4'd6 : 4'd1; // Battlements
        else if (px_y >= 4'd5 && px_y <= 4'd13 && px_x >= 4'd4 && px_x <= 4'd11)
          color_idx = (px_x >= 4'd6 && px_x <= 4'd9 && px_y >= 4'd7 && px_y <= 4'd10) ? 4'd7 : 4'd2;
        else if (px_y >= 4'd14 && px_x >= 4'd2 && px_x <= 4'd13)
          color_idx = 4'd8; // Base plinth
      end

      // 6: Nexus 昆明湖 / 成功湖 (crystal lake monument)
      SPR_NEXUS: begin
        if (r2 <= 8'd56) begin
          if (r2 <= 8'd12)      color_idx = 4'd7; // Glowing crystal heart
          else if (r2 <= 8'd32) color_idx = 4'd1; // Team lake ring
          else                  color_idx = 4'd6; // Gold rim
        end
      end

      // 7: dyy Boss (large purple horned monster)
      SPR_BOSS: begin
        if (px_y <= 4'd3 && ((px_x >= 4'd2 && px_x <= 4'd4) || (px_x >= 4'd11 && px_x <= 4'd13)))
          color_idx = 4'd6; // Horns
        else if (r2 <= 8'd49) begin
          if (px_y == 4'd6 && (px_x == 4'd5 || px_x == 4'd10))
            color_idx = 4'd10; // Glowing red eyes
          else
            color_idx = 4'd9;  // Deep purple body
        end
      end

      // 8: dyy Vanguard (armored purple/team charger)
      SPR_VANGUARD: begin
        if (r2 <= 8'd42)
          color_idx = (px_y <= 4'd6) ? 4'd9 : 4'd1;
      end

      // 9: Medpack (white box with bright green cross)
      SPR_MEDPACK: begin
        if (px_x >= 4'd3 && px_x <= 4'd12 && px_y >= 4'd3 && px_y <= 4'd12) begin
          if ((px_x >= 4'd7 && px_x <= 4'd8 && px_y >= 4'd5 && px_y <= 4'd10) ||
              (px_y >= 4'd7 && px_y <= 4'd8 && px_x >= 4'd5 && px_x <= 4'd10))
            color_idx = 4'd11; // Green cross
          else
            color_idx = 4'd7;  // White box
        end
      end

      // 10: Projectile (bright energy core)
      SPR_PROJ: begin
        if (r2 <= 8'd9)       color_idx = 4'd7;
        else if (r2 <= 8'd20) color_idx = 4'd6;
      end

      default: color_idx = 4'd0;
    endcase
  end

  // RGB444 Palette LUT with Team-1P (Blue) / Team-2P (Red) swap
  always_comb begin
    opaque = (color_idx != 4'd0);
    unique case (color_idx)
      4'd1:  rgb444 = (team == TEAM_1P) ? 12'h27F : 12'hE33; // Primary team color
      4'd2:  rgb444 = (team == TEAM_1P) ? 12'h149 : 12'h911; // Dark team shade
      4'd3:  rgb444 = 12'hFD9; // Skin tone
      4'd4:  rgb444 = 12'h3B4; // Light green
      4'd5:  rgb444 = 12'h162; // Dark green
      4'd6:  rgb444 = 12'hFD2; // Gold / Amber
      4'd7:  rgb444 = 12'hFFF; // White / Core glow
      4'd8:  rgb444 = 12'h556; // Stone / Metal gray
      4'd9:  rgb444 = 12'h93E; // dyy Boss purple
      4'd10: rgb444 = 12'hF22; // Crimson eye
      4'd11: rgb444 = 12'h2E5; // Medpack emerald green
      default: rgb444 = 12'h000;
    endcase
  end

endmodule : sprite_rom
