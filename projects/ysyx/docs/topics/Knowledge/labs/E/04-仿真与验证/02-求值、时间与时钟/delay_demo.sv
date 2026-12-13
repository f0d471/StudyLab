`timescale 1ns/1ps
module delay_demo;
  reg [3:0] v;
  initial begin
    v = 4'd1;
    $display("t=%0t v=%0d", $time, v);
    #10;
    v = 4'd9;
    $display("t=%0t v=%0d", $time, v);
    $finish;
  end
endmodule
