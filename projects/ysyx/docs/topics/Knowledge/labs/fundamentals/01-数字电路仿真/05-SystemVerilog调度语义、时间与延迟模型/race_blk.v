module race_blk(
  input            clk,
  input            rst,
  output reg [3:0] x,
  output reg [3:0] y
);
  /* Intentional blocking assignment race across two posedge blocks */
  always @(posedge clk) begin
    if (rst) x = 4'd1;
    else     x = y;
  end
  always @(posedge clk) begin
    if (rst) y = 4'd2;
    else     y = x;
  end
endmodule
