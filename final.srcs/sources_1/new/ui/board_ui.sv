// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : board_ui
// File    : final.srcs/sources_1/new/ui/board_ui.sv
// Author  : 高全懋 / 蘇昱亘 (Group 13)
// Desc    : Drives Basys 3 Onboard UI & Pmod AMP2 Audio:
//           - 4-Digit 7-Seg: Hero Current HP
//           - LED0-15: 2P Ammo Gauge (LED0-5), Skill Ready, Reload/Blind, Link OK
//           - Pmod AMP2 PWM Sound Effects (Attack / Skill / Kill chimes)
// ============================================================================
`timescale 1ns / 1ps

module board_ui #(
  parameter bit IS_SLAVE_2P = 1'b0 // 0: Master 1P, 1: Slave 2P (LED0-5 Ammo)
)(
  input  logic          clk,
  input  logic          rst_n,
  input  game_pkg::hp_t hero_hp,
  input  logic [2:0]    ammo_cnt,
  input  logic [2:0]    skill_ready_mask,
  input  logic          reloading,
  input  logic          sw_all_up,
  input  logic          blinded,
  input  logic          boss_alive,
  input  logic          link_ok,
  input  logic          sfx_attack,
  input  logic          sfx_skill,
  input  logic          sfx_kill,
  input  logic [2:0]    mouse_btns, // {MMB, RMB, LMB} live indicator on Master LED13..11
  output logic [3:0]    seg7_an,
  output logic [6:0]    seg7_seg,
  output logic [15:0]   led,
  output logic          amp_ain,
  output logic          amp_gain,
  output logic          amp_shutd_n
);
  import game_pkg::*;

  // 7-Segment HP Display
  seg7_driver u_seg7 (
    .clk   (clk),
    .rst_n (rst_n),
    .value (hero_hp),
    .an    (seg7_an),
    .seg   (seg7_seg)
  );

  // Blink clock (~6 Hz) for reload / blind status LEDs
  logic [23:0] blink_cnt;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) blink_cnt <= 24'd0;
    else        blink_cnt <= blink_cnt + 24'd1;
  end
  logic blink_bit;
  assign blink_bit = blink_cnt[23];

  // LED Status Mapping
  always_comb begin
    led = 16'd0;
    if (IS_SLAVE_2P) begin
      // LED0-5: 6-round magazine (排隊理論)
      led[0] = (ammo_cnt >= 3'd1);
      led[1] = (ammo_cnt >= 3'd2);
      led[2] = (ammo_cnt >= 3'd3);
      led[3] = (ammo_cnt >= 3'd4);
      led[4] = (ammo_cnt >= 3'd5);
      led[5] = (ammo_cnt >= 3'd6);
      led[6] = reloading ? blink_bit : 1'b0;
      led[7] = sw_all_up;
      led[10:8] = skill_ready_mask;
      led[11]   = blinded ? blink_bit : 1'b0;
      led[12]   = boss_alive;
      led[15]   = link_ok;
    end else begin
      // Master 1P Status LEDs
      led[2:0]   = skill_ready_mask;
      led[3]     = blinded ? blink_bit : 1'b0;
      led[4]     = boss_alive;
      led[13:11] = mouse_btns;
      led[15]    = link_ok;
    end
  end

  // Simple Pmod AMP2 PWM Sound Effect Generator
  logic [23:0] sfx_dur;
  logic [17:0] tone_period;
  logic [17:0] tone_cnt;
  logic        tone_out;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sfx_dur     <= 24'd0;
      tone_period <= 18'd100_000;
      tone_cnt    <= 18'd0;
      tone_out    <= 1'b0;
    end else begin
      if (sfx_kill) begin
        sfx_dur     <= 24'd15_000_000; // 150 ms celebratory high tone (~880 Hz)
        tone_period <= 18'd56_818;
      end else if (sfx_skill) begin
        sfx_dur     <= 24'd10_000_000; // 100 ms skill tone (~587 Hz)
        tone_period <= 18'd85_178;
      end else if (sfx_attack) begin
        sfx_dur     <= 24'd4_000_000;  // 40 ms crisp attack click (~440 Hz)
        tone_period <= 18'd113_636;
      end else if (sfx_dur > 24'd0) begin
        sfx_dur <= sfx_dur - 24'd1;
      end

      if (sfx_dur > 24'd0) begin
        if (tone_cnt >= tone_period) begin
          tone_cnt <= 18'd0;
          tone_out <= ~tone_out;
        end else begin
          tone_cnt <= tone_cnt + 18'd1;
        end
      end else begin
        tone_cnt <= 18'd0;
        tone_out <= 1'b0;
      end
    end
  end

  assign amp_ain     = tone_out;
  assign amp_gain    = 1'b1; // 6 dB gain
  assign amp_shutd_n = 1'b1; // Active (not shutdown)

endmodule : board_ui
