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
command -v make      >/dev/null 2>&1 || { echo "make missing"; exit 1; }

rm -rf build && mkdir -p build

echo "=== 1. VCD text waveform generation & anatomy ==="
check "build VCD binary with --trace" \
  bash -c 'verilator --cc --exe --build --trace -Wall -j 2 --Mdir build/obj_vcd cnt.v tb_wave.cpp > build/vcd_build.log 2>&1'
./build/obj_vcd/Vcnt build/wave_post.vcd post 200 > build/vcd_post.out
check "post-eval VCD run reaches final_q=200" grep -q '^done cycles=200 final_q=200 mode=post$' build/vcd_post.out
check "VCD header contains \$timescale, \$var, and \$enddefinitions" \
  bash -c 'grep -q "\$timescale" build/wave_post.vcd && grep -q "\$var wire 8 .* q" build/wave_post.vcd && grep -q "\$enddefinitions" build/wave_post.vcd'
check "VCD records time step #0 and #3 with q=1 (b00000001)" \
  bash -c 'grep -q "^#0$" build/wave_post.vcd && awk "/^#3$/{f=1;next} /^#4$/{f=0} f" build/wave_post.vcd | grep -q "^b00000001 "'

echo "=== 2. Sampling order: pre-eval vs post-eval dump() ==="
./build/obj_vcd/Vcnt build/wave_pre.vcd pre 4 > build/vcd_pre.out
./build/obj_vcd/Vcnt build/wave_post4.vcd post 4 > build/vcd_post4.out
check "post-eval dump at #3 records q=1 (b00000001) on first posedge" \
  bash -c 'awk "/^#3$/{f=1;next} /^#4$/{f=0} f" build/wave_post4.vcd | grep -q "^b00000001 "'
check "pre-eval dump at #3 misses q=1 (delays transition until #4)" \
  bash -c '! (awk "/^#3$/{f=1;next} /^#4$/{f=0} f" build/wave_pre.vcd | grep -q "^b00000001 ") && (awk "/^#4$/{f=1;next} /^#5$/{f=0} f" build/wave_pre.vcd | grep -q "^b00000001 ")'

echo "=== 3. FST binary waveform & compression ratio ==="
check "build FST binary with --trace-fst" \
  bash -c 'verilator --cc --exe --build --trace-fst -Wall -j 2 -CFLAGS "-DUSE_FST" --Mdir build/obj_fst cnt.v tb_wave.cpp > build/fst_build.log 2>&1'
./build/obj_fst/Vcnt build/wave_post.fst post 200 > build/fst_post.out
VCD_BYTES=$(wc -c < build/wave_post.vcd)
FST_BYTES=$(wc -c < build/wave_post.fst)
echo "INFO  vcd_bytes=$VCD_BYTES fst_bytes=$FST_BYTES"
check "FST file is non-empty and strictly smaller than VCD over 200 cycles" \
  bash -c "test $FST_BYTES -gt 0 && test $FST_BYTES -lt $VCD_BYTES"

echo "=== 4. One-command Makefile simulation ==="
check "make sim builds and produces build/make_sim/cnt.fst" \
  bash -c 'make sim > build/make_sim.log 2>&1 && test -s build/make_sim/cnt.fst'

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
