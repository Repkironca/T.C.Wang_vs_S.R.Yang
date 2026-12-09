// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : sw_reload_det
// File    : final.srcs/sources_1/new/input/sw_reload_det.sv
// Author  : 高全懋 (Group 13)
// Desc    : 2P SW0-SW7 "排隊理論" Reload Gesture Detector.
//           User must flip all 8 switches SW0-SW7 UP (8'hFF) and then flip
//           all 8 switches DOWN (8'h00) to emit a single reload_req pulse.
// ============================================================================
`timescale 1ns / 1ps

module sw_reload_det #(
  parameter int unsigned DEBOUNCE_CLKS = 200_000 // 2 ms @ 100 MHz
)(
  input  logic       clk,
  input  logic       rst_n,
  input  logic       tick_60hz,  // Hold reload_req pulse across at least 1 game tick
  input  logic [7:0] sw,         // Basys 3 SW0-SW7
  output logic       reload_req, // High for 1 game tick when full UP->DOWN completes
  output logic       sw_all_up   // Status flag: currently armed (all switches UP)
);

  // 2-FF CDC + simple debounce on 8 switches
  logic [7:0]  sw_s1, sw_s2, sw_deb;
  logic [17:0] deb_cnt;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sw_s1   <= 8'h00;
      sw_s2   <= 8'h00;
      sw_deb  <= 8'h00;
      deb_cnt <= 18'd0;
    end else begin
      sw_s1 <= sw;
      sw_s2 <= sw_s1;
      if (sw_s2 != sw_deb) begin
        if (deb_cnt >= DEBOUNCE_CLKS[17:0]) begin
          sw_deb  <= sw_s2;
          deb_cnt <= 18'd0;
        end else begin
          deb_cnt <= deb_cnt + 18'd1;
        end
      end else begin
        deb_cnt <= 18'd0;
      end
    end
  end

  // 2-state gesture FSM: WAIT_ALL_UP -> WAIT_ALL_DOWN -> pulse reload_req
  logic armed;
  logic req_latched;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      armed       <= 1'b0;
      req_latched <= 1'b0;
    end else begin
      if (tick_60hz) req_latched <= 1'b0;

      if (!armed) begin
        if (sw_deb == 8'hFF) armed <= 1'b1;
      end else begin
        if (sw_deb == 8'h00) begin
          armed       <= 1'b0;
          req_latched <= 1'b1;
        end
      end
    end
  end

  assign sw_all_up  = armed;
  assign reload_req = req_latched;

endmodule : sw_reload_det
