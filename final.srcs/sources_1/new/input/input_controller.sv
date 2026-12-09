// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : input_controller
// File    : final.srcs/sources_1/new/input/input_controller.sv
// Author  : 高全懋 / 蘇昱亘 (Group 13)
// Desc    : Unified Input Controller for both Master (1P) and Slave (2P).
//           Integrates Pmod JSTK2 SPI Master, PS/2 Mouse Controller, and
//           2P SW0-SW7 Queueing Theory Reload Detector into player_input_t.
// ============================================================================
`timescale 1ns / 1ps

module input_controller #(
  parameter bit ENABLE_SW_RELOAD = 1'b0 // 0 for 1P Master, 1 for 2P Slave
)(
  input  logic                    clk,
  input  logic                    rst_n,
  input  logic                    tick_60hz,
  output logic                    jstk_cs_n,
  output logic                    jstk_sclk,
  output logic                    jstk_mosi,
  input  logic                    jstk_miso,
  input  logic                    use_btn_fallback,
  input  logic                    btn_u,
  input  logic                    btn_d,
  input  logic                    btn_l,
  input  logic                    btn_r,
  input  logic                    btn_c,
  inout  wire                     ps2_clk,
  inout  wire                     ps2_data,
  input  logic [7:0]              sw_reload,
  output game_pkg::player_input_t p_in
);
  import game_pkg::*;

  logic signed [1:0] move_dx, move_dy;
  logic              trigger_aa;
  logic [9:0]        cursor_x;
  logic [8:0]        cursor_y;
  logic              mouse_l, mouse_r, mouse_m;
  logic              reload_req, sw_all_up;

  jstk2_spi_master u_jstk2 (
    .clk              (clk),
    .rst_n            (rst_n),
    .spi_cs_n         (jstk_cs_n),
    .spi_sclk         (jstk_sclk),
    .spi_mosi         (jstk_mosi),
    .spi_miso         (jstk_miso),
    .use_btn_fallback (use_btn_fallback),
    .btn_u            (btn_u),
    .btn_d            (btn_d),
    .btn_l            (btn_l),
    .btn_r            (btn_r),
    .btn_c            (btn_c),
    .move_dx          (move_dx),
    .move_dy          (move_dy),
    .trigger_aa       (trigger_aa),
    .raw_x            (),
    .raw_y            ()
  );

  ps2_mouse_ctrl u_ps2_mouse (
    .clk      (clk),
    .rst_n    (rst_n),
    .ps2_clk  (ps2_clk),
    .ps2_data (ps2_data),
    .cursor_x (cursor_x),
    .cursor_y (cursor_y),
    .mouse_l  (mouse_l),
    .mouse_r  (mouse_r),
    .mouse_m  (mouse_m)
  );

  generate
    if (ENABLE_SW_RELOAD) begin : gen_sw_reload
      sw_reload_det u_sw_reload (
        .clk        (clk),
        .rst_n      (rst_n),
        .tick_60hz  (tick_60hz),
        .sw         (sw_reload),
        .reload_req (reload_req),
        .sw_all_up  (sw_all_up)
      );
    end else begin : gen_no_reload
      assign reload_req = 1'b0;
      assign sw_all_up  = 1'b0;
    end
  endgenerate

  always_comb begin
    p_in.move_dx    = move_dx;
    p_in.move_dy    = move_dy;
    p_in.cursor_x   = cursor_x;
    p_in.cursor_y   = cursor_y;
    p_in.trigger_aa = trigger_aa;
    p_in.mouse_l    = mouse_l;
    p_in.mouse_r    = mouse_r;
    p_in.mouse_m    = mouse_m;
    p_in.reload_req = reload_req;
    p_in.sw_all_up  = sw_all_up;
  end

endmodule : input_controller
