# `game_pkg` & `stat_lut` 介面說明文件

> 對應分工項目：`Global Package — game_pkg & stat_lut`（負責人：高全懋）  
> 適用工具：Xilinx Vivado 2022.1+ (SystemVerilog-2012)  
> 檔案位置：
> - `final.srcs/sources_1/new/pkg/game_pkg.sv`：全專案共用常數、固定點格式、32 方向角查表、列舉、引擎內部 struct、雙板 Pmod 封包格式
> - `final.srcs/sources_1/new/pkg/stat_lut.sv`：雙英雄 Lv.1–15 屬性／技能冷卻／升級經驗／復活時間純組合查表
> - `final.srcs/sources_1/new/pkg/entity_stat_lut.sv`：隨遊戲分鐘數成長的小兵／dyy Boss／dyy 先鋒數值與高為元遞增傷害查表
> - `final.srcs/sim_1/new/tb_stat_lut.sv`：全數值與封包位寬自動驗證 Testbench

---

## 1. `game_pkg.sv` 快速導覽

為確保 Vivado 2022.1 完整相容，在模組埠口宣告處使用 `game_pkg::` 明確前綴，並在模組內部第一行匯入 `import game_pkg::*;`：

```systemverilog
module my_module (
  input  game_pkg::hero_state_t hero_in,
  ...
);
  import game_pkg::*;
  ...
endmodule
```

### 1.1 座標、距離與方向輔助函式
- `px_t` (`logic [11:0]`): 無號整數像素座標（`0..4095`，地圖固定為 `64×96` tiles × `16 px` = `1024×1536 px`，對齊 `map_toolkit/map_params.svh`）。
- `fp_px_t` (`logic [15:0]`): **Q12.4** 無號固定點座標（`[15:4]` 為整數像素，`[3:0]` 為 `1/16 px` 子像素），供 `Hero Physics`、`Minions` 與 `Projectile` 處理小數移速。
- 轉換與距離函式（全可合成、零 DSP）：
  - `fp_to_px(fp_px_t)`、`px_to_fp(px_t)`
  - `in_range(...)`、`approx_dist(...)`（低 LUT 切比雪夫距離）
  - `oct_dist(...)`、`in_circle(...)`（`max + 3/8·min` 圓形距離近似，用於防禦塔 5 格圓 `80 px`、主堡 6 格圓 `96 px`、小兵射程與技能圓環）
- **32 方向精準瞄準 LUT（11.25° / 階）**：
  - `vec_to_dir32(spx_t dx, spx_t dy)` → 輸出 5-bit 方向角 `0..31`（純移位加法比較，最大角度誤差 ≤ 6.2°）。
  - `dir32_cos_q5(logic [4:0])` / `dir32_sin_q5(logic [4:0])` → 輸出 Q1.5 有號單位向量（`-32..+32`），由引擎（王廷基衝撞、楊舜仁技能、飛行物速度）與 `vga_renderer` 指向箭頭共用。
- **時間基準**：`TICK_HZ = 60`（所有技能 CD、Buff/Debuff、復活與重生常數皆換算為 60 Hz ticks）。

### 1.2 核心遊戲規則常數摘要
- **固定指向射程**：`AIM_RING_RADIUS_PX = 140 px`，對齊王廷基 LMB `WANG_LMB_DIST_PX = 140 px`（`14 ticks × 10 px/f`）與楊舜仁 RMB 後跳 `140 px`（楊舜仁 MMB 瞬移 `160 px`）。
- **防禦塔與主堡**：
  - 高為元防禦塔：血量 `4500`、圓形攻擊範圍 **`80 px`（5 格）**、攻速 `1.0s`、對小兵 `220`、對英雄連擊遞增 `400 / 560 / 720 / 880`。
  - 主堡防禦砲：血量 `1500`、圓形攻擊範圍 **`96 px`（6 格）**、攻速 `0.9s`、對小兵 `260`、對英雄額外 `+100`（`500 / 660 / 820 / 980`）。
