#!/usr/bin/env bash
# PA1 (D2: NEMU Simple Debugger) Automated Verification Suite
# Runs strictly inside StudyLab sandbox project: ysyx-ref

set -u

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT is '${STUDYLAB_PROJECT:-unset}', expected 'ysyx-ref'" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NEMU_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$NEMU_DIR" || exit 1
BIN="$NEMU_DIR/build/riscv32-nemu-interpreter"
TMP_DIR="$(mktemp -d /tmp/nemu-pa1-check.XXXXXX)"
LOG="$TMP_DIR/pa1-test-nemu.log"
trap 'rm -rf "$TMP_DIR"' EXIT

STAGE="${1:-all}"
GEN_COUNT="${PA1_GEN_COUNT:-10000}"

PASS=0
FAIL=0

ok() {
  PASS=$((PASS + 1))
  printf '  [PASS] %s\n' "$1"
}

bad() {
  FAIL=$((FAIL + 1))
  printf '  [FAIL] %s\n' "$1"
  if [ -n "${2:-}" ]; then
    printf '         detail: %s\n' "$2"
  fi
}

run_sdb() {
  local input_file="$1"
  local out_file="$2"
  "$BIN" --log="$LOG" < "$input_file" > "$out_file" 2>&1
  return $?
}

echo "=== Building NEMU in $NEMU_DIR ==="
if make -C "$NEMU_DIR" -j2 > "$TMP_DIR/build.log" 2>&1; then
  ok "NEMU builds cleanly with -Wall -Werror"
else
  bad "NEMU builds cleanly with -Wall -Werror" "$(tail -n 5 "$TMP_DIR/build.log" | tr '\n' ' ')"
  printf '\nSummary: %d PASS / %d FAIL\n' "$PASS" "$FAIL"
  exit 1
fi

run_t1() {
  echo "=== PA1-T1: Graceful Quit & Batch Trap ==="
  printf 'q\n' > "$TMP_DIR/t1_q.in"
  run_sdb "$TMP_DIR/t1_q.in" "$TMP_DIR/t1_q.out"
  local rc=$?
  if [ "$rc" -eq 0 ]; then
    ok "Interactive 'q' exits with status 0"
  else
    bad "Interactive 'q' exits with status 0" "got exit code $rc"
  fi

  "$BIN" -b --log="$LOG" > "$TMP_DIR/t1_b.out" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$TMP_DIR/t1_b.out"; then
    ok "Batch mode (-b) hits GOOD TRAP and exits 0"
  else
    bad "Batch mode (-b) hits GOOD TRAP and exits 0" "rc=$rc"
  fi
}

run_t2() {
  echo "=== PA1-T2: SDB Basic Commands (si, info r, x) ==="
  cat > "$TMP_DIR/t2.in" << 'EOF'
info r
si
info r
si 2
info r
x 5 0x80000000
q
EOF
  run_sdb "$TMP_DIR/t2.in" "$TMP_DIR/t2.out"
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    bad "SDB basic session exits 0" "rc=$rc"
  else
    ok "SDB basic session exits 0"
  fi

  if grep -qE "pc[[:space:]]+0x80000004" "$TMP_DIR/t2.out" && grep -qE "t0[[:space:]]+0x80000000" "$TMP_DIR/t2.out"; then
    ok "'si' steps 1 instruction (pc=0x80000004, t0=0x80000000)"
  else
    bad "'si' steps 1 instruction (pc=0x80000004, t0=0x80000000)" "missing expected reg dump"
  fi

  if grep -qE "pc[[:space:]]+0x8000000c" "$TMP_DIR/t2.out"; then
    ok "'si 2' advances pc by 2 instructions to 0x8000000c"
  else
    bad "'si 2' advances pc by 2 instructions to 0x8000000c" "pc=0x8000000c not found"
  fi

  if grep -qi "0x00000297" "$TMP_DIR/t2.out" && \
     grep -qi "0x00028823" "$TMP_DIR/t2.out" && \
     grep -qi "0x0102c503" "$TMP_DIR/t2.out" && \
     grep -qi "0x00100073" "$TMP_DIR/t2.out" && \
     grep -qi "0xdeadbe00" "$TMP_DIR/t2.out"; then
    ok "'x 5 0x80000000' dumps built-in instructions and updated data word 0xdeadbe00"
  else
    bad "'x 5 0x80000000' dumps built-in instructions and updated data word 0xdeadbe00" "memory words missing"
  fi

  # Defensive robustness: malformed args, cross-boundary 0x87fffffd, wrap-around 0xfffffffe
  cat > "$TMP_DIR/t2_bad.in" << 'EOF'
si abc
info
info z
info r extra
x
x 4
x 4 0x00000000
x 1 0x87fffffd
x 1 0xfffffffe
q
EOF
  run_sdb "$TMP_DIR/t2_bad.in" "$TMP_DIR/t2_bad.out"
  rc=$?
  local leak_reads
  leak_reads="$(grep -cE '^(\(nemu\) )?0x[0-9a-fA-F]{8}: 0x[0-9a-fA-F]{8}$' "$TMP_DIR/t2_bad.out" || true)"
  if [ "$rc" -eq 0 ] && [ "$leak_reads" -eq 0 ]; then
    ok "Malformed commands and out-of-bounds 'x' (0x0, 0x87fffffd, 0xfffffffe) safely rejected"
  else
    bad "Malformed commands and out-of-bounds 'x' (0x0, 0x87fffffd, 0xfffffffe) safely rejected" "rc=$rc leak_reads=$leak_reads"
  fi
}

