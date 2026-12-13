module pipe_demo(
  input  [7:0] a,
  input  [7:0] b,
  output [7:0] y
);
  wire [7:0] dead_sig = a & 8'h0f;
  wire [7:0] const_fold = 8'd10 + 8'd20;
  assign y = (a ^ b) + const_fold;
endmodule
