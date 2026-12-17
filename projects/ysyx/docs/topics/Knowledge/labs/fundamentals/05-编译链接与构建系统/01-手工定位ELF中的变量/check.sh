#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
mkdir -p build
cp map.c locate.py build/
cd build
n=0
verify(){ local label="$1"; shift; if "$@"; then echo "PASS $label"; n=$((n+1)); else echo "FAIL $label"; exit 1; fi; }
gcc -O0 -no-pie map.c -o map
readelf -lW map > segments
python3 locate.py > report
./map > run
verify bytes grep -Fxq 'total file 2a000000' report
verify tail grep -Fxq 'spare zero' report
verify live grep -Fxq '42 0' run
echo "SUMMARY: $n PASS, 0 FAIL, 0 SKIP"
