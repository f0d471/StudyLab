module x_init_demo(
  input        clk,
  input        en,
  input  [7:0] din,
  output reg [7:0] q
);
  always @(posedge clk) begin
    if (en) q <= din;
  end
endmodule
