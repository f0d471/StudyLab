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
  cp pt_target.c mini_tracer.c check.sh "$dir/"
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
run_mut "01-swbp-nop-instead-of-int3" fail sed -i 's/0xccL/0x90L/' mini_tracer.c
run_mut "02-swbp-skip-rip-rewind" fail sed -i 's/regs.rip = bp_addr;//' mini_tracer.c
run_mut "03-hwwp-wrong-dr7-disable" fail sed -i 's/(1UL << 0)/(0UL << 0)/' mini_tracer.c
run_mut "04-alter-wrong-rdi" fail sed -i 's/regs.rdi = 99;/regs.rdi = 77;/' mini_tracer.c
run_mut "05-rv-ebreak-to-nop" fail sed -i 's/  ebreak/  nop/' check.sh
run_mut "06-target-wrong-initial" fail sed -i 's/watched_var = 0x20;/watched_var = 0x25;/' pt_target.c

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