- **小兵射程（皆嚴格小於防禦塔 80 px）**：近戰 `32 px`（2 格）、遠程 `56 px`（3.5 格）、炮車 `64 px`（4 格）。
- **草叢分區**：`calc_bush_id(tid, col, row)` 依 `T_BUSH` 與區域座標分配 7 塊獨立草叢 ID（`1..7`），支援同草叢顯形與小地圖草叢迷霧。

### 1.3 核心 Struct 與雙板封包對照

| Struct 名稱 | 產生端 (Producer) | 消費端 (Consumer) | 說明 |
| :--- | :--- | :--- | :--- |
| `player_input_t` | `Input Controller` (1P 本地 / 2P 解包) | `Hero Physics`, `Hero Skill FSM` | 統一的 1P/2P 操作格式（八向 `move_dx/dy`、游標、Trigger、三鍵、SW0–7 換彈） |
| `hero_stats_t` | `stat_lut` | `Hero Skill FSM`, `Combat Arbiter`, `VGA Renderer` | Lv.1–15 屬性、CD、預先算好的百分比護盾/回血、升級所需經驗、擊殺經驗、復活秒數 |
| `minion_stats_t` | `entity_stat_lut` | `Lane Unit Ctrl`, `Game Engine` | 依遊戲分鐘數查得之近戰／遠程／砲車血量、攻擊力、對塔傷害、經驗值 |
| `hero_state_t` | `Game Engine` (Master) | `Hero Physics`, `Skill FSM`, `Combat Arbiter`, `Pmod TX` | Master 端完整英雄狀態（座標、血盾、等級經驗、CD、彈匣、狀態異常、草叢 ID） |
| `minion_state_t` / `tower_state_t` / `nexus_state_t` / `boss_state_t` / `vanguard_state_t` | `Game Engine` (Master) | `Lane Unit Ctrl`, `Boss/Vanguard Ctrl`, `Combat Arbiter`, `Pmod TX` | Master 端小兵（上限 16，含 3-bit 擊飛計時器）、4 座高為元、雙主堡（含防禦砲狀態）、dyy Boss 與先鋒 |
| `proj_state_t` / `aoe_state_t` | `Projectile & AoE Pool` | `Combat Arbiter`, `Pmod TX`, `VGA Renderer` | 飛行物池（上限 **8**，含 `hit_hero_mask` 與 5-bit `dir_angle`）與範圍技能區（上限 4） |
| `dmg_popup_net_t` / `target_hud_t` | `Game Engine` (Master) | `VGA Renderer` (Master & Slave) | 3 組浮動紅字傷害飄血 (`5B`×3) ＋ 雙玩家各自頂部中央被攻擊目標資訊面板 (`5B`×2) |
| `input_pkt_t` | `2P Input Controller` → `Slave Pmod TX` | `Master Pmod RX` | **7 bytes (56 bits)**，含 `8'hA5` Sync Byte 與 XOR Checksum |
| `game_state_pkt_t` | `Master Pmod TX` | `Slave Pmod RX` → `State Buffer` | **238 bytes (1904 bits)**，60 Hz 下僅需 ~14.3 KB/s（1 Mbps UART 僅佔 ~14.3% 頻寬），含 `8'h5A` Sync Byte 與 XOR Checksum |

> **註（Slave 端省頻寬設計）**：`game_state_pkt_t` 僅傳送渲染與 Board UI 必要欄位（並內含 `bush_id`、`revealed`、`knocked_up`、`target_hud`、`dmg_popups`）；靜態座標（4 座防禦塔、2 個補包、主堡）直接引用 `game_pkg` 常數，雙英雄 `max_hp` 於 Master / Slave 兩端 `vga_renderer` 皆直接實例化 `stat_lut` 以 4-bit `level` 即時查表取得。

---

## 2. `stat_lut` 腳位說明

純組合邏輯查表（0 clock 延遲、無除法器），可直接在各模組內分別實例化查詢 1P 與 2P。

