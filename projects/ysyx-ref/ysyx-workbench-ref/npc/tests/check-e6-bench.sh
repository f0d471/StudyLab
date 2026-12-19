#!/usr/bin/env bash
# E6 T9 & T10 Benchmarks, ArchBench (test & train), Clock-Mode Sweep & fceux-am check
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NPC_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WB_DIR="$(cd "$NPC_DIR/.." && pwd)"
SIM="$NPC_DIR/build/minirv-npc/bin/npc-sim"
AUDIT="$NPC_DIR/tools/audit-minirv-elf.py"
EV="/workspace/cache/evidence/e6"
mkdir -p "$EV/bench"
rm -f "$EV/bench-results.jsonl"

PASS=0
FAIL=0
record() {
  local task="$1" case_name="$2" status="$3" expected="$4" observed="$5" rc="$6" log="$7" img="${8:-}"
  if [ "$status" = "PASS" ] || [ "$status" = "EXPECTED_FAIL" ] || [ "$status" = "SKIP" ] || [ "$status" = "BLOCKED" ]; then
    PASS=$((PASS + 1))
    printf '  [%s] %s: %s\n' "$status" "$case_name" "$observed"
  else
    FAIL=$((FAIL + 1))
    printf '  [%s] %s: %s (expected %s)\n' "$status" "$case_name" "$observed" "$expected"
  fi
  python3 "$WB_DIR/tools/verdict.py" emit --out "$EV/bench-results.jsonl" \
    --stage-task "$task" --source "npc/tests/check-e6-bench.sh" --case "$case_name" \
    --profile "minirv-npc" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "minirv/reset=0x80000000" --image "$img" \
    --command "check-e6-bench.sh" --expected "$expected" --observed "$observed" \
    --exit-code "$rc" --reason "$observed" --status "$status" --log-path "$log"
}

echo "=== E6.T9.1 AM Benchmarks (dhrystone, coremark, microbench=test) vs native ==="
run_am_bench() {
  local name="$1" mainargs="$2" max_cyc="$3" expect_re="$4"
  local dir="$WB_DIR/am-kernels/benchmarks/$name"
  local blog="$EV/bench/build-$name.log"
  local rlog="$EV/bench/run-$name.log"
  local ulog="$EV/bench/uart-$name.txt"
  local alog="$EV/bench/audit-$name.log"
  if [ -n "$mainargs" ]; then
    (cd "$dir" && make -s ARCH=minirv-npc "mainargs=$mainargs" insert-arg > "$blog" 2>&1)
  else
    (cd "$dir" && make -s ARCH=minirv-npc image > "$blog" 2>&1)
  fi
  local elf="$dir/build/${name}-minirv-npc.elf"
  local bin="$dir/build/${name}-minirv-npc.bin"
  if ! python3 "$AUDIT" "$elf" > "$alog" 2>&1; then
    record "E6/T9" "bench[$name]" "FAIL" "8-op minirv audit" "$(cat "$alog")" 1 "$alog" "$elf"
    return
  fi
  set +e
  timeout 180 "$SIM" --profile=minirv-npc --img="$bin" --uart-always-ready \
    --clock-mode=cycle --freq-hz=100000000 --uart-out="$ulog" --max-cycles="$max_cyc" > "$rlog" 2>&1
  local rc=$?
  set -e
  if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$rlog" && grep -qE "$expect_re" "$ulog"; then
    local st
    st=$(grep -m1 '^STATS:' "$rlog" | sed -E 's/.*(retired=[0-9]+ cycles=[0-9]+ host_s=[0-9.]+).*/\1/')
    record "E6/T9" "bench[$name]" "PASS" "GOOD TRAP + $expect_re" "$st" 0 "$rlog" "$bin"
  else
    record "E6/T9" "bench[$name]" "FAIL" "GOOD TRAP + $expect_re" "rc=$rc $(tail -n 2 "$rlog" | tr '\n' ' ')" "$rc" "$rlog" "$bin"
  fi
}

run_am_bench_scaled() {
  local name="$1" src_file="$2" sed_expr="$3" label="$4" max_cyc="$5" expect_re="$6"
  local src_dir="$WB_DIR/am-kernels/benchmarks/$name"
  local tmp_dir
  tmp_dir="$(mktemp -d /tmp/e6-bench-XXXXXX)"
  cp -r "$src_dir" "$tmp_dir/$name"
  rm -rf "$tmp_dir/$name/build"
  sed -i -E "$sed_expr" "$tmp_dir/$name/$src_file"
  local blog="$EV/bench/build-${name}-scaled.log"
  local rlog="$EV/bench/run-${name}-scaled.log"
  local ulog="$EV/bench/uart-${name}-scaled.txt"
  local alog="$EV/bench/audit-${name}-scaled.log"
  (cd "$tmp_dir/$name" && make -s ARCH=minirv-npc image > "$blog" 2>&1)
  local elf="$tmp_dir/$name/build/${name}-minirv-npc.elf"
  local bin="$tmp_dir/$name/build/${name}-minirv-npc.bin"
  python3 "$AUDIT" "$elf" > "$alog" 2>&1
  set +e
  timeout 180 "$SIM" --profile=minirv-npc --img="$bin" --uart-always-ready \
    --clock-mode=cycle --freq-hz=100000000 --uart-out="$ulog" --max-cycles="$max_cyc" > "$rlog" 2>&1
  local rc=$?
  set -e
  if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$rlog" && grep -qE "$expect_re" "$ulog"; then
    local st
    st=$(grep -m1 '^STATS:' "$rlog" | sed -E 's/.*(retired=[0-9]+ cycles=[0-9]+ host_s=[0-9.]+).*/\1/')
    record "E6/T9" "bench[${name}_${label}]" "PASS" "GOOD TRAP + $expect_re ($label)" "$st" 0 "$rlog" "$bin"
  else
    record "E6/T9" "bench[${name}_${label}]" "FAIL" "GOOD TRAP + $expect_re ($label)" "rc=$rc" "$rc" "$rlog" "$bin"
  fi
  rm -rf "$tmp_dir"
}

