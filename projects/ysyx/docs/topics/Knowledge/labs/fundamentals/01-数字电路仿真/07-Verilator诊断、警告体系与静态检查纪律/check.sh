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

command -v verilator >/dev/null 2>&1 || { echo "verilator missing"; exit 1; }

rm -rf build && mkdir -p build

echo "=== 1. Clean RTL passes --lint-only -Wall with zero warnings ==="
verilator --lint-only -Wall w_clean.v > build/clean.out 2>&1
check "w_clean.v passes --lint-only -Wall (rc=0)" test "$?" -eq 0

echo "=== 2. Core warning taxonomy (w_hazards.v) ==="
verilator --lint-only -Wall w_hazards.v > build/hazards.out 2>&1
RC_HZ=$?
check "w_hazards.v fails --lint-only -Wall (non-zero)" test "$RC_HZ" -ne 0
check "reports WIDTHTRUNC" grep -q 'Warning-WIDTHTRUNC' build/hazards.out
check "reports LATCH" grep -q 'Warning-LATCH' build/hazards.out
check "reports BLKSEQ" grep -q 'Warning-BLKSEQ' build/hazards.out
check "reports UNDRIVEN" grep -q 'Warning-UNDRIVEN' build/hazards.out
check "reports UNOPTFLAT" grep -q 'Warning-UNOPTFLAT' build/hazards.out

echo "=== 3. CASEINCOMPLETE and COMBDLY (w_case_combdly.v) ==="
verilator --lint-only -Wall w_case_combdly.v > build/case_dly.out 2>&1
RC_CD=$?
check "w_case_combdly.v fails --lint-only -Wall (non-zero)" test "$RC_CD" -ne 0
check "reports CASEINCOMPLETE" grep -q 'Warning-CASEINCOMPLETE' build/case_dly.out
check "reports COMBDLY" grep -q 'Warning-COMBDLY' build/case_dly.out

echo "=== 4. DECLFILENAME mismatch check ==="
cp w_clean.v build/wrong_name.v
verilator --lint-only -Wall build/wrong_name.v > build/decl.out 2>&1
RC_DECL=$?
check "mismatched filename triggers DECLFILENAME" bash -c "test $RC_DECL -ne 0 && grep -q 'Warning-DECLFILENAME' build/decl.out"

echo "=== 5. -Wno-fatal vs scoped .vlt suppression ==="
verilator --lint-only -Wall -Wno-fatal w_case_combdly.v > build/nofatal.out 2>&1
check "-Wno-fatal downgrades warnings to exit 0" test "$?" -eq 0

cat > build/waiv_case.vlt << 'EOF'
`verilator_config
lint_off -rule CASEINCOMPLETE -file "*w_case_combdly.v" -lines 6
lint_off -rule COMBDLY -file "*w_case_combdly.v" -lines 7-8
lint_off -rule LATCH -file "*w_case_combdly.v" -lines 5
EOF
verilator --lint-only -Wall build/waiv_case.vlt w_case_combdly.v > build/waived.out 2>&1
check "scoped .vlt suppresses only targeted lines and exits 0" test "$?" -eq 0

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
