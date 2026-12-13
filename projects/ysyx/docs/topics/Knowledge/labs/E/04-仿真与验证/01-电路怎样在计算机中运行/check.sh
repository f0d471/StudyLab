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

rm -rf build && mkdir -p build

echo "=== 1. Minimum binary simulation (our.v) ==="
check "build our.v with --binary" \
  bash -c 'verilator --binary -j 2 --Mdir build/obj_our our.v > build/our_build.log 2>&1'
./build/obj_our/Vour > build/our.out
check "our.v prints Hello World" grep -q '^Hello World$' build/our.out

echo "=== 2. Combinational model & why eval() is required (top.v) ==="
check "build top.v + tb_eval.cpp with --cc --exe --build" \
  bash -c 'verilator --cc --exe --build -Wall -j 2 --Mdir build/obj_top top.v tb_eval.cpp > build/top_build.log 2>&1'
check "generated Vtop___024root__0.cpp computes a ^ b inside _eval_ico" \
  bash -c 'grep -q "_eval_ico" build/obj_top/Vtop___024root__0.cpp && grep -q "vlSelfRef.a" build/obj_top/Vtop___024root__0.cpp && grep -q "\^" build/obj_top/Vtop___024root__0.cpp'
./build/obj_top/Vtop > build/eval.out
check "initial 0^0 after eval() is 0" grep -q '^after_eval_00=0$' build/eval.out
check "writing b=1 without eval() still reads stale f=0" grep -q '^before_eval_01=0$' build/eval.out
check "calling eval() updates f to 1" grep -q '^after_eval_01=1$' build/eval.out
check "1^1 after eval() returns to 0" grep -q '^after_eval_11=0$' build/eval.out

echo "=== 3. Port bit-width overflow caught by --runtime-debug ==="
check "build tb_badport with --runtime-debug" \
  bash -c 'verilator --cc --exe --build --runtime-debug -j 2 --Mdir build/obj_dbg top.v tb_badport.cpp > build/dbg_build.log 2>&1'
./build/obj_dbg/Vtop > build/dbg.out 2>&1
RC_DBG=$?
check "--runtime-debug aborts when writing 2 to 1-bit port a" \
  bash -c "test $RC_DBG -ne 0 && grep -q 'overflows what the signal' build/dbg.out"

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
