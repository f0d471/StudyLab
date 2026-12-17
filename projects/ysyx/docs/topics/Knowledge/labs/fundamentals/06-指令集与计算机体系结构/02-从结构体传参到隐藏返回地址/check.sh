#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
mkdir -p build
cp abi.c client.c build/
cd build
n=0
verify(){ local label="$1"; shift; if "$@"; then echo "PASS $label"; n=$((n+1)); else echo "FAIL $label"; exit 1; fi; }
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -O2 -nostdlib -static -fno-stack-protector abi.c client.c -o rv
riscv64-linux-gnu-objdump -d -M no-aliases rv > listing
status=0
qemu-riscv32 ./rv || status=$?
verify pair test "$status" -ne 11
verify buffer test "$status" -ne 12
verify tail test "$status" -ne 13
verify program test "$status" -eq 0
echo "SUMMARY: $n PASS, 0 FAIL, 0 SKIP"
