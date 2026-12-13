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
  cp top.v our.v tb_eval.cpp tb_badport.cpp check.sh "$dir/"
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
run_mut "01-break-xor-to-or" fail sed -i 's/a \^ b/a | b/' top.v
run_mut "02-call-eval-before-stale-read" fail sed -i 's/printf("before_eval_01=%d\\n", top.f);/top.eval(); printf("before_eval_01=%d\\n", top.f);/' tb_eval.cpp
run_mut "03-drop-runtime-debug" fail sed -i 's/--runtime-debug//g' check.sh
run_mut "04-valid-port-value" fail sed -i 's/top.a = 2;/top.a = 1;/' tb_badport.cpp
run_mut "05-wrong-hello-msg" fail sed -i 's/Hello World/Goodbye/' our.v

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
