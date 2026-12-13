module cov_cnt(
  input            clk,
  input            rst,
  input            en,
  output reg [7:0] cnt
);
  always @(posedge clk) begin
    if (rst)     cnt <= 8'd0;
    else if (en) cnt <= cnt + 8'd1;
    else         cnt <= cnt;
  end
endmodule
