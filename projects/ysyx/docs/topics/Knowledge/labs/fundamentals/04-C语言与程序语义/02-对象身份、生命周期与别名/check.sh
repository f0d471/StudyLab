#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
mkdir -p build
cp object.c build/
cd build
n=0
verify(){ local label="$1"; shift; if "$@"; then echo "PASS $label"; n=$((n+1)); else echo "FAIL $label"; exit 1; fi; }
for o in 0 2; do
 gcc -std=c11 -Wall -Wextra -Werror -O$o object.c -o probe
 ./probe > "value$o"
 verify layout grep -Fxq 'layout 8 4 4' "value$o"
 verify order grep -Fxq 'bytes 78 56 34 12' "value$o"
 verify lifetime grep -Fxq 'value 12345678 42' "value$o"
done
echo "SUMMARY: $n PASS, 0 FAIL, 0 SKIP"
