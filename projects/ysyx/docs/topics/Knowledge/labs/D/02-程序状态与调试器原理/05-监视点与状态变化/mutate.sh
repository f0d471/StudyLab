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
  cp wp_sim.c watch_cost.c check.sh "$dir/"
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
run_mut "01-remove-sim-end-guard" fail sed -i 's/if (cpu->state == SIM_RUNNING)/if (1)/' wp_sim.c
run_mut "02-big-endian-write-highest-byte" fail sed -i 's/cpu->pmem\[paddr - PMEM_BASE\] = val;/cpu->pmem[paddr - PMEM_BASE + 3] = val;/' wp_sim.c
run_mut "03-wrong-initial-word" fail sed -i 's/0xdeadbeefU/0xdeadbabeU/' wp_sim.c
run_mut "04-disable-watchpoint" fail sed -i 's/{1, 0x80000010U/{0, 0x80000010U/' wp_sim.c
run_mut "05-remove-reeval-work" fail sed -i 's/strtoul((const char \*)s, NULL, 10)/42/' watch_cost.c
run_mut "06-remove-fire-write" fail sed -i 's/g_watch = 2;//' watch_cost.c

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
