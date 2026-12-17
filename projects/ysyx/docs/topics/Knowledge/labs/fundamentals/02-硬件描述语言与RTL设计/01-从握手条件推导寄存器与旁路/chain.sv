`timescale 1ns/1ps
module tb;
  logic clk=0,rst,offer,take;
  logic [2:0] din;
  wire ra,va,rb,vb;
  wire [2:0] da,db;
  slot a(clk,rst,offer,rb,din,ra,va,da);
  slot b(clk,rst,va,take,da,rb,vb,db);
  task tick(input bit r,v,t,input bit [2:0] x,
            input bit can_send, pending,input bit [2:0] expected);
    begin
      rst=r; offer=v; take=t; din=x; #4;
      $display("%0t ready=%b A=%b/%d B=%b/%d take=%b",$time,ra,va,da,vb,db,take);
      if (ra!==can_send || (!r && (vb!==pending || (pending && db!==expected))))
        $fatal(1,"CHAIN_MISMATCH");
      #1 clk=1; #5 clk=0;
    end
  endtask
  initial begin
    tick(1,0,0,0, 0,0,0);
    tick(0,1,0,5, 1,0,0);
    tick(0,1,0,3, 1,0,0);
    tick(0,1,0,6, 0,1,5);
    tick(0,1,1,6, 1,1,5);
    tick(0,0,1,0, 1,1,3);
    tick(0,0,1,0, 1,1,6);
    tick(0,0,1,0, 1,0,0);
    $display("DELIVERED 5 3 6");
  end
endmodule
