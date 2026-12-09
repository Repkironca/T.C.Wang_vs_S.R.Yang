// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : pmod_comm_master
// File    : final.srcs/sources_1/new/comm/pmod_comm_master.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : Master-side Pmod Full-Duplex Transceiver (1 Mbps UART + 2-FF CDC).
// ============================================================================
`timescale 1ns / 1ps

module pmod_comm_master #(
  parameter int unsigned CLKS_PER_BIT = 100 // 1 Mbps @ 100 MHz
)(
  input  logic                      clk,
  input  logic                      rst_n,
  input  logic                      send_state_pulse,
  input  game_pkg::game_state_pkt_t state_pkt_in,
  output logic                      tx_busy,
  output game_pkg::player_input_t   p2_input,
  output logic                      p2_link_ok,
  output logic                      pmod_tx,
  input  logic                      pmod_rx
);
  import game_pkg::*;

  // TX Path: 301-byte game_state_pkt_t MSB-first shift register + live XOR
  logic [STATE_PKT_BITS-1:0] tx_shreg;
  logic [8:0]                tx_byte_cnt;
  logic [7:0]                tx_xor;
  logic                      tx_active;
  logic                      uart_tx_valid, uart_tx_ready;
  logic [7:0]                uart_tx_data;
  logic [7:0]                tx_cur_byte;

  assign tx_cur_byte = tx_shreg[STATE_PKT_BITS-1 -: 8];

  uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
    .clk      (clk),
    .rst_n    (rst_n),
    .tx_valid (uart_tx_valid),
    .tx_data  (uart_tx_data),
    .tx_ready (uart_tx_ready),
    .tx_pin   (pmod_tx)
  );

  assign tx_busy = tx_active;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tx_shreg      <= '0;
      tx_byte_cnt   <= 9'd0;
      tx_xor        <= 8'h00;
      tx_active     <= 1'b0;
      uart_tx_valid <= 1'b0;
      uart_tx_data  <= 8'h00;
    end else begin
      uart_tx_valid <= 1'b0;

      if (!tx_active) begin
        if (send_state_pulse) begin
          tx_shreg                        <= state_pkt_in;
          tx_shreg[STATE_PKT_BITS-1 -: 8] <= PKT_SYNC_STATE;
          tx_byte_cnt                     <= 9'd0;
          tx_xor                          <= 8'h00;
          tx_active                       <= 1'b1;
        end
      end else if (uart_tx_ready && !uart_tx_valid) begin
        if (tx_byte_cnt == STATE_PKT_BYTES[8:0] - 9'd1) begin
          uart_tx_data  <= tx_xor;
          uart_tx_valid <= 1'b1;
          tx_active     <= 1'b0;
        end else begin
          uart_tx_data  <= tx_cur_byte;
          uart_tx_valid <= 1'b1;
          tx_xor        <= tx_xor ^ tx_cur_byte;
          tx_shreg      <= {tx_shreg[STATE_PKT_BITS-9:0], 8'h00};
          tx_byte_cnt   <= tx_byte_cnt + 9'd1;
        end
      end
    end
  end

  // RX Path: 7-byte input_pkt_t deserializer with Sync + XOR verification
  logic       uart_rx_valid;
  logic [7:0] uart_rx_data;

  uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
    .clk      (clk),
    .rst_n    (rst_n),
    .rx_pin   (pmod_rx),
    .rx_valid (uart_rx_valid),
    .rx_data  (uart_rx_data)
  );

  logic [INPUT_PKT_BITS-1:0] rx_shreg;
  logic [2:0]                rx_byte_cnt;
  logic [7:0]                rx_xor;
  logic [23:0]               link_wdog;
  input_pkt_t                rx_pkt_cand;

  assign rx_pkt_cand = {rx_shreg[INPUT_PKT_BITS-9:0], uart_rx_data};

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_shreg          <= '0;
      rx_byte_cnt       <= 3'd0;
      rx_xor            <= 8'h00;
      p2_input          <= '0;
      p2_input.cursor_x <= 10'd320;
      p2_input.cursor_y <= 9'd240;
      p2_link_ok        <= 1'b0;
      link_wdog         <= 24'd0;
    end else begin
      if (link_wdog < 24'd10_000_000) begin
        link_wdog <= link_wdog + 24'd1;
      end else begin
        p2_link_ok       <= 1'b0;
        p2_input.move_dx <= 2'sd0;
        p2_input.move_dy <= 2'sd0;
      end

      if (uart_rx_valid) begin
        if (rx_byte_cnt == 3'd0) begin
          if (uart_rx_data == PKT_SYNC_INPUT) begin
            rx_shreg    <= {rx_shreg[INPUT_PKT_BITS-9:0], uart_rx_data};
            rx_xor      <= uart_rx_data;
            rx_byte_cnt <= 3'd1;
          end
        end else if (rx_byte_cnt == INPUT_PKT_BYTES[2:0] - 3'd1) begin
          if (uart_rx_data == rx_xor) begin
            p2_input.move_dx    <= rx_pkt_cand.move_dx;
            p2_input.move_dy    <= rx_pkt_cand.move_dy;
            p2_input.cursor_x   <= rx_pkt_cand.cursor_x;
            p2_input.cursor_y   <= rx_pkt_cand.cursor_y;
            p2_input.trigger_aa <= rx_pkt_cand.trigger_aa;
            p2_input.mouse_l    <= rx_pkt_cand.mouse_l;
            p2_input.mouse_r    <= rx_pkt_cand.mouse_r;
            p2_input.mouse_m    <= rx_pkt_cand.mouse_m;
            p2_input.reload_req <= rx_pkt_cand.reload_req;
            p2_input.sw_all_up  <= rx_pkt_cand.sw_all_up;
            p2_link_ok          <= 1'b1;
            link_wdog           <= 24'd0;
          end
          rx_byte_cnt <= 3'd0;
        end else begin
          rx_shreg    <= {rx_shreg[INPUT_PKT_BITS-9:0], uart_rx_data};
          rx_xor      <= rx_xor ^ uart_rx_data;
          rx_byte_cnt <= rx_byte_cnt + 3'd1;
        end
      end
    end
  end

endmodule : pmod_comm_master
