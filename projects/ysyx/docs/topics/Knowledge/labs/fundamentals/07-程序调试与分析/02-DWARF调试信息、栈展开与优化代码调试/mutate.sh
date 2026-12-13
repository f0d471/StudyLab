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
  cp dwarf_demo.c check.sh "$dir/"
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
run_mut "01-drop-g-flag" fail sed -i 's/-O0 -g -Wall/-O0 -Wall/' check.sh
run_mut "02-drop-O2-inline" fail sed -i 's/-O2 -g -fomit-frame-pointer/-O0 -g/g' check.sh
run_mut "03-drop-g3-flag" fail sed -i 's/-O0 -g3/-O0 -g/g' check.sh
run_mut "04-change-macro-value" fail sed -i 's/SCALE_FACTOR 3/SCALE_FACTOR 5/' dwarf_demo.c
run_mut "05-skip-debuglink" fail sed -i 's/--add-gnu-debuglink=build\/dwarf_o0.debug//' check.sh
run_mut "06-change-input-arg" fail sed -i 's/leaf_work(5, 7)/leaf_work(4, 7)/' dwarf_demo.c

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
