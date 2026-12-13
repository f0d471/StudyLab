module eq_top(
  input        clk,
  input        rst,
  input        en,
  input        a,
  input        b,
  input        s,
  output       ym_a,
  output       ym_t,
  output [7:0] qc_a,
  output [7:0] qc_t
);
  mux2a u_ma(.a(a), .b(b), .s(s), .y(ym_a));
  mux2t u_mt(.a(a), .b(b), .s(s), .y(ym_t));
  cnta  u_ca(.clk(clk), .rst(rst), .en(en), .q(qc_a));
  cntt  u_ct(.clk(clk), .rst(rst), .en(en), .q(qc_t));
endmodule
