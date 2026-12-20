#!/usr/bin/env bash
# D6 T1: IEEE 1800 event-queue, blocking vs NBA, $display vs $strobe,
# C EVAL/UPDATE model, and Verilator 5.052 generated C++ inspection.
set -euo pipefail
export LC_ALL=C
test "${STUDYLAB_PROJECT:-}" = "ysyx-ref" || exit 2

OUT="${1:-${EVIDENCE_ROOT:-/workspace/cache/evidence}/d6/t1}"
mkdir -p "$OUT"

cat > "$OUT/tb_mixed.sv" <<'EOF'
module tb_mixed;
  reg clk = 0;
  reg [3:0] a = 4'd1, b = 4'd2, c = 4'd3, d = 4'd4, e = 4'd5;
  reg init_v;
  initial begin
    init_v <= 1'b0;
    init_v <= 1'b1;
  end
  always @(posedge clk) begin
    b = a;
    c <= b;
    d = c;
    e <= d;
    a = e;
    $display("ACTIVE  init_v=%0d a=%0d b=%0d c=%0d d=%0d e=%0d", init_v, a, b, c, d, e);
    $strobe ("STROBE  init_v=%0d a=%0d b=%0d c=%0d d=%0d e=%0d", init_v, a, b, c, d, e);
  end
  initial begin
    #1 clk = 1;
    #1 clk = 0;
    #1 clk = 1;
    #1 $finish;
  end
endmodule
EOF

cat > "$OUT/tb_swap.sv" <<'EOF'
module tb_swap;
  reg clk = 0, rstn = 1;
  reg a_nba, b_nba;
  reg a_blk, b_blk;
  always @(posedge clk or negedge rstn) begin
    if (!rstn) a_nba <= 1'b0; else a_nba <= b_nba;
  end
  always @(posedge clk or negedge rstn) begin
    if (!rstn) b_nba <= 1'b1; else b_nba <= a_nba;
  end
  // Deliberate blocking race demonstration (do NOT assert fixed winner!)
  always @(posedge clk or negedge rstn) begin
    if (!rstn) a_blk = 1'b0; else a_blk = b_blk;
  end
  always @(posedge clk or negedge rstn) begin
    if (!rstn) b_blk = 1'b1; else b_blk = a_blk;
  end
  initial begin
    #1 rstn = 0;
    #1 rstn = 1;
    #1 clk = 1; #1;
    $display("CYCLE1 nba=(%0d,%0d) blk_race=(%0d,%0d)", a_nba, b_nba, a_blk, b_blk);
    #1 clk = 0; #1 clk = 1; #1;
    $display("CYCLE2 nba=(%0d,%0d) blk_race=(%0d,%0d)", a_nba, b_nba, a_blk, b_blk);
    $finish;
  end
endmodule
EOF

cat > "$OUT/tb_disp_strobe.sv" <<'EOF'
module tb_disp_strobe;
  reg clk = 0, rstn = 0, a_b = 0, a_nb = 0;
  always @(posedge clk or negedge rstn) begin
    if (!rstn) begin a_b = 1'b0; a_nb <= 1'b0; end
    else begin a_b = 1'b1; a_nb <= 1'b1; end
  end
  always @(posedge clk) begin
    $display("DISP   a_b=%0d a_nb=%0d", a_b, a_nb);
    $strobe ("STROBE a_b=%0d a_nb=%0d", a_b, a_nb);
  end
  initial begin
    #1 rstn = 1; #1 clk = 1; #1 $finish;
  end
endmodule
EOF

cat > "$OUT/counter.v" <<'EOF'
module counter(
  input wire clk,
  input wire rst,
  input wire en,
  output reg [1:0] count
);
  always @(posedge clk) begin
    if (rst) count <= 2'd0;
    else if (en) count <= count + 2'd1;
  end
endmodule
EOF

cat > "$OUT/swap_v.sv" <<'EOF'
module swap_v(input wire clk, input wire rst, output reg a, output reg b);
  always @(posedge clk) begin
    if (rst) a <= 1'b0; else a <= b;
  end
  always @(posedge clk) begin
    if (rst) b <= 1'b1; else b <= a;
  end
