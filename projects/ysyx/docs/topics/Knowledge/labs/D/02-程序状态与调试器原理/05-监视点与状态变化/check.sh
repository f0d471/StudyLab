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

rm -rf build && mkdir -p build

echo "=== 1. Little-endian byte-write watchpoint dissection (wp_sim.c) ==="
check "compile wp_sim" gcc -O0 -Wall -Wextra wp_sim.c -o build/wp_sim
./build/wp_sim > build/wp_sim.out
check "initial bytes at 0x80000010 are [ef be ad de] = 0xdeadbeef" grep -q '^before bytes=\[ef be ad de\] word=0xdeadbeef$' build/wp_sim.out
check "sb triggers watchpoint 0xdeadbeef -> 0xdeadbe00 at next PC 0x80000008" grep -q '^wp_trigger addr=0x80000010 old=0xdeadbeef new=0xdeadbe00 stopped_pc=0x80000008$' build/wp_sim.out
check "first stop enters SIM_STOP(1) at PC 0x80000008" grep -q '^after_stop1 state=1 pc=0x80000008$' build/wp_sim.out
check "after sb little-endian bytes are [00 be ad de] = 0xdeadbe00" grep -q '^after_sb bytes=\[00 be ad de\] word=0xdeadbe00$' build/wp_sim.out
check "watchpoint trigger does NOT overwrite SIM_END(2) after ebreak" grep -q '^after_ebreak state=2 pc=0x8000000c$' build/wp_sim.out

echo "=== 2. Software watchpoint overhead benchmark (watch_cost.c) ==="
check "compile watch_cost (-O0 -g)" gcc -O0 -g -Wall -Wextra watch_cost.c -o build/watch_cost
./build/watch_cost 400000 > build/cost.out
check "plain, cheap, and reeval sums match" grep -q '^plain=79999800000 cheap=79999800000 reeval=79999800000$' build/cost.out
check "reeval_ratio is measured and > 2.0" awk '/reeval_ratio=/{sub(/.*reeval_ratio=/, ""); if ($1 + 0 > 2.0) exit 0; else exit 1}' build/cost.out

echo "=== 3. GDB hardware watchpoint comparison ==="
gdb -q -batch -nx \
  -ex "break main" \
  -ex "run 100 fire" \
  -ex "watch g_watch" \
  -ex "continue" \
  -ex "continue" \
  ./build/watch_cost > build/gdb_hw_wp.out 2>&1
check "GDB sets Hardware watchpoint on g_watch" grep -q 'Hardware watchpoint 2: g_watch' build/gdb_hw_wp.out
check "GDB captures Old value = 1 and New value = 2" bash -c 'grep -q "Old value = 1" build/gdb_hw_wp.out && grep -q "New value = 2" build/gdb_hw_wp.out'

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
