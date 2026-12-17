#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash check.sh
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p build
cp contract.h main.c calc.c data.c check.sh "$d/"
sed -i 's@FACTOR 3@FACTOR 8@' "$d/contract.h"
if bash "$d/check.sh" >build/m0.log 2>&1; then echo "BAD missed large"; exit 1; fi
grep -Fx "FAIL large" build/m0.log || exit 1
echo "OK caught large"
cp contract.h main.c calc.c data.c check.sh "$d/"
sed -i 's@a + b@a - b@' "$d/calc.c"
if bash "$d/check.sh" >build/m1.log 2>&1; then echo "BAD missed small"; exit 1; fi
grep -Fx "FAIL small" build/m1.log || exit 1
echo "OK caught small"
echo "MUTATE SUMMARY: 2 OK, 0 BAD (baseline separate)"
