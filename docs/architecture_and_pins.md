# 王廷基大戰楊舜仁 — Basys 3 雙板 FPGA MOBA 專案文件

> **組別**：第 13 組（高全懋 114062308、蘇昱亘 114062212）  
> **目標開發板**：2 × Digilent Basys 3 (`xc7a35tcpg236-1`)  
> **開發環境**：Xilinx Vivado 2022.1+ (SystemVerilog-2012)

---

## 1. 模組目錄與分工對照

| Block 歸屬 | 檔案路徑 (`final.srcs/sources_1/new/`) | 功能說明 |
| :--- | :--- | :--- |
| **Global Package** | `pkg/game_pkg.sv` | 共用固定點 Q12.4 型別、60 Hz 規則常數、列舉、引擎 struct、雙板封包 (`input_pkt_t` 7B / `game_state_pkt_t` 233B) |
| **Global Package** | `pkg/stat_lut.sv` | 雙英雄 Lv.1–15 血量、回血、技能傷害/CD、預先計算百分比護盾與回血、升級經驗與復活時間純組合查表 |
| **Global Package** | `pkg/entity_stat_lut.sv` | 隨分鐘成長的小兵／dyy Boss／dyy 先鋒數值與高為元連擊遞增傷查表 |
| **BRAM ROM Assets** | `assets/map_rom.sv`, `assets/tile_rom.sv`, `assets/tilemap_renderer.sv`, `assets/map_tile_rom.sv`, `assets/map_tiles.mem`, `assets/tile_rom.mem` | 整合 `map_toolkit` 的 8 字形雙路 `64×96` BRAM 地圖（`map_tiles.mem` + `tile_rom.mem`）：VGA 以 3 級管線繪製、Game Engine 共用單顆雙埠 BRAM 碰撞／草叢／溫泉判定（修改 Tiled `map_toolkit/moba_map.tmx` 後重跑 `mapkit.py` 覆蓋 `.mem` 即可同步更新畫面與物理） |
| **BRAM ROM Assets** | `assets/sprite_rom.sv` | 16×16 調色盤索引 Sprite 與 RGB444 調色盤（支援 1P 藍／2P 紅隊色切換） |
| **Input Controller** | `input/jstk2_spi_master.sv` | Pmod JSTK2 SPI Mode 0 Master（1 MHz SCLK、10-bit X/Y Deadzone 轉 8 向向量、Trigger 去彈跳，另支援 `SW15=1` 切換板載按鈕備案） |
| **Input Controller** | `input/ps2_mouse_ctrl.sv` | USB-HID PS/2 滑鼠控制器（上電送 `0xF4`、2-FF CDC、解析 ΔX/ΔY 與左/右/中鍵、維護 640×480 游標） |
| **Input Controller** | `input/sw_reload_det.sv` | 2P `SW0–SW7`「排隊理論」換彈手勢偵測（全撥上 `8'hFF` 再全撥下 `8'h00` 觸發換彈） |
| **Input Controller** | `input/input_controller.sv` | 整合 JSTK2 + PS/2 Mouse + SW0–7 輸出 `player_input_t` |
| **Pmod Comm** | `comm/uart_tx.sv`, `comm/uart_rx.sv` | 1 Mbps 8N1 UART 收發器（RX 內建 2-FF CDC 跨時脈同步） |
| **Pmod Comm** | `comm/pmod_comm_master.sv`, `comm/pmod_comm_slave.sv` | Shift-Register 封包序列化與解包（含 `0xA5`/`0x5A` Sync Byte 與 XOR Checksum 校驗） |
| **Game Engine** | `engine/hero_physics.sv` | 8 向移動、緩速／加速、石塊滑牆碰撞、匯流排衝撞突進、指數退避跨薄石塊後跳、舜人跨石塊瞬移與牆內落點修正、7 草叢偵測、溫泉判定 |
| **Game Engine** | `engine/hero_fsm_wang.sv` | 1P 王廷基技能 FSM（平 A 三環強化減 CD、匯流排衝撞、計算機解構、停機致盲暈眩） |
| **Game Engine** | `engine/hero_fsm_yang.sv` | 2P 楊舜仁技能 FSM（平 A、新官上任 6 發蓄力預警線穿透彈、排隊理論換彈、指數退避、舜人） |
| **Game Engine** | `engine/proj_aoe_pool.sv` | 12 飛行物池 + 4 AoE 範圍區更新、牆體阻擋與實體碰撞事件產生 |
| **Game Engine** | `engine/lane_unit_ctrl.sv` | 雙路小兵路徑與索敵攻擊、4 座高為元防禦塔仇恨與遞增傷 |
| **Game Engine** | `engine/boss_vanguard_ctrl.sv` | dyy Boss（2:00 重生、脫戰回血、第 3 擊震地）與 dyy 先鋒右路推進 AI |
| **Game Engine** | `engine/combat_arbiter.sv` | 單一傷害與護盾／免傷／脆弱結算管線（整合於 `game_engine.sv` 單一寫入端） |
| **Game Engine** | `engine/game_engine.sv` | Master 60 Hz 總控引擎（內建 12.5 MHz `eng_ce_r` 降頻致能 + 時分多工 micro-FSM 約 8 μs/frame 完成全場更新與 233B 封包打包） |
| **State Buffer** | `slave/state_buffer.sv` | Slave 雙緩衝鎖存 60 Hz 封包（於 VSync 切換避免撕裂）、合併本地 2P 0 延遲游標、擷取 HP/Ammo/Blind |
| **VGA Renderer** | `vga/vga_sync.sv`, `vga/vga_renderer.sv` | 640×480 @ 60 Hz 時序、英雄跟隨視角、TileMap + Sprite + HUD + 草叢隱形 + 楊舜仁預警線 + 停機 90 px 黑屏遮罩 |
| **Board UI & Top** | `ui/seg7_driver.sv`, `ui/board_ui.sv`, `ui/top_master.sv`, `ui/top_slave.sv` | 四位數 7-Seg 血量（Double-Dabble 無除法器）、LED0–5 彈匣與狀態燈、Pmod AMP2 PWM 音效、雙板頂層整合 |

