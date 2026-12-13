module w_hazards(
  input        clk,
  input        en,
  input  [7:0] a,
  output [3:0] trunc_y,
  output reg   latch_q,
  output reg [7:0] seq_q,
  output [7:0] undriven_y,
  output       loop_y
);
  /* 1. WIDTHTRUNC (a[7:4] is still used by seq_q below, so no UNUSEDSIGNAL) */
  assign trunc_y = a;

  /* 2. LATCH (incomplete if in combinational block) */
  always @(*) begin
    if (en) latch_q = a[0];
  end

  /* 3. BLKSEQ (blocking assignment in sequential block) */
  always @(posedge clk) begin
    seq_q = a;
  end

  /* 4. UNDRIVEN */
  wire [7:0] floating_w;
  assign undriven_y = floating_w;

  /* 5. UNOPTFLAT (combinational loop) */
  wire w_loop;
  assign w_loop = ~w_loop;
  assign loop_y = w_loop;
endmodule
