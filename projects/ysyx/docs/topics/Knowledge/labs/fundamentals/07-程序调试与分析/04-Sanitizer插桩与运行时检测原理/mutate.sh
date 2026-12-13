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
  cp asan_shadow.c asan_cases.c ubsan_cases.c check.sh "$dir/"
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
run_mut "01-drop-no-sanitize-causes-segv" fail sed -i 's/__attribute__((no_sanitize("address")))//' asan_shadow.c
run_mut "02-drop-asan-flag" fail sed -i 's/-fsanitize=address -Wall -Wextra asan_cases.c/-Wall -Wextra asan_cases.c/' check.sh
run_mut "03-fix-uaf-skip-free" fail sed -i '/free(p);/{N;s/free(p);\n    printf("uaf_val/printf("uaf_val/}' asan_cases.c
run_mut "04-fix-leak-add-free" fail sed -i 's/printf("leak_first=%d\\n", p\[0\]);/printf("leak_first=%d\\n", p[0]); free(p);/' asan_cases.c
run_mut "05-drop-ubsan-halt" fail sed -i 's/-fno-sanitize-recover=all//g' check.sh
run_mut "06-change-guard-value" fail sed -i 's/999/888/' asan_cases.c

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
