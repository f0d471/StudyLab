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

echo "=== 1. In-process simulator debug interface (mini_sdb_api.c) ==="
check "compile mini_sdb_api" gcc -O0 -Wall -Wextra mini_sdb_api.c -o build/mini_sdb_api
./build/mini_sdb_api > build/api.out
check "step0 initial pc=0x80000000 r3=0 mem10=0x11223344" grep -q '^step0 pc=0x80000000 r3=0 mem10=0x11223344$' build/api.out
check "step1 computes r3=30 and advances pc to 0x80000004" grep -q '^step1 pc=0x80000004 r3=30 mem10=0x11223344$' build/api.out
check "step2 writes r3(0x1e) to 0x80000010" grep -q '^step2 pc=0x80000008 r3=30 mem10=0x0000001e$' build/api.out
check "out-of-bounds memory read cleanly rejected" grep -q '^oob_read_ok=0$' build/api.out
check "step3 reaches halted=1" grep -q '^halted=1$' build/api.out

echo "=== 2. Remote GDB debugging against RV32 qemu gdbstub ==="
check "compile rv_remote for RV32I" riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -g -O0 -nostdlib -static rv_remote.c -o build/rv_remote

PORT=23462
qemu-riscv32 -g "$PORT" ./build/rv_remote > build/qemu.out 2>&1 &
QPID=$!
trap 'kill "$QPID" 2>/dev/null || true; wait "$QPID" 2>/dev/null || true' EXIT
sleep 0.5

timeout 15 gdb-multiarch -q -batch -nx \
  -ex "set architecture riscv:rv32" \
  -ex "set debug remote 1" \
  -ex "target remote :$PORT" \
  -ex "info registers pc" \
  -ex "x/1xw &remote_acc" \
  -ex "stepi" \
  -ex "break rv_remote.c:5" \
  -ex "continue" \
  -ex "x/1xw &remote_acc" \
  -ex "detach" \
  ./build/rv_remote > build/remote_gdb.log 2>&1

kill "$QPID" 2>/dev/null || true
wait "$QPID" 2>/dev/null || true
trap - EXIT

check "remote GDB reads initial remote_acc=0x00000100" grep -q '0x00000100' build/remote_gdb.log
check "remote GDB sends RSP memory read \$m packet" grep -qE 'Sending packet: \$m[0-9a-f]+,' build/remote_gdb.log
check "remote GDB uses \$Z0 (stepi + break) at least twice on RV32" bash -c 'test "$(grep -c "Sending packet: \$Z0," build/remote_gdb.log)" -ge 2'
check "remote GDB sends RSP continue \$vCont;c packet" grep -q 'Sending packet: \$vCont;c' build/remote_gdb.log
check "remote GDB observes updated remote_acc=0x00000123" grep -q '0x00000123' build/remote_gdb.log
check "remote GDB detaches via \$D packet" grep -qE 'Sending packet: \$D(;|#)' build/remote_gdb.log

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
