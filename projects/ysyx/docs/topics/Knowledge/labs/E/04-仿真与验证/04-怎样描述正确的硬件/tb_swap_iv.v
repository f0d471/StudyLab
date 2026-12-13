module tb_swap_iv;
  reg clk = 0, rst = 1;
  wire [3:0] bx, by, nx, ny;
  blk_race u_blk(.clk(clk), .rst(rst), .x(bx), .y(by));
  nba_swap u_nba(.clk(clk), .rst(rst), .x(nx), .y(ny));
  initial begin
    #1 clk = 1; #1 clk = 0; rst = 0;
    #1 clk = 1; #1;
    $display("blk_race x=%0d y=%0d", bx, by);
    $display("nba_swap x=%0d y=%0d", nx, ny);
    $finish;
  end
endmodule
