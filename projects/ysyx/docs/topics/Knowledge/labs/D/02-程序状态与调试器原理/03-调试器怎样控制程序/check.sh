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

echo "=== 1. Software breakpoint self-proof (bp_target.c) ==="
check "compile bp_target (-O0 -g -no-pie)" gcc -O0 -g -no-pie -Wall -Wextra bp_target.c -o build/bp_target
./build/bp_target > build/bp_raw.out
check "raw run reads original endbr64 bytes f3 0f 1e fa" grep -q 'compute-bytes: f3 0f 1e fa' build/bp_raw.out
check "raw run computes compute(2) = 7" grep -q 'compute(2) = 7' build/bp_raw.out

gdb -q -batch -nx \
  -ex "break *compute" \
  -ex "run" \
  -ex "printf \"gdb-view: \"" \
  -ex "x/1bx compute" \
  -ex "continue" \
  -ex "continue" \
  ./build/bp_target > build/bp_gdb.out 2>&1
check "GDB stop-time view restores original 0xf3" grep -qE 'gdb-view:.*0xf3' build/bp_gdb.out
check "inferior self-read sees live 0xCC patch (cc 0f 1e fa)" grep -q 'compute-bytes: cc 0f 1e fa' build/bp_gdb.out
check "inferior still finishes with compute(2) = 7" grep -q 'compute(2) = 7' build/bp_gdb.out

echo "=== 2. Address breakpoint (*compute) vs symbol breakpoint (compute) & mid-insn ==="
gdb -q -batch -nx \
  -ex "break compute" \
  -ex "run" \
  -ex "print x" \
  -ex "continue" \
  -ex "continue" \
  ./build/bp_target > build/sym_bp.out 2>&1
check "symbol break skips prologue and sees valid x=1" grep -q 'Breakpoint 1, compute (x=1)' build/sym_bp.out

gdb -q -batch -nx \
  -ex "break *(compute+3)" \
  -ex "run" \
  ./build/bp_target > build/mid_bp.out 2>&1
check "mid-instruction break *(compute+3) never fires as compute(1) returns 4" bash -c 'grep -q "compute(1) = 4" build/mid_bp.out && ! grep -q "Breakpoint 1," build/mid_bp.out'

echo "=== 3. Minimal ptrace controller (mini_ctrl.c) ==="
check "compile mini_ctrl" gcc -O0 -Wall -Wextra mini_ctrl.c -o build/mini_ctrl
COMP_ADDR=$(nm build/bp_target | awk '$3=="compute"{print $1}')
check "resolve compute address" test -n "$COMP_ADDR"
./build/mini_ctrl ./build/bp_target "0x$COMP_ADDR" > build/ctrl.out 2>&1
check "ptrace observes orig_byte=0xf3" grep -q '^orig_byte=0xf3$' build/ctrl.out
check "ptrace catches SIGTRAP(5) with rip_delta=1" grep -q '^trap_sig=5 rip_delta=1$' build/ctrl.out
check "ptrace single-step advances 4 bytes over endbr64" grep -q '^single_step_bytes=4$' build/ctrl.out
check "ptrace child exits normally code=0" grep -q '^exited=1 code=0$' build/ctrl.out

echo "=== 4. Optimization impact on debugging (opt_step.c) ==="
check "compile opt_step -O0 -g" gcc -O0 -g -Wall -Wextra opt_step.c -o build/opt_o0
check "compile opt_step -O2 -g" gcc -O2 -g -Wall -Wextra opt_step.c -o build/opt_o2
gdb -q -batch -nx -ex "break eval_pair" -ex "run" -ex "next" -ex "print mid" ./build/opt_o0 > build/o0_gdb.out 2>&1
gdb -q -batch -nx -ex "break eval_pair" -ex "run" -ex "info locals" ./build/opt_o2 > build/o2_gdb.out 2>&1
check "-O0 preserves mid=23" grep -q '= 23$' build/o0_gdb.out
check "-O2 optimizes away mid (<optimized out>)" grep -q 'mid = <optimized out>' build/o2_gdb.out

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
