#!/usr/bin/env bash
# D3 / PA2.1 (RV32IM Execution in NEMU) Explicit Batch Verification Suite
# Runs strictly inside StudyLab sandbox project: ysyx-ref
# Avoids upstream cpu-tests/Makefile false-green pipe bug and checks each case's
# exit code, log file presence, and exact trap reason individually.

set -u
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT is '${STUDYLAB_PROJECT:-unset}', expected 'ysyx-ref'" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NEMU_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
WB_DIR="$(cd "$NEMU_DIR/.." && pwd)"
CPU_TESTS_DIR="$WB_DIR/am-kernels/tests/cpu-tests"
IMG_DIR="${PA2_IMG_DIR:-$CPU_TESTS_DIR/build}"
BIN="$NEMU_DIR/build/riscv32-nemu-interpreter"
TIMEOUT_SEC="${PA2_TIMEOUT_SEC:-30}"
PRE_KLIB="${PA2_PRE_KLIB:-0}"
STAGE="all"
for arg in "$@"; do
  case "$arg" in
    --pre-klib) PRE_KLIB=1 ;;
    *) STAGE="$arg" ;;
  esac
done

TMP_DIR="$(mktemp -d /tmp/nemu-pa2-check.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS=0
FAIL=0
DEFERRED=0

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

defer() {
  DEFERRED=$((DEFERRED + 1))
  printf '  [DEFER] %s (%s)\n' "$1" "$2"
}

run_case_good() {
  local name="$1"
  local img="$IMG_DIR/${name}-riscv32-nemu.bin"
  local log="$TMP_DIR/${name}.log"
  local out="$TMP_DIR/${name}.out"

  if [ ! -s "$img" ]; then
    bad "cpu-test[$name]: image missing" "$img"
    return
  fi

  cd "$NEMU_DIR" || return
  timeout "$TIMEOUT_SEC" "$BIN" -b --log="$log" "$img" > "$out" 2>&1
  local rc=$?

  if [ "$rc" -eq 124 ]; then
    bad "cpu-test[$name]: HIT GOOD TRAP (rc=0)" "TIMEOUT after ${TIMEOUT_SEC}s"
    return
  fi
  if [ ! -s "$log" ]; then
    bad "cpu-test[$name]: HIT GOOD TRAP (rc=0)" "missing log file ($log), rc=$rc"
    return
  fi
  if [ "$rc" -eq 0 ] && \
     grep -q "HIT GOOD TRAP" "$out" && \
     ! grep -qE "HIT BAD TRAP|nemu: .*ABORT|invalid opcode" "$out" "$log"; then
    local insts
    insts="$(sed -nE 's/.*total guest instructions = ([0-9,]+).*/\1/p' "$out" | tail -n 1)"
    ok "cpu-test[$name]: HIT GOOD TRAP (rc=0, insts=${insts:-?})"
  else
    local diag
    diag="$(grep -E "HIT BAD TRAP|ABORT|invalid opcode|Assertion|panic" "$out" "$log" 2>/dev/null | head -n 2 | tr '\n' ' ')"
    bad "cpu-test[$name]: HIT GOOD TRAP (rc=0)" "rc=$rc ${diag:-no trap marker}"
  fi
}

run_case_wrong() {
  local img="$IMG_DIR/wrong-riscv32-nemu.bin"
  local log="$TMP_DIR/wrong.log"
  local out="$TMP_DIR/wrong.out"

  if [ ! -s "$img" ]; then
    bad "cpu-test[wrong]: image missing" "$img"
    return
  fi

  cd "$NEMU_DIR" || return
  timeout "$TIMEOUT_SEC" "$BIN" -b --log="$log" "$img" > "$out" 2>&1
  local rc=$?

  if [ "$rc" -eq 124 ]; then
    bad "cpu-test[wrong]: HIT BAD TRAP (rc!=0, no ABORT/crash)" "TIMEOUT after ${TIMEOUT_SEC}s"
    return
  fi
  if [ ! -s "$log" ]; then
    bad "cpu-test[wrong]: HIT BAD TRAP (rc!=0, no ABORT/crash)" "missing log file, rc=$rc"
    return
  fi
  if [ "$rc" -ne 0 ] && [ "$rc" -lt 128 ] && \
     grep -q "HIT BAD TRAP" "$out" && \
     ! grep -qE "HIT GOOD TRAP|nemu: .*ABORT|invalid opcode" "$out" "$log"; then
    ok "cpu-test[wrong]: expected HIT BAD TRAP (rc=$rc)"
  else
    local diag
    diag="$(grep -E "HIT GOOD TRAP|HIT BAD TRAP|ABORT|invalid opcode|Assertion|panic" "$out" "$log" 2>/dev/null | head -n 2 | tr '\n' ' ')"
    bad "cpu-test[wrong]: HIT BAD TRAP (rc!=0, no ABORT/crash)" "rc=$rc ${diag:-unexpected exit}"
  fi
}

