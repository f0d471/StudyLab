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
  cp buggy_sum.c fef_chain.c check.sh "$dir/"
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
run_mut "01-fix-loop-condition-lt" fail sed -i 's/i <= n/i < n/' buggy_sum.c
run_mut "02-change-neighbor-77-to-55" fail sed -i 's/, 77};/, 55};/' buggy_sum.c
run_mut "03-drop-asan-flag" fail sed -i 's/-fsanitize=address//g' check.sh
run_mut "04-fix-fef-assignment" fail sed -i 's/if (p = NULL)/if (p == NULL)/' fef_chain.c
run_mut "05-drop-use-assert" fail sed -i 's/-DUSE_ASSERT//g' check.sh
run_mut "06-drop-gdb-g-flag" fail sed -i 's/-O0 -g -Wall -Wextra buggy_sum.c/-O0 -Wall -Wextra buggy_sum.c/' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
