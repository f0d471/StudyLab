module tb_xinit_iv;
  reg clk = 0;
  reg en = 0;
  reg [7:0] din = 8'haa;
  wire [7:0] q;
  x_init_demo dut(.clk(clk), .en(en), .din(din), .q(q));
  initial begin
    #1;
    $display("iv_init_q=%h", q);
    en = 1;
    #1 clk = 1;
    #1;
    $display("iv_loaded_q=%h", q);
    $finish;
  end
endmodule
