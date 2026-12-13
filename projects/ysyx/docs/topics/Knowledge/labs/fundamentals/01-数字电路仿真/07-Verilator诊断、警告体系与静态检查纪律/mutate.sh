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
  cp w_clean.v w_hazards.v w_case_combdly.v check.sh "$dir/"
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
run_mut "01-break-clean-drop-default" fail sed -i '/default:/d' w_clean.v
run_mut "02-fix-latch-add-else" fail sed -i 's/if (en) latch_q = a\[0\];/if (en) latch_q = a[0]; else latch_q = 1'\''b0;/' w_hazards.v
run_mut "03-fix-blkseq-to-nba" fail sed -i 's/seq_q = a;/seq_q <= a;/' w_hazards.v
run_mut "04-fix-loop-to-input" fail sed -i 's/assign w_loop = ~w_loop;/assign w_loop = en;/' w_hazards.v
run_mut "05-fix-combdly-to-blocking" fail sed -i 's/<= 4'\''d/= 4'\''d/g' w_case_combdly.v
run_mut "06-break-vlt-rule" fail sed -i '/COMBDLY -file/d' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
