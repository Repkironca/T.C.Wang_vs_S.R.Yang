// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : map_tile_rom
// File    : final.srcs/sources_1/new/assets/map_tile_rom.sv
// Author  : 高全懋 / 蘇昱亘 (Group 13)
// Desc    : Dual-port synchronous Block RAM backed directly by map_toolkit's
//           map_tiles.mem (8192 x 4-bit = 1 single Artix-7 BRAM36).
//           Single source of truth for Master Game Engine collision, bush,
//           and fountain queries — edits in Tiled + mapkit.py automatically
//           sync both VGA visuals and physics!
// ============================================================================
`timescale 1ns / 1ps

module map_tile_rom #(
  parameter int unsigned ADDR_BITS = 13,
  parameter string       FILE      = "map_tiles.mem"
)(
  input  logic                 clk,
  input  logic                 ce,
  // Synchronous Port A
  input  logic [ADDR_BITS-1:0] addr_a,
  output logic [3:0]           tile_a,
  // Synchronous Port B
  input  logic [ADDR_BITS-1:0] addr_b,
  output logic [3:0]           tile_b
);

  (* ram_style = "block" *) logic [3:0] mem [0:(1<<ADDR_BITS)-1];

  initial begin
    $readmemh(FILE, mem);
  end

  always_ff @(posedge clk) begin
    if (ce) begin
      tile_a <= mem[addr_a];
      tile_b <= mem[addr_b];
    end
  end

endmodule : map_tile_rom
