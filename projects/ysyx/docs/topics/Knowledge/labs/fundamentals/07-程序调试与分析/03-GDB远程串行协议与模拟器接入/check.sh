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

echo "=== 1. Build and verify RSP frame codec ==="
check "compile rsp_codec" gcc -O0 -Wall -Wextra rsp_codec.c -o build/rsp_codec
./build/rsp_codec > build/codec.out
check "checksum of ? is 3f" grep -qF 'frame=$?#3f valid=1' build/codec.out
check "checksum of g is 67" grep -qF 'frame=$g#67 valid=1' build/codec.out
check "checksum of vCont? is 49" grep -qF 'frame=$vCont?#49 valid=1' build/codec.out
check "checksum of D is 44" grep -qF 'frame=$D#44 valid=1' build/codec.out
check "bad checksum rejected" grep -q '^bad_csum_valid=0$' build/codec.out
check "RV32 little-endian hex encoding" grep -q '^rv32_pc_le_hex=74000100 decoded=0x00010074$' build/codec.out
check "RSP escape rule XOR 0x20" grep -q '^escape_hash=0x23->0x7d,0x03 unescaped=0x23$' build/codec.out

echo "=== 2. Build RV32 target and capture real GDB RSP dialogue ==="
check "compile rv_rsp for RV32I" riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -g -O0 -nostdlib -static rv_rsp.c -o build/rv_rsp

PORT=23461
qemu-riscv32 -g "$PORT" ./build/rv_rsp > build/qemu.out 2>&1 &
QPID=$!
trap 'kill "$QPID" 2>/dev/null || true; wait "$QPID" 2>/dev/null || true' EXIT
sleep 0.5

gdb-multiarch -q -batch -nx \
  -ex "set architecture riscv:rv32" \
  -ex "set debug remote 1" \
  -ex "target remote :$PORT" \
  -ex "info registers pc" \
  -ex "x/1xw &g_val" \
  -ex "stepi" \
  -ex "break rv_rsp.c:5" \
  -ex "continue" \
  -ex "x/1xw &g_val" \
  -ex "detach" \
  ./build/rv_rsp > build/rsp_trace.log 2>&1

kill "$QPID" 2>/dev/null || true
wait "$QPID" 2>/dev/null || true
trap - EXIT

grep -v 'vFile' build/rsp_trace.log | grep -E 'Sending packet|Packet received|pc |g_val|Breakpoint' > build/rsp_clean.log

check "RSP sends qSupported capability query" grep -q 'Sending packet: \$qSupported:' build/rsp_clean.log
check "RSP queries vCont? and receives vCont;c;C;s;S" grep -q 'Packet received: vCont;c;C;s;S' build/rsp_clean.log
check "RSP reads target.xml target description" grep -q 'Sending packet: \$qXfer:features:read:target\.xml:' build/rsp_clean.log
check "RSP target.xml declares riscv:rv32" grep -q '<architecture>riscv:rv32</architecture>' build/rsp_clean.log
check "RSP queries stop reason with \$?#3f" grep -qF 'Sending packet: $?#3f' build/rsp_trace.log
check "RSP stop reply reports signal 05 (SIGTRAP)" grep -q 'Packet received: T05thread:' build/rsp_trace.log
check "RSP reads registers via \$g or \$p" grep -qE 'Sending packet: \$(g#67|p[0-9a-f]+#)' build/rsp_trace.log
check "RSP reads memory via \$m packet" grep -qE 'Sending packet: \$m[0-9a-f]+,[0-9a-f]+#' build/rsp_trace.log
check "RSP reads initial g_val 0x00001234" grep -q '0x00001234' build/rsp_trace.log
check "RSP software single-step & break inserts \$Z0 at least twice" bash -c 'test "$(grep -c "Sending packet: \$Z0," build/rsp_trace.log)" -ge 2'
check "RSP continues via \$vCont;c" grep -q 'Sending packet: \$vCont;c' build/rsp_trace.log
check "RSP removes software breakpoint via \$z0" grep -q 'Sending packet: \$z0,' build/rsp_trace.log
check "RSP reads updated g_val 0x00001235 at line 5" grep -q '0x00001235' build/rsp_trace.log
check "RSP detaches via \$D" grep -qE 'Sending packet: \$D(;|#)' build/rsp_trace.log

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
