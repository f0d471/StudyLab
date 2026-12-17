`timescale 1ns/1ps
module tb;
  logic clk = 0, rst, offer, take;
  logic [2:0] din;
  wire ready, valid;
  wire [2:0] dout;
  slot dut(.*);
  integer rc, fd, n = 0;
  initial begin
    $dumpfile("build/slot.vcd");
    $dumpvars(0, tb);
    fd = $fopen("build/input.txt","r");
    if (!fd) $fatal(1,"no stimulus");
    while (!$feof(fd)) begin
      rc = $fscanf(fd,"%b %b %b %b\n",rst,offer,take,din);
      if (rc != 4) $fatal(1,"malformed stimulus");
      #4;
      $write("EDGE %0d %b %b %b ",n,ready,valid,dout);
      #1 clk = 1;
      #1 $display("%b %b %b",ready,valid,dout);
      #4 clk = 0;
      n = n + 1;
    end
    $fclose(fd);
    $finish;
  end
endmodule
