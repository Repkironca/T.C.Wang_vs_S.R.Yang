## ============================================================================
## Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
## File    : basys3_moba.xdc
## Board   : Digilent Basys 3 (Artix-7 xc7a35tcpg236-1)
## Note    : Identical pinout shared by both top_master (1P) and top_slave (2P).
##           Cross-connect Pmod JB1 (pmod_tx) <-> JB2 (pmod_rx) + Common GND!
## ============================================================================

## 100 MHz System Clock
set_property -dict { PACKAGE_PIN W5   IOSTANDARD LVCMOS33 } [get_ports clk]
create_clock -add -name sys_clk_pin -period 10.00 -waveform {0 5} [get_ports clk]

## 25 MHz VGA Pixel-Enable Multicycle Constraint (pix_en pulses every 4 clks = 40 ns)
set_multicycle_path -quiet -setup 4 -to [get_cells -quiet -hierarchical -filter {NAME =~ "*u_vga_*/*_s2_reg*" || NAME =~ "*u_vga_*/*_s3_reg*" || NAME =~ "*u_vga_*/*bcd_r_reg*" || NAME =~ "*u_vga_*/*_hp_q4_r_reg*" || NAME =~ "*u_vga_*/*aim_u*_r_reg*"}]
set_multicycle_path -quiet -hold  3 -to [get_cells -quiet -hierarchical -filter {NAME =~ "*u_vga_*/*_s2_reg*" || NAME =~ "*u_vga_*/*_s3_reg*" || NAME =~ "*u_vga_*/*bcd_r_reg*" || NAME =~ "*u_vga_*/*_hp_q4_r_reg*" || NAME =~ "*u_vga_*/*aim_u*_r_reg*"}]

## 12.5 MHz Game Engine Clock-Enable Multicycle Constraint (eng_ce_r pulses every 8 clks = 80 ns)
## Covers all engine FFs/BRAM gated by eng_ce_r; 100 MHz boundary FFs (eng_div_cnt, eng_ce_r,
## tick_pending_r, state_pkt_ready) remain strictly constrained at 10 ns.
set_multicycle_path -quiet -setup 8 -from [get_cells -quiet -hierarchical -filter {NAME =~ "*u_engine/*" && IS_SEQUENTIAL == 1 && NAME !~ "*eng_div_cnt*" && NAME !~ "*eng_ce_r*" && NAME !~ "*tick_pending_r*" && NAME !~ "*state_pkt_ready*"}] -to [get_cells -quiet -hierarchical -filter {NAME =~ "*u_engine/*" && IS_SEQUENTIAL == 1 && NAME !~ "*eng_div_cnt*" && NAME !~ "*eng_ce_r*" && NAME !~ "*tick_pending_r*" && NAME !~ "*state_pkt_ready*"}]
set_multicycle_path -quiet -hold  7 -from [get_cells -quiet -hierarchical -filter {NAME =~ "*u_engine/*" && IS_SEQUENTIAL == 1 && NAME !~ "*eng_div_cnt*" && NAME !~ "*eng_ce_r*" && NAME !~ "*tick_pending_r*" && NAME !~ "*state_pkt_ready*"}] -to [get_cells -quiet -hierarchical -filter {NAME =~ "*u_engine/*" && IS_SEQUENTIAL == 1 && NAME !~ "*eng_div_cnt*" && NAME !~ "*eng_ce_r*" && NAME !~ "*tick_pending_r*" && NAME !~ "*state_pkt_ready*"}]

## Manual Slide-Switch SW14 & Post-Match Middle-Mouse-Button Restart Async Reset Tree
set_false_path -quiet -from [get_cells -quiet rst_sync2_reg]
set_false_path -quiet -from [get_cells -quiet sw_rst_sync2_reg]

## Configuration Bank Voltage
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]

