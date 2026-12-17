#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
mkdir -p build
cp route.c external.c build/
cd build
n=0
verify(){ local label="$1"; shift; if "$@"; then echo "PASS $label"; n=$((n+1)); else echo "FAIL $label"; exit 1; fi; }
for level in 0 2; do
 gcc -O$level -fno-pie -no-pie route.c external.c -o "r$level"
 ./r$level > "r$level.out"
 objdump -d -Mintel "r$level" > "r$level.asm"
 verify "paths$level" grep -Fxq '143 105 117' "r$level.out"
done
gcc -O2 -fdump-tree-ssa=state.ssa -fdump-tree-optimized=state.opt -S route.c
verify merge grep -wq PHI state.ssa
sed -n '/^route:/,/^[[:space:]]*\.size[[:space:]]*route,/p' route.s > route.body
verify call grep -Eq '^[[:space:]]*call[q]?[[:space:]]+cross(@PLT)?[[:space:]]*$' route.body
echo "SUMMARY: $n PASS, 0 FAIL, 0 SKIP"