check_p_val() {
  local expr_str="$1"
  local expected_dec="$2"
  local label="$3"
  printf 'p %s\nq\n' "$expr_str" > "$TMP_DIR/p.in"
  run_sdb "$TMP_DIR/p.in" "$TMP_DIR/p.out"
  local rc=$?
  if [ "$rc" -eq 0 ] && grep -qE "0x[0-9a-fA-F]{8}[[:space:]]+${expected_dec}$" "$TMP_DIR/p.out"; then
    ok "$label"
  else
    bad "$label" "expr='$expr_str' expected='$expected_dec' rc=$rc out='$(tr '\n' ' ' < "$TMP_DIR/p.out" | tail -c 140)'"
  fi
}

run_t3() {
  echo "=== PA1-T3: Basic Arithmetic Expression Evaluation ==="
  check_p_val "1 + 2 * 3" "7" "Precedence: 1 + 2 * 3 == 7"
  check_p_val "(1 + 2) * (3 + 4)" "21" "Sibling parentheses: (1 + 2) * (3 + 4) == 21"
  check_p_val "100 - 20 - 5" "75" "Left-associative subtraction: 100 - 20 - 5 == 75"
  check_p_val "100 / 10 / 2" "5" "Left-associative division: 100 / 10 / 2 == 5"
  check_p_val "(((((42)))))" "42" "Deeply nested parentheses: (((((42))))) == 42"

  cat > "$TMP_DIR/t3_err.in" << 'EOF'
p 1 + / 2
p (1 + 2
p 1 + 2)
p 10 / 0
p 0 && (1 + )
p 0 && $badreg
q
EOF
  run_sdb "$TMP_DIR/t3_err.in" "$TMP_DIR/t3_err.out"
  local rc=$?
  local valid_hits
  valid_hits="$(grep -cE '0x[0-9a-fA-F]{8}[[:space:]]+[0-9]+$' "$TMP_DIR/t3_err.out" || true)"
  if [ "$rc" -eq 0 ] && [ "$valid_hits" -eq 0 ]; then
    ok "Syntax errors (including short-circuited RHS) and div-by-zero strictly rejected"
  else
    bad "Syntax errors (including short-circuited RHS) and div-by-zero strictly rejected" "rc=$rc valid_hits=$valid_hits"
  fi
}

