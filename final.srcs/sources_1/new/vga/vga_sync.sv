// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : vga_sync
// File    : final.srcs/sources_1/new/vga/vga_sync.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : 640x480 @ 60 Hz VGA Timing Generator (25 MHz pixel enable from
//           100 MHz system clock — pure RTL, zero MMCM IP dependency).
// ============================================================================
`timescale 1ns / 1ps

module vga_sync (
  input  logic       clk,           // 100 MHz Basys 3 clock
  input  logic       rst_n,
  output logic       pix_en,        // 25 MHz pixel enable pulse
  output logic       hsync,         // Active-low HSYNC
  output logic       vsync,         // Active-low VSYNC
  output logic       active_video,  // High during 640x480 visible region
  output logic [9:0] h_cnt,         // 0..799 (visible 0..639)
  output logic [9:0] v_cnt,         // 0..524 (visible 0..479)
  output logic       frame_tick     // 1-cycle pulse @ ~59.52 Hz at VBlank start
);

  // Standard 640x480 @ 60 Hz parameters (800 x 525 total)
  localparam logic [9:0] H_VISIBLE = 10'd640;
  localparam logic [9:0] H_FP      = 10'd16;
  localparam logic [9:0] H_SYNC    = 10'd96;
  localparam logic [9:0] H_TOTAL   = 10'd800;

  localparam logic [9:0] V_VISIBLE = 10'd480;
  localparam logic [9:0] V_FP      = 10'd10;
  localparam logic [9:0] V_SYNC    = 10'd2;
  localparam logic [9:0] V_TOTAL   = 10'd525;

  logic [1:0] div4;
  assign pix_en = (div4 == 2'd3);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      div4       <= 2'd0;
      h_cnt      <= 10'd0;
      v_cnt      <= 10'd0;
      frame_tick <= 1'b0;
    end else begin
      div4       <= div4 + 2'd1;
      frame_tick <= 1'b0;

      if (pix_en) begin
        if (h_cnt == H_TOTAL - 10'd1) begin
          h_cnt <= 10'd0;
          if (v_cnt == V_TOTAL - 10'd1) begin
            v_cnt <= 10'd0;
          end else begin
            v_cnt <= v_cnt + 10'd1;
            if (v_cnt == V_VISIBLE - 10'd1)
              frame_tick <= 1'b1; // Start of VBlank -> 60 Hz game tick
          end
        end else begin
          h_cnt <= h_cnt + 10'd1;
        end
      end
    end
  end

  assign hsync        = ~((h_cnt >= (H_VISIBLE + H_FP)) && (h_cnt < (H_VISIBLE + H_FP + H_SYNC)));
  assign vsync        = ~((v_cnt >= (V_VISIBLE + V_FP)) && (v_cnt < (V_VISIBLE + V_FP + V_SYNC)));
  assign active_video = (h_cnt < H_VISIBLE) && (v_cnt < V_VISIBLE);

endmodule : vga_sync
