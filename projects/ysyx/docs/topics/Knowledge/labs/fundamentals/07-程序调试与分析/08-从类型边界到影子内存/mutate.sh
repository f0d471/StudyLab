#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
mkdir -p build
trial() {
  local d="build/mut-$1"
  mkdir -p "$d"
  cp check.sh probe.c "$d/"
  (cd "$d"
   sed -i "$2" "$3"
   ! cmp -s "$3" "../../$3" || exit 2
   if bash check.sh > trace.log 2>&1; then echo "MISSED $1"; exit 1; fi
   grep -Fxq "FAIL $4" trace.log || { cat trace.log; exit 1; }
   echo "CAUGHT $1 at $4")
}
bash check.sh >build/control.log
echo 'CONTROL clean'
trial 'extent' 's/8+5/8+6/' 'probe.c' 'tail'
trial 'limit' 's/i<=n/i<n/' 'probe.c' 'logical'
trial 'byte' 's/which=13/which=12/' 'probe.c' 'byte'
echo "MUTATE SUMMARY: 3 OK, 0 BAD (baseline separate)"
