// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : top_slave
// File    : final.srcs/sources_1/new/ui/top_slave.sv
// Author  : 高全懋 / 蘇昱亘 (Group 13)
// Desc    : Basys 3 #2 (SLAVE · 2P 楊舜仁) Top-Level Integration.
//           Reads 2P JSTK2 + PS/2 Mouse + SW0-7 Reload, sends 7B 2P Input to
//           Master, receives 60 Hz 301B Game State via State Buffer, merges
//           local 0-latency 2P cursor, renders 2P VGA, and drives 7-Seg HP
//           plus LED0-5 6-round magazine gauge.
// ============================================================================
`timescale 1ns / 1ps

module top_slave (
  input  logic        clk,          // 100 MHz Basys 3 clock (W5)
  input  logic [15:0] sw,           // SW0-7=Reload, SW14=Reset, SW15=Button fallback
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

  logic rst_sync1, rst_sync2, rst_n;
  always_ff @(posedge clk) begin
    rst_sync1 <= ~sw[14];
    rst_sync2 <= rst_sync1;
  end
  assign rst_n = rst_sync2;

  // 1. Local 2P VGA Timing & 60 Hz TX Cadence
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

  // 2. 2P Local Input Controller (JSTK2 + PS/2 Mouse + SW0-7 Queueing Reload)
  player_input_t p2_in;
  input_controller #(.ENABLE_SW_RELOAD(1'b1)) u_input_2p (
    .clk              (clk),
    .rst_n            (rst_n),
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
    .sw_reload        (sw[7:0]),
    .p_in             (p2_in)
  );

  // 3. Slave Pmod Comm (TX: 7B 2P Input @ 60 Hz, RX: 301B Game State)
  logic            rx_state_valid, master_link_ok;
  game_state_pkt_t rx_state_pkt;

  pmod_comm_slave #(.CLKS_PER_BIT(100)) u_comm_slave (
    .clk              (clk),
    .rst_n            (rst_n),
    .send_input_pulse (frame_tick_60hz),
    .p2_input_in      (p2_in),
    .state_valid      (rx_state_valid),
    .state_pkt_out    (rx_state_pkt),
    .master_link_ok   (master_link_ok),
    .pmod_tx          (pmod_tx),
    .pmod_rx          (pmod_rx)
  );

  // 4. Slave State Buffer (Double-buffer + Local 0-latency 2P Cursor Merge)
  game_state_pkt_t display_state;
  logic [9:0]      merged_cur_x;
  logic [8:0]      merged_cur_y;
  hp_t             p2_hp;
  logic [2:0]      p2_ammo, p2_skill_mask;
  logic            p2_blinded, p2_reloading;

  state_buffer u_state_buf (
    .clk                 (clk),
    .rst_n               (rst_n),
    .rx_state_valid      (rx_state_valid),
    .rx_state_pkt        (rx_state_pkt),
    .vga_frame_start     (frame_tick_60hz),
    .local_cursor_x      (p2_in.cursor_x),
    .local_cursor_y      (p2_in.cursor_y),
    .display_state       (display_state),
    .merged_cursor_x     (merged_cur_x),
    .merged_cursor_y     (merged_cur_y),
    .p2_hp               (p2_hp),
    .p2_ammo             (p2_ammo),
    .p2_blinded          (p2_blinded),
    .p2_reloading        (p2_reloading),
    .p2_skill_ready_mask (p2_skill_mask)
  );

  // 5. 2P VGA Renderer (map_toolkit 3-stage BRAM TileMap + Merged 2P Cursor + HUD)
  vga_renderer #(.VIEWER_TEAM(TEAM_2P)) u_vga_2p (
    .clk          (clk),
    .rst_n        (rst_n),
    .pix_en       (pix_en),
    .hs_in        (hs_raw),
    .vs_in        (vs_raw),
    .active_video (active_video),
    .h_cnt        (h_cnt),
    .v_cnt        (v_cnt),
    .state        (display_state),
    .cursor_x     (merged_cur_x),
    .cursor_y     (merged_cur_y),
    .vga_r        (vga_r),
    .vga_g        (vga_g),
    .vga_b        (vga_b),
    .vga_hsync    (vga_hsync),
    .vga_vsync    (vga_vsync)
  );

  // 6. 2P Board UI (7-Seg 2P HP + LED0-5 Ammo Gauge)
  board_ui #(.IS_SLAVE_2P(1'b1)) u_ui_2p (
    .clk              (clk),
    .rst_n            (rst_n),
    .hero_hp          (p2_hp),
    .ammo_cnt         (p2_ammo),
    .skill_ready_mask (p2_skill_mask),
    .reloading        (p2_reloading),
    .sw_all_up        (p2_in.sw_all_up),
    .blinded          (p2_blinded),
    .boss_alive       (display_state.boss.alive),
    .link_ok          (master_link_ok),
    .sfx_attack       (1'b0),
    .sfx_skill        (1'b0),
    .sfx_kill         (1'b0),
    .mouse_btns       ({p2_in.mouse_m, p2_in.mouse_r, p2_in.mouse_l}),
    .seg7_an          (an),
    .seg7_seg         (seg),
    .led              (led),
    .amp_ain          (amp_ain),
    .amp_gain         (amp_gain),
    .amp_shutd_n      (amp_shutd_n)
  );

endmodule : top_slave
