`timescale 1ns/1ps
module sched_timing;
  reg a, b, c;
  reg clk;
  reg [3:0] r1, r2;

  initial begin
    /* 1. Timescale rounding & $realtime vs $time */
    #1.2346;
    $display("rt_ps=%0t", $realtime);
    #2;
    $display("time_rounded=%0t", $time);

    /* 2. Active (=) vs NBA (<=) within the same time slot */
    a = 1'b0;
    b = 1'b0;
    a <= 1'b1;
    b = a;
    $display("active_region a=%0d b=%0d", a, b);
    #0;
    $display("after_inactive a=%0d b=%0d", a, b);
    #1;
    $display("next_slot a=%0d b=%0d", a, b);

    /* 3. Two-register swap using NBA (race-free) */
    r1 = 4'd3;
    r2 = 4'd9;
    clk = 1'b0;
    #1 clk = 1'b1;
    #1;
    $display("nba_swap r1=%0d r2=%0d", r1, r2);
    $finish;
  end

  always @(posedge clk) begin
    r1 <= r2;
    r2 <= r1;
  end
endmodule