run_t4() {
  echo "=== PA1-T4: Random Expression Generator (${GEN_COUNT} cases) ==="
  if ! make -C "$NEMU_DIR/tools/gen-expr" > "$TMP_DIR/gen_build.log" 2>&1; then
    bad "Build tools/gen-expr" "$(tail -n 3 "$TMP_DIR/gen_build.log" | tr '\n' ' ')"
    return
  fi
  local gen_bin="$NEMU_DIR/tools/gen-expr/build/gen-expr"
  if [ ! -x "$gen_bin" ]; then
    bad "gen-expr binary exists" "not found at $gen_bin"
    return
  fi

  "$gen_bin" "$GEN_COUNT" > "$TMP_DIR/gen.cases"
  local actual_lines
  actual_lines="$(wc -l < "$TMP_DIR/gen.cases" | tr -d ' ')"
  if [ "$actual_lines" -lt "$GEN_COUNT" ]; then
    bad "gen-expr produced $GEN_COUNT valid cases" "got $actual_lines lines"
    return
  fi
  local empty_exprs
  empty_exprs="$(awk 'NF < 2 { c++ } END { print c+0 }' "$TMP_DIR/gen.cases")"
  if [ "$empty_exprs" -gt 0 ]; then
    bad "gen-expr cases all non-empty" "$empty_exprs empty expressions"
    return
  fi
  ok "gen-expr generated $actual_lines valid unsigned expressions"

  {
    awk '{ sub(/^[0-9]+ /, ""); print "p " $0 }' "$TMP_DIR/gen.cases"
    echo "q"
  } > "$TMP_DIR/gen_sdb.in"
  awk '{ print $1 }' "$TMP_DIR/gen.cases" > "$TMP_DIR/gen.expected"

  run_sdb "$TMP_DIR/gen_sdb.in" "$TMP_DIR/gen_sdb.out"
  local rc=$?
  sed -nE 's/.*0x[0-9a-fA-F]{8}[[:space:]]+([0-9]+)$/\1/p' "$TMP_DIR/gen_sdb.out" > "$TMP_DIR/gen.actual"

  local res_lines
  res_lines="$(wc -l < "$TMP_DIR/gen.actual" | tr -d ' ')"
  if [ "$rc" -eq 0 ] && [ "$res_lines" -eq "$actual_lines" ] && cmp -s "$TMP_DIR/gen.expected" "$TMP_DIR/gen.actual"; then
    ok "All $actual_lines random expressions match GCC oracle (0 mismatches)"
  else
    local first_diff
    first_diff="$(paste "$TMP_DIR/gen.expected" "$TMP_DIR/gen.actual" | awk '$1 != $2 { print NR ": exp=" $1 " got=" $2; exit }')"
    bad "All $actual_lines random expressions match GCC oracle (0 mismatches)" "rc=$rc res_lines=$res_lines diff=[$first_diff]"
  fi
}

run_t5() {
  echo "=== PA1-T5: Extended BNF (Hex, Regs, ==/!=/&&, Unary - and * Deref) ==="
  check_p_val "0x10 + 0xff" "271" "Hexadecimal literals: 0x10 + 0xff == 271"
  check_p_val "1 + -1" "0" "Unary minus: 1 + -1 == 0"
  check_p_val "--1" "1" "Double unary minus: --1 == 1"
  check_p_val "-2 * -3" "6" "Unary minus with multiplication: -2 * -3 == 6"
  check_p_val "(1 == 1) / -(1 == 1)" "0" "Unsigned relational division: (1 == 1) / -(1 == 1) == 0"
  check_p_val "3 + 4 == 7 && 10 - 3 != 8" "1" "Logical & equality: 3 + 4 == 7 && 10 - 3 != 8 == 1"
  check_p_val "*0x80000000" "663" "Pointer dereference: *0x80000000 == 0x00000297 (663)"
  check_p_val "2 * *0x80000000" "1326" "Binary * vs unary * disambiguation: 2 * *0x80000000 == 1326"

  cat > "$TMP_DIR/t5_reg.in" << 'EOF'
si
p $pc == 0x80000004 && $t0 == 0x80000000 && $0 == 0
p *($t0 + 16)
x 1 $t0 + 16
p *0x87fffffd
q
EOF
  run_sdb "$TMP_DIR/t5_reg.in" "$TMP_DIR/t5_reg.out"
  if [ "$?" -eq 0 ] && \
     grep -qE "0x00000001[[:space:]]+1$" "$TMP_DIR/t5_reg.out" && \
     grep -qE "0xdeadbeef[[:space:]]+3735928559$" "$TMP_DIR/t5_reg.out" && \
     grep -qE "0x80000010:[[:space:]]+0xdeadbeef$" "$TMP_DIR/t5_reg.out" && \
     grep -q "Dereference address 0x87fffffd out of physical memory bounds" "$TMP_DIR/t5_reg.out"; then
    ok "Register evaluation (\$pc, \$t0, \$0), *(\$t0 + 16), 'x N EXPR', and cross-boundary deref guard all match"
  else
    bad "Register evaluation (\$pc, \$t0, \$0), *(\$t0 + 16), 'x N EXPR', and cross-boundary deref guard all match" "unexpected output"
  fi
}

