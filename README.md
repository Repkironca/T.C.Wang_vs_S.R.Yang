# 王廷基大戰楊舜仁 — Basys 3 雙板 FPGA MOBA 對戰遊戲

> **課程專題**：硬體設計期末專題（第 1 組（組名「第 13 組」）：高全懋 `114062308`、蘇昱亘 `114062212`）  
> **目標硬體**：2 × Digilent Basys 3（Xilinx Artix-7 `xc7a35tcpg236-1`）  
> **開發工具**：Xilinx Vivado 2022.1（SystemVerilog-2012）

一套完全以 **純 SystemVerilog RTL** 實作於兩塊 Digilent Basys 3 FPGA 開發板上的即時 1v1 雙路 MOBA 遊戲。  
Master 板（1P 王廷基）負責權威 60 Hz 遊戲引擎運算與畫面渲染，透過 Pmod JB 1 Mbps 全雙工 UART 與 Slave 板（2P 楊舜仁）同步 238-Byte 世界狀態與 7-Byte 玩家輸入，雙螢幕獨立輸出 640×480 @ 60 Hz VGA 視角。

![地圖預覽](docs/map_preview.png)

---

## 核心特色

- **雙板權威架構（Master / Slave）**：
  - Master（`top_master`）內建 12.5 MHz 時分多工 `game_engine` 微狀態機，單一 `combat_arbiter` 結算傷害、護盾、免傷與脆弱效果，確保雙板狀態零分歧。
  - Slave（`top_slave`）透過 `state_buffer` 雙緩衝於 VSync 無撕裂更新畫面，並融合本地 0 延遲 2P 滑鼠準星。
- **雙英雄完整技能組與 32 方向精準瞄準**：
  - 全指向技能採用 32 方向角（`dir32`）與 `140 px` 統一射程，搭配半透明亮青色長條箭頭＋發光中軸菱形矛尖指示器（任意游標距離皆可依方向施放）。
  - **1P 王廷基（近戰坦克／開戰）**：
    - 普攻三環強化（附帶 4% 最大生命傷害與減少 LMB 冷卻）
    - **LMB 匯流排衝撞**：沿指向箭頭突進 `140 px`，對敵方英雄、小兵、野怪與先鋒造成傷害與 **0.75 秒擊飛／暈眩**
    - **RMB 計算機解構（Lv.4 解鎖）**：獲得最大生命 10% 護盾與周身持續灼燒光環
    - **MMB 停機**：範圍暈眩 0.6 秒並附加 3.0 秒致盲（敵方視野縮至 `90 px` 黑屏遮罩）
  - **2P 楊舜仁（遠程射手／機動）**：
    - 普攻自動索敵遠程射擊
    - **LMB 新官上任**：6 發彈匣（顯示於板載 `LED0–5`），0.45 秒定身預警紅線後射出穿透彈（附帶緩速與脆弱）
    - **排隊理論換彈**：將板載 `SW0–SW7` 全撥上再全撥下觸發主動換彈
    - **RMB 指數退避（Lv.4 解鎖）**：射出強緩速彈並反向跨石塊後跳 `140 px`＋移速加成
    - **MMB 舜人**：朝游標方向跨石塊瞬移 `160 px`
