#!/usr/bin/env bash
# Master D6 verification runner: T0..T9 emitting 15-field JSONL verdicts.
set -euo pipefail
export LC_ALL=C

test "${STUDYLAB_PROJECT:-}" = "ysyx-ref" || exit 2
cd /workspace/ysyx-workbench-ref || exit 2
test "$(pwd -P)" = "/workspace/ysyx-workbench-ref" || exit 2

PROFILE="${1:-minirv-npc}"
NPC_DIR="/workspace/ysyx-workbench-ref/npc"
WB_DIR="/workspace/ysyx-workbench-ref"
EV="/workspace/cache/evidence/d6"
mkdir -p "$EV"
rm -f "$EV/results.jsonl"

PASS=0
FAIL=0
record() {
  local task="$1" case_name="$2" status="$3" expected="$4" observed="$5" rc="$6" log="$7"
  if [ "$status" = "PASS" ] || [ "$status" = "EXPECTED_FAIL" ] || [ "$status" = "SKIP" ]; then
    PASS=$((PASS + 1))
    printf '  [%s] %s: %s\n' "$status" "$case_name" "$observed"
  else
    FAIL=$((FAIL + 1))
    printf '  [%s] %s: %s (expected %s)\n' "$status" "$case_name" "$observed" "$expected"
  fi
  python3 "$WB_DIR/tools/verdict.py" emit --out "$EV/results.jsonl" \
    --stage-task "$task" --source "npc/synth/check-d6.sh" --case "$case_name" \
    --profile "$PROFILE" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "nangate45/icsprout55" --command "check-d6.sh $PROFILE" \
    --expected "$expected" --observed "$observed" --exit-code "$rc" \
    --reason "$observed" --status "$status" --log-path "$log"
}

run_step() {
  local task="$1" name="$2" log="$3"
  shift 3
  set +e
  "$@" > "$log" 2>&1
  local rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    record "$task" "$name" "PASS" "exit 0" "$(tail -n 1 "$log" | cut -c1-120)" 0 "$log"
  else
    record "$task" "$name" "FAIL" "exit 0" "rc=$rc $(tail -n 2 "$log" | tr '\n' ' ' | cut -c1-120)" "$rc" "$log"
  fi
}

echo "=== D6.0 Rebuild RTL for $PROFILE & e5-minirv after exportDbgGpr toggle ==="
rm -rf "$NPC_DIR/build/$PROFILE/rtl/core-nodbg"
make -C "$NPC_DIR" rtl PROFILE="$PROFILE" > "$EV/rtl-$PROFILE.log" 2>&1
make -C "$NPC_DIR" rtl PROFILE=e5-minirv > "$EV/rtl-e5-minirv.log" 2>&1

run_step "D6/T1" "event_queue_and_verilator_cpp" "$EV/t1.log" bash "$NPC_DIR/synth/event_experiments/run-event-experiments.sh" "$EV/t1"
run_step "D6/T2" "synth_boundary_v12_and_3_muts" "$EV/t2.log" bash "$NPC_DIR/synth/check-synth-boundary.sh" "$PROFILE"
run_step "D6/T3" "yosys_6_stages_and_gls_replay" "$EV/t3.log" bash "$NPC_DIR/synth/run-stage-trace-and-gls.sh" "$PROFILE"
run_step "D6/T4" "alu_4_8_16_32_equiv_and_synth" "$EV/t4.log" bash "$NPC_DIR/synth/run-alu-study.sh"
run_step "D6/T5-T6" "npccore_sta_power_sweep" "$EV/t5.log" bash "$NPC_DIR/synth/run-synth.sh" "$PROFILE"
run_step "D6/T7" "pdk_icsprout55_and_nangate45_audit" "$EV/t7.log" python3 "$NPC_DIR/synth/audit-pdk.py"

echo "=== D6 SUMMARY: $PASS PASS, $FAIL FAIL ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV/results.jsonl" --strict
test "$FAIL" -eq 0
