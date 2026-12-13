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
  cp bp_target.c mini_ctrl.c opt_step.c check.sh "$dir/"
  (
    cd "$dir"
    "$@"
    bash check.sh > mut.log 2>&1
  )
  local rc=$?
  if [ "$expect" = "pass" ]; then
    if [ "$rc" -eq 0 ]; then
      echo "OK   $name (baseline passed)"
      OK=$((OK + 1))
    else
      echo "BAD  $name (baseline failed)"
      BAD=$((BAD + 1))
    fi
  else
    if [ "$rc" -ne 0 ]; then
      echo "OK   $name (caught, rc=$rc)"
      OK=$((OK + 1))
    else
      echo "BAD  $name (missed mutation!)"
      BAD=$((BAD + 1))
    fi
  fi
}

run_mut "00-baseline" pass true
run_mut "01-break-symbol-instead-of-star" fail sed -i 's/break \*compute/break compute/' check.sh
run_mut "02-ctrl-nop-instead-of-cc" fail sed -i 's/0xccL/0x90L/' mini_ctrl.c
run_mut "03-opt-drop-O2" fail sed -i 's/-O2 -g/-O0 -g/g' check.sh
run_mut "04-compute-formula-change" fail sed -i 's/x \* 3 + 1/x * 3 + 2/' bp_target.c
run_mut "05-mid-offset-zero" fail sed -i 's/compute+3/compute+0/' check.sh
run_mut "06-opt-change-arg" fail sed -i 's/eval_pair(5, 7)/eval_pair(4, 7)/' opt_step.c

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
