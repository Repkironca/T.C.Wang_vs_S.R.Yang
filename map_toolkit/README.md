# 地圖工具包（王廷基大戰楊舜仁）

地圖用 **Tiled**（免費的地圖編輯軟體）畫，存成 `.tmx`，再用 `mapkit.py` 轉成 FPGA 讀得進去的檔案。
你只需要會用滑鼠畫格子，不用手寫任何座標。

```
Tiled 畫圖  →  moba_map.tmx  →  python mapkit.py  →  generated/*.mem、map_params.svh  →  Vivado
```

## 資料夾內容

| 檔案 | 說明 |
|---|---|
| `moba_map.tmx` | **地圖本體**，用 Tiled 開啟編輯 |
| `moba_tiles.png` / `moba_tiles.tsx` | 圖塊圖片（4×4 張，每張 16×16 px）與每種圖塊的屬性 |
| `mapkit.py` | 轉檔程式（只用標準函式庫；tile 圖片與預覽圖需要 `pip install pillow`） |
| `gen_default_map.py` | 把地圖「還原成預設」用，平常不用跑 |
| `generated/` | 轉檔輸出（每次改完地圖會重新產生） |
| `rtl/` | SystemVerilog：地圖 ROM、圖塊 ROM、渲染器、可直接上板的測試頂層 |

## 預設地圖的大小

- **64 × 96 格，每格 16 px → 1024 × 1536 px**。螢幕是 640 × 480，所以鏡頭只看得到約 1/5，要跟著英雄捲動。
- 1P 主堡在下、2P 主堡在上，上下鏡像，兩邊公平。左邊是魔龍路（直）、右邊是凱薩路（彎），中間有沙漏形連通走廊。
- 路寬 8 格（128 px），放得下兩個英雄並排加一座塔。中段走廊最窄處高 8 格。
- 草叢共 7 處、dyy 在右側路邊的凹坑、石塊圍在中空區邊緣，跟你的概念圖一致。
- 預覽圖：`generated/map_preview.png`（黃框是 640×480 螢幕的大小，用來估比例）。

## 一、安裝與第一次開啟

1. 到 https://www.mapeditor.org 下載 Tiled（Windows / Mac / Linux 都有，免費）。介面可以切成中文：Edit → Preferences → General → Language。
2. 把整個 `map_toolkit` 資料夾放在固定位置，用 Tiled 開 `moba_map.tmx`。
3. **第一次要檢查一件事**：選單 Map → Map Properties，確認 `Tile Layer Format` 是 **CSV**（不是 Base64）。如果不是，改成 CSV 再存檔。
   （`mapkit.py` 也能讀 Base64+zlib，但 CSV 最穩。）
4. 畫面右下角的 Tilesets 面板會看到 16 張圖塊，右上角的 Layers 面板有兩層：
   - `Tiles`：圖塊層，畫地板、牆、草叢
   - `Objects`：物件層，放主堡、出生點、防禦塔、dyy 這些「有座標的東西」

## 二、圖塊（tile）ID 一覽

| ID | 名稱 | 用途 | 擋移動 | 擋彈道 | 草叢 | 回血 |
|---|---|---|---|---|---|---|
| 0 | VOID | 未開放區、地圖外圍 | ✔ | ✔ | | |
| 1 | LANE_L | 魔龍路地板 | | | | |
| 2 | LANE_R | 凱薩路地板（含 dyy 的坑） | | | | |
| 3 | MID | 中段連通走廊地板 | | | | |
| 4 | BASE | 主堡地面 | | | | |
| 5 | SPRING | 溫泉 | | | | ✔ |
| 6 | STONE | 石塊 | ✔ | ✔ | | |
| 7 | BUSH | 草叢（可走，會隱形） | | | ✔ | |
| 8~15 | （洋紅色） | **保留給你新增** | | | | |

屬性是寫在 `moba_tiles.tsx` 裡，轉檔後變成 `map_params.svh` 裡的 `TILE_BLOCKED` 這類常數，遊戲邏輯用 `TILE_BLOCKED[tile_id]` 查就好（見第五節）。

