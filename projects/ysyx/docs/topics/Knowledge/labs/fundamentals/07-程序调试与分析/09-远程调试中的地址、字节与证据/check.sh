#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
mkdir -p build
passed=0
require() {
  if ! grep -Eq -- "$1" "$2"; then echo "FAIL $3"; tail -n 15 "$2"; exit 1; fi
  passed=$((passed+1))
  echo "PASS $3"
}
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -O0 -g -nostdlib -static target.c -o build/rv
addr=$(riscv64-linux-gnu-nm build/rv | awk '$3=="g_val"{print $1}')
port=$((32000 + $$ % 20000))
qemu-riscv32 -g "$port" build/rv > build/target.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :' EXIT
sleep 0.4
gdb-multiarch -nx -batch -ex 'set architecture riscv:rv32' \
 -ex 'set debug remote 1' -ex "target remote :$port" -ex 'x/1xw &g_val' \
 -ex 'break target.c:5' -ex continue -ex 'x/1xw &g_val' -ex detach build/rv >build/remote.log 2>&1
python3 pair.py "$addr" >build/reads
require '^before 34120000 4660$' build/reads before
require '^after 35120000 4661$' build/reads after
require '^breakpoint retired$' build/reads retired
echo "SUMMARY: $passed PASS, 0 FAIL, 0 SKIP"
