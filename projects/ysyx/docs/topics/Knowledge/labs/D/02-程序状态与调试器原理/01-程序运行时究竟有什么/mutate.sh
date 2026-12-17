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
  cp trm_sim.c proc_state.c pmem_map.c guest_halt.c conv_neg.c cfg_mux.c demo_conf.h wrong_probe.c check.sh "$dir/"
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
run_mut "01-trm-upper-bound-10" fail sed -i 's/100/10/g' trm_sim.c
run_mut "02-pmem-oob-addr-in-range" fail sed -i 's/0x04c4b400/0x80000004/' check.sh
run_mut "03-guest-ebreak-to-nop" fail sed -i 's/ebreak/nop/' guest_halt.c
run_mut "04-conv-neg-minus2" fail sed -i 's/take_u64(-1)/take_u64(-2)/' conv_neg.c
run_mut "05-cfg-disable-CONFIG_A" fail sed -i '/#define CONFIG_A 1/d' check.sh
run_mut "06-proc-wrong-maps-path" fail sed -i 's|/proc/self/maps|/proc/self/nonexistent|' proc_state.c

run_mut "07-compare-updated-pc" fail sed -i 's/in.target == old_pc/in.target == s.pc/' trm_sim.c
grep -q 'FAIL  jmp from 5' build/mut/07-compare-updated-pc/mut.log || exit 1
echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