## 三、怎麼修改地圖（常見情境）

### 1. 畫地板、牆、草叢
1. 在 Tilesets 面板點選一種圖塊。
2. 確認 Layers 面板選的是 `Tiles`。
3. 工具列選：**圖章 Stamp**（一格一格畫）、**油漆桶 Bucket Fill**（整塊填滿）、**矩形填滿 Shape Fill**、**橡皮擦 Eraser**（擦掉會變空格，轉檔時當作 VOID）。
4. 選單 View → Show Grid 可以顯示格線；Ctrl + 滾輪縮放。
5. 存檔 Ctrl+S，然後轉檔（第四節）。

範例：想在魔龍路中間加一塊石頭障礙 → 選 STONE → 在 `Tiles` 層點兩三格。想把某處草叢拿掉 → 選 LANE_L 蓋回去。

### 2. 移動防禦塔、dyy、出生點
1. Layers 面板點選 `Objects` 層。
2. 工具列選 **Select Objects**，點一個物件（名字會顯示在旁邊）。
3. 直接拖曳，或在左側 Properties 面板改 `X`、`Y`（單位是 **px**，不是格）。1 格 = 16 px，例如想放在第 20 欄第 30 列的中心：X = 20×16+8 = 328，Y = 30×16+8 = 488。
4. 轉檔後，`map_params.svh` 會出現 `TOWER_2P_L_X`、`TOWER_2P_L_Y` 這種常數，遊戲邏輯直接用。

### 3. 新增物件（再多放一座塔、小兵路徑點、野怪…）
1. 在 `Objects` 層，工具列選 **Insert Point**（放一個點）。
2. 在 Properties 面板的 `Name` 填名字，例如 `waypoint_L_1`。**一定要填名字**，沒名字的物件會被略過。
3. 轉檔後自動變成 `WAYPOINT_L_1_X / _Y`。名字有重複時，後面會自動加 `_2`、`_3`。
4. 建議用「點」而不是矩形；如果用矩形，取的是矩形中心。

### 4. 新增一種圖塊（例如河道、加速地板）
1. 用任何小畫家（Piskel、Aseprite、GIMP、Paint 都行）開 `moba_tiles.png`，在洋紅色的 8~15 號格子畫上新圖案。圖片大小**一定要維持 64×64 px**，格子順序是左到右、上到下（ID 0 在左上，ID 4 在第二列最左）。
2. 在 Tiled 開 `moba_tiles.tsx`（File → Open），點選那一格，在 Properties 面板設定：
   - `name`（字串）：例如 `RIVER`，轉檔後變成 `T_RIVER`
   - 新增 bool 屬性，例如 `blocked`、`bush`、`heal`。**任何你新增的 bool 屬性**都會自動變成 `TILE_<屬性名>` 這個 16-bit 向量，不用改 `mapkit.py`。
3. 存檔，回到 `moba_map.tmx` 就可以用新圖塊畫。
4. 圖片上的顏色會被壓成 12-bit（每色 4 bit），所以相近的顏色可能變成同一色，這是正常的。透明像素會變黑色。

### 5. 只改圖塊外觀（不改邏輯）
改 `moba_tiles.png` 該格的圖案 → 存檔 → 轉檔。屬性不用動。

### 6. 改地圖大小
選單 Map → Resize Map。限制：
- 寬度要是 **2 的次方（32 或 64）**，因為硬體直接用 `{列, 欄}` 當位址，不做乘法。
- 高度最多 **128** 格（不一定要是 2 的次方）。
- 每格一定是 16×16。
縮小時，Tiled 會問你要從哪邊裁掉，注意物件座標不會跟著搬，要自己檢查。

### 7. 全部還原成預設
```
python gen_default_map.py
```
會覆蓋 `moba_map.tmx`、`moba_tiles.png`、`moba_tiles.tsx`。要保留自己的修改請先備份。

