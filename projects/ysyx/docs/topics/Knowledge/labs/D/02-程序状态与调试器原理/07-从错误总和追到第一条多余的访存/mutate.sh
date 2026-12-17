#!/usr/bin/env bash
set -euo pipefail
mkdir -p build
bash check.sh >build/baseline.log
for name in same-total swap-input missing-tail; do
    dir=build/$name
    mkdir -p "$dir"
    cp check.sh "$dir/"
    case $name in
        same-total) sed 's/i < n;/i <= n;/' prefix.c ;;
        swap-input) sed 's/10, 20/20, 10/' prefix.c ;;
        missing-tail) sed 's/i < n;/i < n - 1;/' prefix.c ;;
    esac > "$dir/prefix.c"
    if (cd "$dir" && bash check.sh) > "$dir/result.log" 2>&1; then exit 1; fi
    grep -qx TRACE_MISMATCH "$dir/result.log"
    echo "OK $name"
done
echo 'MUTATE SUMMARY: 3 OK, 0 BAD'
