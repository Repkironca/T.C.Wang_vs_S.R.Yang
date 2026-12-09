// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Test    : tb_pmod_comm
// File    : final.srcs/sim_1/new/tb_pmod_comm.sv
// Desc    : Full-duplex back-to-back verification of pmod_comm_master,
//           pmod_comm_slave, and state_buffer over simulated Pmod UART wires.
// ============================================================================
`timescale 1ns / 1ps

module tb_pmod_comm;
  import game_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk; // 100 MHz

  // Crossed UART wires
  logic master_to_slave_wire;
  logic slave_to_master_wire;

  // Master ports
  logic            send_state_pulse;
  game_state_pkt_t master_tx_state;
  logic            master_tx_busy;
  player_input_t   master_rx_p2_in;
  logic            p2_link_ok;

  pmod_comm_master #(.CLKS_PER_BIT(8)) u_master (
    .clk              (clk),
    .rst_n            (rst_n),
    .send_state_pulse (send_state_pulse),
    .state_pkt_in     (master_tx_state),
    .tx_busy          (master_tx_busy),
    .p2_input         (master_rx_p2_in),
    .p2_link_ok       (p2_link_ok),
    .pmod_tx          (master_to_slave_wire),
    .pmod_rx          (slave_to_master_wire)
  );

  // Slave ports
  logic            send_input_pulse;
  player_input_t   slave_tx_p2_in;
  logic            slave_rx_valid;
  game_state_pkt_t slave_rx_state;
  logic            master_link_ok;

  pmod_comm_slave #(.CLKS_PER_BIT(8)) u_slave (
    .clk              (clk),
    .rst_n            (rst_n),
    .send_input_pulse (send_input_pulse),
    .p2_input_in      (slave_tx_p2_in),
    .state_valid      (slave_rx_valid),
    .state_pkt_out    (slave_rx_state),
    .master_link_ok   (master_link_ok),
    .pmod_tx          (slave_to_master_wire),
    .pmod_rx          (master_to_slave_wire)
  );

  // Slave State Buffer
  logic            vga_frame_start;
  game_state_pkt_t display_state;
  logic [9:0]      merged_cx;
  logic [8:0]      merged_cy;
  hp_t             p2_hp;
  logic [2:0]      p2_ammo;
  logic            p2_blinded, p2_reloading;

  state_buffer u_buf (
    .clk                 (clk),
    .rst_n               (rst_n),
    .rx_state_valid      (slave_rx_valid),
    .rx_state_pkt        (slave_rx_state),
    .vga_frame_start     (vga_frame_start),
    .local_cursor_x      (10'd412),
    .local_cursor_y      (9'd277),
    .display_state       (display_state),
    .merged_cursor_x     (merged_cx),
    .merged_cursor_y     (merged_cy),
    .p2_hp               (p2_hp),
    .p2_ammo             (p2_ammo),
    .p2_blinded          (p2_blinded),
    .p2_reloading        (p2_reloading),
    .p2_skill_ready_mask ()
  );

  int errs = 0;

  initial begin
    send_state_pulse = 1'b0;
    send_input_pulse = 1'b0;
    vga_frame_start  = 1'b0;
    master_tx_state  = '0;
    slave_tx_p2_in   = '0;

    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    repeat (5) @(posedge clk);

    // 1. Test Slave -> Master 7-byte 2P Input Packet
    slave_tx_p2_in.move_dx    = -2'sd1;
    slave_tx_p2_in.move_dy    =  2'sd1;
    slave_tx_p2_in.cursor_x   = 10'd515;
    slave_tx_p2_in.cursor_y   = 9'd312;
    slave_tx_p2_in.trigger_aa = 1'b1;
    slave_tx_p2_in.mouse_l    = 1'b1;
    slave_tx_p2_in.reload_req = 1'b1;
    slave_tx_p2_in.sw_all_up  = 1'b1;

    // 2. Simultaneously Test Master -> Slave 301-byte Game State Packet
    master_tx_state.sync              = PKT_SYNC_STATE;
    master_tx_state.frame_seq         = 8'h3C;
    master_tx_state.phase             = PHASE_PLAY;
    master_tx_state.game_sec          = 12'd125;
    master_tx_state.nexus_hp[0]       = 12'd1450;
    master_tx_state.nexus_hp[1]       = 12'd1200;
    master_tx_state.heroes[1].alive   = 1'b1;
    master_tx_state.heroes[1].x       = 12'd610;
    master_tx_state.heroes[1].y       = 12'd720;
    master_tx_state.heroes[1].hp      = 14'd3940;
    master_tx_state.heroes[1].ammo    = 3'd4;
    master_tx_state.heroes[1].blinded = 1'b1;
    master_tx_state.boss.alive        = 1'b1;
    master_tx_state.boss.hp           = 14'd5000;
    master_tx_state.minions[7].active = 1'b1;
    master_tx_state.minions[7].x      = 12'd192;
    master_tx_state.minions[7].y      = 12'd800;

    @(posedge clk);
    send_input_pulse = 1'b1;
    send_state_pulse = 1'b1;
    @(posedge clk);
    send_input_pulse = 1'b0;
    send_state_pulse = 1'b0;

    // Wait for full 301-byte state packet reception (301 * 10 bits * 8 clks ≈ 24,080 clks)
    wait (slave_rx_valid == 1'b1);
    repeat (5) @(posedge clk);

    // Commit to display buffer at VSync
    vga_frame_start = 1'b1;
    @(posedge clk);
    vga_frame_start = 1'b0;
    @(posedge clk);

    // Check Master received 2P input
    if (!p2_link_ok || master_rx_p2_in.move_dx !== -2'sd1 || master_rx_p2_in.move_dy !== 2'sd1 ||
        master_rx_p2_in.cursor_x !== 10'd515 || master_rx_p2_in.cursor_y !== 9'd312 ||
        !master_rx_p2_in.mouse_l || !master_rx_p2_in.reload_req) begin
      $display("[FAIL] Master 2P input mismatch!");
      errs++;
    end

    // Check Slave received 301B state & State Buffer extracted fields + merged local cursor
    if (!master_link_ok || display_state.frame_seq !== 8'h3C || display_state.game_sec !== 12'd125 ||
        p2_hp !== 14'd3940 || p2_ammo !== 3'd4 || !p2_blinded ||
        display_state.boss.hp !== 14'd5000 || display_state.minions[7].y !== 12'd800 ||
        merged_cx !== 10'd412 || merged_cy !== 9'd277) begin
      $display("[FAIL] Slave state_buffer mismatch!");
      errs++;
    end

    if (errs == 0)
      $display("[PASS] tb_pmod_comm: Full-duplex %0dB Input & %0dB State + StateBuffer verified (0 errors)!", INPUT_PKT_BYTES, STATE_PKT_BYTES);
    else
      $fatal(1, "tb_pmod_comm failed with %0d errors", errs);

    $finish;
  end

endmodule : tb_pmod_comm
