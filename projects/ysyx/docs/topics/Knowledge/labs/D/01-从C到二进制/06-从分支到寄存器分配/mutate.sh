#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash check.sh
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p build
cp route.c external.c check.sh "$d/"
sed -i 's@p > 10@p >= 10@' "$d/route.c"
if bash "$d/check.sh" >build/m0.log 2>&1; then echo "BAD missed paths0"; exit 1; fi
grep -Fx "FAIL paths0" build/m0.log || exit 1
echo "OK caught paths0"
cp route.c external.c check.sh "$d/"
sed -i 's@cross(r) + p@cross(r) - p@' "$d/route.c"
if bash "$d/check.sh" >build/m1.log 2>&1; then echo "BAD missed paths0"; exit 1; fi
grep -Fx "FAIL paths0" build/m1.log || exit 1
echo "OK caught paths0"
echo "MUTATE SUMMARY: 2 OK, 0 BAD (baseline separate)"
