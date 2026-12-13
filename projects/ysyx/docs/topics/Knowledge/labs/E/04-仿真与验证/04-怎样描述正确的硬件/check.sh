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

echo "=== 1. Blocking race vs non-blocking swap ==="
verilator --lint-only -Wall blk_race.v > build/blk_lint.out 2>&1
RC_BLK=$?
check "Verilator -Wall catches BLKSEQ on blk_race.v" \
  bash -c "test $RC_BLK -ne 0 && grep -q 'Warning-BLKSEQ' build/blk_lint.out"
check "Verilator -Wall passes nba_swap.v cleanly" \
  bash -c 'verilator --lint-only -Wall nba_swap.v > build/nba_lint.out 2>&1'
check "compile swap comparison on iverilog" \
  iverilog -o build/swap_iv blk_race.v nba_swap.v tb_swap_iv.v
vvp build/swap_iv > build/swap_iv.out
check "blocking race collapses to x=2 y=2" grep -q '^blk_race x=2 y=2$' build/swap_iv.out
check "non-blocking swap exchanges to x=2 y=1" grep -q '^nba_swap x=2 y=1$' build/swap_iv.out

echo "=== 2. Latch inference vs complete combinational assignment ==="
verilator --lint-only -Wall lat_bad.v > build/lat_bad.out 2>&1
RC_LAT=$?
check "Verilator -Wall catches LATCH on lat_bad.v" \
  bash -c "test $RC_LAT -ne 0 && grep -q 'Warning-LATCH' build/lat_bad.out"
check "Verilator -Wall passes lat_good.v cleanly" \
  bash -c 'verilator --lint-only -Wall lat_good.v > build/lat_good.out 2>&1'

echo "=== 3. Structural Reg / MuxKey templates equivalence ==="
check "lint eq_top + templates with -Wall (zero warnings)" \
  bash -c 'verilator --lint-only -Wall -Wno-DECLFILENAME --top-module eq_top eq_top.v mux2a.v mux2t.v cnta.v cntt.v tpl.v > build/eq_lint.out 2>&1'
check "build eq_top + tb_eq.cpp" \
  bash -c 'verilator --cc --exe --build -Wall -Wno-DECLFILENAME -j 2 --top-module eq_top --Mdir build/obj_eq eq_top.v mux2a.v mux2t.v cnta.v cntt.v tpl.v tb_eq.cpp > build/eq_build.log 2>&1'
./build/obj_eq/Veq_top > build/eq.out
check "behavioral and template implementations match across 8 mux vectors and 16 cycles (final_q=10)" \
  grep -q '^eq_ok mux_checks=8 cnt_checks=16 final_q=10$' build/eq.out

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
