// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : pmod_comm_slave
// File    : final.srcs/sources_1/new/comm/pmod_comm_slave.sv
// Author  : 蘇昱亘 (Group 13)
// Desc    : Slave-side Pmod Full-Duplex Transceiver (1 Mbps UART + 2-FF CDC).
// ============================================================================
`timescale 1ns / 1ps

module pmod_comm_slave #(
  parameter int unsigned CLKS_PER_BIT = 100 // 1 Mbps @ 100 MHz
)(
  input  logic                      clk,
  input  logic                      rst_n,
  input  logic                      send_input_pulse,
  input  game_pkg::player_input_t   p2_input_in,
  output logic                      state_valid,
  output game_pkg::game_state_pkt_t state_pkt_out,
  output logic                      master_link_ok,
  output logic                      pmod_tx,
  input  logic                      pmod_rx
);
  import game_pkg::*;

  // TX Path: 7-byte input_pkt_t MSB-first shift register + live XOR
  logic [INPUT_PKT_BITS-1:0] tx_shreg;
  logic [2:0]                tx_byte_cnt;
  logic [3:0]                tx_seq;
  logic [7:0]                tx_xor;
  logic                      tx_active;
  logic                      uart_tx_valid, uart_tx_ready;
  logic [7:0]                uart_tx_data;
  logic [7:0]                tx_cur_byte;
  input_pkt_t                tx_pkt_build;

  assign tx_cur_byte = tx_shreg[INPUT_PKT_BITS-1 -: 8];

  always_comb begin
    tx_pkt_build            = '0;
    tx_pkt_build.sync       = PKT_SYNC_INPUT;
    tx_pkt_build.seq        = tx_seq;
    tx_pkt_build.move_dx    = p2_input_in.move_dx;
    tx_pkt_build.move_dy    = p2_input_in.move_dy;
    tx_pkt_build.cursor_x   = p2_input_in.cursor_x;
    tx_pkt_build.cursor_y   = p2_input_in.cursor_y;
    tx_pkt_build.trigger_aa = p2_input_in.trigger_aa;
    tx_pkt_build.mouse_l    = p2_input_in.mouse_l;
    tx_pkt_build.mouse_r    = p2_input_in.mouse_r;
    tx_pkt_build.mouse_m    = p2_input_in.mouse_m;
    tx_pkt_build.reload_req = p2_input_in.reload_req;
    tx_pkt_build.sw_all_up  = p2_input_in.sw_all_up;
  end

  uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
    .clk      (clk),
    .rst_n    (rst_n),
    .tx_valid (uart_tx_valid),
    .tx_data  (uart_tx_data),
    .tx_ready (uart_tx_ready),
    .tx_pin   (pmod_tx)
  );

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tx_shreg      <= '0;
      tx_byte_cnt   <= 3'd0;
      tx_seq        <= 4'd0;
      tx_xor        <= 8'h00;
      tx_active     <= 1'b0;
      uart_tx_valid <= 1'b0;
      uart_tx_data  <= 8'h00;
    end else begin
      uart_tx_valid <= 1'b0;

      if (!tx_active) begin
        if (send_input_pulse) begin
          tx_shreg    <= tx_pkt_build;
          tx_seq      <= tx_seq + 4'd1;
          tx_byte_cnt <= 3'd0;
          tx_xor      <= 8'h00;
          tx_active   <= 1'b1;
        end
      end else if (uart_tx_ready && !uart_tx_valid) begin
        if (tx_byte_cnt == INPUT_PKT_BYTES[2:0] - 3'd1) begin
          uart_tx_data  <= tx_xor;
          uart_tx_valid <= 1'b1;
          tx_active     <= 1'b0;
        end else begin
          uart_tx_data  <= tx_cur_byte;
          uart_tx_valid <= 1'b1;
          tx_xor        <= tx_xor ^ tx_cur_byte;
          tx_shreg      <= {tx_shreg[INPUT_PKT_BITS-9:0], 8'h00};
          tx_byte_cnt   <= tx_byte_cnt + 3'd1;
        end
      end
    end
  end

  // RX Path: 301-byte game_state_pkt_t deserializer + XOR verification
  logic       uart_rx_valid;
  logic [7:0] uart_rx_data;

  uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
    .clk      (clk),
    .rst_n    (rst_n),
    .rx_pin   (pmod_rx),
    .rx_valid (uart_rx_valid),
    .rx_data  (uart_rx_data)
  );

  logic [STATE_PKT_BITS-1:0] rx_shreg;
  logic [8:0]                rx_byte_cnt;
  logic [7:0]                rx_xor;
  logic [23:0]               link_wdog;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_shreg       <= '0;
      rx_byte_cnt    <= 9'd0;
      rx_xor         <= 8'h00;
      state_valid    <= 1'b0;
      state_pkt_out  <= '0;
      master_link_ok <= 1'b0;
      link_wdog      <= 24'd0;
    end else begin
      state_valid <= 1'b0;

      if (link_wdog < 24'd10_000_000) begin
        link_wdog <= link_wdog + 24'd1;
      end else begin
        master_link_ok <= 1'b0;
      end

      if (uart_rx_valid) begin
        if (rx_byte_cnt == 9'd0) begin
          if (uart_rx_data == PKT_SYNC_STATE) begin
            rx_shreg    <= {rx_shreg[STATE_PKT_BITS-9:0], uart_rx_data};
            rx_xor      <= uart_rx_data;
            rx_byte_cnt <= 9'd1;
          end
        end else if (rx_byte_cnt == STATE_PKT_BYTES[8:0] - 9'd1) begin
          if (uart_rx_data == rx_xor) begin
            state_pkt_out  <= {rx_shreg[STATE_PKT_BITS-9:0], uart_rx_data};
            state_valid    <= 1'b1;
            master_link_ok <= 1'b1;
            link_wdog      <= 24'd0;
          end
          rx_byte_cnt <= 9'd0;
        end else begin
          rx_shreg    <= {rx_shreg[STATE_PKT_BITS-9:0], uart_rx_data};
          rx_xor      <= rx_xor ^ uart_rx_data;
          rx_byte_cnt <= rx_byte_cnt + 9'd1;
        end
      end
    end
  end

endmodule : pmod_comm_slave
