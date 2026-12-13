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
  cp alu4.v tb_verify.cpp check.sh "$dir/"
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
run_mut "01-break-alu-xor" fail sed -i 's/a \^ b/a | b/' alu4.v
run_mut "02-break-zero-flag" fail sed -i 's/y == 4'\''d0/y == 4'\''d1/' alu4.v
run_mut "03-disable-assert-check" fail sed -i 's/assert(false/if (0) assert(false/' tb_verify.cpp
run_mut "04-skip-fflush-in-mismatch" fail sed -i 's/printf("MISMATCH/printf("WRONG/' tb_verify.cpp
run_mut "05-drop-coverage-flag" fail sed -i 's/--coverage//g' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