- **完整 MOBA 地圖機制與視覺回饋**：
  - 採用 `map_toolkit` BRAM TileMap（`64×96` 格、16×16 px/格，`1024×1536` 世界座標），畫面與物理碰撞共用相同 `.mem` 來源。
  - **左上角陣營視野小地圖**：共用雙埠 BRAM 實地形與 VBlank 管線化戰爭迷霧，即時聯集「我方小兵攻擊範圍 ＋ 我方英雄 5 格圓 ＋ 我方防禦塔／主堡攻擊範圍 − 未進入草叢視野」，且**雙方所有存活防禦塔與主堡常駐顯示**。
  - **草叢隱形規則**：進入草叢立即隱身，不被小兵與防禦塔鎖定、對手畫面與小地圖皆不可見；僅當對手進入同草叢或我方對敵方造成傷害時顯形（離開再進入即可重新隱身）。
  - **道路中線兵線與防禦塔仇恨**：雙路小兵與先鋒嚴格沿 8 路點道路正中心推進（不穿牆、不斜切）；防禦塔（5 格圓形射程）優先攻擊小兵，僅在我方英雄傷害敵方英雄時轉移仇恨；炮車與遠程小兵射程皆小於防禦塔。
  - **戰鬥 HUD**：等比例 `實際血量 / 當前等級最大血量` 血條、雙英雄等級徽章（Lv.1–15）、擊中飄字紅字扣血量、螢幕上方中央「目前攻擊目標資訊面板（名稱＋血條＋實血/滿血數字）」、勝負橫幅與賽後按**滑鼠中鍵**一鍵重置對局。

---

## 專案目錄結構

```text
.
├── final.xpr                        # Vivado 2022.1 專案檔
├── final.srcs/
│   ├── constrs_1/new/
│   │   └── basys3_moba.xdc          # Master / Slave 共用腳位與時序約束
│   ├── sources_1/new/
│   │   ├── pkg/                     # game_pkg.sv, stat_lut.sv, entity_stat_lut.sv
│   │   ├── assets/                  # map_rom/tile_rom/tilemap_renderer, map_tile_rom, sprite_rom, *.mem
│   │   ├── input/                   # jstk2_spi_master, ps2_mouse_ctrl, sw_reload_det, input_controller
│   │   ├── comm/                    # uart_tx/rx, pmod_comm_master, pmod_comm_slave
│   │   ├── engine/                  # game_engine, hero_physics, hero_fsm_wang/yang, lane_unit_ctrl,
│   │   │                            # boss_vanguard_ctrl, proj_aoe_pool, combat_arbiter
│   │   ├── slave/                   # state_buffer.sv
│   │   ├── vga/                     # vga_sync.sv, vga_renderer.sv
│   │   └── ui/                      # top_master.sv, top_slave.sv, board_ui.sv, seg7_driver.sv
│   └── sim_1/new/                   # tb_stat_lut, tb_pmod_comm, tb_game_engine, tb_combat_e2e
├── map_toolkit/                     # Tiled (.tmx) 地圖原始檔與 mapkit.py 轉換工具
├── scripts/                         # Vivado 批次建置與驗證腳本 (build_master/slave, impl_check)
├── docs/                            # 詳細腳位架構與數值查表文件
└── synth_reports/                   # Vivado 2022.1 實作資源、時序與 DRC 報告
```

---

## 硬體接線與操作說明

`top_master` 與 `top_slave` 共用同一份約束檔 [`basys3_moba.xdc`](final.srcs/constrs_1/new/basys3_moba.xdc)：

| 介面 / 按鍵 | Master 板（1P 王廷基） | Slave 板（2P 楊舜仁） |
| :--- | :--- | :--- |
| **VGA 輸出** | 接 1P 螢幕（640×480 @ 60 Hz） | 接 2P 螢幕（640×480 @ 60 Hz） |
| **USB-HID** | 接 1P 有線 USB 滑鼠（左/右/中鍵施放技能） | 接 2P 有線 USB 滑鼠（左/右/中鍵施放技能） |
| **Pmod JA (Pin 1–4)** | Pmod JSTK2（搖桿移動＋扳機普攻） | Pmod JSTK2（搖桿移動＋扳機普攻） |
| **Pmod JB（雙板對接）** | `JB1 (TX)` → Slave `JB2 (RX)`<br>`JB2 (RX)` ← Slave `JB1 (TX)`<br>`JB5 (GND)` ↔ Slave `JB5 (GND)` | TX / RX 交叉連接，**務必共地 GND** |
| **Pmod JC (Pin 1,2,4)** | Pmod AMP2 音效模組（選配） | 保留相容（可不接） |
| **SW0–SW7** | 未使用 | 2P「排隊理論」換彈（全撥上再全撥下） |
| **SW14** | 撥上 = 硬體重置（含重新初始化滑鼠） | 撥上 = 重置本地狀態 |
| **SW15** | 撥上 = 板載按鈕備案（`btnU/D/L/R` 移動、`btnC` 普攻，免 JSTK2 可單板測試） | 同左 |
| **賽後重置** | 分出勝負後按**滑鼠中鍵**立即重開新局（不中斷滑鼠連線） | 由 Master 同步重置 |
| **7-Segment / LED** | 7-Seg 顯示 1P 即時血量；`LED0–2` 技能就緒、`LED11–13` 滑鼠三鍵、`LED15` 雙板連線 | 7-Seg 顯示 2P 即時血量；`LED0–5` 6 發彈匣、`LED6` 換彈、`LED7` 全撥上、`LED8–10` 技能就緒、`LED15` 雙板連線 |

