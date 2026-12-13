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

echo "=== 1. ASan Shadow Memory & Redzone encoding probe ==="
check "compile asan_shadow (-fsanitize=address)" gcc -O0 -g -fsanitize=address -Wall -Wextra asan_shadow.c -o build/asan_shadow
./build/asan_shadow > build/shadow.out 2>&1
check "asan_shadow exits 0" test "$?" -eq 0
check "shadow mapping scale=3 offset=0x7fff8000" grep -q '^shadow_scale=3 shadow_offset=0x7fff8000$' build/shadow.out
check "stack valid region shadow=0x00" grep -q '^stack_in    shadow=0x00 poisoned=0$' build/shadow.out
check "stack left redzone shadow=0xf1" grep -q '^stack_rzL   shadow=0xf1 poisoned=1$' build/shadow.out
check "stack mid redzone shadow=0xf2" grep -q '^stack_rzMid shadow=0xf2 poisoned=1$' build/shadow.out
check "stack right redzone shadow=0xf3" grep -q '^stack_rzR   shadow=0xf3 poisoned=1$' build/shadow.out
check "global right redzone shadow=0xf9" grep -q '^global_in   shadow=0x00 global_rzR shadow=0xf9$' build/shadow.out
check "heap redzone shadow=0xfa (Heap left redzone)" grep -q '^heap_in     shadow=0x00 heap_rzR   shadow=0xfa$' build/shadow.out
check "freed heap quarantine shadow=0xfd" grep -q '^heap_freed  shadow=0xfd poisoned=1$' build/shadow.out

echo "=== 2. ASan + LSan detections and intra-struct blind spot ==="
check "compile asan_cases (-fsanitize=address)" gcc -O0 -g -fsanitize=address -Wall -Wextra asan_cases.c -o build/asan_cases

./build/asan_cases stack > build/stack.out 2>&1
RC_STACK=$?
check "ASan catches stack-buffer-overflow (non-zero)" test "$RC_STACK" -ne 0
check "ASan reports stack-buffer-overflow" grep -q 'AddressSanitizer: stack-buffer-overflow' build/stack.out

./build/asan_cases heap > build/heap.out 2>&1
RC_HEAP=$?
check "ASan catches heap-buffer-overflow (non-zero)" test "$RC_HEAP" -ne 0
check "ASan reports heap-buffer-overflow" grep -q 'AddressSanitizer: heap-buffer-overflow' build/heap.out

./build/asan_cases uaf > build/uaf.out 2>&1
RC_UAF=$?
check "ASan catches heap-use-after-free (non-zero)" test "$RC_UAF" -ne 0
check "ASan reports heap-use-after-free" grep -q 'AddressSanitizer: heap-use-after-free' build/uaf.out

./build/asan_cases leak > build/leak.out 2>&1
RC_LEAK=$?
check "LSan catches 64-byte leak (non-zero)" test "$RC_LEAK" -ne 0
check "LSan reports detected memory leaks 64 byte(s)" grep -q 'Direct leak of 64 byte(s)' build/leak.out

./build/asan_cases intra > build/intra.out 2>&1
RC_INTRA=$?
check "ASan blind spot: intra-struct overflow exits 0" test "$RC_INTRA" -eq 0
check "ASan blind spot: intra-struct silently reads guard=999 (sum=1009)" grep -q '^intra_sum=1009$' build/intra.out

echo "=== 3. UBSan detections and pointer-decay blind spot ==="
check "compile ubsan_cases (-fsanitize=undefined -fno-sanitize-recover=all)" \
  gcc -O0 -g -fsanitize=undefined -fno-sanitize-recover=all -Wall -Wextra ubsan_cases.c -o build/ubsan_cases

./build/ubsan_cases overflow > build/ub_ovf.out 2>&1
RC_OVF=$?
check "UBSan halts on signed integer overflow" test "$RC_OVF" -ne 0
check "UBSan reports signed integer overflow" grep -q 'signed integer overflow' build/ub_ovf.out

./build/ubsan_cases shift > build/ub_sh.out 2>&1
RC_SH=$?
check "UBSan halts on left shift overflow" test "$RC_SH" -ne 0
check "UBSan reports left shift cannot be represented" grep -q 'cannot be represented in type' build/ub_sh.out

./build/ubsan_cases decayed > build/ub_dec.out 2>&1
RC_DEC=$?
check "UBSan blind spot: decayed pointer OOB exits 0" test "$RC_DEC" -eq 0
check "UBSan blind spot: no runtime error on decayed pointer OOB" bash -c '! grep -q "runtime error:" build/ub_dec.out'

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
