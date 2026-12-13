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

echo "=== 1. Clock edge sensitivity & timeInc (cnt.v) ==="
check "build cnt.v + tb_cnt.cpp" \
  bash -c 'verilator --cc --exe --build -Wall -j 2 --Mdir build/obj_cnt cnt.v tb_cnt.cpp > build/cnt_build.log 2>&1'
./build/obj_cnt/Vcnt > build/cnt.out
check "after reset q=0 at t=2" grep -q '^t=2 after_reset q=0$' build/cnt.out
check "holding clk=1 does not increment q" grep -q '^t=3 hold_high q=0$' build/cnt.out
check "falling edge 1->0 does not increment q" grep -q '^t=4 falling_edge q=0$' build/cnt.out
check "first rising edge 0->1 increments q to 1" grep -q '^t=5 rising_edge1 q=1$' build/cnt.out
check "second rising edge increments q to 2 at t=7" grep -q '^t=7 rising_edge2 q=2$' build/cnt.out

echo "=== 2. Combinational loop: UNOPTFLAT & non-convergence ==="
verilator --lint-only -Wall loop.v > build/loop_lint.out 2>&1
RC_LINT=$?
check "lint catches combinational loop with UNOPTFLAT" \
  bash -c "test $RC_LINT -ne 0 && grep -q 'Warning-UNOPTFLAT' build/loop_lint.out"
check "build loop.v with -Wno-UNOPTFLAT --converge-limit 5" \
  bash -c 'verilator --cc --exe --build -Wno-UNOPTFLAT --converge-limit 5 -j 2 --Mdir build/obj_loop loop.v tb_loop.cpp > build/loop_build.log 2>&1'
./build/obj_loop/Vloop > build/loop_run.out 2>&1
RC_LOOP=$?
check "runtime eval() aborts when combinational loop fails to converge" \
  bash -c "test $RC_LOOP -ne 0 && grep -q 'did not converge' build/loop_run.out"

echo "=== 3. Two-state vs four-state uninitialized register (xu.v) ==="
check "build xu with --x-initial unique" \
  bash -c 'verilator --cc --exe --build --x-initial unique -j 2 --Mdir build/obj_xu xu.v tb_xu.cpp > build/xu_build.log 2>&1'
./build/obj_xu/Vxu +verilator+rand+reset+0 > build/xu0.out
./build/obj_xu/Vxu +verilator+rand+reset+1 > build/xu1.out
check "Verilator rand+reset+0 starts q at 0x0" grep -q '^vl_init_q=0x0$' build/xu0.out
check "Verilator rand+reset+1 starts q at 0xf" grep -q '^vl_init_q=0xf$' build/xu1.out
check "compile xu on iverilog" iverilog -o build/xu_iv xu.v tb_xu_iv.v
vvp build/xu_iv > build/xu_iv.out
check "iverilog preserves 4-state x before first load" grep -q '^iv_init_q=x$' build/xu_iv.out
check "iverilog loads 0x5 on posedge clk" grep -q '^iv_loaded_q=5$' build/xu_iv.out

echo "=== 4. Delay control: --no-timing vs --timing ==="
verilator --cc --no-timing --Mdir build/obj_notm delay_demo.sv > build/notm.out 2>&1
RC_NOTM=$?
check "--no-timing rejects #10 with STMTDLY" \
  bash -c "test $RC_NOTM -ne 0 && grep -q 'Warning-STMTDLY' build/notm.out"
check "build delay_demo with --binary --timing" \
  bash -c 'verilator --binary --timing -j 2 --Mdir build/obj_tm delay_demo.sv > build/tm_build.log 2>&1'
./build/obj_tm/Vdelay_demo > build/tm.out
check "--timing advances time from 0 to 10000 ps (10ns)" \
  bash -c 'grep -q "^t=0 v=1$" build/tm.out && grep -q "^t=10000 v=9$" build/tm.out'

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
