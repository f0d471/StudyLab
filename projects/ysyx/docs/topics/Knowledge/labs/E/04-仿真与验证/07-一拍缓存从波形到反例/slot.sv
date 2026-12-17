module slot (
  input logic clk, rst, offer, take,
  input logic [2:0] din,
  output logic ready, valid,
  output logic [2:0] dout
);
  assign ready = !rst && (!valid || take);
  always_ff @(posedge clk) begin
    if (rst) begin
      valid <= 0;
      dout <= 0;
    end else if (ready) begin
      valid <= offer;
      if (offer) dout <= din;
    end
  end
endmodule
