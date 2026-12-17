#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash check.sh
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p build
cp map.c locate.py check.sh "$d/"
sed -i 's@42@43@' "$d/map.c"
if bash "$d/check.sh" >build/m0.log 2>&1; then echo "BAD missed bytes"; exit 1; fi
grep -Fx "FAIL bytes" build/m0.log || exit 1
echo "OK caught bytes"
cp map.c locate.py check.sh "$d/"
sed -i 's@delta < filesz@delta < memsz@' "$d/locate.py"
if bash "$d/check.sh" >build/m1.log 2>&1; then echo "BAD missed tail"; exit 1; fi
grep -Fx "FAIL tail" build/m1.log || exit 1
echo "OK caught tail"
echo "MUTATE SUMMARY: 2 OK, 0 BAD (baseline separate)"
