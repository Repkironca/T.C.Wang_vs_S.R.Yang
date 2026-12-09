# `game_pkg` & `stat_lut` 介面說明文件

> 對應分工項目：`Global Package — game_pkg & stat_lut`（負責人：高全懋）  
> 適用工具：Xilinx Vivado 2022.1+ (SystemVerilog-2012)  
> 檔案位置：
> - `rtl/pkg/game_pkg.sv`：全專案共用常數、固定點格式、列舉、引擎內部 struct、雙板 Pmod 封包格式
> - `rtl/pkg/stat_lut.sv`：雙英雄 Lv.1–15 屬性／技能冷卻／升級經驗／復活時間純組合查表
> - `rtl/pkg/entity_stat_lut.sv`：隨遊戲分鐘數成長的小兵／dyy Boss／dyy 先鋒數值與高為元遞增傷害查表
> - `sim/tb_stat_lut.sv`：全數值與封包位寬自動驗證 Testbench

---

## 1. `game_pkg.sv` 快速導覽

在任何 SystemVerilog 模組開頭直接匯入即可使用所有型別與常數：

```systemverilog
module my_module
  import game_pkg::*;
(
  ...
);
```

### 1.1 座標與固定點型別
- `px_t` (`logic [11:0]`): 無號整數像素座標（`0..4095`，預設地圖 `64×96` tiles × `16 px` = `1024×1536 px`，可依實際 `Map Tile` 規格修改 `MAP_COLS / MAP_ROWS`）。
- `fp_px_t` (`logic [15:0]`): **Q12.4** 無號固定點座標（`[15:4]` 為整數像素，`[3:0]` 為 `1/16 px` 子像素），供 `Hero Physics`、`Minions` 與 `Projectile` 精準處理 `3.2 px/f`、`1.8 px/f` 等小數移速。
- 轉換函式（可合成）：`fp_to_px(fp_px_t)`、`px_to_fp(px_t)`。
- 時間基準：`TICK_HZ = 60`（所有技能 CD、Buff/Debuff、復活與重生常數皆已換算為 60 Hz ticks）。

### 1.2 核心 Struct 用途對照（依負責模組）

| Struct 名稱 | 產生端 (Producer) | 消費端 (Consumer) | 說明 |
| :--- | :--- | :--- | :--- |
| `player_input_t` | `Input Controller` (1P 本地 / 2P 解包) | `Hero Physics`, `Hero Skill FSM` | 統一的 1P/2P 操作格式（八向 `move_dx/dy`、游標、Trigger、三鍵、SW0–7 換彈） |
| `hero_stats_t` | `stat_lut` | `Hero Skill FSM`, `Combat Arbiter`, `State Buffer / VGA` | Lv.1–15 屬性、CD、預先算好的百分比護盾/回血、升級所需經驗、擊殺經驗、復活秒數 |
| `minion_stats_t` | `entity_stat_lut` | `Minions, Towers & Nexus`, `Combat Arbiter` | 依遊戲分鐘數查得之近戰／遠程／砲車血量、攻擊力、對塔傷害、經驗值 |
| `hero_state_t` | `Game Engine` (Master) | `Hero Physics`, `Skill FSM`, `Combat Arbiter`, `Pmod TX` | Master 端完整英雄狀態（座標、血盾、等級經驗、CD、彈匣、狀態異常、草叢 ID） |
| `minion_state_t` / `tower_state_t` / `nexus_state_t` / `boss_state_t` / `vanguard_state_t` | `Game Engine` (Master) | `Combat Arbiter`, `Pmod TX`, `1P VGA Renderer` | Master 端小兵（上限 16）、4 座高為元、雙主堡、dyy Boss 與先鋒狀態 |
| `proj_state_t` / `aoe_state_t` | `Projectile & AoE Pool` | `Combat Arbiter`, `Pmod TX`, `1P VGA Renderer` | 飛行物池（上限 12）與範圍技能區（上限 4） |
| `input_pkt_t` | `2P Input Controller` → `Slave Pmod TX` | `Master Pmod RX` | **7 bytes (56 bits)**，含 `8'hA5` Sync Byte 與 XOR Checksum |
| `game_state_pkt_t` | `Master Pmod TX` | `Slave Pmod RX` → `State Buffer` | **233 bytes (1864 bits)**，60 Hz 下僅需 ~14.0 KB/s（1 Mbps UART 僅佔 ~14% 頻寬），含 `8'h5A` Sync Byte 與 XOR Checksum |

