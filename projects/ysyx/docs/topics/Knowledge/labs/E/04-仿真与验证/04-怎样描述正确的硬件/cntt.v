module cntt(
  input        clk,
  input        rst,
  input        en,
  output [7:0] q
);
  wire [7:0] qn = q + 8'd1;
  Reg #(8, 8'd0) r0 (clk, rst, qn, q, en);
endmodule
