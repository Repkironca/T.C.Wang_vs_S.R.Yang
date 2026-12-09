// ===== 由 mapkit.py 自動產生，請勿手改（改 Tiled 後重新執行 mapkit.py）=====
// 用法：在每個需要的 module 內 `include "map_params.svh" 一次（放在 port 宣告之後）。
localparam MAP_W_TILES = 64;
localparam MAP_H_TILES = 96;
localparam MAP_W_LOG2  = 6;   // 欄位址位元數
localparam MAP_H_LOG2  = 7;   // 列位址位元數（儲存列數 = 2**MAP_H_LOG2）
localparam MAP_W_PX    = 1024;
localparam MAP_H_PX    = 1536;
localparam CAM_X_MAX   = 384;   // 鏡頭左上角 x 的最大值
localparam CAM_Y_MAX   = 1056;   // 鏡頭左上角 y 的最大值

// ---- tile ID ----
localparam [3:0] T_VOID = 4'd0;
localparam [3:0] T_LANE_L = 4'd1;
localparam [3:0] T_LANE_R = 4'd2;
localparam [3:0] T_MID = 4'd3;
localparam [3:0] T_BASE = 4'd4;
localparam [3:0] T_SPRING = 4'd5;
localparam [3:0] T_STONE = 4'd6;
localparam [3:0] T_BUSH = 4'd7;
localparam [3:0] T_TILE8 = 4'd8;
localparam [3:0] T_TILE9 = 4'd9;
localparam [3:0] T_TILE10 = 4'd10;
localparam [3:0] T_TILE11 = 4'd11;
localparam [3:0] T_TILE12 = 4'd12;
localparam [3:0] T_TILE13 = 4'd13;
localparam [3:0] T_TILE14 = 4'd14;
localparam [3:0] T_TILE15 = 4'd15;

// ---- tile 屬性：bit i = tile ID i 是否具有該屬性，用法 TILE_BLOCKED[tile_id] ----
localparam [15:0] TILE_BLOCKED = 16'b0000000001000001;
localparam [15:0] TILE_BULLET_BLOCK = 16'b0000000001000001;
localparam [15:0] TILE_BUSH = 16'b0000000010000000;
localparam [15:0] TILE_HEAL = 16'b0000000000100000;

// ---- 物件座標（世界座標，單位 px，點的位置）----
localparam [10:0] NEXUS_2P_X = 512;
localparam [10:0] NEXUS_2P_Y = 104;
localparam [10:0] NEXUS_1P_X = 512;
localparam [10:0] NEXUS_1P_Y = 1432;
localparam [10:0] SPAWN_2P_X = 512;
localparam [10:0] SPAWN_2P_Y = 168;
localparam [10:0] SPAWN_1P_X = 512;
localparam [10:0] SPAWN_1P_Y = 1368;
localparam [10:0] TOWER_2P_L_X = 160;
localparam [10:0] TOWER_2P_L_Y = 552;
localparam [10:0] TOWER_2P_R_X = 832;
localparam [10:0] TOWER_2P_R_Y = 552;
localparam [10:0] TOWER_1P_L_X = 160;
localparam [10:0] TOWER_1P_L_Y = 984;
localparam [10:0] TOWER_1P_R_X = 832;
localparam [10:0] TOWER_1P_R_Y = 984;
localparam [10:0] DYY_X = 944;
localparam [10:0] DYY_Y = 768;
