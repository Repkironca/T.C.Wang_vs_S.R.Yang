// ============================================================================
// Project : 王廷基大戰楊舜仁 (Basys 3 Dual-Board FPGA MOBA)
// Module  : seg7_driver
// File    : final.srcs/sources_1/new/ui/seg7_driver.sv
// Author  : 高全懋 / 蘇昱亘 (Group 13)
// Desc    : Basys 3 4-Digit Common-Anode 7-Segment Display Driver (Double-Dabble).
// ============================================================================
`timescale 1ns / 1ps

module seg7_driver (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [13:0] value,
  output logic [3:0]  an,
  output logic [6:0]  seg
);

  logic [13:0] val_c;
  logic [15:0] bcd;

  always_comb begin
    val_c = (value > 14'd9999) ? 14'd9999 : value;
    bcd   = 16'd0;
    for (int i = 13; i >= 0; i--) begin
      if (bcd[3:0]   >= 4'd5) bcd[3:0]   = bcd[3:0]   + 4'd3;
      if (bcd[7:4]   >= 4'd5) bcd[7:4]   = bcd[7:4]   + 4'd3;
      if (bcd[11:8]  >= 4'd5) bcd[11:8]  = bcd[11:8]  + 4'd3;
      if (bcd[15:12] >= 4'd5) bcd[15:12] = bcd[15:12] + 4'd3;
      bcd = {bcd[14:0], val_c[i]};
    end
  end

  logic [17:0] ref_cnt;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) ref_cnt <= 18'd0;
    else        ref_cnt <= ref_cnt + 18'd1;
  end

  logic [3:0] cur_digit;
  always_comb begin
    unique case (ref_cnt[17:16])
      2'd0: begin an = 4'b1110; cur_digit = bcd[3:0];   end
      2'd1: begin an = 4'b1101; cur_digit = bcd[7:4];   end
      2'd2: begin an = 4'b1011; cur_digit = bcd[11:8];  end
      2'd3: begin an = 4'b0111; cur_digit = bcd[15:12]; end
    endcase
  end

  always_comb begin
    unique case (cur_digit)
      4'd0: seg = 7'b1000000;
      4'd1: seg = 7'b1111001;
      4'd2: seg = 7'b0100100;
      4'd3: seg = 7'b0110000;
      4'd4: seg = 7'b0011001;
      4'd5: seg = 7'b0010010;
      4'd6: seg = 7'b0000010;
      4'd7: seg = 7'b1111000;
      4'd8: seg = 7'b0000000;
      4'd9: seg = 7'b0010000;
      default: seg = 7'b1111111;
    endcase
  end

endmodule : seg7_driver
