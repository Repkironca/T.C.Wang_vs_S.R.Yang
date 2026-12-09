// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : state_buffer
// File    : final.srcs/sources_1/new/slave/state_buffer.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : Slave-side Frame State Buffer.
//           Double-buffers incoming 60 Hz game_state_pkt_t from Master Pmod RX,
//           commits cleanly at VGA VSync to prevent tearing, merges local 2P
//           cursor for 0-latency aiming, and extracts 2P HP / Ammo / Blind flags.
// ============================================================================
`timescale 1ns / 1ps

module state_buffer (
  input  logic                      clk,
  input  logic                      rst_n,
  input  logic                      rx_state_valid,
  input  game_pkg::game_state_pkt_t rx_state_pkt,
  input  logic                      vga_frame_start,
  input  logic [9:0]                local_cursor_x,
  input  logic [8:0]                local_cursor_y,
  output game_pkg::game_state_pkt_t display_state,
  output logic [9:0]                merged_cursor_x,
  output logic [8:0]                merged_cursor_y,
  output game_pkg::hp_t             p2_hp,
  output logic [2:0]                p2_ammo,
  output logic                      p2_blinded,
  output logic                      p2_reloading,
  output logic [2:0]                p2_skill_ready_mask
);
  import game_pkg::*;

  game_state_pkt_t staging_buf;
  logic            staging_dirty;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      staging_buf   <= '0;
      staging_dirty <= 1'b0;
      display_state <= '0;
      // Default visible starting state before first Master packet arrives
      display_state.phase              <= PHASE_WAIT;
      display_state.heroes[1].alive    <= 1'b1;
      display_state.heroes[1].x        <= HERO_2P_SPAWN_X;
      display_state.heroes[1].y        <= HERO_2P_SPAWN_Y;
      display_state.heroes[1].hp       <= 14'd2700;
      display_state.heroes[1].level    <= 4'd1;
      display_state.heroes[1].ammo     <= YANG_MAG_SIZE;
    end else begin
      if (rx_state_valid) begin
        staging_buf   <= rx_state_pkt;
        staging_dirty <= 1'b1;
      end

      if (vga_frame_start && staging_dirty) begin
        display_state <= staging_buf;
        staging_dirty <= 1'b0;
      end
    end
  end

  // Local 2P cursor passes directly without waiting for Master round-trip
  assign merged_cursor_x     = local_cursor_x;
  assign merged_cursor_y     = local_cursor_y;

  // Extracted 2P status signals for Board UI
  assign p2_hp               = display_state.heroes[1].hp;
  assign p2_ammo             = display_state.heroes[1].ammo;
  assign p2_blinded          = display_state.heroes[1].blinded;
  assign p2_reloading        = display_state.heroes[1].reloading;
  assign p2_skill_ready_mask = display_state.heroes[1].skill_ready_mask;

endmodule : state_buffer
