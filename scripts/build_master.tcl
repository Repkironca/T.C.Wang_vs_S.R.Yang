# ============================================================================
# One-Click Bitstream Build Script: Basys 3 #1 MASTER (1P 王廷基)
# Usage: vivado -mode batch -source scripts/build_master.tcl
# ============================================================================
open_project C:/Users/Brian/Desktop/sv/final/final.xpr
set_property top top_master [current_fileset]
update_compile_order -fileset sources_1
reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
file copy -force C:/Users/Brian/Desktop/sv/final/final.runs/impl_1/top_master.bit \
                 C:/Users/Brian/Desktop/sv/final/top_master.bit
puts "=== MASTER BITSTREAM READY: top_master.bit ==="
close_project
