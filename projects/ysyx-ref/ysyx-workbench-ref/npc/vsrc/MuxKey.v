// Course template interface: compare keys, mask their data, OR the hits.
module MuxKey #(
  parameter NR_KEY = 2,
  parameter KEY_LEN = 1,
  parameter DATA_LEN = 1
)(
  output [DATA_LEN-1:0] out,
  input [KEY_LEN-1:0] key,
  input [NR_KEY*(KEY_LEN + DATA_LEN)-1:0] lut
);
  localparam PAIR_LEN = KEY_LEN + DATA_LEN;
  wire [NR_KEY-1:0] key_hits;

  genvar entry;
  genvar bit_index;
  generate
    for (entry = 0; entry < NR_KEY; entry = entry + 1) begin : gen_match
      assign key_hits[entry] = key == lut[entry*PAIR_LEN + DATA_LEN +: KEY_LEN];
    end
    for (bit_index = 0; bit_index < DATA_LEN; bit_index = bit_index + 1) begin : gen_output
      wire [NR_KEY-1:0] selected;
      for (entry = 0; entry < NR_KEY; entry = entry + 1) begin : gen_mask
        assign selected[entry] = key_hits[entry] & lut[entry*PAIR_LEN + bit_index];
      end
      assign out[bit_index] = |selected;
    end
  endgenerate
endmodule