run_t6() {
  echo "=== PA1-T6: Watchpoint Pool & CONFIG_WATCHPOINT ==="
  if grep -q "config WATCHPOINT" "$NEMU_DIR/Kconfig"; then
    ok "CONFIG_WATCHPOINT declared in nemu/Kconfig"
  else
    bad "CONFIG_WATCHPOINT declared in nemu/Kconfig" "missing config WATCHPOINT"
  fi

  cat > "$TMP_DIR/t6_wp.in" << 'EOF'
w *0x80000010
w $pc == 0x8000000c
info w
c
info r
d 0
c
info r
q
EOF
  run_sdb "$TMP_DIR/t6_wp.in" "$TMP_DIR/t6_wp.out"
  if [ "$?" -eq 0 ] && \
     grep -qi "Old value = 0xdeadbeef" "$TMP_DIR/t6_wp.out" && \
     grep -qi "New value = 0xdeadbe00" "$TMP_DIR/t6_wp.out" && \
     grep -qE "pc[[:space:]]+0x80000008" "$TMP_DIR/t6_wp.out" && \
     grep -qE "pc[[:space:]]+0x8000000c" "$TMP_DIR/t6_wp.out"; then
    ok "Watchpoints trigger on memory write (*0x80000010 at pc=0x80000008) and PC condition, delete works"
  else
    bad "Watchpoints trigger on memory write (*0x80000010 at pc=0x80000008) and PC condition, delete works" "did not stop at expected PCs"
  fi

  # Pool exhaustion (32 slots), overflow rejection, 64-bit truncation guard, and head/mid/tail recycle
  {
    for i in $(seq 1 33); do
      echo "w $i"
    done
    echo "d 4294967296"
    echo "d 0"
    echo "d 15"
    echo "d 31"
    echo "w 100"
    echo "w 200"
    echo "w 300"
    echo "info w"
    echo "q"
  } > "$TMP_DIR/t6_pool.in"
  run_sdb "$TMP_DIR/t6_pool.in" "$TMP_DIR/t6_pool.out"
  if [ "$?" -eq 0 ] && \
     grep -q "Watchpoint pool exhausted" "$TMP_DIR/t6_pool.out" && \
     grep -q "Invalid watchpoint number '4294967296'" "$TMP_DIR/t6_pool.out" && \
     grep -qE "^31[[:space:]]+0x00000064[[:space:]]+" "$TMP_DIR/t6_pool.out" && \
     grep -qE "^15[[:space:]]+0x000000c8[[:space:]]+" "$TMP_DIR/t6_pool.out" && \
     grep -qE "^0[[:space:]]+0x0000012c[[:space:]]+" "$TMP_DIR/t6_pool.out"; then
    ok "32-slot watchpoint pool handles exhaustion, 64-bit id overflow, and recycles freed head/mid/tail nodes"
  else
    bad "32-slot watchpoint pool handles exhaustion, 64-bit id overflow, and recycles freed head/mid/tail nodes" "pool table mismatch"
  fi
}

run_t7() {
  echo "=== PA1-T7: Makefile 'count' Target ==="
  if make -C "$NEMU_DIR" count > "$TMP_DIR/t7_count.out" 2>&1; then
    if grep -qE "NEMU C/H non-blank lines : [0-9]+" "$TMP_DIR/t7_count.out"; then
      ok "'make -C nemu count' reports total and non-blank C/H line counts"
    else
      bad "'make -C nemu count' reports total and non-blank C/H line counts" "unexpected format"
    fi
  else
    bad "'make -C nemu count' target exists and succeeds" "target missing or failed"
  fi
}

case "$STAGE" in
  t1) run_t1 ;;
  t2) run_t2 ;;
  t3) run_t3 ;;
  t4) run_t4 ;;
  t5) run_t5 ;;
  t6) run_t6 ;;
  t7) run_t7 ;;
  all)
    run_t1
    run_t2
    run_t3
    run_t4
    run_t5
    run_t6
    run_t7
    ;;
  *)
    echo "Unknown stage: $STAGE" >&2
    exit 2
    ;;
esac

printf '\nSummary: %d PASS / %d FAIL\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
