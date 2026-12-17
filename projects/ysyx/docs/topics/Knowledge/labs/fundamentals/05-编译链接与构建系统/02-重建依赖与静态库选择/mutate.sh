#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash check.sh
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p build
cp factor.h calc.c main.c Makefile check.sh "$d/"
sed -i 's@3@4@' "$d/factor.h"
if bash "$d/check.sh" >build/m0.log 2>&1; then echo "BAD missed original"; exit 1; fi
grep -Fx "FAIL original" build/m0.log || exit 1
echo "OK caught original"
cp factor.h calc.c main.c Makefile check.sh "$d/"
sed -i 's@main.d calc.d@main.d@' "$d/Makefile"
if bash "$d/check.sh" >build/m1.log 2>&1; then echo "BAD missed update"; exit 1; fi
grep -Fx "FAIL update" build/m1.log || exit 1
echo "OK caught update"
echo "MUTATE SUMMARY: 2 OK, 0 BAD (baseline separate)"
