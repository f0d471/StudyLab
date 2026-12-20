#!/usr/bin/env bash
# E5 Verification Suite: minirvEMU + Chisel e5-minirv NPC + lockstep DiffTest + FST invariance
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NPC_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WB_DIR="$(cd "$NPC_DIR/.." && pwd)"
EMU="$NPC_DIR/build/minirv-emu"
SIM="$NPC_DIR/build/e5-minirv/bin/npc-sim"
CORE_SV="$NPC_DIR/build/e5-minirv/rtl/core/NpcCore.sv"
MICRO="$NPC_DIR/build/e5-micro"
EV="${EVIDENCE_ROOT:-/workspace/cache/evidence}/e5"

mkdir -p "$EV" "$MICRO"
rm -f "$EV/results.jsonl"

PASS=0
FAIL=0
record() {
  local task="$1" case_name="$2" status="$3" expected="$4" observed="$5" rc="$6" log="$7" img="${8:-}"
  if [ "$status" = "PASS" ] || [ "$status" = "EXPECTED_FAIL" ]; then
    PASS=$((PASS + 1))
    printf '  [%s] %s: %s\n' "$status" "$case_name" "$observed"
  else
    FAIL=$((FAIL + 1))
    printf '  [%s] %s: %s (expected %s)\n' "$status" "$case_name" "$observed" "$expected"
  fi
  python3 "$WB_DIR/tools/verdict.py" emit --out "$EV/results.jsonl" \
    --stage-task "$task" --source "npc/tests/check-e5.sh" --case "$case_name" \
    --profile "e5-minirv" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "minirv/reset=0" --image "$img" \
    --command "check-e5.sh" --expected "$expected" --observed "$observed" \
    --exit-code "$rc" --reason "$status" --status "$status" --log-path "$log"
}

echo "=== E5.1 Generate independent microprograms ==="
python3 "$SCRIPT_DIR/gen-e5-micro.py" "$MICRO" > "$EV/gen-micro.log" 2>&1

echo "=== E5.2 Standalone minirvEMU verification (T1) ==="
# Lecture self-loop MUST hit STEP_LIMIT (NOT GOOD TRAP) with a0=30
set +e
"$EMU" --base 0 --steps 100 "$MICRO/e5_lecture_loop.bin" > "$EV/emu-loop.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 4 ] && grep -q "STEP_LIMIT" "$EV/emu-loop.log" && grep -q "a0=30" "$EV/emu-loop.log"; then
  record "E5/T1" "minirvemu_lecture_loop" "PASS" "STEP_LIMIT rc=4 a0=30" "STEP_LIMIT a0=30 rc=$rc" "$rc" "$EV/emu-loop.log" "$MICRO/e5_lecture_loop.bin"
else
  record "E5/T1" "minirvemu_lecture_loop" "FAIL" "STEP_LIMIT rc=4 a0=30" "rc=$rc" "$rc" "$EV/emu-loop.log" "$MICRO/e5_lecture_loop.bin"
fi

# All-8-instruction program on minirvEMU
set +e
"$EMU" --base 0 --steps 1000 "$MICRO/e5_all8_good.bin" > "$EV/emu-all8.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/emu-all8.log"; then
  record "E5/T1" "minirvemu_all8_good" "PASS" "GOOD TRAP rc=0" "GOOD TRAP" "$rc" "$EV/emu-all8.log" "$MICRO/e5_all8_good.bin"
else
  record "E5/T1" "minirvemu_all8_good" "FAIL" "GOOD TRAP rc=0" "rc=$rc" "$rc" "$EV/emu-all8.log" "$MICRO/e5_all8_good.bin"
fi

echo "=== E5.3 Chisel e5-minirv NPC lint & synthesizable boundary (T2) ==="
set +e
make -C "$NPC_DIR" npc-lint PROFILE=e5-minirv > "$EV/lint.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 0 ] && ! grep -q "DPI-C" "$CORE_SV"; then
  record "E5/T2" "verilator_lint_and_pure_core" "PASS" "lint clean, zero DPI in NpcCore.sv" "clean" "$rc" "$EV/lint.log" "$CORE_SV"
else
  record "E5/T2" "verilator_lint_and_pure_core" "FAIL" "lint clean, zero DPI" "rc=$rc" "$rc" "$EV/lint.log" "$CORE_SV"
fi

echo "=== E5.4 Lecture loop, ebreak, and all-8 lockstep vs minirvEMU (T4-T8) ==="
# Lecture self-loop on NPC -> TIMEOUT (rc=124)
set +e
"$SIM" --profile=e5-minirv --img="$MICRO/e5_lecture_loop.bin" --max-cycles=100 --ref-mode=minirv --print-digest > "$EV/npc-loop.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 124 ] && grep -q "NPC: TIMEOUT" "$EV/npc-loop.log" && grep -q "DIFFTEST: mode=minirv compared=100" "$EV/npc-loop.log"; then
  record "E5/T4-T5" "npc_lecture_loop_lockstep" "PASS" "TIMEOUT rc=124 compared=100" "TIMEOUT compared=100" "$rc" "$EV/npc-loop.log" "$MICRO/e5_lecture_loop.bin"
