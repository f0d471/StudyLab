module tb_xu_iv;
  reg clk = 0, en = 0;
  reg [3:0] d = 4'h5;
  wire [3:0] q;
  xu dut(.clk(clk), .en(en), .d(d), .q(q));
  initial begin
    #1 $display("iv_init_q=%h", q);
    en = 1;
    #1 clk = 1;
    #1 $display("iv_loaded_q=%h", q);
    $finish;
  end
endmodule
