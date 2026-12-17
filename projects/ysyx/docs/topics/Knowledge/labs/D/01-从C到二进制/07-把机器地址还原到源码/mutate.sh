#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash check.sh
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p build
cp observe.c steps.gdb check.sh "$d/"
sed -i 's@total = 42@total = 43@' "$d/observe.c"
if bash "$d/check.sh" >build/m0.log 2>&1; then echo "BAD missed enter"; exit 1; fi
grep -Fx "FAIL enter" build/m0.log || exit 1
echo "OK caught enter"
cp observe.c steps.gdb check.sh "$d/"
sed -i 's@total += r@total -= r@' "$d/observe.c"
if bash "$d/check.sh" >build/m1.log 2>&1; then echo "BAD missed exit"; exit 1; fi
grep -Fx "FAIL exit" build/m1.log || exit 1
echo "OK caught exit"
echo "MUTATE SUMMARY: 2 OK, 0 BAD (baseline separate)"