build_nemu() {
  echo "=== Building NEMU in $NEMU_DIR ==="
  if make -C "$NEMU_DIR" -j2 > "$TMP_DIR/build.log" 2>&1; then
    ok "NEMU builds cleanly with -Wall -Werror"
  else
    bad "NEMU builds cleanly with -Wall -Werror" "$(tail -n 5 "$TMP_DIR/build.log" | tr '\n' ' ')"
    printf '\nSummary: %d PASS / %d FAIL / %d DEFERRED\n' "$PASS" "$FAIL" "$DEFERRED"
    exit 1
  fi
}

run_t1() {
  echo "=== D3-T1: Minimal Boot & Trap Protocol (dummy + wrong) ==="
  run_case_good "dummy"
  run_case_wrong
}

run_t2() {
  echo "=== D3-T2: RV32I Arithmetic, Logic, Shift & Compare ==="
  for t in add add-longlong bit shift sub-longlong; do
    run_case_good "$t"
  done
}

run_t3() {
  echo "=== D3-T3: Memory Access & Control Flow ==="
  for t in if-else load-store unalign recursion switch wanshu min3 max movsx narcissistic; do
    run_case_good "$t"
  done
}

run_t4() {
  echo "=== D3-T4: M-Extension & Host C Boundaries ==="
  for t in div mul-longlong fact fib goldbach leap-year prime; do
    run_case_good "$t"
  done
}

run_edge() {
  echo "=== D3-EDGE: Directed RV32IM Boundary Micro-Test (46 ISA ops + M/shift/jalr/x0 traps) ==="
  local elf="$TMP_DIR/edge_rv32im.elf"
  local bin="$TMP_DIR/edge_rv32im.bin"
  local txt="$TMP_DIR/edge_rv32im.txt"
  local log="$TMP_DIR/edge_rv32im.log"
  local out="$TMP_DIR/edge_rv32im.out"

  if ! riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles \
      -Wl,-Ttext=0x80000000 -Wl,--entry=_start \
      "$SCRIPT_DIR/edge_rv32im.S" -o "$elf" > "$TMP_DIR/edge_build.log" 2>&1; then
    bad "Assemble directed edge_rv32im.S" "$(tail -n 4 "$TMP_DIR/edge_build.log" | tr '\n' ' ')"
    return
  fi
  riscv64-unknown-elf-objcopy -O binary "$elf" "$bin"
  riscv64-unknown-elf-objdump -d -M no-aliases "$elf" > "$txt"

  # Verify the assembled binary actually contains key edge instructions
  local missing=""
  for op in lui auipc addi slti sltiu xori ori andi slli srli srai \
            add sub sll slt sltu xor srl sra or and \
            lb lh lw lbu lhu sb sh sw \
            beq bne blt bge bltu bgeu jal jalr \
            mul mulh mulhsu mulhu div divu rem remu ebreak; do
    if ! grep -qE "[[:space:]]${op}([[:space:]]|$)" "$txt"; then
      missing="$missing $op"
    fi
  done
  if [ -z "$missing" ]; then
    ok "edge_rv32im.elf disassembly confirms all 46 target RV32IM instructions present"
  else
    bad "edge_rv32im.elf disassembly confirms all 46 target RV32IM instructions present" "missing:$missing"
    return
  fi

  cd "$NEMU_DIR" || return
  timeout "$TIMEOUT_SEC" "$BIN" -b --log="$log" "$bin" > "$out" 2>&1
  local rc=$?
  if [ "$rc" -eq 0 ] && [ -s "$log" ] && \
     grep -q "HIT GOOD TRAP" "$out" && \
     ! grep -qE "HIT BAD TRAP|nemu: .*ABORT|invalid opcode" "$out" "$log"; then
    local insts
    insts="$(sed -nE 's/.*total guest instructions = ([0-9,]+).*/\1/p' "$out" | tail -n 1)"
    ok "edge_rv32im.bin passed all 78 directed ISA assertions (rc=0, insts=${insts:-?})"
  else
    local diag
    diag="$(grep -E "HIT BAD TRAP|ABORT|invalid opcode|Assertion|panic" "$out" "$log" 2>/dev/null | head -n 3 | tr '\n' ' ')"
    bad "edge_rv32im.bin passed all 78 directed ISA assertions" "rc=$rc ${diag:-failed}"
  fi
}

