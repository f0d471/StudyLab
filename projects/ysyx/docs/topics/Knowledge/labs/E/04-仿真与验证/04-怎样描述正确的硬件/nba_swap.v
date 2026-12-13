module nba_swap(
  input            clk,
  input            rst,
  output reg [3:0] x,
  output reg [3:0] y
);
  always @(posedge clk) begin
    if (rst) x <= 4'd1;
    else     x <= y;
  end
  always @(posedge clk) begin
    if (rst) y <= 4'd2;
    else     y <= x;
  end
endmodule