---

## Vivado 建置與燒錄方式

### 方法 A：使用 Vivado GUI
1. 以 Vivado 2022.1（或更新版本）開啟 `final.xpr`。
2. **燒錄 Master 板（1P）**：確認 `top_master` 為 Top Module → 點擊 **`Generate Bitstream`** → 透過 Hardware Manager 燒錄至 Basys 3 #1。
3. **燒錄 Slave 板（2P）**：在 Sources 視窗對 `top_slave.sv` 按右鍵 → **`Set as Top`** → 點擊 **`Generate Bitstream`** → 燒錄至 Basys 3 #2。

### 方法 B：使用批次 Tcl 腳本
```powershell
vivado -mode batch -source scripts/build_master.tcl
vivado -mode batch -source scripts/build_slave.tcl
```

---

## 驗證與 FPGA 資源實測（Vivado 2022.1）

### 模擬測試（xsim，全部 0 錯誤通過）
- `tb_stat_lut.sv`：驗證封包對齊（7B Input / 238B State）、固定點轉換與雙英雄 Lv.1–15／隨分鐘成長 LUT。
- `tb_pmod_comm.sv`：驗證全雙工 Pmod UART 收發、XOR 校驗與 `state_buffer` 雙緩衝。
- `tb_game_engine.sv`：驗證 8 向移動、地圖石塊碰撞、任意距離 32 方向施放技能、換彈與兵線生成。
- `tb_combat_e2e.sv`：端對端驗證減傷護盾公式、防禦塔小兵優先與仇恨轉移、王廷基 LMB 擊飛小兵、致盲打斷、Boss 召喚先鋒與主堡勝負判定。

### 布局繞線後資源與時序（Artix-7 `xc7a35tcpg236-1`，100 MHz）

| 實測項目（Post-Route） | `top_master`（1P 王廷基） | `top_slave`（2P 楊舜仁） | Basys 3 上限 |
| :--- | :---: | :---: | :---: |
| **Slice LUTs** | **19,820 (95.29%)** | **6,146 (29.55%)** | 20,800 |
| **Slice Registers (FFs)** | **8,808 (21.17%)** | **7,568 (18.19%)** | 41,600 |
| **Latches** | **0** | **0** | 0 |
| **Block RAM (BRAM36)** | **4.5 (9.00%)** | **3.5 (7.00%)** | 50 |
| **DSP48E1** | **8 (8.89%)** | **2 (2.22%)** | 90 |
| **WNS / WHS (100 MHz)** | **+0.823 ns / +0.026 ns** | **+1.862 ns / +0.015 ns** | ≥ 0 ns |
| **Failing Endpoints / DRC Errors** | **0 / 0** | **0 / 0** | 0 / 0 |

更多架構細節與數值表請參考 [`docs/architecture_and_pins.md`](docs/architecture_and_pins.md) 與 [`docs/game_pkg_stat_lut.md`](docs/game_pkg_stat_lut.md)。