## Switches (SW0-7: 2P Queueing Reload, SW14: Active-High Reset, SW15: Button Fallback)
set_property -dict { PACKAGE_PIN V17  IOSTANDARD LVCMOS33 } [get_ports {sw[0]}]
set_property -dict { PACKAGE_PIN V16  IOSTANDARD LVCMOS33 } [get_ports {sw[1]}]
set_property -dict { PACKAGE_PIN W16  IOSTANDARD LVCMOS33 } [get_ports {sw[2]}]
set_property -dict { PACKAGE_PIN W17  IOSTANDARD LVCMOS33 } [get_ports {sw[3]}]
set_property -dict { PACKAGE_PIN W15  IOSTANDARD LVCMOS33 } [get_ports {sw[4]}]
set_property -dict { PACKAGE_PIN V15  IOSTANDARD LVCMOS33 } [get_ports {sw[5]}]
set_property -dict { PACKAGE_PIN W14  IOSTANDARD LVCMOS33 } [get_ports {sw[6]}]
set_property -dict { PACKAGE_PIN W13  IOSTANDARD LVCMOS33 } [get_ports {sw[7]}]
set_property -dict { PACKAGE_PIN V2   IOSTANDARD LVCMOS33 } [get_ports {sw[8]}]
set_property -dict { PACKAGE_PIN T3   IOSTANDARD LVCMOS33 } [get_ports {sw[9]}]
set_property -dict { PACKAGE_PIN T2   IOSTANDARD LVCMOS33 } [get_ports {sw[10]}]
set_property -dict { PACKAGE_PIN R3   IOSTANDARD LVCMOS33 } [get_ports {sw[11]}]
set_property -dict { PACKAGE_PIN W2   IOSTANDARD LVCMOS33 } [get_ports {sw[12]}]
set_property -dict { PACKAGE_PIN U1   IOSTANDARD LVCMOS33 } [get_ports {sw[13]}]
set_property -dict { PACKAGE_PIN T1   IOSTANDARD LVCMOS33 } [get_ports {sw[14]}]
set_property -dict { PACKAGE_PIN R2   IOSTANDARD LVCMOS33 } [get_ports {sw[15]}]

## Pushbuttons (Optional JSTK2 Movement/Trigger Fallback when SW15=1)
set_property -dict { PACKAGE_PIN U18  IOSTANDARD LVCMOS33 } [get_ports btnC]
set_property -dict { PACKAGE_PIN T18  IOSTANDARD LVCMOS33 } [get_ports btnU]
set_property -dict { PACKAGE_PIN W19  IOSTANDARD LVCMOS33 } [get_ports btnL]
set_property -dict { PACKAGE_PIN T17  IOSTANDARD LVCMOS33 } [get_ports btnR]
set_property -dict { PACKAGE_PIN U17  IOSTANDARD LVCMOS33 } [get_ports btnD]

## LEDs (2P: LED0-5 Ammo, LED6 Reload, LED7 Armed, LED8-10 Skills, LED15 Link OK)
set_property -dict { PACKAGE_PIN U16  IOSTANDARD LVCMOS33 } [get_ports {led[0]}]
set_property -dict { PACKAGE_PIN E19  IOSTANDARD LVCMOS33 } [get_ports {led[1]}]
set_property -dict { PACKAGE_PIN U19  IOSTANDARD LVCMOS33 } [get_ports {led[2]}]
set_property -dict { PACKAGE_PIN V19  IOSTANDARD LVCMOS33 } [get_ports {led[3]}]
set_property -dict { PACKAGE_PIN W18  IOSTANDARD LVCMOS33 } [get_ports {led[4]}]
set_property -dict { PACKAGE_PIN U15  IOSTANDARD LVCMOS33 } [get_ports {led[5]}]
set_property -dict { PACKAGE_PIN U14  IOSTANDARD LVCMOS33 } [get_ports {led[6]}]
set_property -dict { PACKAGE_PIN V14  IOSTANDARD LVCMOS33 } [get_ports {led[7]}]
set_property -dict { PACKAGE_PIN V13  IOSTANDARD LVCMOS33 } [get_ports {led[8]}]
set_property -dict { PACKAGE_PIN V3   IOSTANDARD LVCMOS33 } [get_ports {led[9]}]
set_property -dict { PACKAGE_PIN W3   IOSTANDARD LVCMOS33 } [get_ports {led[10]}]
set_property -dict { PACKAGE_PIN U3   IOSTANDARD LVCMOS33 } [get_ports {led[11]}]
set_property -dict { PACKAGE_PIN P3   IOSTANDARD LVCMOS33 } [get_ports {led[12]}]
set_property -dict { PACKAGE_PIN N3   IOSTANDARD LVCMOS33 } [get_ports {led[13]}]
set_property -dict { PACKAGE_PIN P1   IOSTANDARD LVCMOS33 } [get_ports {led[14]}]
set_property -dict { PACKAGE_PIN L1   IOSTANDARD LVCMOS33 } [get_ports {led[15]}]

