module alu4(
  input      [1:0] op,
  input      [3:0] a,
  input      [3:0] b,
  output reg [3:0] y,
  output reg       carry,
  output           zero
);
  reg [4:0] tmp;
  always @(*) begin
    tmp = 5'd0;
    case (op)
      2'b00: tmp = {1'b0, a} + {1'b0, b};
      2'b01: tmp = {1'b0, a} - {1'b0, b};
      2'b10: tmp = {1'b0, (a ^ b)};
      2'b11: tmp = {1'b0, (a & b)};
    endcase
    y     = tmp[3:0];
    carry = tmp[4];
  end
  assign zero = (y == 4'd0);
endmodule
