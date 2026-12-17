#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
mkdir -p build
cp contract.h main.c calc.c data.c build/
cd build
n=0
verify(){ local label="$1"; shift; if "$@"; then echo "PASS $label"; n=$((n+1)); else echo "FAIL $label"; exit 1; fi; }
gcc -E -P calc.c > calc.i
gcc -O1 -g -fno-pie -S calc.c -o calc.s
gcc -O1 -g -fno-pie -c data.c main.c calc.c
nm main.o calc.o data.o > names
readelf -rW calc.o > rel
gcc -no-pie main.o calc.o data.o -o trace
objdump -d -Mintel trace > listing
./trace > actual
nm main.o > main.names
nm calc.o > calc.names
nm data.o > data.names
verify main_import grep -Eq ' U total$' main.names
verify import grep -Eq ' U total$' calc.names
verify definition grep -Eq ' D total$' data.names
sed -n "/'\.rela\.text'/,/^$/p" rel > text.rel
verify patch grep -wq total text.rel
verify large grep -Fxq '42 23 65' actual
verify small grep -Fxq '3 42' actual
verify length test "$(wc -l < actual)" -eq 2
echo "SUMMARY: $n PASS, 0 FAIL, 0 SKIP"
