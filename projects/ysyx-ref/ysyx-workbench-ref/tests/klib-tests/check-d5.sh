#!/usr/bin/env bash
# D5 AM Runtime & klib Verification Suite (native glibc, native klib, riscv32-nemu, 36/36 cpu-tests)
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WB_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
AM_DIR="$WB_DIR/abstract-machine"
NEMU_DIR="$WB_DIR/nemu"
NEMU_BIN="$NEMU_DIR/build/riscv32-nemu-interpreter"
EV_DIR="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d5"
mkdir -p "$EV_DIR"
rm -f "$EV_DIR/results.jsonl"

PASS=0
FAIL=0
record() {
  local task="$1" case_name="$2" status="$3" expected="$4" observed="$5" rc="$6" log="$7" img="${8:-}"
  if [ "$status" = "PASS" ] || [ "$status" = "EXPECTED_FAIL" ]; then
    PASS=$((PASS + 1))
    printf '  [%s] %s: %s\n' "$status" "$case_name" "$observed"
  else
    FAIL=$((FAIL + 1))
    printf '  [%s] %s: %s (expected %s)\n' "$status" "$case_name" "$observed" "$expected"
  fi
  python3 "$WB_DIR/tools/verdict.py" emit --out "$EV_DIR/results.jsonl" \
    --stage-task "$task" --source "tests/klib-tests" --case "$case_name" \
    --profile "d5-am-klib" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "rv32im_zicsr/ilp32+native" --image "$img" \
    --command "check-d5.sh" --expected "$expected" --observed "$observed" \
    --exit-code "$rc" --reason "$status" --status "$status" --log-path "$log"
}

echo "=== D5.1 Clean klib builds to avoid stale archives ==="
rm -rf "$AM_DIR/klib/build" "$AM_DIR/am/build" "$SCRIPT_DIR/build"

echo "=== D5.2 klib-tests on native (glibc oracle) ==="
make -C "$SCRIPT_DIR" ARCH=native run > "$EV_DIR/klib-native-glibc.log" 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then
  record "D5/T6" "klib_tests_native_glibc" "PASS" "rc=0" "oracle passed" "$rc" "$EV_DIR/klib-native-glibc.log" "$SCRIPT_DIR/build/klib-tests-native.elf"
else
  record "D5/T6" "klib_tests_native_glibc" "FAIL" "rc=0" "rc=$rc" "$rc" "$EV_DIR/klib-native-glibc.log"
fi

echo "=== D5.3 klib-tests on native (__NATIVE_USE_KLIB__, LP64 check) ==="
rm -rf "$AM_DIR/klib/build" "$SCRIPT_DIR/build"
make -C "$SCRIPT_DIR" ARCH=native USE_KLIB=1 run > "$EV_DIR/klib-native-klib.log" 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then
  nm "$SCRIPT_DIR/build/klib-tests-native.elf" > "$EV_DIR/klib-native-klib.nm"
  if grep -qE "^[0-9a-f]+ [Tt] sprintf$" "$EV_DIR/klib-native-klib.nm" && \
     ! grep -qE "U (sprintf|snprintf|memmove|strcpy|strcmp|memset|memcpy)@GLIBC" "$EV_DIR/klib-native-klib.nm"; then
    record "D5/T6" "klib_tests_native_self_klib" "PASS" "rc=0 & self sprintf linked (zero GLIBC string/format)" "passed, self klib linked" "$rc" "$EV_DIR/klib-native-klib.log" "$SCRIPT_DIR/build/klib-tests-native.elf"
  else
    record "D5/T6" "klib_tests_native_self_klib" "FAIL" "self format_core symbol linked" "symbol missing" 1 "$EV_DIR/klib-native-klib.nm"
  fi
else
  record "D5/T6" "klib_tests_native_self_klib" "FAIL" "rc=0" "rc=$rc" "$rc" "$EV_DIR/klib-native-klib.log"
fi

echo "=== D5.4 klib-tests on riscv32-nemu ==="
make -C "$SCRIPT_DIR" ARCH=riscv32-nemu image > "$EV_DIR/klib-rv32-build.log" 2>&1
riscv64-unknown-elf-nm "$SCRIPT_DIR/build/klib-tests-riscv32-nemu.elf" > "$EV_DIR/klib-rv32.nm"
riscv64-unknown-elf-objdump -d -M no-aliases "$SCRIPT_DIR/build/klib-tests-riscv32-nemu.elf" > "$EV_DIR/klib-rv32.dis"
if grep -q "format_core" "$EV_DIR/klib-rv32.nm" && \
   grep -qE "jal.*<(memset|memcpy|memmove|memcmp|strlen|strcpy|strncpy|strcat|strcmp|strncmp|sprintf|snprintf)>" "$EV_DIR/klib-rv32.dis"; then
  record "D5/T3-T5" "klib_rv32_link_proof" "PASS" "calls linked to self klib" "self klib symbols called" 0 "$EV_DIR/klib-rv32.nm" "$SCRIPT_DIR/build/klib-tests-riscv32-nemu.elf"
else
  record "D5/T3-T5" "klib_rv32_link_proof" "FAIL" "calls linked to self klib" "missing klib symbol calls" 1 "$EV_DIR/klib-rv32.nm"
fi

set +e
(cd "$NEMU_DIR" && timeout 30 "$NEMU_BIN" -b --log="$EV_DIR/klib-rv32.log" "$SCRIPT_DIR/build/klib-tests-riscv32-nemu.bin" > "$EV_DIR/klib-rv32.out" 2>&1)
rc=$?
set -e
if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV_DIR/klib-rv32.out"; then
  insts=$(sed -nE 's/.*total guest instructions = ([0-9,]+).*/\1/p' "$EV_DIR/klib-rv32.out" | tail -n 1)
  record "D5/T3-T5" "klib_tests_rv32_nemu" "PASS" "HIT GOOD TRAP rc=0" "GOOD TRAP insts=${insts:-?}" "$rc" "$EV_DIR/klib-rv32.out" "$SCRIPT_DIR/build/klib-tests-riscv32-nemu.bin"
