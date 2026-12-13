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
  cp cov_cnt.sv tb_cov.cpp tb_save.cpp mt_alu.sv tb_mt.cpp check.sh "$dir/"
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
run_mut "01-skip-merge-en0" fail sed -i 's/build\/cov_en1.dat build\/cov_en0.dat/build\/cov_en1.dat/' check.sh
run_mut "02-skip-restore-in-tb" fail sed -i 's/is >> top;//' tb_save.cpp
run_mut "03-couple-mt-alu-regs" fail sed -i 's/y <= (a + b) \^ (y >> 1) \^ 32'\''h2468;/y <= (a + b) ^ (x >> 1) ^ 32'\''h2468;/' mt_alu.sv
run_mut "04-drop-timeinc-breaks-prof" fail sed -i 's/ctx\.timeInc(1);//g' tb_mt.cpp
run_mut "05-wrong-en1-cycles" fail sed -i 's/i < 4;/i < 3;/' tb_cov.cpp
run_mut "06-single-thread-build" fail sed -i 's/--threads 2/--threads 1/g' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
