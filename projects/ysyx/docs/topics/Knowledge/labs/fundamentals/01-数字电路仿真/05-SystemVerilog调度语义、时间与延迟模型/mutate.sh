#!/usr/bin/env bash
set -u
export LC_ALL=C

OK=0
BAD=0

run_mut() {
  local name="$1"; local expect="$2"; shift 2
  local dir="build/mut/$name"
  rm -rf "$dir"
  mkdir -p "$dir"
  cp sched_timing.sv race_blk.v check.sh "$dir/"
  (
    cd "$dir"
    "$@"
    bash check.sh > mut.log 2>&1
  )
  local rc=$?
  if [ "$expect" = "pass" ]; then
    if [ "$rc" -eq 0 ]; then echo "OK   $name (baseline passed)"; OK=$((OK + 1))
    else echo "BAD  $name (baseline failed)"; BAD=$((BAD + 1)); fi
  else
    if [ "$rc" -ne 0 ]; then echo "OK   $name (caught, rc=$rc)"; OK=$((OK + 1))
    else echo "BAD  $name (missed mutation!)"; BAD=$((BAD + 1)); fi
  fi
}

run_mut "00-baseline" pass true
run_mut "01-change-precision-1ns" fail sed -i 's|1ns/1ps|1ns/1ns|' sched_timing.sv
run_mut "02-change-nba-to-blocking" fail sed -i 's/a <= 1'\''b1;/a = 1'\''b1;/' sched_timing.sv
run_mut "03-break-swap-r1" fail sed -i 's/r1 <= r2;/r1 <= r1;/' sched_timing.sv
run_mut "04-fix-race-blk-to-nba" fail sed -i 's/x = y;/x <= y;/; s/y = x;/y <= x;/; s/x = 4'\''d1;/x <= 4'\''d1;/; s/y = 4'\''d2;/y <= 4'\''d2;/' race_blk.v
run_mut "05-change-delay-val" fail sed -i 's/#1.2346;/#1.5000;/' sched_timing.sv
run_mut "06-drop-wall-lint" fail sed -i 's/--lint-only -Wall/--lint-only/' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
