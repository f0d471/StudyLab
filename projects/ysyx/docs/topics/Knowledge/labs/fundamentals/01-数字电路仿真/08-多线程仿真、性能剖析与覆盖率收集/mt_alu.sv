module mt_alu(
  input             clk,
  input      [31:0] a,
  input      [31:0] b,
  output reg [31:0] x,
  output reg [31:0] y
);
  always @(posedge clk) begin
    x <= (a ^ b) + (x << 1) + 32'h1357;
    y <= (a + b) ^ (y >> 1) ^ 32'h2468;
  end
endmodule
