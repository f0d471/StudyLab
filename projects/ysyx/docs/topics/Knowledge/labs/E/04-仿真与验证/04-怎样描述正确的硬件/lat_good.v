module lat_good(
  input      en,
  input      d,
  output reg q
);
  always @(*) begin
    if (en) q = d;
    else    q = 1'b0;
  end
endmodule