---

## 2. 兩塊 Basys 3 燒錄與接線步驟

### 2.1 在 Vivado 產生 Master 與 Slave Bitstream
`top_master` 與 `top_slave` 共用同一份腳位約束檔 `final.srcs/constrs_1/new/basys3_moba.xdc`：
1. **燒錄 1P 板（Master · 王廷基）**：在 Vivado Sources 視窗對 `top_master` 按右鍵 → **Set as Top** → Run Synthesis / Implementation / Generate Bitstream → 燒錄至 Basys 3 #1。
2. **燒錄 2P 板（Slave · 楊舜仁）**：在 Vivado Sources 視窗對 `top_slave` 按右鍵 → **Set as Top** → Generate Bitstream → 燒錄至 Basys 3 #2。

### 2.2 實體外設接線表

| 腳位 / 介面 | Master 板 (1P 王廷基) | Slave 板 (2P 楊舜仁) |
| :--- | :--- | :--- |
| **VGA 輸出** | 接 1P 螢幕（VGA 轉 HDMI） | 接 2P 螢幕（VGA 轉 HDMI） |
| **USB-HID** | 接 1P 有線 USB 滑鼠 | 接 2P 有線 USB 滑鼠 |
| **Pmod JA (上排 Pin 1–4)** | 插 1P Pmod JSTK2 | 插 2P Pmod JSTK2 |
| **Pmod JB (杜邦線雙板互連)** | `JB1 (TX)` → Slave `JB2 (RX)`<br>`JB2 (RX)` ← Slave `JB1 (TX)`<br>`JB5 (GND)` ↔ Slave `JB5 (GND)` | 同左（TX/RX 交叉、務必共地 GND！） |
| **Pmod JC (上排 Pin 1,2,4)** | 插 Pmod AMP2 + 3.5mm 小喇叭 | 不必接（保留腳位相容） |
| **SW0–SW7** | 未使用 | 2P「排隊理論」換彈（全撥上再全撥下） |
| **SW14** | 撥上 = 重置對局（Active-High Reset） | 撥上 = 重置本地狀態 |
| **SW15** | 撥上 = 啟用板載 BTNU/D/L/R/C 備案操控（免 JSTK2 可直接測試！） | 同左 |
| **LED0–15** | `LED0–2` LMB/RMB/MMB 就緒、`LED4` Boss 存活、`LED15` 雙板連線正常 | `LED0–5` 6 發彈匣、`LED6` 換彈閃爍、`LED7` SW0–7 已全上、`LED8–10` 技能就緒、`LED11` 致盲警告、`LED15` 雙板連線正常 |
| **4-Digit 7-Seg** | 1P 王廷基即時血量 | 2P 楊舜仁即時血量 |