endmodule
EOF

cat > "$OUT/sim_swap.cpp" <<'EOF'
#include <cstdio>
#include "Vswap_v.h"
#include "verilated.h"
int main(int argc, char **argv) {
  VerilatedContext ctx; ctx.commandArgs(argc, argv);
  Vswap_v top(&ctx);
  top.rst = 1; top.clk = 0; top.eval(); top.clk = 1; top.eval();
  top.rst = 0; top.clk = 0; top.eval();
  printf("VERILATOR_RESET a=%d b=%d\n", top.a, top.b);
  top.clk = 1; top.eval(); top.clk = 0; top.eval();
  printf("VERILATOR_C1    a=%d b=%d\n", top.a, top.b);
  top.clk = 1; top.eval(); top.clk = 0; top.eval();
  printf("VERILATOR_C2    a=%d b=%d\n", top.a, top.b);
  return 0;
}
EOF

echo "=== [1] Mixed blocking/NBA (iverilog) ==="
iverilog -g2012 -o "$OUT/tb_mixed.vvp" "$OUT/tb_mixed.sv"
vvp "$OUT/tb_mixed.vvp" | tee "$OUT/tb_mixed.log"
# Hand-derived Cycle 1:
#   Pre-edge: a=1,b=2,c=3,d=4,e=5; init_v settled to 1 (last NBA wins).
#   Active: b=a(1), c<=1(queued), d=c(3, old!), e<=3(queued), a=e(5, old!)
#   Post-NBA ($strobe): a=5, b=1, c=1, d=3, e=3
grep -q "ACTIVE  init_v=1 a=5 b=1 c=3 d=3 e=5" "$OUT/tb_mixed.log"
grep -q "STROBE  init_v=1 a=5 b=1 c=1 d=3 e=3" "$OUT/tb_mixed.log"

echo "=== [2] Blocking race vs NBA swap (iverilog) ==="
iverilog -g2012 -o "$OUT/tb_swap.vvp" "$OUT/tb_swap.sv"
vvp "$OUT/tb_swap.vvp" | tee "$OUT/tb_swap.log"
grep -q "CYCLE1 nba=(1,0)" "$OUT/tb_swap.log"
grep -q "CYCLE2 nba=(0,1)" "$OUT/tb_swap.log"

echo "=== [3] \$display vs \$strobe (iverilog) ==="
iverilog -g2012 -o "$OUT/tb_disp_strobe.vvp" "$OUT/tb_disp_strobe.sv"
vvp "$OUT/tb_disp_strobe.vvp" | tee "$OUT/tb_disp_strobe.log"
grep -q "STROBE a_b=1 a_nb=1" "$OUT/tb_disp_strobe.log"

echo "=== [4] Verilator generated C++ NBA inspection ==="
verilator --cc --exe --build -j 2 --top-module swap_v --Mdir "$OUT/obj_swap" \
  "$OUT/swap_v.sv" "$OUT/sim_swap.cpp" -o "$OUT/sim_swap" > "$OUT/verilator_swap_build.log" 2>&1
"$OUT/sim_swap" | tee "$OUT/verilator_swap_run.log"
grep -q "VERILATOR_RESET a=0 b=1" "$OUT/verilator_swap_run.log"
grep -q "VERILATOR_C1    a=1 b=0" "$OUT/verilator_swap_run.log"
grep -q "VERILATOR_C2    a=0 b=1" "$OUT/verilator_swap_run.log"
grep -nE "_eval_ico|_nba_sequent|__Vdly" "$OUT/obj_swap/"Vswap_v___024root*.cpp | tee "$OUT/verilator_cpp_symbols.log" | head -n 30

verilator --cc --top-module counter --Mdir "$OUT/obj_cnt" "$OUT/counter.v" > "$OUT/verilator_cnt.log" 2>&1
grep -nE "_nba_sequent|__Vdly|count =" "$OUT/obj_cnt/"Vcounter___024root*.cpp | head -n 20 >> "$OUT/verilator_cpp_symbols.log" || true

echo "D6_T1_EVENT_EXPERIMENTS PASS"
