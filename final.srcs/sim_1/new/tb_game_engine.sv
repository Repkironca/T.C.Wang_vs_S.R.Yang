// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Test    : tb_game_engine
// File    : final.srcs/sim_1/new/tb_game_engine.sv
// Desc    : Integration testbench verifying game_engine, hero_physics,
//           hero_fsm_wang, hero_fsm_yang, proj_aoe_pool, lane_unit_ctrl,
//           boss_vanguard_ctrl, and combat_arbiter over multi-frame ticks.
// ============================================================================
`timescale 1ns / 1ps

module tb_game_engine;
  import game_pkg::*;

  logic            clk = 1'b0;
  logic            rst_n = 1'b0;
  logic            tick_60hz = 1'b0;
  player_input_t   p1_in, p2_in;
  game_state_pkt_t state_pkt;
  logic            state_pkt_ready;
  logic            sfx_atk, sfx_skl, sfx_kill;

  always #5 clk = ~clk;

  game_engine u_dut (
    .clk              (clk),
    .rst_n            (rst_n),
    .tick_60hz        (tick_60hz),
    .start_match_btn  (1'b0),
    .p1_in            (p1_in),
    .p2_in            (p2_in),
    .state_pkt        (state_pkt),
    .state_pkt_ready  (state_pkt_ready),
    .sfx_attack_pulse (sfx_atk),
    .sfx_skill_pulse  (sfx_skl),
    .sfx_kill_pulse   (sfx_kill)
  );

  int errs = 0;

  task automatic step_frames(input int n);
    for (int f = 0; f < n; f++) begin
      @(posedge clk);
      tick_60hz = 1'b1;
      @(posedge clk);
      tick_60hz = 1'b0;
      wait (state_pkt_ready == 1'b1);
      @(posedge clk);
    end
  endtask

  initial begin
    px_t p1_y0, p2_y0, x_before;
    int  active_m;

    p1_in = '0;
    p2_in = '0;
    p1_in.cursor_x = 10'd320;
    p1_in.cursor_y = 9'd100;
    p2_in.cursor_x = 10'd320;
    p2_in.cursor_y = 9'd380;

    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);

    // 1. Frame 1 sanity check: initial stats & spawns
    step_frames(1);
    if (state_pkt.heroes[0].hp !== 14'd3400 || state_pkt.heroes[1].hp !== 14'd2700 ||
        state_pkt.heroes[1].ammo !== 3'd6 || state_pkt.nexus_hp[0] !== 12'd1500) begin
      $display("[FAIL] Initial state mismatch: p1_hp=%0d p2_hp=%0d ammo=%0d",
               state_pkt.heroes[0].hp, state_pkt.heroes[1].hp, state_pkt.heroes[1].ammo);
      errs++;
    end

    // 2. Hero movement test (1P walks North, 2P walks South for 10 frames)
    p1_y0 = state_pkt.heroes[0].y;
    p2_y0 = state_pkt.heroes[1].y;
    p1_in.move_dy = -2'sd1;
    p2_in.move_dy =  2'sd1;
    step_frames(10);
    p1_in.move_dy = 2'sd0;
    p2_in.move_dy = 2'sd0;
    if (state_pkt.heroes[0].y >= p1_y0 || state_pkt.heroes[1].y <= p2_y0) begin
      $display("[FAIL] Hero movement failed: p1_y %0d->%0d, p2_y %0d->%0d",
               p1_y0, state_pkt.heroes[0].y, p2_y0, state_pkt.heroes[1].y);
      errs++;
    end

    // 3. Direction-Only Skill Cast + Yang LMB (0.45s = 27 ticks charge -> ammo 6->5)
    //    Cursor INSIDE the 112 px ring (dx=30, dy=0 -> screen 350, 198): MUST still cast in East direction!
    p2_in.cursor_x = 10'd350;
    p2_in.cursor_y = 9'd198;
    step_frames(1);
    p2_in.mouse_l = 1'b1;
    step_frames(1);
    p2_in.mouse_l = 1'b0;
    if (state_pkt.heroes[1].anim_state !== ANIM_LMB_CHARGE) begin
      $display("[FAIL] Yang did not enter ANIM_LMB_CHARGE from inside aim ring (got %0d)", state_pkt.heroes[1].anim_state);
      errs++;
    end
    step_frames(27);
    if (state_pkt.heroes[1].ammo !== 3'd5) begin
      $display("[FAIL] Yang ammo should be 5 after LMB shot (got %0d)", state_pkt.heroes[1].ammo);
      errs++;
    end

    // 4. Yang SW0-7 Queueing Theory Proactive Reload (72 ticks -> refills to 6)
    p2_in.reload_req = 1'b1;
    step_frames(1);
    p2_in.reload_req = 1'b0;
    if (!state_pkt.heroes[1].reloading) begin
      $display("[FAIL] Yang reload_timer did not start!");
      errs++;
    end
    step_frames(72);
    if (state_pkt.heroes[1].ammo !== 3'd6 || state_pkt.heroes[1].reloading) begin
      $display("[FAIL] Yang reload did not refill to 6 (ammo=%0d reloading=%0b)",
               state_pkt.heroes[1].ammo, state_pkt.heroes[1].reloading);
      errs++;
    end

    // 5. Wang LMB Bus Charge Dash (cursor OUTSIDE 112 px aim circle West -> screen x=60, y=280)
    //    Wang is at (512, 1336), cam_y=1056 -> screen pos = (320, 280). MUST cast West regardless of distance!
    x_before = state_pkt.heroes[0].x;
    p1_in.cursor_x = 10'd60;
    p1_in.cursor_y = 9'd280;
    step_frames(1);
    p1_in.mouse_l = 1'b1;
    step_frames(1);
    p1_in.mouse_l = 1'b0;
    step_frames(20);
    if (state_pkt.heroes[0].x >= x_before || state_pkt.heroes[0].skill_ready_mask[0] !== 1'b0) begin
      $display("[FAIL] Wang LMB dash did not move West or set CD (x %0d->%0d, ready=%0b)",
               x_before, state_pkt.heroes[0].x, state_pkt.heroes[0].skill_ready_mask[0]);
      errs++;
    end

    // 5b. Static check: Cannon & Ranged minion attack ranges strictly < Tower 80 px radius
    if (CANNON_RANGE_PX >= TOWER_RANGE_PX || RANGED_RANGE_PX >= TOWER_RANGE_PX) begin
      $display("[FAIL] Minion range not < Tower range (cannon=%0d ranged=%0d tower=%0d)",
               CANNON_RANGE_PX, RANGED_RANGE_PX, TOWER_RANGE_PX);
      errs++;
    end

    // 6. Advance to 10s (600 total frames) -> verify first wave minions spawn
    step_frames(480);
    active_m = 0;
    for (int i = 0; i < MAX_MINIONS; i++)
      if (state_pkt.minions[i].active) active_m++;
    if (active_m < 12) begin
      $display("[FAIL] Expected >= 12 minions spawned at 10s wave (got %0d)", active_m);
      errs++;
    end else begin
      $display("[INFO] First wave spawned cleanly: %0d active minions at t=%0ds",
               active_m, state_pkt.game_sec);
    end

    if (errs == 0)
      $display("[PASS] tb_game_engine: Movement, Skills, Reload, Wave Spawning verified (0 errors)!");
    else
      $fatal(1, "tb_game_engine failed with %0d errors", errs);

    $finish;
  end

endmodule : tb_game_engine
