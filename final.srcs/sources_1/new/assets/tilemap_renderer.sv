`timescale 1ns / 1ps
// tilemap_renderer.sv -- 依鏡頭位置把地圖畫到螢幕
//
// 輸入是「目前要輸出的螢幕畫素座標 (pix_x, pix_y)」與「鏡頭左上角的世界座標 (cam_x, cam_y)」。
// 內部是 3 級管線，所以輸出 rgb / de / hs / vs 比輸入晚 3 個 ce 週期；
// hs / vs / de 在內部一起延遲，直接接到 VGA 腳位即可，不會錯位。
//
//   第 1 級：世界座標 = 螢幕座標 + 鏡頭，算出地圖位址與格內座標
//   第 2 級：讀地圖 ROM，得到這格的 tile ID
//   第 3 級：讀 tile 畫素 ROM，得到 12-bit 顏色
//
// ce：畫素時脈致能。clk 就是 25 MHz 畫素時脈時接 1'b1；
//     clk 是 100 MHz 時，每 4 個 clk 給 1 個 ce 脈衝（見 map_demo_top.sv）。
module tilemap_renderer #(
    parameter MAP_W_LOG2 = 6,                    // 地圖寬 = 2**MAP_W_LOG2 格
    parameter MAP_H_LOG2 = 7,                    // 儲存列數 = 2**MAP_H_LOG2
    parameter MAP_FILE   = "map_tiles.mem",
    parameter TILE_FILE  = "tile_rom.mem"
)(
    input  wire                    clk,
    input  wire                    ce,
    input  wire [9:0]              pix_x,        // 0..639
    input  wire [9:0]              pix_y,        // 0..479
    input  wire                    de_in,        // 1 = 在可視區
    input  wire                    hs_in,
    input  wire                    vs_in,
    input  wire [MAP_W_LOG2+3:0]   cam_x,        // 要保持在 0..CAM_X_MAX
    input  wire [MAP_H_LOG2+3:0]   cam_y,        // 要保持在 0..CAM_Y_MAX
    input  wire [MAP_W_LOG2+MAP_H_LOG2-1:0] mm_addr_in, // 小地圖 Port B 同步位址
    output wire [3:0]              mm_tile_out,  // 小地圖 Port B 讀出 tile ID (1 ce 延遲)
    output wire [11:0]             rgb_out,      // {R[3:0], G[3:0], B[3:0]}
    output wire                    de_out,
    output wire                    hs_out,
    output wire                    vs_out
);
    localparam WX = MAP_W_LOG2 + 4;
    localparam WY = MAP_H_LOG2 + 4;
    localparam AW = MAP_W_LOG2 + MAP_H_LOG2;

    // ---- 第 1 級：世界座標與位址 ----
    wire [WX-1:0] wx = pix_x + cam_x;
    wire [WY-1:0] wy = pix_y + cam_y;

    reg [AW-1:0] map_addr;
    reg [7:0]    sub1;                           // {格內 y, 格內 x}
    reg          de1, hs1, vs1;
    always @(posedge clk) if (ce) begin
        map_addr <= {wy[WY-1:4], wx[WX-1:4]};
        sub1     <= {wy[3:0], wx[3:0]};
        de1 <= de_in; hs1 <= hs_in; vs1 <= vs_in;
    end

    // ---- 第 2 級：讀地圖，得到 tile ID（ROM 內部有一級暫存，Port B 供小地圖零額外 BRAM 共用）----
    wire [3:0] tile_id;
    map_rom #(.ADDR_BITS(AW), .FILE(MAP_FILE)) u_map (
        .clk(clk), .en(ce),
        .addr(map_addr), .tile_id(tile_id),
        .addr_b(mm_addr_in), .tile_id_b(mm_tile_out)
    );
    reg [7:0] sub2;
    reg       de2, hs2, vs2;
    always @(posedge clk) if (ce) begin
        sub2 <= sub1;
        de2 <= de1; hs2 <= hs1; vs2 <= vs1;
    end

    // ---- 第 3 級：讀 tile 畫素 ----
    wire [11:0] rgb;
    tile_rom #(.FILE(TILE_FILE)) u_tile (
        .clk(clk), .en(ce), .addr({tile_id, sub2}), .rgb(rgb)
    );
    reg de3, hs3, vs3;
    always @(posedge clk) if (ce) begin
        de3 <= de2; hs3 <= hs2; vs3 <= vs2;
    end

    assign rgb_out = de3 ? rgb : 12'h000;        // 消隱期間必須輸出黑色
    assign de_out  = de3;
    assign hs_out  = hs3;
    assign vs_out  = vs3;
endmodule
