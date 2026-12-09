`timescale 1ns / 1ps
// map_rom.sv -- 地圖 ROM：每格 1 個 4-bit tile ID，位址 = {列, 欄}
// 同步讀取（位址給了，下一個 clk 才拿到資料），會被合成成 Block RAM。
// 渲染器用一份、遊戲邏輯（碰撞判斷）再用一份，兩份內容一樣。
module map_rom #(
    parameter ADDR_BITS = 13,                 // = MAP_W_LOG2 + MAP_H_LOG2
    parameter FILE      = "map_tiles.mem"
)(
    input  wire                 clk,
    input  wire                 en,           // 時脈致能；不用就接 1'b1
    input  wire [ADDR_BITS-1:0] addr,
    output reg  [3:0]           tile_id,
    input  wire [ADDR_BITS-1:0] addr_b,
    output reg  [3:0]           tile_id_b
);
    (* ram_style = "block" *) reg [3:0] mem [0:(1<<ADDR_BITS)-1];
    initial $readmemh(FILE, mem);
    always @(posedge clk) if (en) begin
        tile_id   <= mem[addr];
        tile_id_b <= mem[addr_b];
    end
endmodule
