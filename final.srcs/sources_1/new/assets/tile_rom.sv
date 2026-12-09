`timescale 1ns / 1ps
// tile_rom.sv -- 圖塊畫素 ROM：16 種圖塊 x 16x16 畫素，每畫素 12-bit RGB (4-4-4)
// 位址 = {tile_id[3:0], y[3:0], x[3:0]}，同步讀取。
module tile_rom #(
    parameter FILE = "tile_rom.mem"
)(
    input  wire        clk,
    input  wire        en,
    input  wire [11:0] addr,
    output reg  [11:0] rgb
);
    (* ram_style = "block" *) reg [11:0] mem [0:4095];
    initial $readmemh(FILE, mem);
    always @(posedge clk) if (en) rgb <= mem[addr];
endmodule
