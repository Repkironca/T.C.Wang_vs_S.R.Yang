// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : jstk2_spi_master
// File    : final.srcs/sources_1/new/input/jstk2_spi_master.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : Digilent Pmod JSTK2 SPI Mode 0 Master (CPOL=0, CPHA=0, 1 MHz SCLK).
//           Polls 5-byte JSTK2 packets (10-bit X/Y + Trigger/Jstk buttons),
//           applies center deadzone to output 8-way move_dx/move_dy (-1,0,+1),
//           and includes optional on-board BTNU/D/L/R/C fallback mode.
// ============================================================================
`timescale 1ns / 1ps

module jstk2_spi_master #(
  parameter int unsigned DEADZONE = 140 // +/-140 around center 512 (372..652)
)(
  input  logic               clk,
  input  logic               rst_n,
  output logic               spi_cs_n,
  output logic               spi_sclk,
  output logic               spi_mosi,
  input  logic               spi_miso,
  input  logic               use_btn_fallback,
  input  logic               btn_u,
  input  logic               btn_d,
  input  logic               btn_l,
  input  logic               btn_r,
  input  logic               btn_c,
  output logic signed [1:0]  move_dx,
  output logic signed [1:0]  move_dy,
  output logic               trigger_aa,
  output logic        [9:0]  raw_x,
  output logic        [9:0]  raw_y
);
  import game_pkg::*;

  // 2-FF synchronizer on MISO
  logic miso_sync1, miso_sync2;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      miso_sync1 <= 1'b0;
      miso_sync2 <= 1'b0;
    end else begin
      miso_sync1 <= spi_miso;
      miso_sync2 <= miso_sync1;
    end
  end

  // SPI FSM: 100 MHz -> 1 MHz SCLK (50 clks per half-cycle)
  // Digilent JSTK2 timing: CS low -> 15 us -> byte0..byte4 (10 us inter-byte) -> CS high -> 1 ms poll
  typedef enum logic [2:0] {
    ST_IDLE,
    ST_CS_WAIT,
    ST_SHIFT,
    ST_BYTE_GAP,
    ST_FINISH
  } spi_state_e;

  spi_state_e  state;
  logic [16:0] timer;
  logic [2:0]  byte_idx;
  logic [2:0]  bit_idx;
  logic [7:0]  tx_shift;
  logic [7:0]  rx_shift;
  logic [7:0]  rx_bytes [5];
  logic        sclk_phase; // 0 = low half, 1 = high half

  logic [9:0]  jstk_x, jstk_y;
  logic        jstk_trig_raw;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state         <= ST_IDLE;
      timer         <= 17'd0;
      spi_cs_n      <= 1'b1;
      spi_sclk      <= 1'b0;
      spi_mosi      <= 1'b0;
      byte_idx      <= 3'd0;
      bit_idx       <= 3'd0;
      tx_shift      <= 8'h00;
      rx_shift      <= 8'h00;
      sclk_phase    <= 1'b0;
      jstk_x        <= 10'd512;
      jstk_y        <= 10'd512;
      jstk_trig_raw <= 1'b0;
      for (int i = 0; i < 5; i++) rx_bytes[i] <= 8'h00;
    end else begin
      case (state)
        ST_IDLE: begin
          spi_cs_n <= 1'b1;
          spi_sclk <= 1'b0;
          if (timer >= 17'd100_000) begin // 1 ms polling rate (1 kHz)
            timer    <= 17'd0;
            spi_cs_n <= 1'b0;
            byte_idx <= 3'd0;
            state    <= ST_CS_WAIT;
          end else begin
            timer <= timer + 17'd1;
          end
        end

        ST_CS_WAIT: begin
          // Wait 15 us (1500 clks) after CS_N asserted
          if (timer >= 17'd1500) begin
            timer      <= 17'd0;
            bit_idx    <= 3'd7;
            tx_shift   <= 8'h00; // Standard read command (all 0x00)
            rx_shift   <= 8'h00;
            sclk_phase <= 1'b0;
            spi_mosi   <= 1'b0;
            state      <= ST_SHIFT;
          end else begin
            timer <= timer + 17'd1;
          end
        end

        ST_SHIFT: begin
          if (timer >= 17'd49) begin // 500 ns half-period -> 1 MHz SCLK
            timer <= 17'd0;
            if (!sclk_phase) begin
              // Rising edge: sample MISO (SPI Mode 0)
              spi_sclk   <= 1'b1;
              sclk_phase <= 1'b1;
              rx_shift   <= {rx_shift[6:0], miso_sync2};
            end else begin
              // Falling edge: shift MOSI / next bit
              spi_sclk   <= 1'b0;
              sclk_phase <= 1'b0;
              if (bit_idx == 3'd0) begin
                rx_bytes[byte_idx] <= rx_shift;
                if (byte_idx == 3'd4) begin
                  state <= ST_FINISH;
                end else begin
                  byte_idx <= byte_idx + 3'd1;
                  state    <= ST_BYTE_GAP;
                end
              end else begin
                bit_idx  <= bit_idx - 3'd1;
                tx_shift <= {tx_shift[6:0], 1'b0};
                spi_mosi <= tx_shift[6];
              end
            end
          end else begin
            timer <= timer + 17'd1;
          end
        end

        ST_BYTE_GAP: begin
          // Wait 10 us (1000 clks) between bytes per JSTK2 datasheet
          if (timer >= 17'd1000) begin
            timer      <= 17'd0;
            bit_idx    <= 3'd7;
            tx_shift   <= 8'h00;
            rx_shift   <= 8'h00;
            sclk_phase <= 1'b0;
            state      <= ST_SHIFT;
          end else begin
            timer <= timer + 17'd1;
          end
        end

        ST_FINISH: begin
          spi_cs_n <= 1'b1;
          // JSTK2 standard 5-byte format:
          // Byte0 = X[7:0], Byte1 = {6'b0, X[9:8]}
          // Byte2 = Y[7:0], Byte3 = {6'b0, Y[9:8]}
          // Byte4 = {6'b0, Trigger, BtnJstk}
          jstk_x        <= {rx_bytes[1][1:0], rx_bytes[0]};
          jstk_y        <= {rx_bytes[3][1:0], rx_bytes[2]};
          jstk_trig_raw <= rx_bytes[4][1] | rx_bytes[4][0];
          timer         <= 17'd0;
          state         <= ST_IDLE;
        end

        default: state <= ST_IDLE;
      endcase
    end
  end

  assign raw_x = jstk_x;
  assign raw_y = jstk_y;

  // Debounce trigger (2-sample filter @ 1 kHz poll = 2 ms) + button fallback
  logic trig_d1, trig_deb;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      trig_d1  <= 1'b0;
      trig_deb <= 1'b0;
    end else if (state == ST_FINISH) begin
      trig_d1  <= jstk_trig_raw;
      if (trig_d1 == jstk_trig_raw) trig_deb <= jstk_trig_raw;
    end
  end

  // Deadzone conversion to 8-way direction vector
  // Screen coords: +X = Right, +Y = Down (JSTK2 Y increases upward -> invert Y)
  localparam logic [9:0] LO_TH = 10'd512 - DEADZONE[9:0];
  localparam logic [9:0] HI_TH = 10'd512 + DEADZONE[9:0];

  always_comb begin
    if (use_btn_fallback) begin
      if (btn_l && !btn_r)      move_dx = -2'sd1;
      else if (btn_r && !btn_l) move_dx =  2'sd1;
      else                      move_dx =  2'sd0;

      if (btn_u && !btn_d)      move_dy = -2'sd1;
      else if (btn_d && !btn_u) move_dy =  2'sd1;
      else                      move_dy =  2'sd0;

      trigger_aa = btn_c;
    end else begin
      if (jstk_x < LO_TH)      move_dx = -2'sd1;
      else if (jstk_x > HI_TH) move_dx =  2'sd1;
      else                     move_dx =  2'sd0;

      // JSTK2 up (>HI_TH) maps to screen North (-1)
      if (jstk_y > HI_TH)      move_dy = -2'sd1;
      else if (jstk_y < LO_TH) move_dy =  2'sd1;
      else                     move_dy =  2'sd0;

      trigger_aa = trig_deb;
    end
  end

endmodule : jstk2_spi_master
