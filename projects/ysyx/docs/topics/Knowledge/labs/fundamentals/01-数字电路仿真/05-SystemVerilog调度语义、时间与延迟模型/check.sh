#!/usr/bin/env bash
set -u
export LC_ALL=C

PASS=0
FAIL=0
check() {
  local name="$1"; shift
  if "$@"; then
    echo "PASS  $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL  $name"
    FAIL=$((FAIL + 1))
  fi
}

command -v verilator >/dev/null 2>&1 || { echo "verilator missing"; exit 1; }
command -v iverilog  >/dev/null 2>&1 || { echo "iverilog missing"; exit 1; }

rm -rf build && mkdir -p build

echo "=== 1. Stratified scheduling & timescale under Verilator --timing ==="
check "build sched_timing with Verilator --binary --timing" \
  bash -c 'verilator --binary --timing -j 2 --Mdir build/obj_tm sched_timing.sv > build/tm_build.log 2>&1'
./build/obj_tm/Vsched_timing > build/tm_vl.out
check "timescale 1ns/1ps rounds #1.2346 to 1235 ps (\$realtime)" grep -q '^rt_ps=1235$' build/tm_vl.out
check "\$time rounds to time unit 3ns (3000 ps)" grep -q '^time_rounded=3000$' build/tm_vl.out
check "Active region sees old a=0 before NBA commits" grep -q '^active_region a=0 b=0$' build/tm_vl.out
check "NBA commits after Inactive #0 so next_slot sees a=1 b=0" grep -q '^next_slot a=1 b=0$' build/tm_vl.out
check "NBA swap exchanges r1=9 r2=3 without race" grep -q '^nba_swap r1=9 r2=3$' build/tm_vl.out

echo "=== 2. Cross-check identical scheduling on Icarus Verilog ==="
check "compile sched_timing on iverilog -g2012" iverilog -g2012 -o build/tm_iv sched_timing.sv
vvp build/tm_iv > build/tm_iv.out
check "iverilog agrees on rt_ps=1235" grep -q '^rt_ps=1235$' build/tm_iv.out
check "iverilog agrees on active_region a=0 b=0" grep -q '^active_region a=0 b=0$' build/tm_iv.out
check "iverilog agrees on nba_swap r1=9 r2=3" grep -q '^nba_swap r1=9 r2=3$' build/tm_iv.out

echo "=== 3. --no-timing rejects #delay while --timing accepts ==="
verilator --cc --no-timing --Mdir build/obj_notm sched_timing.sv > build/notm.out 2>&1
RC_NOTM=$?
check "--no-timing flags timing/delay limitation" bash -c "test $RC_NOTM -ne 0 || grep -q 'BLKANDNBLK\|TIMING\|STMTDLY' build/notm.out"

echo "=== 4. Blocking assignment race in sequential logic (BLKSEQ) ==="
verilator --lint-only -Wall race_blk.v > build/race_lint.out 2>&1
RC_RACE=$?
check "Verilator -Wall catches BLKSEQ on blocking swap" bash -c "test $RC_RACE -ne 0 && grep -q 'BLKSEQ' build/race_lint.out"

cat > build/tb_race.v << 'EOF'
module tb_race;
  reg clk = 0, rst = 1;
  wire [3:0] x, y;
  race_blk dut(.clk(clk), .rst(rst), .x(x), .y(y));
  initial begin
    #1 clk = 1; #1 clk = 0; rst = 0;
    #1 clk = 1; #1;
    $display("race_after x=%0d y=%0d", x, y);
    $finish;
  end
endmodule
EOF
check "compile race_blk on iverilog" iverilog -o build/race_iv race_blk.v build/tb_race.v
vvp build/race_iv > build/race_iv.out
check "blocking race corrupts swap (x and y collapse to same value 2)" grep -q '^race_after x=2 y=2$' build/race_iv.out

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
