module loop(
  output y
);
  wire w;
  assign w = ~w;
  assign y = w;
endmodule
