module light (
  input clk,
  input rst,
  output [15:0] led
);
  wire [3:0] div_count;
  wire [3:0] next_count;
  wire advance = div_count == 4'd9;
  wire [3:0] incremented = div_count + 4'd1;
  wire [15:0] rotated = {led[14:0], led[15]};

  MuxKey #(2, 1, 4) count_mux (
    .out(next_count),
    .key(advance),
    .lut({1'b0, incremented, 1'b1, 4'd0})
  );

  Reg #(4, 4'd0) count_reg (
    .clk(clk), .rst(rst), .din(next_count), .dout(div_count), .wen(1'b1)
  );
  Reg #(16, 16'h0001) led_reg (
    .clk(clk), .rst(rst), .din(rotated), .dout(led), .wen(advance)
  );
endmodule
