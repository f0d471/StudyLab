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

command -v verilator          >/dev/null 2>&1 || { echo "verilator missing"; exit 1; }
command -v verilator_coverage >/dev/null 2>&1 || { echo "verilator_coverage missing"; exit 1; }

rm -rf build && mkdir -p build

echo "=== 1. Exhaustive & random verification against golden model ==="
check "build alu4 with --coverage -Wall" \
  bash -c 'verilator --cc --exe --build --coverage -Wall -j 2 --Mdir build/obj_alu alu4.v tb_verify.cpp > build/alu_build.log 2>&1'
./build/obj_alu/Valu4 exhaustive build/cov_full.dat > build/exh.out
check "exhaustive check verifies all 1024 vectors" grep -q '^verify_ok mode=exhaustive vectors=1024$' build/exh.out

./build/obj_alu/Valu4 random build/cov_rand.dat 12345 500 > build/rand.out
check "seeded random check verifies 500 vectors" grep -q '^verify_ok mode=random vectors=500$' build/rand.out

echo "=== 2. Coverage gap detection (add_only vs exhaustive) ==="
./build/obj_alu/Valu4 add_only build/cov_add.dat > build/add.out
verilator_coverage --annotate build/ann_add build/cov_add.dat > build/cov_add.summary 2>&1
check "add_only leaves sub/xor/and case arms uncovered (%000000)" \
  bash -c 'for op in 01 10 11; do grep -q "%000000.*2.b${op}:" build/ann_add/alu4.v || exit 1; done'

verilator_coverage --annotate build/ann_full build/cov_full.dat > build/cov_full.summary 2>&1
check "exhaustive run reaches 100.0% line coverage" \
  grep -q 'line.*: 100\.0%' build/cov_full.summary

echo "=== 3. Deliberate DUT fault injection proves testbench catches bugs ==="
sed 's/2'\''b01: tmp = {1'\''b0, a} - {1'\''b0, b};/2'\''b01: tmp = {1'\''b0, a} + {1'\''b0, b};/' alu4.v > build/alu4_bug.v
check "build fault-injected alu4_bug.v" \
  bash -c 'verilator --cc --exe --build -Wall -Wno-DECLFILENAME -j 2 --top-module alu4 --Mdir build/obj_bug build/alu4_bug.v tb_verify.cpp > build/bug_build.log 2>&1'
./build/obj_bug/Valu4 exhaustive > build/bug_run.out 2>&1
RC_BUG=$?
check "testbench catches injected sub-to-add bug with flushed MISMATCH log" \
  bash -c "test $RC_BUG -ne 0 && grep -q 'MISMATCH op=1 ' build/bug_run.out"

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
