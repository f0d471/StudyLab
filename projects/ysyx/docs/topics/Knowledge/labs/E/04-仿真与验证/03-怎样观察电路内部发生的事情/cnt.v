module cnt(
  input            clk,
  input            rst,
  output reg [7:0] q
);
  always @(posedge clk) begin
    if (rst) q <= 8'd0;
    else     q <= q + 8'd1;
  end
endmodule