> **註（Slave 端省頻寬設計）**：`game_state_pkt_t` 只傳送渲染與 Board UI 必要欄位；靜態座標（4 座防禦塔、2 個補包、主堡）直接引用 `game_pkg` 常數，英雄 `max_hp` 可於 Slave 端直接實例化 `stat_lut` 以 4-bit `level` 查表取得。

---

## 2. `stat_lut` 腳位說明

純組合邏輯查表（0 clock 延遲、無除法器），可直接在各模組內分別實例化查詢 1P 與 2P。

### 腳位表
| Port | Direction | Type | 說明 |
| :--- | :--- | :--- | :--- |
| `hero_id` | `input` | `hero_id_e` | `HERO_WANG` (1'b0 = 1P 王廷基) 或 `HERO_YANG` (1'b1 = 2P 楊舜仁) |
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

供 `Minions, Towers & Nexus` 與 `dyy Boss & Vanguard` 查詢隨時間成長的數值與防禦塔連擊增傷。

| Port | Direction | Type | 說明 |
| :--- | :--- | :--- | :--- |
| `game_min` | `input` | `game_min_t` (`[4:0]`) | 目前對局已過分鐘數（內部自動鉗制於上限 30 分鐘，避免 14-bit `hp_t` 溢位） |
| `minion_type` | `input` | `minion_type_e` | `MINION_MELEE` / `MINION_RANGED` / `MINION_CANNON` |
| `tower_ramp_stack` | `input` | `logic [1:0]` | 高為元對英雄連續命中層數 `0..3` |
| `minion_stats` | `output` | `minion_stats_t` | 小兵最大血量、普攻傷害、對塔傷害（砲車已算好 1.5×）、攻速 ticks、射程、被動/尾刀經驗 |
| `boss_max_hp` | `output` | `hp_t` | dyy Boss 最大生命（`4200 + 400 × min`） |
| `vanguard_max_hp` | `output` | `hp_t` | dyy 先鋒最大生命（`2600 + 200 × min`） |
| `tower_hero_dmg` | `output` | `dmg_t` | 高為元對英雄傷害：`400 / 560 / 720 / 880` |

---

## 4. 實作細節與規格確認備忘

1. **楊舜仁彈匣數量**：計畫表中曾寫到「8 發彈匣與第 4/8 發強化」，但系統架構圖（`LED0–5 Ammo`）與詳細規則圖（`彈匣 6 發，由 LED0–5 顯示`）皆為 **6 發**。目前 `game_pkg.sv` 以詳細規則圖為準定義 `YANG_MAG_SIZE = 3'd6`，如需改回 8 發只需調整該常數及 LED 寬度即可。
2. **楊舜仁左鍵冷卻分級**：規格圖列出 4 段 CD（`1.8 / 1.6 / 1.4 / 1.2s`），對應 `Lv.4 / 8 / 12 / 15` 縮減節點目前映射為 `Lv.1–3: 1.8s`、`Lv.4–7: 1.6s`、`Lv.8–11: 1.4s`、`Lv.12–15: 1.2s`。
3. **Lv.1–15 升級經驗曲線**：由於原企劃僅列出經驗來源與滿等 Lv.15，目前設計平滑曲線 `180, 240, 300, ..., 900, 980`（累計 8000 EXP 滿等；Lv.1→4 累計 720 EXP，配合每 25s 出兵約於 1:50–2:00 升 4 等解鎖右鍵，剛好對齊 2:00 dyy Boss 生成）。
4. **地圖尺寸與靜態座標**：目前 `game_pkg.sv` 預設 `64×96` tiles（`1024×1536 px`），待 `Map Tile` 確認最終地圖座標後，只需統一修改 `game_pkg.sv` 內的 `MAP_COLS / MAP_ROWS` 與 `NEXUS / TOWER / BOSS / MEDPACK` 常數即可全域同步。