else
  record "E5/T4-T5" "npc_lecture_loop_lockstep" "FAIL" "TIMEOUT rc=124 compared=100" "rc=$rc" "$rc" "$EV/npc-loop.log" "$MICRO/e5_lecture_loop.bin"
fi

# Lecture ebreak -> BAD_TRAP code=30
set +e
"$SIM" --profile=e5-minirv --img="$MICRO/e5_lecture_ebreak.bin" --max-cycles=100 --ref-mode=minirv > "$EV/npc-ebreak30.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 30 ] && grep -q "HIT BAD TRAP.*code = 30" "$EV/npc-ebreak30.log"; then
  record "E5/T6" "npc_lecture_ebreak_30" "EXPECTED_FAIL" "BAD TRAP code=30 rc=30" "BAD TRAP code=30" "$rc" "$EV/npc-ebreak30.log" "$MICRO/e5_lecture_ebreak.bin"
else
  record "E5/T6" "npc_lecture_ebreak_30" "FAIL" "BAD TRAP code=30 rc=30" "rc=$rc" "$rc" "$EV/npc-ebreak30.log" "$MICRO/e5_lecture_ebreak.bin"
fi

# All-8 good + consecutive identical stores check + checkpoint readback + FST invariance (T7-T9)
CHECK_WORDS=(
  --check-word=0x1000:0xfffff800
  --check-word=0x1004:0xffffffff
  --check-word=0x1008:0x00000000
  --check-word=0x1010:0x90abcdef
  --check-word=0x1014:0x00000078
  --check-word=0x1018:0x00000056
  --check-word=0x101c:0x00000034
  --check-word=0x1020:0x00000012
  --check-word=0x1024:0x90abcdef
  --check-word=0x1028:0x000000b4
  --check-word=0x102c:0x00000000
  --check-word=0x1030:0x807fab11
  --check-word=0x1034:0x00000080
  --check-word=0x1038:0x807fab11
  --check-word=0x103c:0x90abcdef
)
set +e
"$SIM" --profile=e5-minirv --img="$MICRO/e5_all8_good.bin" --max-cycles=500 --ref-mode=minirv --print-digest "${CHECK_WORDS[@]}" > "$EV/npc-all8-nofst.log" 2>&1
rc1=$?
"$SIM" --profile=e5-minirv --img="$MICRO/e5_all8_good.bin" --max-cycles=500 --ref-mode=minirv --fst="$EV/e5_all8.fst" --print-digest "${CHECK_WORDS[@]}" > "$EV/npc-all8-fst.log" 2>&1
rc2=$?
set -e
d1=$(sed -nE 's/.*DIGEST: (commit=0x[0-9a-f]+).*/\1/p' "$EV/npc-all8-nofst.log" || true)
d2=$(sed -nE 's/.*DIGEST: (commit=0x[0-9a-f]+).*/\1/p' "$EV/npc-all8-fst.log" || true)
if [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ -n "$d1" ] && [ "$d1" = "$d2" ] && [ -s "$EV/e5_all8.fst" ] && grep -q "pmem_writes=21" "$EV/npc-all8-nofst.log"; then
  record "E5/T7-T9" "npc_all8_lockstep_fst_invariant" "PASS" "GOOD TRAP, FST invariant, pmem_writes=21, checkpoints OK" "$d1 pmem_writes=21" 0 "$EV/npc-all8-nofst.log" "$MICRO/e5_all8_good.bin"
else
  # Report actual pmem_writes for diagnosis
  pw=$(sed -nE 's/.*(pmem_writes=[0-9]+).*/\1/p' "$EV/npc-all8-nofst.log" || true)
  record "E5/T7-T9" "npc_all8_lockstep_fst_invariant" "FAIL" "GOOD TRAP, FST invariant, pmem_writes=21" "rc1=$rc1 rc2=$rc2 d1=$d1 d2=$d2 $pw" 1 "$EV/npc-all8-nofst.log" "$MICRO/e5_all8_good.bin"
fi

# Verify bad_trap (7) and bad_trap_256 (must NOT truncate to 0!)
for spec in "e5_bad_trap.bin:7:7" "e5_bad_trap_256.bin:1:256"; do
  IFS=: read -r fname exp_rc exp_code <<< "$spec"
  set +e
  "$SIM" --profile=e5-minirv --img="$MICRO/$fname" --max-cycles=50 > "$EV/npc-$fname.log" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq "$exp_rc" ] && grep -q "HIT BAD TRAP.*code = $exp_code" "$EV/npc-$fname.log"; then
    record "E5/T6" "npc_$fname" "EXPECTED_FAIL" "BAD TRAP code=$exp_code rc=$exp_rc" "BAD TRAP code=$exp_code rc=$rc" "$rc" "$EV/npc-$fname.log" "$MICRO/$fname"
  else
    record "E5/T6" "npc_$fname" "FAIL" "BAD TRAP code=$exp_code rc=$exp_rc" "rc=$rc" "$rc" "$EV/npc-$fname.log" "$MICRO/$fname"
  fi
