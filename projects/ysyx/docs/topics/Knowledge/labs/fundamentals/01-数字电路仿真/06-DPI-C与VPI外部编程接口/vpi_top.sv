module vpi_top(
  input  [7:0] a,
  output [7:0] y /* verilator public_flat_rd */
);
  assign y = a + 8'd5;
endmodule
