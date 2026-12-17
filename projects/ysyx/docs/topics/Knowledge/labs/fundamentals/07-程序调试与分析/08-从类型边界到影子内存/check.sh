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
gcc -g -O0 -fsanitize=address,undefined -fno-sanitize-recover=all -no-pie probe.c -o build/probe
export ASAN_OPTIONS=detect_leaks=0:halt_on_error=1
./build/probe 4 >build/internal.log 2>&1
require '^requested=4 sum=177$' build/internal.log logical
require '^poison=00000111$' build/internal.log tail
if ./build/probe 5 >build/external.log 2>&1; then echo 'FAIL bound'; exit 1; fi
require 'index 5 out of bounds' build/external.log bound
if ./build/probe byte >build/heap.log 2>&1; then echo 'FAIL byte'; exit 1; fi
require 'AddressSanitizer: heap-buffer-overflow' build/heap.log byte
require 'READ of size 1' build/heap.log width
echo "SUMMARY: $passed PASS, 0 FAIL, 0 SKIP"
