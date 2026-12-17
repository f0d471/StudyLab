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
gcc -g -O0 -fno-omit-frame-pointer -no-pie request.c -o build/req
line=$(grep -n READ request.c | cut -d: -f1)
snap=$(mktemp -d)
trap 'rm -f "$snap/frame.core"; rmdir "$snap"' EXIT
gdb -nx -batch -ex "break request.c:$line if i==3" -ex run \
  -ex "generate-core-file $snap/frame.core" -ex continue build/req >build/live.log 2>&1
readelf -h "$snap/frame.core" >build/hdr
gdb -nx -batch build/req -c "$snap/frame.core" -ex bt \
 -ex 'printf "i=%u n=%u before=%d current=%d\n",i,r->n,total,r->a[i]' \
 -ex 'x/6dw r' -ex up -ex 'printf "tail=%d\n",req.a[4]' >build/offline.log 2>&1
require 'CORE ' build/hdr core
require '^i=3 n=4 before=60 current=40$' build/offline.log before
require '^tail=77$' build/offline.log tail
require ' main ' build/offline.log caller
require 'exited with code 0261' build/live.log octal
echo "SUMMARY: $passed PASS, 0 FAIL, 0 SKIP"
