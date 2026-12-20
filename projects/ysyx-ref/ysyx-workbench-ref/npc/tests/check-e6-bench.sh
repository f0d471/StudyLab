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
EV="${EVIDENCE_ROOT:-/workspace/cache/evidence}/e6"
mkdir -p "$EV/bench"
rm -f "$EV/bench-results.jsonl"

PASS=0
FAIL=0
record() {
  local task="$1" case_name="$2" status="$3" expected="$4" observed="$5" rc="$6" log="$7" img="${8:-}"
  if [ "$status" = "PASS" ] || [ "$status" = "EXPECTED_FAIL" ] || [ "$status" = "SKIP" ]; then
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

# Keep test and train independent. The train qsort exceeds 120M minirv cycles.
run_suite() {
  local dataset=$1 mode=$2 hz=$3 names=$4 expected=$5
  local stem="$EV/bench/archbench-$dataset-$mode-$hz"
  local args=()
  if [[ $mode == cycle && $dataset == train ]]; then args+=(--skip-build); fi
  python3 "$NPC_DIR/tools/run-archbench.py" --arch minirv-npc --dataset "$dataset" \
    --clock-mode "$mode" --freq-hz "$hz" --max-cycles 600000000 --timeout 540 \
    --audit-script "$AUDIT" --only "$names" "${args[@]}" --out "$stem.json" > "$stem.log" 2>&1
  python3 - "$stem.json" "$expected" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["count"] == d["passed"] == int(sys.argv[2])
PY
  record "E6/T9-T10" "archbench-$dataset-$mode-$hz" PASS "$expected programs" \
    "$(tail -1 "$stem.log")" 0 "$stem.log" "$stem.json"
}

train=000.hello,102.queen,106.qsort
run_suite test cycle 100000000 000.hello,102.queen,104.malloc,105.bf,106.qsort,202.llama2 6
run_suite train host 100000000 "$train" 3
run_suite train cycle 100000000 "$train" 3
run_suite train cycle 1000000000 "$train" 3
python3 - "$EV/bench" <<'PY'
from pathlib import Path
import sys, json
runs = [json.loads(p.read_text()) for p in Path(sys.argv[1]).glob("archbench-train-*.json")]
assert len(runs) == 3
for cases in zip(*(r["results"] for r in runs)):
    assert len({(x["bench"], x["image_sha256"]) for x in cases}) == 1
PY

# Link the emulator even without a user-supplied cartridge. Rendering is separate.
game_dir=$(mktemp -d "$EV/fceux.XXXXXX")
# Use a disposable source tree. Upstream emu2413 uses precomputed tables;
# its only math calls are comments. Never install a dummy math.h globally.
cp -r "$WB_DIR/fceux-am"/{src,nes,Makefile} "$game_dir/"
sed -i '/^#include <math.h>/d' "$game_dir/src/boards/emu2413.c"
# A diagnostic NROM image with a self-loop, not a commercial ROM.
(cd "$game_dir"
python3 - <<'PY'
from pathlib import Path
# Mapper 0, 16 KiB PRG, 8 KiB CHR, all vectors point to JMP $8000.
prg = bytearray(16384)
prg[:3] = bytes([0x4c,0,0x80])
prg[-6:] = bytes([0,0x80])*3
Path("nes/rom").mkdir(exist_ok=True)
Path("nes/rom/probe.nes").write_bytes(b"NES\x1a\x01\x01"+bytes(10)+prg+bytes(8192))
PY
(cd nes;python3 build-roms.py)

  make -s -j2 ARCH=minirv-npc image) > "$EV/bench/fceux-minirv-build.log" 2>&1
game="$game_dir/build/fceux-minirv-npc.elf"
riscv64-unknown-elf-readelf -h "$game" >> "$EV/bench/fceux-minirv-build.log"
record E6/T9 fceux_link PASS "ELF linked" "readelf OK" 0 "$EV/bench/fceux-minirv-build.log" "$game"

python3 "$WB_DIR/tools/verdict.py" summary "$EV/bench-results.jsonl" --strict
test "$FAIL" -eq 0
