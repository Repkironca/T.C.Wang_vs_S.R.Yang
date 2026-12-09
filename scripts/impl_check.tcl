# ============================================================================
# Non-project Vivado Full Implementation Check for BOTH top_master & top_slave
# Target: Digilent Basys 3 (xc7a35tcpg236-1)
# ============================================================================
set part "xc7a35tcpg236-1"
set src_root "C:/Users/Brian/Desktop/sv/final/final.srcs/sources_1/new"
set xdc_file "C:/Users/Brian/Desktop/sv/final/final.srcs/constrs_1/new/basys3_moba.xdc"
set rpt_dir  "C:/Users/Brian/Desktop/sv/final/synth_reports"
file mkdir $rpt_dir

set sv_files [list \
  "$src_root/pkg/game_pkg.sv" \
  "$src_root/pkg/stat_lut.sv" \
  "$src_root/pkg/entity_stat_lut.sv" \
  "$src_root/assets/map_rom.sv" \
  "$src_root/assets/tile_rom.sv" \
  "$src_root/assets/tilemap_renderer.sv" \
  "$src_root/assets/map_tile_rom.sv" \
  "$src_root/assets/sprite_rom.sv" \
  "$src_root/input/jstk2_spi_master.sv" \
  "$src_root/input/ps2_mouse_ctrl.sv" \
  "$src_root/input/sw_reload_det.sv" \
  "$src_root/input/input_controller.sv" \
  "$src_root/comm/uart_tx.sv" \
  "$src_root/comm/uart_rx.sv" \
  "$src_root/comm/pmod_comm_master.sv" \
  "$src_root/comm/pmod_comm_slave.sv" \
  "$src_root/engine/hero_physics.sv" \
  "$src_root/engine/hero_fsm_wang.sv" \
  "$src_root/engine/hero_fsm_yang.sv" \
  "$src_root/engine/proj_aoe_pool.sv" \
  "$src_root/engine/lane_unit_ctrl.sv" \
  "$src_root/engine/boss_vanguard_ctrl.sv" \
  "$src_root/engine/combat_arbiter.sv" \
  "$src_root/engine/game_engine.sv" \
  "$src_root/slave/state_buffer.sv" \
  "$src_root/vga/vga_sync.sv" \
  "$src_root/vga/vga_renderer.sv" \
  "$src_root/ui/seg7_driver.sv" \
  "$src_root/ui/board_ui.sv" \
  "$src_root/ui/top_master.sv" \
  "$src_root/ui/top_slave.sv" \
]

foreach top_mod {top_master top_slave} {
  puts "============================================================"
  puts "  FULL SYNTH + IMPL FOR $top_mod ($part)"
  puts "============================================================"
  read_verilog -sv $sv_files
  read_mem [list "$src_root/assets/map_tiles.mem" "$src_root/assets/tile_rom.mem"]
  read_xdc $xdc_file
  synth_design -top $top_mod -part $part -include_dirs "$src_root/assets"
  opt_design
  report_utilization -hierarchical -hierarchical_depth 3 -file "$rpt_dir/${top_mod}_opt_hier.rpt"
  place_design
  route_design
  report_utilization -file "$rpt_dir/${top_mod}_impl_util.rpt"
  report_utilization -hierarchical -hierarchical_depth 3 -file "$rpt_dir/${top_mod}_impl_hier.rpt"
  report_timing_summary -file "$rpt_dir/${top_mod}_impl_timing.rpt"
  report_drc -file "$rpt_dir/${top_mod}_impl_drc.rpt"
  close_design
}
puts "=== BOTH FULL IMPLEMENTATIONS COMPLETED ==="
