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
  cp mini_sdb_api.c rv_remote.c check.sh "$dir/"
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
run_mut "01-sdb-add-wrong" fail sed -i 's/s->gpr\[1\] + s->gpr\[2\]/s->gpr[1] + s->gpr[2] + 1/' mini_sdb_api.c
run_mut "02-sdb-skip-oob-check" fail sed -i 's/if (addr < MEM_BASE/if (0 \&\& addr < MEM_BASE/' mini_sdb_api.c
run_mut "03-sdb-never-halt" fail sed -i 's/s->halted = 1;/s->halted = 0;/' mini_sdb_api.c
run_mut "04-remote-wrong-init" fail sed -i 's/0x100/0x200/' rv_remote.c
run_mut "05-remote-wrong-delta" fail sed -i 's/0x23/0x24/' rv_remote.c
run_mut "06-remote-skip-stepi" fail sed -i '/-ex "stepi"/d' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