### 腳位表
| Port | Direction | Type | 說明 |
| :--- | :--- | :--- | :--- |
| `hero_id` | `input` | `hero_id_e` | `HERO_WANG` (`1'b0` = 1P 王廷基) 或 `HERO_YANG` (`1'b1` = 2P 楊舜仁) |
| `level` | `input` | `level_t` (`[3:0]`) | 英雄等級 `1..15`（若輸入 `0` 會自動鉗制為 `1`） |
| `stats` | `output` | `hero_stats_t` | 輸出完整屬性 struct（含 `max_hp`, `hp_regen_ps`, `aa_dmg`, `lmb_dmg`, `lmb_cd_ticks`, `rmb_unlocked`, `rmb_dmg`, `rmb_cd_ticks`, `mmb_cd_ticks`, `wang_pct4_hp`, `wang_shield_hp`, `wang_burn_minion_dmg`, `fountain_heal_ps`, `medpack_heal`, `boss_kill_heal`, `exp_to_next`, `kill_exp_reward`, `respawn_ticks`） |

### 使用範例
```systemverilog
hero_stats_t p1_stats, p2_stats;

stat_lut u_p1_stat_lut (
  .hero_id (HERO_WANG),
  .level   (hero_1p.level),
  .stats   (p1_stats)
);

stat_lut u_p2_stat_lut (
  .hero_id (HERO_YANG),
  .level   (hero_2p.level),
  .stats   (p2_stats)
);
```

---

## 3. `entity_stat_lut` 腳位說明

供 `game_engine` 查詢隨時間成長的小兵／Boss／先鋒數值與防禦塔連擊增傷。

| Port | Direction | Type | 說明 |
| :--- | :--- | :--- | :--- |
| `game_min` | `input` | `game_min_t` (`[4:0]`) | 目前對局已過分鐘數（內部自動鉗制於上限 30 分鐘，避免 14-bit `hp_t` 溢位） |
| `minion_type` | `input` | `minion_type_e` | `MINION_MELEE` / `MINION_RANGED` / `MINION_CANNON` |
| `tower_ramp_stack` | `input` | `logic [1:0]` | 高為元對英雄連續命中層數 `0..3` |
| `minion_stats` | `output` | `minion_stats_t` | 小兵最大血量、普攻傷害、對塔傷害（砲車已算好 1.5×）、攻速 ticks、射程、被動/尾刀經驗 |
| `boss_max_hp` | `output` | `hp_t` | dyy Boss 最大生命（`4200 + 400 × min`） |
| `vanguard_max_hp` | `output` | `hp_t` | dyy 先鋒最大生命（`2600 + 200 × min`） |
| `tower_hero_dmg` | `output` | `dmg_t` | 高為元對英雄傷害：`400 / 560 / 720 / 880`（主堡於 `lane_unit_ctrl` 再加 `NEXUS_HERO_BONUS_DMG = 100`） |

---

## 4. 實作細節與規格確認備忘

1. **楊舜仁彈匣數量**：以系統架構圖（`LED0–5 Ammo`）與規則規格為準定義 `YANG_MAG_SIZE = 3'd6`，搭配 `SW0–SW7` 排隊理論換彈。
2. **楊舜仁左鍵冷卻分級**：4 段 CD（`1.8 / 1.6 / 1.4 / 1.2s`）對應 `Lv.1–3: 1.8s`、`Lv.4–7: 1.6s`、`Lv.8–11: 1.4s`、`Lv.12–15: 1.2s`。
3. **Lv.1–15 升級經驗曲線**：平滑曲線 `180, 240, 300, ..., 900, 980`（累計 8000 EXP 滿等；Lv.1→4 累計 720 EXP，配合每 25s 出兵約於 1:50–2:00 升 4 等解鎖右鍵，對齊 2:00 dyy Boss 生成）。
4. **地圖尺寸與靜態座標**：已全面同步至 `map_toolkit` 帶外框版本 `map_tiles.mem`（`64×96` tiles = `1024×1536 px`，1P 主堡 `(512, 1432)`、2P 主堡 `(512, 104)`、4 座高為元 `(160/832, 984/552)`、Boss `(944, 768)`、2 個補包 `(128/512, 768)`）。
