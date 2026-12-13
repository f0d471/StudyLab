module w_clean(
  input        clk,
  input        rst,
  input  [1:0] sel,
  input  [7:0] a,
  input  [7:0] b,
  output reg [7:0] y
);
  reg [7:0] comb_out;
  always @(*) begin
    case (sel)
      2'd0: comb_out = a;
      2'd1: comb_out = b;
      2'd2: comb_out = a ^ b;
      default: comb_out = 8'd0;
    endcase
  end
  always @(posedge clk) begin
    if (rst) y <= 8'd0;
    else     y <= comb_out;
  end
endmodule