---

## 3. Testbench 與 Vivado 2022.1 驗證清單

位於 `final.srcs/sim_1/new/`（皆通過 `xvlog --sv` 0 警告、`xsim` 0 錯誤與 Vivado `check_syntax` 0 警告）：
- `tb_stat_lut.sv`：驗證 `game_pkg` 封包位元對齊、固定點轉換、雙英雄 Lv.1–15 全屬性與 0–31 分鐘非英雄成長表。
- `tb_pmod_comm.sv`：Master ↔ Slave 全雙工 7B Input + 233B State UART 封包收發、XOR Checksum 校驗與 `state_buffer` 本地游標合併驗證。
- `tb_game_engine.sv`：多幀推進驗證英雄 8 向移動、`map_tiles.mem` 石塊碰撞、楊舜仁蓄力射擊與 SW0–7 換彈、王廷基匯流排衝撞突進、以及 10s 首波雙路出兵。
- `tb_combat_e2e.sv`：端對端驗證 `combat_arbiter` 減傷／護盾／脆弱公式、王廷基停機致盲暈眩打斷楊舜仁蓄力、擊殺經驗升級與復活、dyy Boss 擊殺召喚先鋒、以及摧毀主堡觸發勝利。

### 一鍵建置腳本 (`scripts/`) 與 Vivado 2022.1 完整 Implementation 實測結果
- `scripts/build_master.tcl`：於 Vivado 批次模式編譯並輸出 `top_master.bit`
- `scripts/build_slave.tcl`：於 Vivado 批次模式編譯並輸出 `top_slave.bit`
- `scripts/impl_check.tcl`：非專案模式執行雙板完整 Synthesis + Implementation (`opt_design` / `place_design` / `route_design`) 並輸出報告至 `synth_reports/`

| 實測指標 (`xc7a35tcpg236-1` Routed) | `top_master` (1P 王廷基) | `top_slave` (2P 楊舜仁) | Basys 3 上限 |
| :--- | :---: | :---: | :---: |
| **Slice LUTs** | **18,632 (89.58%)** | **3,462 (16.64%)** | 20,800 |
| **Slice Registers (FFs)** | **8,305 (19.96%)** | **5,734 (13.78%)** | 41,600 |
| **Latches** | **0** | **0** | 0 |
| **Block RAM (BRAM36)** | **3.5 (7.00%)** | **2.5 (5.00%)** | 50 |
| **DSP48E1** | **8 (8.89%)** | **2 (2.22%)** | 90 |
| **WNS / WHS** | **+1.396 ns / +0.033 ns (MET)** | **+2.470 ns / +0.019 ns (MET)** | ≥ 0 ns |
| **DRC Errors / Unrouted Nets** | **0 / 0** | **0 / 0** | 0 / 0 |
