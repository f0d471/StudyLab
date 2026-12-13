module dpi_dev(
  input             clk,
  input      [31:0] addr,
  output reg [31:0] rdata
);
  import "DPI-C" function int dev_read(input int addr);

  always @(posedge clk) begin
    rdata <= dev_read(addr);
  end
endmodule
