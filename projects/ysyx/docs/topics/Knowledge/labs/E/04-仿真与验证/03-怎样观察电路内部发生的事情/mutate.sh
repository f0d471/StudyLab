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
  cp cnt.v tb_wave.cpp Makefile check.sh "$dir/"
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
run_mut "01-forget-trace-ever-on" fail sed -i 's/ctx\.traceEverOn(true);//' tb_wave.cpp
run_mut "02-skip-tfp-dump" fail sed -i 's/tfp\.dump(ctx\.time());//g' tb_wave.cpp
run_mut "03-swap-pre-post-mode" fail sed -i 's/if (pre_dump)/if (!pre_dump)/' tb_wave.cpp
run_mut "04-break-cnt-reset" fail sed -i 's/if (rst) q <= 8'\''d0;/if (rst) q <= 8'\''d5;/' cnt.v
run_mut "05-remove-trace-fst-flag" fail sed -i 's/--trace-fst//g' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