run_t5() {
  echo "=== D3-T5: Full Explicit Batch Verification (all 36 cpu-tests) ==="
  mapfile -t all_tests < <(cd "$CPU_TESTS_DIR" && LC_ALL=C ls tests/*.c | sed 's|^tests/||; s|\.c$||' | sort)
  local total="${#all_tests[@]}"
  if [ "$total" -eq 36 ]; then
    ok "cpu-tests inventory count == 36 (exact match)"
  else
    bad "cpu-tests inventory count == 36 (exact match)" "found $total tests"
  fi

  local good_cnt=0
  local wrong_cnt=0
  local defer_cnt=0
  for name in "${all_tests[@]}"; do
    case "$name" in
      wrong)
        wrong_cnt=$((wrong_cnt + 1))
        run_case_wrong
        ;;
      string|hello-str)
        if [ "$PRE_KLIB" -eq 1 ]; then
          defer_cnt=$((defer_cnt + 1))
          defer "cpu-test[$name]" "PA 2.2 deferred pending D5 klib implementation (--pre-klib)"
        else
          good_cnt=$((good_cnt + 1))
          run_case_good "$name"
        fi
        ;;
      *)
        good_cnt=$((good_cnt + 1))
        run_case_good "$name"
        ;;
    esac
  done

  if [ "$PRE_KLIB" -eq 1 ]; then
    if [ "$good_cnt" -eq 33 ] && [ "$wrong_cnt" -eq 1 ] && [ "$defer_cnt" -eq 2 ]; then
      ok "Batch partition verified (--pre-klib): 33 positive + 1 expected-fail (wrong) + 2 deferred (string, hello-str) = 36"
    else
      bad "Batch partition verified (--pre-klib): 33 positive + 1 expected-fail + 2 deferred = 36" "got good=$good_cnt wrong=$wrong_cnt defer=$defer_cnt"
    fi
  else
    if [ "$good_cnt" -eq 35 ] && [ "$wrong_cnt" -eq 1 ] && [ "$defer_cnt" -eq 0 ]; then
      ok "Batch partition verified: 35 positive + 1 expected-fail (wrong) + 0 deferred = 36"
    else
      bad "Batch partition verified: 35 positive + 1 expected-fail + 0 deferred = 36" "got good=$good_cnt wrong=$wrong_cnt defer=$defer_cnt"
    fi
  fi
}

run_pa1() {
  echo "=== PA1 Regression: Built-in Image, SDB & Watchpoints ==="
  if PA1_GEN_COUNT=100 bash "$NEMU_DIR/tests/pa1/check-pa1.sh" all > "$TMP_DIR/pa1.log" 2>&1; then
    local sum
    sum="$(grep "^Summary:" "$TMP_DIR/pa1.log" | tail -n 1)"
    ok "PA1 SDB/expr/watchpoint regression green ($sum)"
  else
    bad "PA1 SDB/expr/watchpoint regression green" "$(tail -n 6 "$TMP_DIR/pa1.log" | tr '\n' ' ')"
  fi
}

build_nemu

case "$STAGE" in
  t1) run_t1 ;;
  t2) run_t2 ;;
  t3) run_t3 ;;
  t4) run_t4 ;;
  edge) run_edge ;;
  t5) run_t5 ;;
  pa1) run_pa1 ;;
  all)
    run_edge
    run_t5
    run_pa1
    ;;
  *)
    echo "Unknown stage: $STAGE (valid: t1 t2 t3 t4 edge t5 pa1 all)" >&2
    exit 2
    ;;
esac

printf '\nSummary: %d PASS / %d FAIL / %d DEFERRED\n' "$PASS" "$FAIL" "$DEFERRED"
[ "$FAIL" -eq 0 ]