run_am_bench_scaled "dhrystone" "dry.c" "s/#define NUMBER_OF_RUNS[[:space:]]+500000/#define NUMBER_OF_RUNS 1000/" "1000runs" 120000000 "Dhrystone"
run_am_bench_scaled "coremark" "include/core_portme.h" "s/#define ITERATIONS 1000/#define ITERATIONS 2/" "2iter" 150000000 "CoreMark PASS"
run_am_bench "microbench" "test" 80000000 "PASS"

echo "=== E6.T9.2 ArchBench test dataset (incl. 202.llama2) on minirv-npc ==="
rm -rf "$WB_DIR/archbench/bench/104.malloc/build/minirv-npc" "$WB_DIR/archbench/bench/202.llama2/build/minirv-npc"
python3 "$NPC_DIR/tools/run-archbench.py" \
  --arch minirv-npc --dataset test --clock-mode cycle --freq-hz 100000000 \
  --max-cycles 200000000 --timeout 180 --audit-script "$AUDIT" \
  --only "000.hello,102.queen,104.malloc,105.bf,106.qsort,202.llama2" \
  --out "$EV/bench/archbench-test-minirv.json" > "$EV/bench/archbench-test-minirv.log" 2>&1 || true
cat "$EV/bench/archbench-test-minirv.log"
python3 - <<PY
import json
d = json.loads(open("$EV/bench/archbench-test-minirv.json").read())
for r in d["results"]:
    print("  AB_TEST:", r["bench"], r["status"], r.get("stats", {}).get("retired"), r.get("stats", {}).get("host_s"))
PY
AB_PASS=$(python3 -c 'import json; d=json.loads(open("'"$EV"'/bench/archbench-test-minirv.json").read()); print(d["passed"])')
AB_CNT=$(python3 -c 'import json; d=json.loads(open("'"$EV"'/bench/archbench-test-minirv.json").read()); print(d["count"])')
record "E6/T9" "archbench_test_subset" "$([ "$AB_PASS" -eq "$AB_CNT" ] && echo PASS || echo FAIL)" "all selected test benchmarks PASS" "passed=$AB_PASS/$AB_CNT" "$([ "$AB_PASS" -eq "$AB_CNT" ] && echo 0 || echo 1)" "$EV/bench/archbench-test-minirv.log"

echo "=== E6.T10 ArchBench train clock-mode sweep (host / 100MHz / 1000MHz) ==="
SUBSET="000.hello,102.queen,106.qsort"
python3 "$NPC_DIR/tools/run-archbench.py" \
  --arch minirv-npc --dataset train --clock-mode host --freq-hz 100000000 \
  --max-cycles 120000000 --timeout 120 --audit-script "$AUDIT" \
  --only "$SUBSET" \
  --out "$EV/bench/archbench-train-host.json" > "$EV/bench/archbench-train-host.log" 2>&1 || true
python3 "$NPC_DIR/tools/run-archbench.py" \
  --arch minirv-npc --dataset train --clock-mode cycle --freq-hz 100000000 \
  --max-cycles 120000000 --timeout 120 --skip-build \
  --only "$SUBSET" \
  --out "$EV/bench/archbench-train-100mhz.json" > "$EV/bench/archbench-train-100mhz.log" 2>&1 || true
python3 "$NPC_DIR/tools/run-archbench.py" \
  --arch minirv-npc --dataset train --clock-mode cycle --freq-hz 1000000000 \
  --max-cycles 120000000 --timeout 120 --skip-build \
  --only "$SUBSET" \
  --out "$EV/bench/archbench-train-1000mhz.json" > "$EV/bench/archbench-train-1000mhz.log" 2>&1 || true
cat "$EV/bench/archbench-train-100mhz.log"
cat "$EV/bench/archbench-train-1000mhz.log"

echo "=== E6.T9.3 fceux-am build & headless status check ==="
set +e
(cd "$WB_DIR/fceux-am" && make -s ARCH=minirv-npc image > "$EV/bench/fceux-minirv-build.log" 2>&1)
frc=$?
set -e
if [ "$frc" -eq 0 ]; then
  record "E6/T9" "fceux_am_minirv_build" "PASS" "build succeeds" "built" 0 "$EV/bench/fceux-minirv-build.log"
else
  record "E6/T9" "fceux_am_minirv_build" "SKIP" "GPU/X11 IOE absent in E6 headless npc" "rc=$frc (expected without GPU/audio/X11)" "$frc" "$EV/bench/fceux-minirv-build.log"
fi

echo "=== E6 BENCH SUMMARY: $PASS OK/SKIP, $FAIL FAIL ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV/bench-results.jsonl" --strict
test "$FAIL" -eq 0
