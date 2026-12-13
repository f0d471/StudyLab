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

echo "=== 1. Build target and mini_tracer ==="
check "compile pt_target (-no-pie -g -O0)" gcc -O0 -g -no-pie -Wall -Wextra pt_target.c -o build/pt_target
objdump -d build/pt_target > build/pt_target.dis
check "pt_target add1 starts with endbr64 (f3 0f 1e fa)" bash -c 'grep -A 2 "<add1>:" build/pt_target.dis | grep -q "f3 0f 1e fa"'
check "compile mini_tracer" gcc -O0 -Wall -Wextra mini_tracer.c -o build/mini_tracer

ADD1_ADDR=$(nm build/pt_target | awk '$3=="add1"{print $1}')
WVAR_ADDR=$(nm build/pt_target | awk '$3=="watched_var"{print $1}')
check "resolve add1 symbol address" test -n "$ADD1_ADDR"
check "resolve watched_var symbol address" test -n "$WVAR_ADDR"

echo "=== 2. Software breakpoint + single-step via ptrace ==="
./build/mini_tracer swbp ./build/pt_target "0x$ADD1_ADDR" > build/swbp.out 2>&1
SWBP_RC=$?
check "swbp exits 0" test "$SWBP_RC" -eq 0
check "swbp reads original endbr64 byte 0xf3" grep -q '^swbp_orig_byte=0xf3$' build/swbp.out
check "swbp rip advances by 1 byte after int3" grep -q 'delta=1$' build/swbp.out
check "swbp rewinds rip back to bp_addr (delta=0)" grep -q '^swbp_rewound_delta=0$' build/swbp.out
check "swbp single-step advances 4 bytes over endbr64" grep -q 'step_len=4$' build/swbp.out
check "swbp target outputs normal result 42" grep -q 'target_res=42 watched=0x30' build/swbp.out
check "swbp child exits normally code=0" grep -q '^swbp_child_exited=1 code=0$' build/swbp.out

echo "=== 3. Hardware watchpoint via ptrace DR0/DR7 ==="
./build/mini_tracer hwwp ./build/pt_target "0x$WVAR_ADDR" > build/hwwp.out 2>&1
HWWP_RC=$?
check "hwwp exits 0" test "$HWWP_RC" -eq 0
check "hwwp writes DR0 and DR7 successfully" grep -q '^hwwp_poke_dr0=0 poke_dr7=0$' build/hwwp.out
check "hwwp catches first write 0x20 with DR6.B0=1" grep -q '^hwwp_hit=1 sig=5 dr6_b0=1 val=0x20$' build/hwwp.out
check "hwwp catches second write 0x30 with DR6.B0=1" grep -q '^hwwp_hit=2 sig=5 dr6_b0=1 val=0x30$' build/hwwp.out
check "hwwp child exits normally code=0" grep -q '^hwwp_child_exited=1 code=0$' build/hwwp.out

echo "=== 4. Altering execution via ptrace register write ==="
./build/mini_tracer alter ./build/pt_target "0x$ADD1_ADDR" > build/alter.out 2>&1
ALTER_RC=$?
check "alter exits 0" test "$ALTER_RC" -eq 0
check "alter observes original arg rdi=41" grep -q '^alter_before_rdi=41$' build/alter.out
check "alter sets rdi=99" grep -q '^alter_after_rdi=99$' build/alter.out
check "alter changes program output to target_res=100" grep -q 'target_res=100 watched=0x30' build/alter.out

echo "=== 5. Side-by-side GDB verification ==="
gdb -q -batch -nx \
  -ex "break add1" \
  -ex "run" \
  -ex "print x" \
  -ex "set var x = 99" \
  -ex "watch watched_var" \
  -ex "continue" \
  -ex "continue" \
  -ex "continue" \
  ./build/pt_target > build/gdb_cmp.out 2>&1
check "gdb hits add1 with x=41" grep -q 'Breakpoint 1, add1 (x=41)' build/gdb_cmp.out
check "gdb hardware watchpoint catches 16->32" grep -q 'Old value = 16' build/gdb_cmp.out
check "gdb hardware watchpoint catches 32->48" grep -q 'New value = 48' build/gdb_cmp.out
check "gdb altered execution prints target_res=100" grep -q 'target_res=100 watched=0x30' build/gdb_cmp.out

echo "=== 6. RISC-V ebreak (RV32I) and c.ebreak (RV32IC) encoding check ==="
cat > build/rv_brk32.S << 'EOF'
.globl _start
_start:
  ebreak
EOF
cat > build/rv_brk16.S << 'EOF'
.globl _start
_start:
  c.ebreak
EOF
check "assemble RV32I ebreak" riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -c build/rv_brk32.S -o build/rv_brk32.o
check "assemble RV32IC c.ebreak" riscv64-linux-gnu-gcc -march=rv32ic -mabi=ilp32 -nostdlib -c build/rv_brk16.S -o build/rv_brk16.o
riscv64-linux-gnu-objdump -d build/rv_brk32.o > build/rv_brk32.dis
riscv64-linux-gnu-objdump -d build/rv_brk16.o > build/rv_brk16.dis
check "RV32I ebreak encodes as 00100073" grep -qE '00100073[[:space:]]+ebreak' build/rv_brk32.dis
check "RV32C c.ebreak encodes as 9002" grep -qE '9002[[:space:]]+ebreak' build/rv_brk16.dis

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