## 7-Segment Display (4-Digit Hero HP)
set_property -dict { PACKAGE_PIN W7   IOSTANDARD LVCMOS33 } [get_ports {seg[0]}]
set_property -dict { PACKAGE_PIN W6   IOSTANDARD LVCMOS33 } [get_ports {seg[1]}]
set_property -dict { PACKAGE_PIN U8   IOSTANDARD LVCMOS33 } [get_ports {seg[2]}]
set_property -dict { PACKAGE_PIN V8   IOSTANDARD LVCMOS33 } [get_ports {seg[3]}]
set_property -dict { PACKAGE_PIN U5   IOSTANDARD LVCMOS33 } [get_ports {seg[4]}]
set_property -dict { PACKAGE_PIN V5   IOSTANDARD LVCMOS33 } [get_ports {seg[5]}]
set_property -dict { PACKAGE_PIN U7   IOSTANDARD LVCMOS33 } [get_ports {seg[6]}]
set_property -dict { PACKAGE_PIN U2   IOSTANDARD LVCMOS33 } [get_ports {an[0]}]
set_property -dict { PACKAGE_PIN U4   IOSTANDARD LVCMOS33 } [get_ports {an[1]}]
set_property -dict { PACKAGE_PIN V4   IOSTANDARD LVCMOS33 } [get_ports {an[2]}]
set_property -dict { PACKAGE_PIN W4   IOSTANDARD LVCMOS33 } [get_ports {an[3]}]

## VGA Connector (640x480 @ 60 Hz)
set_property -dict { PACKAGE_PIN G19  IOSTANDARD LVCMOS33 } [get_ports {vga_r[0]}]
set_property -dict { PACKAGE_PIN H19  IOSTANDARD LVCMOS33 } [get_ports {vga_r[1]}]
set_property -dict { PACKAGE_PIN J19  IOSTANDARD LVCMOS33 } [get_ports {vga_r[2]}]
set_property -dict { PACKAGE_PIN N19  IOSTANDARD LVCMOS33 } [get_ports {vga_r[3]}]
set_property -dict { PACKAGE_PIN J17  IOSTANDARD LVCMOS33 } [get_ports {vga_g[0]}]
set_property -dict { PACKAGE_PIN H17  IOSTANDARD LVCMOS33 } [get_ports {vga_g[1]}]
set_property -dict { PACKAGE_PIN G17  IOSTANDARD LVCMOS33 } [get_ports {vga_g[2]}]
set_property -dict { PACKAGE_PIN D17  IOSTANDARD LVCMOS33 } [get_ports {vga_g[3]}]
set_property -dict { PACKAGE_PIN N18  IOSTANDARD LVCMOS33 } [get_ports {vga_b[0]}]
set_property -dict { PACKAGE_PIN L18  IOSTANDARD LVCMOS33 } [get_ports {vga_b[1]}]
set_property -dict { PACKAGE_PIN K18  IOSTANDARD LVCMOS33 } [get_ports {vga_b[2]}]
set_property -dict { PACKAGE_PIN J18  IOSTANDARD LVCMOS33 } [get_ports {vga_b[3]}]
set_property -dict { PACKAGE_PIN P19  IOSTANDARD LVCMOS33 } [get_ports vga_hsync]
set_property -dict { PACKAGE_PIN R19  IOSTANDARD LVCMOS33 } [get_ports vga_vsync]

## USB-HID (PS/2 Mouse)
set_property -dict { PACKAGE_PIN C17  IOSTANDARD LVCMOS33 PULLUP true } [get_ports ps2_clk]
set_property -dict { PACKAGE_PIN B17  IOSTANDARD LVCMOS33 PULLUP true } [get_ports ps2_data]

## Pmod Header JA -> Pmod JSTK2 (SPI Mode 0: Top Row Pins 1-4)
set_property -dict { PACKAGE_PIN J1   IOSTANDARD LVCMOS33 } [get_ports jstk_cs_n]
set_property -dict { PACKAGE_PIN L2   IOSTANDARD LVCMOS33 } [get_ports jstk_mosi]
set_property -dict { PACKAGE_PIN J2   IOSTANDARD LVCMOS33 } [get_ports jstk_miso]
set_property -dict { PACKAGE_PIN G2   IOSTANDARD LVCMOS33 } [get_ports jstk_sclk]

## Pmod Header JB -> Dual-Board Pmod UART Link (Cross TX<->RX + Connect GND!)
set_property -dict { PACKAGE_PIN A14  IOSTANDARD LVCMOS33 } [get_ports pmod_tx]
set_property -dict { PACKAGE_PIN A16  IOSTANDARD LVCMOS33 PULLUP true } [get_ports pmod_rx]

## Pmod Header JC -> Pmod AMP2 Audio (Top Row Pins 1, 2, 4)
set_property -dict { PACKAGE_PIN K17  IOSTANDARD LVCMOS33 } [get_ports amp_ain]
set_property -dict { PACKAGE_PIN M18  IOSTANDARD LVCMOS33 } [get_ports amp_gain]
set_property -dict { PACKAGE_PIN P18  IOSTANDARD LVCMOS33 } [get_ports amp_shutd_n]
