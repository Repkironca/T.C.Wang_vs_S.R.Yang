// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : top_master
// File    : final.srcs/sources_1/new/ui/top_master.sv
// Author  : 高全懋 / 蘇昱亘 (Group 13)
// Desc    : Basys 3 #1 (MASTER · 1P 王廷基) Top-Level Integration.
//           Connects 1P Input Controller, Master Pmod Comm, Authoritative
//           60 Hz Game Engine, 1P VGA Renderer, and Board UI + Pmod AMP2.
//           Shares identical pinout with top_slave so one XDC serves both boards.
// ============================================================================
`timescale 1ns / 1ps

module top_master (
  input  logic        clk,          // 100 MHz Basys 3 clock (W5)
  input  logic [15:0] sw,           // SW14=Reset, SW15=Button fallback, SW0-7 unused on Master
  input  logic        btnU,
  input  logic        btnD,
  input  logic        btnL,
  input  logic        btnR,
  input  logic        btnC,
  inout  wire         ps2_clk,
  inout  wire         ps2_data,
  output logic        jstk_cs_n,
  output logic        jstk_mosi,
  input  logic        jstk_miso,
  output logic        jstk_sclk,
  output logic        pmod_tx,
  input  logic        pmod_rx,
  output logic        amp_ain,
  output logic        amp_gain,
  output logic        amp_shutd_n,
  output logic [3:0]  vga_r,
  output logic [3:0]  vga_g,
  output logic [3:0]  vga_b,
  output logic        vga_hsync,
  output logic        vga_vsync,
  output logic [3:0]  an,
  output logic [6:0]  seg,
  output logic [15:0] led
);
  import game_pkg::*;

  // Active-low synchronous reset:
  //   - sw_rst_n: SW14 only (keeps PS/2 mouse alive without re-handshake on match restart)
  //   - rst_n:    SW14 OR post-match Middle Mouse Button (MMB) press (single global game reset)
  game_state_pkt_t state_pkt;
  logic            state_pkt_ready;
  logic            sfx_atk, sfx_skl, sfx_kill;
  player_input_t   p1_in, p1_in_eng, p2_in;
  logic sw_rst_sync1, sw_rst_sync2, sw_rst_n;
  logic rst_sync1, rst_sync2, rst_n;
  logic game_over_r, mmb_prev_r, mmb_suppress_r;
  logic mmb_restart_pulse;

  assign mmb_restart_pulse = p1_in.mouse_m && !mmb_prev_r && game_over_r;

  always_ff @(posedge clk) begin
    sw_rst_sync1 <= ~sw[14];
    sw_rst_sync2 <= sw_rst_sync1;
    game_over_r  <= (state_pkt.phase == PHASE_WIN_1P || state_pkt.phase == PHASE_WIN_2P);
    mmb_prev_r   <= p1_in.mouse_m;
    if (!sw_rst_sync2)         mmb_suppress_r <= 1'b0;
    else if (mmb_restart_pulse) mmb_suppress_r <= 1'b1;
    else if (!p1_in.mouse_m)    mmb_suppress_r <= 1'b0;
    rst_sync1    <= ~sw[14] && ~mmb_restart_pulse;
    rst_sync2    <= rst_sync1;
  end
  assign sw_rst_n = sw_rst_sync2;
  assign rst_n    = rst_sync2;

  always_comb begin
    p1_in_eng         = p1_in;
    p1_in_eng.mouse_m = p1_in.mouse_m && !mmb_suppress_r;
  end

  // 1. VGA Timing & 60 Hz Frame Tick
  logic       pix_en, hs_raw, vs_raw, active_video, frame_tick_60hz;
  logic [9:0] h_cnt, v_cnt;

  vga_sync u_vga_sync (
    .clk          (clk),
    .rst_n        (rst_n),
    .pix_en       (pix_en),
    .hsync        (hs_raw),
    .vsync        (vs_raw),
    .active_video (active_video),
    .h_cnt        (h_cnt),
    .v_cnt        (v_cnt),
    .frame_tick   (frame_tick_60hz)
  );

  // 2. 1P Local Input Controller (JSTK2 + PS/2 Mouse, stays synced across MMB restart!)
  input_controller #(.ENABLE_SW_RELOAD(1'b0)) u_input_1p (
    .clk              (clk),
    .rst_n            (sw_rst_n),
    .tick_60hz        (frame_tick_60hz),
    .jstk_cs_n        (jstk_cs_n),
    .jstk_sclk        (jstk_sclk),
    .jstk_mosi        (jstk_mosi),
    .jstk_miso        (jstk_miso),
    .use_btn_fallback (sw[15]),
    .btn_u            (btnU),
    .btn_d            (btnD),
    .btn_l            (btnL),
    .btn_r            (btnR),
    .btn_c            (btnC),
    .ps2_clk          (ps2_clk),
    .ps2_data         (ps2_data),
    .sw_reload        (8'h00),
    .p_in             (p1_in)
  );

  // 3. Master Authoritative 60 Hz Game Engine
  game_engine u_engine (
    .clk              (clk),
    .rst_n            (rst_n),
    .tick_60hz        (frame_tick_60hz),
    .start_match_btn  (1'b0),
    .p1_in            (p1_in_eng),
    .p2_in            (p2_in),
    .state_pkt        (state_pkt),
    .state_pkt_ready  (state_pkt_ready),
    .sfx_attack_pulse (sfx_atk),
    .sfx_skill_pulse  (sfx_skl),
    .sfx_kill_pulse   (sfx_kill)
  );

  // 4. Master Pmod Comm (TX: 301B Game State @ 60 Hz, RX: 7B 2P Input)
  logic p2_link_ok;
  pmod_comm_master #(.CLKS_PER_BIT(100)) u_comm_master (
    .clk              (clk),
    .rst_n            (rst_n),
    .send_state_pulse (state_pkt_ready),
    .state_pkt_in     (state_pkt),
    .tx_busy          (),
    .p2_input         (p2_in),
    .p2_link_ok       (p2_link_ok),
    .pmod_tx          (pmod_tx),
    .pmod_rx          (pmod_rx)
  );

  // 5. 1P VGA Renderer (map_toolkit 3-stage BRAM TileMap + Sprites + HUD)
  vga_renderer #(.VIEWER_TEAM(TEAM_1P)) u_vga_1p (
    .clk          (clk),
    .rst_n        (rst_n),
    .pix_en       (pix_en),
    .hs_in        (hs_raw),
    .vs_in        (vs_raw),
    .active_video (active_video),
    .h_cnt        (h_cnt),
    .v_cnt        (v_cnt),
    .state        (state_pkt),
    .cursor_x     (p1_in.cursor_x),
    .cursor_y     (p1_in.cursor_y),
    .vga_r        (vga_r),
    .vga_g        (vga_g),
    .vga_b        (vga_b),
    .vga_hsync    (vga_hsync),
    .vga_vsync    (vga_vsync)
  );

  // 6. 1P Board UI (7-Seg HP, Status LEDs, Pmod AMP2 Audio)
  board_ui #(.IS_SLAVE_2P(1'b0)) u_ui_1p (
    .clk              (clk),
    .rst_n            (rst_n),
    .hero_hp          (state_pkt.heroes[0].hp),
    .ammo_cnt         (3'd0),
    .skill_ready_mask (state_pkt.heroes[0].skill_ready_mask),
    .reloading        (1'b0),
    .sw_all_up        (1'b0),
    .blinded          (state_pkt.heroes[0].blinded),
    .boss_alive       (state_pkt.boss.alive),
    .link_ok          (p2_link_ok),
    .sfx_attack       (sfx_atk),
    .sfx_skill        (sfx_skl),
    .sfx_kill         (sfx_kill),
    .mouse_btns       ({p1_in.mouse_m, p1_in.mouse_r, p1_in.mouse_l}),
    .seg7_an          (an),
    .seg7_seg         (seg),
    .led              (led),
    .amp_ain          (amp_ain),
    .amp_gain         (amp_gain),
    .amp_shutd_n      (amp_shutd_n)
  );

endmodule : top_master
