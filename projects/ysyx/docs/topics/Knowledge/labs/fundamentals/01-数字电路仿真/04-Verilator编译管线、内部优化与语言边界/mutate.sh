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
  cp pipe_demo.v tb_pipe.cpp x_init_demo.v tb_xinit.cpp tb_xinit_iv.v vlt_target.v check.sh "$dir/"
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
run_mut "01-change-const-fold" fail sed -i 's/8'\''d20/8'\''d21/g' pipe_demo.v
run_mut "02-swap-rand-reset-1-to-0" fail sed -i 's/+verilator+rand+reset+1/+verilator+rand+reset+0/g' check.sh
run_mut "03-init-reg-in-rtl" fail sed -i 's/output reg \[7:0\] q/output reg [7:0] q = 8'\''h00/' x_init_demo.v
run_mut "04-wrong-vlt-line" fail sed -i 's/-lines 5/-lines 99/g' check.sh
run_mut "05-remove-vlt-unused" fail sed -i '/UNUSEDSIGNAL -file/d' check.sh
run_mut "06-drop-en-in-tb" fail sed -i 's/top.en = 1;/top.en = 0;/' tb_xinit.cpp

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
