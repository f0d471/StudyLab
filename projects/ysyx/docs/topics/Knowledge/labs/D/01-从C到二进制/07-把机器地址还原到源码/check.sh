#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
mkdir -p build
cp observe.c steps.gdb build/
cd build
n=0
verify(){ local label="$1"; shift; if "$@"; then echo "PASS $label"; n=$((n+1)); else echo "FAIL $label"; exit 1; fi; }
gcc -O0 -g -no-pie observe.c -o view
gdb -q -nx -batch -x steps.gdb ./view > session 2>&1
verify enter grep -Fxq 'IN 4 5 42' session
verify exit grep -Fxq 'OUT 65' session
verify output grep -Fxq 'result=23 total=65' session
addr=$(nm view | awk '$3=="mix_step"{print "0x"$1}')
objcopy --strip-debug view thin
addr2line -f -e view "$addr" > line-full
addr2line -f -e thin "$addr" > line-thin
verify source grep -Eq 'observe.c:[1-9]' line-full
verify symbol grep -Fxq mix_step line-thin
verify absent grep -Fq '??:' line-thin
./thin > thin.out
verify retained grep -Fxq 'result=23 total=65' thin.out
echo "SUMMARY: $n PASS, 0 FAIL, 0 SKIP"
