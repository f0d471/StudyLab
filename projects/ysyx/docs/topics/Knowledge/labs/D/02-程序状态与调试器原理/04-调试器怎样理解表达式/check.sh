#!/usr/bin/env bash
set -u
export LC_ALL=C

PASS=0
FAIL=0
check() {
  local name="$1"; shift
  if "$@"; then
    echo "PASS  $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL  $name"
    FAIL=$((FAIL + 1))
  fi
}

rm -rf build && mkdir -p build

echo "=== 1. GDB symbol/type-aware expression evaluation ==="
check "compile gdb_expr (-O0 -g)" gcc -O0 -g -Wall -Wextra gdb_expr.c -o build/gdb_expr
gdb -q -batch -nx \
  -ex "break inspect_array" \
  -ex "run" \
  -ex "next 2" \
  -ex "ptype a" \
  -ex "print a[2]" \
  -ex "print *(a + 2)" \
  -ex "print (char*)&a[2] - (char*)&a[0]" \
  ./build/gdb_expr > build/gdb_expr.out 2>&1
check "GDB knows type of a is int *" grep -q 'type = int \*' build/gdb_expr.out
check "GDB evaluates a[2] = 30" grep -q '= 30$' build/gdb_expr.out
check "GDB pointer stride &a[2] - &a[0] = 8 bytes" grep -q '= 8$' build/gdb_expr.out

echo "=== 2. Regex lexer (regex_lex.c) ==="
check "compile regex_lex" gcc -O0 -Wall -Wextra regex_lex.c -o build/regex_lex
./build/regex_lex '(~1 & 0x0f) | 2' > build/lex_ok.out
check "lex splits '(~1 & 0x0f) | 2' into 8 tokens" grep -q '^nr_token=8$' build/lex_ok.out
check "lex recognizes 0x0f as HEX" grep -qE 'tok\[4\][[:space:]]+HEX[[:space:]]+0x0f' build/lex_ok.out
./build/regex_lex '1 | @' > build/lex_err.out
check "lex rejects unknown token '@' with position 4" grep -q '^lex error at position 4$' build/lex_err.out

echo "=== 3. Parenthesis matching cases (paren_cases.c) ==="
check "compile paren_cases" gcc -O0 -Wall -Wextra paren_cases.c -o build/paren_cases
./build/paren_cases > build/paren.out
check "paren_cases distinguishes wrapped, not-wrapped, bad" bash -c 'grep -q "wrapped" build/paren.out && grep -q "not-wrapped" build/paren.out && grep -q "bad" build/paren.out'

echo "=== 4. Recursive-descent evaluator & unary disambiguation (rd_eval.c) ==="
check "compile rd_eval" gcc -O0 -Wall -Wextra rd_eval.c -o build/rd_eval
./build/rd_eval -t '-5 - -3' > build/unary.out
check "unary disambiguation distinguishes u- and b-" bash -c 'grep -q "u-" build/unary.out && grep -q "b-" build/unary.out'
check "'-5 - -3' wraps as uint32 4294967294 (-2 mod 2^32)" grep -q '^value=4294967294$' build/unary.out
./build/rd_eval '(~1 & 0x0f) | 2' > build/eval1.out
check "'(~1 & 0x0f) | 2' evaluates to 14" grep -q '^14$' build/eval1.out
./build/rd_eval '1 - (2' > build/eval_bad.out
check "unmatched paren rejected as bad expression" grep -q '^bad expression$' build/eval_bad.out

echo "=== 5. Three-way random differential testing (5,000 expressions) ==="
check "compile gen_diff" gcc -O0 -Wall -Wextra gen_diff.c -o build/gen_diff
./build/gen_diff gen 5000 2026 > build/cases.tsv
./build/gen_diff code 5000 2026 > build/ref_prog.c
check "compile gcc reference oracle (5,000 cases)" gcc -O0 build/ref_prog.c -o build/ref_prog
./build/ref_prog > build/gcc_vals.out
cut -f1 build/cases.tsv > build/stack_vals.out
cut -f2 build/cases.tsv | ./build/rd_eval > build/rd_vals.out
check "two-stack evaluator matches gcc on all 5,000 cases" diff -u build/gcc_vals.out build/stack_vals.out
check "recursive-descent evaluator matches gcc on all 5,000 cases" diff -u build/gcc_vals.out build/rd_vals.out

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
