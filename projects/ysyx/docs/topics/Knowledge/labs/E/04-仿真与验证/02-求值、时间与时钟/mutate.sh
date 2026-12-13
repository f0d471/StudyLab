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
  cp cnt.v tb_cnt.cpp loop.v tb_loop.cpp xu.v tb_xu.cpp tb_xu_iv.v delay_demo.sv check.sh "$dir/"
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
run_mut "01-break-cnt-step" fail sed -i 's/q + 4'\''d1/q + 4'\''d2/' cnt.v
run_mut "02-break-loop-to-const" fail sed -i 's/assign w = ~w;/assign w = 1'\''b0;/' loop.v
run_mut "03-init-xu-reg" fail sed -i 's/output reg \[3:0\] q/output reg [3:0] q = 4'\''d0/' xu.v
run_mut "04-change-delay-to-5" fail sed -i 's/#10;/#5;/' delay_demo.sv
run_mut "05-drop-timeinc" fail sed -i 's/ctx\.timeInc(1);//g' tb_cnt.cpp

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
