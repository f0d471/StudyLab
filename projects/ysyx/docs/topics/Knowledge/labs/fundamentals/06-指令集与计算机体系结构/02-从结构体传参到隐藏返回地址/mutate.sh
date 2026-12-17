#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash check.sh
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p build
cp abi.c client.c check.sh "$d/"
sed -i 's@a+1@a+2@' "$d/abi.c"
if bash "$d/check.sh" >build/m0.log 2>&1; then echo "BAD missed pair"; exit 1; fi
grep -Fx "FAIL pair" build/m0.log || exit 1
echo "OK caught pair"
cp abi.c client.c check.sh "$d/"
sed -i 's@a,b,a+b@a,b,a-b@' "$d/abi.c"
if bash "$d/check.sh" >build/m1.log 2>&1; then echo "BAD missed buffer"; exit 1; fi
grep -Fx "FAIL buffer" build/m1.log || exit 1
echo "OK caught buffer"
cp abi.c client.c check.sh "$d/"
sed -i 's@h+i+j@h+i-j@' "$d/abi.c"
if bash "$d/check.sh" >build/m2.log 2>&1; then echo "BAD missed tail"; exit 1; fi
grep -Fx "FAIL tail" build/m2.log || exit 1
echo "OK caught tail"
echo "MUTATE SUMMARY: 3 OK, 0 BAD (baseline separate)"