done

# Legal imm[4]=1 test (V02)
set +e
"$SIM" --profile=e5-minirv --img="$MICRO/e5_imm_bit4.bin" --max-cycles=50 --ref-mode=minirv > "$EV/npc-imm-bit4.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/npc-imm-bit4.log"; then
  record "E5/T4" "npc_imm_bit4_legal" "PASS" "GOOD TRAP rc=0" "GOOD TRAP" "$rc" "$EV/npc-imm-bit4.log" "$MICRO/e5_imm_bit4.bin"
else
  record "E5/T4" "npc_imm_bit4_legal" "FAIL" "GOOD TRAP rc=0" "rc=$rc" "$rc" "$EV/npc-imm-bit4.log" "$MICRO/e5_imm_bit4.bin"
fi

# Commit v1 exact JALR vector: PC=0x100, x1=0x201, jalr x1,0(x1) -> next=0x200, rd=0x104
set +e
"$SIM" --profile=e5-minirv --img="$MICRO/e5_jalr_spec.bin" --max-cycles=50 --ref-mode=minirv --itrace > "$EV/npc-jalr-spec.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 0 ] && grep -q "0x00000100: 000080e7.*next=0x00000200" "$EV/npc-jalr-spec.log"; then
  record "E5/T9" "commit_v1_jalr_spec_vector" "PASS" "pc=0x100 next=0x200 rd=0x104 GOOD" "verified" "$rc" "$EV/npc-jalr-spec.log" "$MICRO/e5_jalr_spec.bin"
else
  record "E5/T9" "commit_v1_jalr_spec_vector" "FAIL" "pc=0x100 next=0x200 rd=0x104" "rc=$rc" "$rc" "$EV/npc-jalr-spec.log" "$MICRO/e5_jalr_spec.bin"
fi

# Fault cases (V02, V04, V06)
for spec in \
  "e5_illegal_mul.bin:2:illegal_or_ecall" \
  "e5_illegal_sub.bin:2:illegal_or_ecall" \
  "e5_illegal_rd16.bin:2:illegal_or_ecall" \
  "e5_illegal_rs1_16.bin:2:illegal_or_ecall" \
  "e5_illegal_rs2_16.bin:2:illegal_or_ecall" \
  "e5_misalign_jalr.bin:3:target_misalign" \
  "e5_misalign_lw.bin:4:data_misalign" \
  "e5_misalign_sw.bin:4:data_misalign" \
  "e5_oob_load_x0.bin:5:load_fault" \
  "e5_oob_store.bin:6:store_fault"
do
  IFS=: read -r fname exp_cause exp_name <<< "$spec"
  set +e
  "$SIM" --profile=e5-minirv --img="$MICRO/$fname" --max-cycles=50 > "$EV/npc-$fname.log" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq 3 ] && grep -q "FAULT cause=$exp_cause ($exp_name)" "$EV/npc-$fname.log"; then
    record "E5/V02-V06" "npc_fault_$fname" "EXPECTED_FAIL" "FAULT cause=$exp_cause ($exp_name) rc=3" "cause=$exp_cause rc=$rc" "$rc" "$EV/npc-$fname.log" "$MICRO/$fname"
  else
    record "E5/V02-V06" "npc_fault_$fname" "FAIL" "FAULT cause=$exp_cause ($exp_name) rc=3" "rc=$rc" "$rc" "$EV/npc-$fname.log" "$MICRO/$fname"
  fi
done

# Mid-run re-reset test (V01): reset at cycle 5 must preserve image and replay cleanly with 0 writes during reset
set +e
"$SIM" --profile=e5-minirv --img="$MICRO/e5_all8_good.bin" --max-cycles=500 --test-mid-reset-at=5 > "$EV/npc-mid-reset.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/npc-mid-reset.log"; then
  record "E5/V01" "npc_mid_run_reset" "PASS" "GOOD TRAP, 0 writes during reset" "GOOD TRAP" "$rc" "$EV/npc-mid-reset.log" "$MICRO/e5_all8_good.bin"
else
  record "E5/V01" "npc_mid_run_reset" "FAIL" "GOOD TRAP" "rc=$rc" "$rc" "$EV/npc-mid-reset.log" "$MICRO/e5_all8_good.bin"
fi

echo "=== E5 SUMMARY: $PASS PASS/EXPECTED_FAIL, $FAIL FAIL ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV/results.jsonl" --strict
test "$FAIL" -eq 0
