#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
mkdir -p build
cp factor.h calc.c main.c Makefile build/
cd build
n=0
verify(){ local label="$1"; shift; if "$@"; then echo "PASS $label"; n=$((n+1)); else echo "FAIL $label"; exit 1; fi; }
rm -f program calc.o main.o libcalc.a calc.d main.d
make > first
verify original test "$(./program)" = 23
verify rule grep -wq factor.h calc.d
if gcc libcalc.a main.o -o backward 2>diagnosis; then exit 1; fi
verify unresolved grep -wq mix_step diagnosis
sleep 1
echo '#define FACTOR 9' > factor.h
make > second
verify update test "$(./program)" = 29
verify reuse test "$(grep -c ' -c main.c' second)" = 0
make -q program
echo "SUMMARY: $n PASS, 0 FAIL, 0 SKIP"
