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

echo "=== 1. Build buggy_sum (plain, ASan, UBSan) ==="
check "compile buggy_sum (-O0 -g)" gcc -O0 -g -Wall -Wextra buggy_sum.c -o build/buggy_sum
check "compile buggy_sum ASan" gcc -O0 -g -fsanitize=address -Wall -Wextra buggy_sum.c -o build/buggy_sum_asan
check "compile buggy_sum UBSan" gcc -O0 -g -fsanitize=undefined -fno-sanitize-recover=all -Wall -Wextra buggy_sum.c -o build/buggy_sum_ubsan

echo "=== 2. Reproduce same bug giving right vs wrong result ==="
./build/buggy_sum lucky > build/lucky.out
./build/buggy_sum broken > build/broken.out
check "lucky layout silently produces expected sum=100" grep -q '^sum=100$' build/lucky.out
check "broken layout produces corrupted sum=177" grep -q '^sum=177$' build/broken.out

echo "=== 3. Trace buggy_sum in GDB (break, bt, frame, x, print) ==="
gdb -q -batch -nx \
  -ex "break sum" \
  -ex "run broken" \
  -ex "bt" \
  -ex "frame 1" \
  -ex "info locals" \
  -ex "frame 0" \
  -ex "x/5dw a" \
  -ex "break buggy_sum.c:7 if i == 4" \
  -ex "continue" \
  -ex "print i" \
  -ex "print a[i]" \
  -ex "print result" \
  -ex "next" \
  -ex "print result" \
  -ex "continue" \
  ./build/buggy_sum > build/gdb_trace.out 2>&1

check "GDB hits breakpoint at sum(n=4)" grep -q 'Breakpoint 1, sum (a=.*, n=4)' build/gdb_trace.out
check "GDB bt shows #0 sum and #1 main" bash -c 'grep -q "#0  sum" build/gdb_trace.out && grep -q "#1 .* in main" build/gdb_trace.out'
check "GDB x/5dw a reveals 5th word 77 after 10 20 30 40" grep -qE '10[[:space:]]+20[[:space:]]+30[[:space:]]+40' build/gdb_trace.out
check "GDB conditional stop at i==4 prints a[i]=77" grep -q '= 77$' build/gdb_trace.out
check "GDB observes result jump from 100 to 177" bash -c 'grep -q "= 100$" build/gdb_trace.out && grep -q "= 177$" build/gdb_trace.out'

echo "=== 4. Compare ASan vs UBSan on standalone stack array ==="
./build/buggy_sum_asan stack > build/asan_stack.out 2>&1
RC_ASAN=$?
check "ASan catches standalone stack OOB (non-zero)" test "$RC_ASAN" -ne 0
check "ASan reports stack-buffer-overflow at buggy_sum.c:7" grep -q 'AddressSanitizer: stack-buffer-overflow' build/asan_stack.out
check "ASan shows [f2] stack redzone in shadow map" grep -qE '\[(f2|f3)\]' build/asan_stack.out

./build/buggy_sum_ubsan stack > build/ubsan_stack.out 2>&1
RC_UBSAN=$?
check "UBSan misses decayed-pointer OOB (exits 0)" test "$RC_UBSAN" -eq 0
check "UBSan prints no runtime error on decayed int* a" bash -c '! grep -q "runtime error:" build/ubsan_stack.out'

echo "=== 5. Fault -> Error -> Failure chain (fef_chain.c) ==="
gcc -O0 -g -Wall -Werror fef_chain.c -o build/fef_werr > build/fef_werr.out 2>&1
RC_WERR=$?
check "-Wall -Werror catches if (p = NULL) at compile time" test "$RC_WERR" -ne 0
check "compiler diagnoses -Werror=parentheses" grep -q 'Werror=parentheses' build/fef_werr.out

check "compile fef_chain raw (buggy)" gcc -O0 -g fef_chain.c -o build/fef_raw
./build/fef_raw > build/fef_raw.out 2>&1
RC_RAW=$?
check "raw fef_chain dies with SIGSEGV (139)" test "$RC_RAW" -eq 139

check "compile fef_chain with assert (-DUSE_ASSERT)" gcc -O0 -g -DUSE_ASSERT fef_chain.c -o build/fef_assert
./build/fef_assert > build/fef_assert.out 2>&1
RC_AST=$?
check "assert stops before deref with SIGABRT (134)" test "$RC_AST" -eq 134
check "assert prints stop message" grep -q 'stop before the deref' build/fef_assert.out

check "compile fef_chain fixed (-DFIXED)" gcc -O0 -g -Wall -Werror -DFIXED fef_chain.c -o build/fef_fixed
./build/fef_fixed > build/fef_fixed.out 2>&1
check "fixed exit status" test "$?" -eq 0
check "fixed fef_chain handles missing key" grep -q 'key not found, nothing to write' build/fef_fixed.out

line=$(grep -n 'if (p = NULL).*fault' fef_chain.c | cut -d: -f1)
gdb -nx -batch build/fef_raw -ex "break fef_chain.c:$line" -ex run \
  -ex 'printf "before_null=%d\n",p==0' -ex next \
  -ex 'printf "after_null=%d\n",p==0' -ex 'frame' >build/fef_step.out 2>&1
check "key absent before assignment" grep -qx 'before_null=1' build/fef_step.out
check "assignment still leaves p null" grep -qx 'after_null=1' build/fef_step.out
check "wrong branch reaches store" grep -Fq '*p = 42;' build/fef_step.out

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