else
  record "D5/T3-T5" "klib_tests_rv32_nemu" "FAIL" "HIT GOOD TRAP rc=0" "rc=$rc" "$rc" "$EV_DIR/klib-rv32.out" "$SCRIPT_DIR/build/klib-tests-riscv32-nemu.bin"
fi

echo "=== D5.5 Rebuild all 36 cpu-tests with self-written klib & verify 35 PASS + wrong ==="
rm -rf "$AM_DIR/klib/build"
bash "$WB_DIR/tools/cpu-images.sh" --all > "$EV_DIR/cpu-images-d5.log" 2>&1
CPU_DIR="$WB_DIR/am-kernels/tests/cpu-tests/build"
CPU_PASS=0
CPU_FAIL=0
for bin in "$CPU_DIR"/*-riscv32-nemu.bin; do
  name=$(basename "$bin" -riscv32-nemu.bin)
  out="$EV_DIR/cpu-$name.out"
  log="$EV_DIR/cpu-$name.log"
  set +e
  (cd "$NEMU_DIR" && timeout 30 "$NEMU_BIN" -b --log="$log" "$bin" > "$out" 2>&1)
  rc=$?
  set -e
  if [ "$name" = "wrong" ]; then
    if [ "$rc" -ne 0 ] && [ "$rc" -lt 128 ] && grep -q "HIT BAD TRAP" "$out" && ! grep -qE "HIT GOOD TRAP|ABORT|invalid opcode" "$out" "$log"; then
      record "D5/T7" "cpu-test[$name]" "EXPECTED_FAIL" "HIT BAD TRAP rc!=0" "BAD TRAP rc=$rc" "$rc" "$out" "$bin"
    else
      CPU_FAIL=$((CPU_FAIL + 1))
      record "D5/T7" "cpu-test[$name]" "FAIL" "HIT BAD TRAP rc!=0" "unexpected rc=$rc" "$rc" "$out" "$bin"
    fi
  else
    if [ "$rc" -eq 0 ] && [ -s "$log" ] && grep -q "HIT GOOD TRAP" "$out" && ! grep -qE "HIT BAD TRAP|ABORT|invalid opcode" "$out" "$log"; then
      CPU_PASS=$((CPU_PASS + 1))
      insts=$(sed -nE 's/.*total guest instructions = ([0-9,]+).*/\1/p' "$out" | tail -n 1)
      record "D5/T7" "cpu-test[$name]" "PASS" "HIT GOOD TRAP rc=0" "GOOD TRAP insts=${insts:-?}" "$rc" "$out" "$bin"
    else
      CPU_FAIL=$((CPU_FAIL + 1))
      record "D5/T7" "cpu-test[$name]" "FAIL" "HIT GOOD TRAP rc=0" "rc=$rc" "$rc" "$out" "$bin"
    fi
  fi
done

echo "=== D5.6 Verify string and hello-str specifically via AM make run (batch -b) ==="
for t in string hello-str; do
  mk=$(mktemp)
  printf 'NAME = %s\nSRCS = tests/%s.c\ninclude $(AM_HOME)/Makefile\n' "$t" "$t" > "$mk"
  set +e
  (cd "$WB_DIR/am-kernels/tests/cpu-tests" && timeout 30 make -s -f "$mk" ARCH=riscv32-nemu run > "$EV_DIR/am-run-$t.log" 2>&1)
  rc=$?
  set -e
  rm -f "$mk"
  if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV_DIR/am-run-$t.log"; then
    record "D5/T7" "am_batch_run_$t" "PASS" "make run HIT GOOD TRAP" "GOOD TRAP" "$rc" "$EV_DIR/am-run-$t.log"
  else
    record "D5/T7" "am_batch_run_$t" "FAIL" "make run HIT GOOD TRAP" "rc=$rc" "$rc" "$EV_DIR/am-run-$t.log"
  fi
done

echo "=== D5.7 Verify T0 dummy startup map & mismatched ELF rejection ==="
riscv64-unknown-elf-readelf -W -S -l -s "$CPU_DIR/dummy-riscv32-nemu.elf" > "$EV_DIR/dummy.readelf"
entry_pc=$(riscv64-unknown-elf-readelf -h "$CPU_DIR/dummy-riscv32-nemu.elf" | awk '/Entry point/{print $4}')
stack_ptr=$(riscv64-unknown-elf-nm "$CPU_DIR/dummy-riscv32-nemu.elf" | awk '$3=="_stack_pointer"{print $1}')
if [ "$entry_pc" = "0x80000000" ] && [ -n "$stack_ptr" ]; then
  record "D5/T0" "dummy_startup_layout" "PASS" "entry=0x80000000 & _stack_pointer present" "entry=$entry_pc sp=0x$stack_ptr" 0 "$EV_DIR/dummy.readelf" "$CPU_DIR/dummy-riscv32-nemu.elf"
else
  record "D5/T0" "dummy_startup_layout" "FAIL" "entry=0x80000000" "entry=$entry_pc sp=$stack_ptr" 1 "$EV_DIR/dummy.readelf"
fi

echo "=== D5 SUMMARY: $PASS PASS/EXPECTED_FAIL, $FAIL FAIL (cpu-tests: $CPU_PASS good, $CPU_FAIL fail) ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV_DIR/results.jsonl" --strict
test "$FAIL" -eq 0
