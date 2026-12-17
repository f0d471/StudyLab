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
  cp gdb_expr.c minilex.h regex_lex.c paren_cases.c rd_eval.c gen_diff.c check.sh "$dir/"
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
run_mut "01-main-op-pick-leftmost" fail sed -i 's/pr < op_prec/pr <= op_prec/' rd_eval.c
run_mut "02-swap-hex-dec-order" fail python3 -c 'p="minilex.h"; s=open(p).read(); a="{\"0[xX][0-9a-fA-F]+\", TK_HEX},\n  {\"[0-9]+\", TK_DEC},"; b="{\"[0-9]+\", TK_DEC},\n  {\"0[xX][0-9a-fA-F]+\", TK_HEX},"; assert a in s; open(p,"w").write(s.replace(a,b,1))'
run_mut "03-hex-parsed-as-dec" fail sed -i 's/TK_HEX ? 16 : 10/TK_HEX ? 10 : 10/' rd_eval.c
run_mut "04-gdb-drop-g-flag" fail sed -i 's/-O0 -g -Wall -Wextra gdb_expr.c/-O0 -Wall -Wextra gdb_expr.c/' check.sh
run_mut "05-stack-sub-to-add" fail sed -i 's/a - b/a + b/' gen_diff.c
run_mut "06-unary-not-broken" fail sed -i 's/(uint32_t)~v/(uint32_t)v/' rd_eval.c

run_mut "07-wrapped-collapse" fail sed -i 's/? P_WRAPPED : P_NOT_WRAPPED/? P_NOT_WRAPPED : P_NOT_WRAPPED/' paren_cases.c
grep -q 'expected wrapped, saw not-wrapped' build/mut/07-wrapped-collapse/mut.log || exit 1
echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
