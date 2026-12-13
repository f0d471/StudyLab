module dpi_top(
  input             clk,
  input      [31:0] din,
  output reg [31:0] dout
);
  import "DPI-C" function int c_mem_op(input int addr, input int delta);
  export "DPI-C" function sv_read_dout;

  function int sv_read_dout();
    return dout;
  endfunction

  always @(posedge clk) begin
    dout <= c_mem_op(din, 32'd10);
  end
endmodule
