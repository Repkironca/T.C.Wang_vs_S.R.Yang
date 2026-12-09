// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : ps2_mouse_ctrl
// File    : final.srcs/sources_1/new/input/ps2_mouse_ctrl.sv
// Author  : 高全懋 (Group 13)
// Desc    : PS/2 Mouse Host Controller for Basys 3 USB-HID (PS/2 emulation).
//           Sends 0xF4 (Enable Data Reporting) on reset, decodes 3-byte PS/2
//           packets with 2-FF CDC, and maintains clamped VGA cursor (640x480)
//           plus Left / Right / Middle button states.
// ============================================================================
`timescale 1ns / 1ps

module ps2_mouse_ctrl (
  input  logic       clk,
  input  logic       rst_n,
  inout  wire        ps2_clk,
  inout  wire        ps2_data,
  output logic [9:0] cursor_x, // 0..639
  output logic [8:0] cursor_y, // 0..479
  output logic       mouse_l,
  output logic       mouse_r,
  output logic       mouse_m
);
  import game_pkg::*;

  // Open-drain PS/2 line drivers
  logic ps2_clk_oe, ps2_data_oe;
  assign ps2_clk  = ps2_clk_oe  ? 1'b0 : 1'bz;
  assign ps2_data = ps2_data_oe ? 1'b0 : 1'bz;

  // 2-FF CDC + falling-edge detector on PS/2 clock
  logic [2:0] clk_sync, dat_sync;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      clk_sync <= 3'b111;
      dat_sync <= 3'b111;
    end else begin
      clk_sync <= {clk_sync[1:0], ps2_clk};
      dat_sync <= {dat_sync[1:0], ps2_data};
    end
  end

  logic ps2_clk_fall;
  assign ps2_clk_fall = clk_sync[2] && !clk_sync[1];
  logic ps2_dat_in;
  assign ps2_dat_in = dat_sync[1];

  // Initialization (Host -> Mouse 0xF4) & Packet RX FSM
  typedef enum logic [2:0] {
    MS_WAIT_BOOT,
    MS_TX_INHIBIT,
    MS_TX_REQ,
    MS_TX_SHIFT,
    MS_WAIT_ACK,
    MS_RX_RUN
  } ms_state_e;

  ms_state_e   state;
  logic [19:0] timer;
  logic [25:0] idle_retry_cnt;
  logic        rx_seen_r;
  logic [3:0]  bit_cnt;
  logic [9:0]  tx_frame; // {stop=1, odd_parity=0, data=8'hF4} -> parity of 0xF4(5 ones)=0
  logic [10:0] rx_shift;
  logic [7:0]  pkt_bytes [3];
  logic [1:0]  pkt_idx;

  // Signed cursor accumulators & combinational RX decode helpers
  logic signed [10:0] cur_x_s;
  logic signed [9:0]  cur_y_s;
  logic [7:0]         rx_byte_w;
  logic [7:0]         b0_w;
  logic signed [8:0]  dx_w, dy_w;
  logic signed [10:0] nx_w;
  logic signed [9:0]  ny_w;

  assign rx_byte_w = rx_shift[9:2];
  assign b0_w      = pkt_bytes[0];
  assign dx_w      = {b0_w[4], pkt_bytes[1]};
  assign dy_w      = {b0_w[5], rx_byte_w};
  assign nx_w      = cur_x_s + {{2{dx_w[8]}}, dx_w};
  assign ny_w      = cur_y_s - {dy_w[8], dy_w};

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state          <= MS_WAIT_BOOT;
      timer          <= 20'd0;
      idle_retry_cnt <= 26'd0;
      rx_seen_r      <= 1'b0;
      ps2_clk_oe     <= 1'b0;
      ps2_data_oe <= 1'b0;
      bit_cnt     <= 4'd0;
      tx_frame    <= 10'b1_0_11110100; // 0xF4 with odd parity (5 ones -> parity=0) + stop=1
      rx_shift    <= 11'd0;
      pkt_idx     <= 2'd0;
      cur_x_s     <= 11'sd320;
      cur_y_s     <= 10'sd240;
      mouse_l     <= 1'b0;
      mouse_r     <= 1'b0;
      mouse_m     <= 1'b0;
      for (int i = 0; i < 3; i++) pkt_bytes[i] <= 8'h00;
    end else begin
      case (state)
        MS_WAIT_BOOT: begin
          // Wait ~10 ms after reset for mouse self-test
          ps2_clk_oe  <= 1'b0;
          ps2_data_oe <= 1'b0;
          if (timer >= 20'd1_000_000) begin
            timer      <= 20'd0;
            ps2_clk_oe <= 1'b1; // Pull CLK low >= 100 us
            state      <= MS_TX_INHIBIT;
          end else begin
            timer <= timer + 20'd1;
          end
        end

        MS_TX_INHIBIT: begin
          if (timer >= 20'd15_000) begin // 150 us
            timer       <= 20'd0;
            ps2_data_oe <= 1'b1; // Pull DATA low (Start bit)
            state       <= MS_TX_REQ;
          end else begin
            timer <= timer + 20'd1;
          end
        end

        MS_TX_REQ: begin
          if (timer >= 20'd2_000) begin // 20 us
            timer      <= 20'd0;
            ps2_clk_oe <= 1'b0; // Release CLK; mouse now clocks bits
            bit_cnt    <= 4'd0;
            tx_frame   <= 10'b1_0_11110100;
            state      <= MS_TX_SHIFT;
          end else begin
            timer <= timer + 20'd1;
          end
        end

        MS_TX_SHIFT: begin
          if (ps2_clk_fall) begin
            timer <= 20'd0;
            if (bit_cnt < 4'd9) begin
              ps2_data_oe <= ~tx_frame[0]; // Drive 0 when bit==0, release when bit==1
              tx_frame    <= {1'b1, tx_frame[9:1]};
              bit_cnt     <= bit_cnt + 4'd1;
            end else if (bit_cnt == 4'd9) begin
              ps2_data_oe <= 1'b0; // Release DATA for mouse ACK bit
              bit_cnt     <= bit_cnt + 4'd1;
            end else begin
              bit_cnt <= 4'd0;
              timer   <= 20'd0;
              state   <= MS_WAIT_ACK;
            end
          end else if (timer >= 20'd500_000) begin
            // Timeout fallback -> go directly to RX mode
            ps2_data_oe    <= 1'b0;
            bit_cnt        <= 4'd0;
            timer          <= 20'd0;
            idle_retry_cnt <= 26'd0;
            state          <= MS_RX_RUN;
          end else begin
            timer <= timer + 20'd1;
          end
        end

        MS_WAIT_ACK: begin
          // Receive 0xFA ACK byte then start streaming packets
          if (ps2_clk_fall) begin
            timer    <= 20'd0;
            rx_shift <= {ps2_dat_in, rx_shift[10:1]};
            if (bit_cnt == 4'd10) begin
              bit_cnt        <= 4'd0;
              pkt_idx        <= 2'd0;
              idle_retry_cnt <= 26'd0;
              state          <= MS_RX_RUN;
            end else begin
              bit_cnt <= bit_cnt + 4'd1;
            end
          end else if (timer >= 20'd500_000) begin
            bit_cnt        <= 4'd0;
            pkt_idx        <= 2'd0;
            timer          <= 20'd0;
            idle_retry_cnt <= 26'd0;
            state          <= MS_RX_RUN;
          end else begin
            timer <= timer + 20'd1;
          end
        end

        MS_RX_RUN: begin
          if (ps2_clk_fall) begin
            timer          <= 20'd0;
            idle_retry_cnt <= 26'd0;
            if (bit_cnt == 4'd10) begin
              bit_cnt <= 4'd0;
              if (pkt_idx == 2'd0) begin
                if (rx_byte_w[3]) begin
                  pkt_bytes[0] <= rx_byte_w;
                  pkt_idx      <= 2'd1;
                end
              end else if (pkt_idx == 2'd1) begin
                pkt_bytes[1] <= rx_byte_w;
                pkt_idx      <= 2'd2;
              end else begin
                if (nx_w < 11'sd0)       cur_x_s <= 11'sd0;
                else if (nx_w > 11'sd639) cur_x_s <= 11'sd639;
                else                     cur_x_s <= nx_w;

                if (ny_w < 10'sd0)       cur_y_s <= 10'sd0;
                else if (ny_w > 10'sd479) cur_y_s <= 10'sd479;
                else                     cur_y_s <= ny_w;

                mouse_l   <= b0_w[0];
                mouse_r   <= b0_w[1];
                mouse_m   <= b0_w[2];
                rx_seen_r <= 1'b1;
                pkt_idx   <= 2'd0;
              end
            end else begin
              rx_shift <= {ps2_dat_in, rx_shift[10:1]};
              bit_cnt  <= bit_cnt + 4'd1;
            end
          end else if (bit_cnt != 4'd0) begin
            // Inter-bit watchdog reset (~5 ms) prevents stuck alignment
            if (timer >= 20'd500_000) begin
              bit_cnt <= 4'd0;
              pkt_idx <= 2'd0;
              timer   <= 20'd0;
            end else begin
              timer <= timer + 20'd1;
            end
          end else if (!rx_seen_r) begin
            // Auto-retry 0xF4 every ~0.5s until mouse responds (fixes hotplug / late PIC24 boot!)
            if (idle_retry_cnt >= 26'd50_000_000) begin
              idle_retry_cnt <= 26'd0;
              timer          <= 20'd0;
              ps2_clk_oe     <= 1'b1;
              state          <= MS_TX_INHIBIT;
            end else begin
              idle_retry_cnt <= idle_retry_cnt + 26'd1;
            end
          end
        end

        default: state <= MS_WAIT_BOOT;
      endcase
    end
  end

  assign cursor_x = cur_x_s[9:0];
  assign cursor_y = cur_y_s[8:0];

endmodule : ps2_mouse_ctrl
