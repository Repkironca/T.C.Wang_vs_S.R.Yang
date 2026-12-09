// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : uart_tx
// File    : final.srcs/sources_1/new/comm/uart_tx.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : 8N1 UART Transmitter for Pmod Dual-Board Link.
//           Default 1,000,000 bps @ 100 MHz (CLKS_PER_BIT = 100 exact).
// ============================================================================
`timescale 1ns / 1ps

module uart_tx #(
  parameter int unsigned CLKS_PER_BIT = 100 // 1 Mbps @ 100 MHz
)(
  input  logic       clk,
  input  logic       rst_n,
  input  logic       tx_valid,
  input  logic [7:0] tx_data,
  output logic       tx_ready,
  output logic       tx_pin
);

  typedef enum logic [1:0] {
    ST_IDLE,
    ST_START,
    ST_DATA,
    ST_STOP
  } state_e;

  state_e      state;
  logic [15:0] clk_cnt;
  logic [2:0]  bit_idx;
  logic [7:0]  shreg;

  assign tx_ready = (state == ST_IDLE);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state   <= ST_IDLE;
      clk_cnt <= 16'd0;
      bit_idx <= 3'd0;
      shreg   <= 8'hFF;
      tx_pin  <= 1'b1;
    end else begin
      case (state)
        ST_IDLE: begin
          tx_pin <= 1'b1;
          if (tx_valid) begin
            shreg   <= tx_data;
            clk_cnt <= 16'd0;
            tx_pin  <= 1'b0; // Start bit
            state   <= ST_START;
          end
        end

        ST_START: begin
          if (clk_cnt >= CLKS_PER_BIT[15:0] - 16'd1) begin
            clk_cnt <= 16'd0;
            bit_idx <= 3'd0;
            tx_pin  <= shreg[0];
            state   <= ST_DATA;
          end else begin
            clk_cnt <= clk_cnt + 16'd1;
          end
        end

        ST_DATA: begin
          if (clk_cnt >= CLKS_PER_BIT[15:0] - 16'd1) begin
            clk_cnt <= 16'd0;
            if (bit_idx == 3'd7) begin
              tx_pin <= 1'b1; // Stop bit
              state  <= ST_STOP;
            end else begin
              bit_idx <= bit_idx + 3'd1;
              tx_pin  <= shreg[bit_idx + 3'd1];
            end
          end else begin
            clk_cnt <= clk_cnt + 16'd1;
          end
        end

        ST_STOP: begin
          if (clk_cnt >= CLKS_PER_BIT[15:0] - 16'd1) begin
            clk_cnt <= 16'd0;
            state   <= ST_IDLE;
          end else begin
            clk_cnt <= clk_cnt + 16'd1;
          end
        end

        default: state <= ST_IDLE;
      endcase
    end
  end

endmodule : uart_tx
