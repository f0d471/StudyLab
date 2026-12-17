#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash check.sh
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p build
cp object.c check.sh "$d/"
sed -i 's@40@41@' "$d/object.c"
if bash "$d/check.sh" >build/m0.log 2>&1; then echo "BAD missed lifetime"; exit 1; fi
grep -Fx "FAIL lifetime" build/m0.log || exit 1
echo "OK caught lifetime"
cp object.c check.sh "$d/"
sed -i 's@12345678@13345678@' "$d/object.c"
if bash "$d/check.sh" >build/m1.log 2>&1; then echo "BAD missed order"; exit 1; fi
grep -Fx "FAIL order" build/m1.log || exit 1
echo "OK caught order"
echo "MUTATE SUMMARY: 2 OK, 0 BAD (baseline separate)"
