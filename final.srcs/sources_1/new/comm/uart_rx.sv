// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : uart_rx
// File    : final.srcs/sources_1/new/comm/uart_rx.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : 8N1 UART Receiver with 2-FF CDC Synchronizer for Pmod Dual-Board Link.
//           Samples at mid-bit for high noise margin over DuPont wires.
// ============================================================================
`timescale 1ns / 1ps

module uart_rx #(
  parameter int unsigned CLKS_PER_BIT = 100 // 1 Mbps @ 100 MHz
)(
  input  logic       clk,
  input  logic       rst_n,
  input  logic       rx_pin,
  output logic       rx_valid,
  output logic [7:0] rx_data
);

  // 2-FF CDC synchronizer (crosses independent Basys 3 clock domains safely)
  logic rx_s1, rx_s2, rx_d;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_s1 <= 1'b1;
      rx_s2 <= 1'b1;
      rx_d  <= 1'b1;
    end else begin
      rx_s1 <= rx_pin;
      rx_s2 <= rx_s1;
      rx_d  <= rx_s2;
    end
  end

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

  localparam logic [15:0] HALF_BIT = CLKS_PER_BIT[15:0] >> 1;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state    <= ST_IDLE;
      clk_cnt  <= 16'd0;
      bit_idx  <= 3'd0;
      shreg    <= 8'h00;
      rx_valid <= 1'b0;
      rx_data  <= 8'h00;
    end else begin
      rx_valid <= 1'b0;

      case (state)
        ST_IDLE: begin
          // Falling edge on synchronized RX starts frame
          if (rx_d && !rx_s2) begin
            clk_cnt <= 16'd0;
            state   <= ST_START;
          end
        end

        ST_START: begin
          if (clk_cnt >= HALF_BIT - 16'd1) begin
            if (!rx_s2) begin
              clk_cnt <= 16'd0;
              bit_idx <= 3'd0;
              state   <= ST_DATA;
            end else begin
              state <= ST_IDLE; // False start glitch
            end
          end else begin
            clk_cnt <= clk_cnt + 16'd1;
          end
        end

        ST_DATA: begin
          if (clk_cnt >= CLKS_PER_BIT[15:0] - 16'd1) begin
            clk_cnt        <= 16'd0;
            shreg[bit_idx] <= rx_s2;
            if (bit_idx == 3'd7) begin
              state <= ST_STOP;
            end else begin
              bit_idx <= bit_idx + 3'd1;
            end
          end else begin
            clk_cnt <= clk_cnt + 16'd1;
          end
        end

        ST_STOP: begin
          if (clk_cnt >= CLKS_PER_BIT[15:0] - 16'd1) begin
            clk_cnt <= 16'd0;
            if (rx_s2) begin // Valid stop bit
              rx_data  <= shreg;
              rx_valid <= 1'b1;
            end
            state <= ST_IDLE;
          end else begin
            clk_cnt <= clk_cnt + 16'd1;
          end
        end

        default: state <= ST_IDLE;
      endcase
    end
  end

endmodule : uart_rx
