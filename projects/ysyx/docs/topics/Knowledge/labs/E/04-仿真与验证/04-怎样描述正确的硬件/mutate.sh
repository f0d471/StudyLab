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
  cp blk_race.v nba_swap.v tb_swap_iv.v lat_bad.v lat_good.v tpl.v mux2a.v mux2t.v cnta.v cntt.v eq_top.v tb_eq.cpp check.sh "$dir/"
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
run_mut "01-fix-blk-race-hides-bug" fail sed -i 's/ = / <= /g' blk_race.v
run_mut "02-break-nba-swap-to-blk" fail sed -i 's/<=/=/g' nba_swap.v
run_mut "03-remove-else-from-lat-good" fail sed -i '/else    q = 1'\''b0;/d' lat_good.v
run_mut "04-swap-mux2t-keys" fail sed -i 's/1'\''b0, a,/1'\''b0, b,/' mux2t.v
run_mut "05-break-cntt-step" fail sed -i 's/q + 8'\''d1/q + 8'\''d2/' cntt.v

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