## 四、轉檔

在 `map_toolkit` 資料夾打開終端機：
```
pip install pillow          # 只要裝一次
python mapkit.py            # 轉 moba_map.tmx
python mapkit.py --grid     # 預覽圖加格線
```
成功會印出地圖大小、各圖塊用了幾格、物件清單。輸出在 `generated/`：

| 檔案 | 內容 |
|---|---|
| `map_tiles.mem` / `.coe` | 地圖，每行 1 個 4-bit tile ID，共 8192 行（64 欄 × 128 列，用不到的列補 0） |
| `tile_rom.mem` / `.coe` | 圖塊畫素，每行 3 位 hex（12-bit RGB），共 4096 行 |
| `map_params.svh` | 地圖大小、tile ID 常數、tile 屬性、物件座標 |
| `map_preview.png` | 預覽圖 |

打開 `map_preview.png` 檢查：形狀對不對、物件位置有沒有落在可走的地板上。

## 五、放進 Vivado

### 1. 加入檔案
- `rtl/` 下的 4 個 `.sv`
- `generated/` 下的 `map_tiles.mem`、`tile_rom.mem`、`map_params.svh`

三個 generated 檔案都要用 Add Sources → Add or create design sources 加進專案。`.mem` 檔的路徑不用寫，`$readmemh("map_tiles.mem", ...)` 只寫檔名，Vivado 會從專案檔案裡找。
如果合成後整張畫面是黑的，通常是 `.mem` 沒被加進專案或檔名不一致。`map_params.svh` 如果找不到，到 Settings → Verilog options → Include Dirs 加上 `generated` 資料夾。

### 2. 先用測試頂層確認地圖能顯示
把 `map_demo_top` 設為 Top，沿用 lab5 的 `.xdc`（port 名稱：`clk, btnU, btnD, btnL, btnR, vgaRed[3:0], vgaGreen[3:0], vgaBlue[3:0], Hsync, Vsync`）。燒進去後 btnU/D/L/R 可以捲動整張地圖。

### 3. 放進你的遊戲
渲染器用法（`tilemap_renderer`）：
```systemverilog
`include "map_params.svh"
reg [MAP_W_LOG2+3:0] cam_x;     // 鏡頭左上角世界座標，要夾在 0..CAM_X_MAX
reg [MAP_H_LOG2+3:0] cam_y;     // 0..CAM_Y_MAX

tilemap_renderer #(.MAP_W_LOG2(MAP_W_LOG2), .MAP_H_LOG2(MAP_H_LOG2)) u_map (
    .clk(clk), .ce(pix_ce),
    .pix_x(hcount), .pix_y(vcount),
    .de_in(video_on), .hs_in(hsync), .vs_in(vsync),
    .cam_x(cam_x), .cam_y(cam_y),
    .rgb_out(map_rgb), .de_out(de_d), .hs_out(Hsync), .vs_out(Vsync)
);
```
渲染器內部有 3 級管線，`hs / vs / de` 已經一起延遲，所以直接接 VGA 腳位。**如果你另外疊英雄、塔的 sprite，疊加用的座標也要延遲 3 個 `ce` 週期**，不然 sprite 會比地圖偏幾個畫素。

鏡頭跟著英雄（英雄世界座標 `hero_x, hero_y`，放在螢幕中央）：
```systemverilog
// 以 hero_x >= 320 為例；小於時鏡頭停在 0，超過上限時停在最大值
cam_x <= (hero_x < 320) ? 0 : (hero_x - 320 > CAM_X_MAX) ? CAM_X_MAX : hero_x - 320;
cam_y <= (hero_y < 240) ? 0 : (hero_y - 240 > CAM_Y_MAX) ? CAM_Y_MAX : hero_y - 240;
```
把世界座標的東西畫到螢幕上：`螢幕 x = 物件 x − cam_x`，`螢幕 y = 物件 y − cam_y`，超出 0..639 / 0..479 就不用畫。

碰撞判斷（遊戲邏輯，要自己再放一個 `map_rom`，內容一樣）：
```systemverilog
`include "map_params.svh"
wire [MAP_W_LOG2+MAP_H_LOG2-1:0] a = {py[MAP_H_LOG2+3:4], px[MAP_W_LOG2+3:4]};  // px, py 是要查的世界座標
wire [3:0] tid;
map_rom #(.ADDR_BITS(MAP_W_LOG2+MAP_H_LOG2)) u_col (.clk(clk), .en(1'b1), .addr(a), .tile_id(tid));
// 下一個 clk 才有 tid
wire blocked = TILE_BLOCKED[tid];
wire in_bush = TILE_BUSH[tid];
wire in_heal = TILE_HEAL[tid];
```
英雄有大小，建議查**碰撞框的四個角**。一個 ROM 一次只能查一個點，所以用 FSM 每個 frame 空檔輪流查 4 個角（100 MHz 一個 frame 有一百六十萬個週期，綽綽有餘）。閃現、後跳這類位移，只需要檢查「落點」那一格是不是 blocked，就自然能穿過薄石塊、又不會落進中空區。

### 4. 想用 Block Memory Generator IP 的話
IP 設成 Single Port ROM，Port A Width 4、Depth 8192（地圖），勾 Load Init File 選 `map_tiles.coe`；tile ROM 是 Width 12、Depth 4096、`tile_rom.coe`。IP 的位址格式跟 `.mem` 一樣。用 IP 的話記得 IP 的讀取延遲設 1 個週期，才能跟 `tilemap_renderer` 的管線對得上。不想麻煩就用 `rtl/` 這幾個模組。

## 六、容量與限制

| 項目 | 數值 |
|---|---|
| 圖塊種類 | 最多 16 種（ID 用 4 bit） |
| 地圖寬 | 32 或 64 格 |
| 地圖高 | ≤ 128 格 |
| 地圖 ROM | 64×128×4 bit = 32 Kb |
| 圖塊 ROM | 16×16×16×12 bit = 48 Kb |
| 顏色 | 12-bit（每色 4 bit），Basys 3 VGA 的上限 |
| Block RAM 總量 | Basys 3 共 1800 Kb；地圖與圖塊加起來不到 5%，渲染用一份、碰撞用一份也還夠 |

## 七、常見錯誤

| 訊息 / 現象 | 處理 |
|---|---|
| `圖層格式不是 CSV` | Map → Map Properties → Tile Layer Format 改 CSV，重新存檔 |
| `地圖寬度 N 不是 2 的次方` | Map → Resize Map，寬度改 32 或 64 |
| `tileset 要剛好 16 個圖塊` | 不要改 `moba_tiles.png` 的大小，維持 64×64、4×4 |
| `找不到 tileset 檔` | `moba_tiles.tsx` 要和 `moba_map.tmx` 放同一個資料夾 |
| 上板後畫面全黑 | `.mem` 沒有加進專案，或檔名跟 `MAP_FILE` / `TILE_FILE` 參數不同 |
| 上板後顏色亂掉但形狀正確 | `tile_rom.mem` 沒更新；改完圖片要重新執行 `mapkit.py` |
| 地圖看起來整體偏移一小段 | 疊加的 sprite 沒有延遲 3 個 `ce`；或 cam 沒夾在 0..CAM_MAX |
| 物件沒有出現在 `map_params.svh` | 物件沒填 Name；或畫在 Tile 層而不是 Objects 層 |

## 驗證說明

`mapkit.py` 的輸出已用 Python 照 `tilemap_renderer` 的位址公式模擬畫面，和直接用圖塊拼出來的結果逐畫素比對（四個鏡頭位置全部一致），所以 `.mem` 的格式與位址排列沒有問題。
`rtl/` 裡的 SystemVerilog **沒有在 Vivado 實際編譯或上板過**（我這邊沒有模擬器），第一次請先用 `map_demo_top` 確認；如果合成有錯，把錯誤訊息貼給我。
