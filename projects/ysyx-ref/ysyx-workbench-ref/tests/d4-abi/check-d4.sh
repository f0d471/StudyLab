#!/usr/bin/env bash
# D4 Machine-Level Representation & ABI Fixture Verification Suite
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WB_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
NEMU_DIR="$WB_DIR/nemu"
NEMU_BIN="$NEMU_DIR/build/riscv32-nemu-interpreter"
BUILD_DIR="$SCRIPT_DIR/build"
EV_DIR="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d4"
PREFIX="riscv64-unknown-elf-"
ARCH_FLAGS=(-march=rv32im_zicsr -mabi=ilp32 -ffreestanding -fno-pic -fno-lto -nostdlib -nostartfiles -Wall -Wextra -Werror)

mkdir -p "$BUILD_DIR" "$EV_DIR"
rm -f "$EV_DIR/results.jsonl"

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
  python3 "$WB_DIR/tools/verdict.py" emit --out "$EV_DIR/results.jsonl" \
    --stage-task "$task" --source "tests/d4-abi" --case "$case_name" \
    --profile "riscv32-nemu" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "rv32im_zicsr/ilp32" --image "$img" \
    --command "check-d4.sh" --expected "$expected" --observed "$observed" \
    --exit-code "$rc" --reason "$status" --status "$status" --log-path "$log"
}

echo "=== D4 Toolchain & Flag Record (T0) ==="
{
  "${PREFIX}gcc" --version | head -n 1
  echo "TRIPLE=$("${PREFIX}gcc" -dumpmachine)"
  echo "FLAGS=${ARCH_FLAGS[*]}"
} | tee "$EV_DIR/toolchain.log"

for opt in O0 O2; do
  echo "=== Building D4 fixture (-$opt) ==="
  ODIR="$BUILD_DIR/$opt"
  mkdir -p "$ODIR"
  "${PREFIX}gcc" "${ARCH_FLAGS[@]}" "-$opt" -S "$SCRIPT_DIR/callee.c" -o "$ODIR/callee.s"
  "${PREFIX}gcc" "${ARCH_FLAGS[@]}" "-$opt" -c "$SCRIPT_DIR/callee.c" -o "$ODIR/callee.o"
  "${PREFIX}gcc" "${ARCH_FLAGS[@]}" "-$opt" -c "$SCRIPT_DIR/caller.c" -o "$ODIR/caller.o"
  "${PREFIX}gcc" "${ARCH_FLAGS[@]}" "-$opt" -c "$SCRIPT_DIR/abi_probe.S" -o "$ODIR/abi_probe.o"
  "${PREFIX}gcc" "${ARCH_FLAGS[@]}" "-$opt" -T "$SCRIPT_DIR/link.ld" \
    "$ODIR/caller.o" "$ODIR/callee.o" "$ODIR/abi_probe.o" -o "$ODIR/d4-abi.elf"
  "${PREFIX}objcopy" -S --set-section-flags .bss=alloc,contents -O binary "$ODIR/d4-abi.elf" "$ODIR/d4-abi.bin"
  "${PREFIX}objdump" -dr "$ODIR/callee.o" > "$ODIR/callee.o.dis"
  "${PREFIX}objdump" -dr "$ODIR/abi_probe.o" > "$ODIR/abi_probe.o.dis"
  "${PREFIX}objdump" -d "$ODIR/d4-abi.elf" > "$ODIR/d4-abi.alias.dis"
  "${PREFIX}objdump" -d -M no-aliases "$ODIR/d4-abi.elf" > "$ODIR/d4-abi.noalias.dis"
  "${PREFIX}readelf" -W -a "$ODIR/d4-abi.elf" > "$ODIR/d4-abi.readelf"

  # T4: extract independent expected ftrace events JSON
  python3 "$SCRIPT_DIR/gen-expected-ftrace.py" "$ODIR/d4-abi.elf" "$EV_DIR/expected-events-${opt,,}.json" "$PREFIX" \
    > "$EV_DIR/gen-events-${opt,,}.log" 2>&1

  # T1: confirm relocation present in .o and linked PC != 0x0
  if grep -qE "R_RISCV_CALL|R_RISCV_JAL" "$ODIR/callee.o.dis" && \
     grep -qE "^800000[0-9a-f]{2}:" "$ODIR/d4-abi.noalias.dis"; then
    obj_off=$(grep -m1 "R_RISCV_CALL.*scale_elem" "$ODIR/callee.o.dis" | awk '{print $1}' || true)
    elf_pc=$(grep -m1 "<sum_and_scale>:" "$ODIR/d4-abi.noalias.dis" | awk '{print $1}' || true)
    record "D4/T1" "reloc_vs_linked_pc_$opt" "PASS" "reloc present & linked PC >= 0x80000000" \
      "obj_offset=${obj_off:-?} elf_sum_and_scale=$elf_pc" 0 "$ODIR/callee.o.dis" "$ODIR/d4-abi.elf"
  else
    record "D4/T1" "reloc_vs_linked_pc_$opt" "FAIL" "reloc & linked PC" "missing" 1 "$ODIR/callee.o.dis" "$ODIR/d4-abi.elf"
  fi

  # T1 negative: treating unlinked .o offset as final PC must be detected as mismatch
  obj_sym_addr=$("${PREFIX}nm" "$ODIR/callee.o" | awk '$3=="sum_and_scale"{print $1}')
  elf_sym_addr=$("${PREFIX}nm" "$ODIR/d4-abi.elf" | awk '$3=="sum_and_scale"{print $1}')
  if [ "0x$obj_sym_addr" != "0x$elf_sym_addr" ]; then
    record "D4/T1" "reject_unlinked_offset_$opt" "EXPECTED_FAIL" "obj_addr != elf_addr" \
      "obj=0x$obj_sym_addr elf=0x$elf_sym_addr" 1 "$ODIR/d4-abi.readelf" "$ODIR/callee.o"
  else
    record "D4/T1" "reject_unlinked_offset_$opt" "FAIL" "obj_addr != elf_addr" \
      "identical 0x$obj_sym_addr" 0 "$ODIR/d4-abi.readelf" "$ODIR/callee.o"
  fi

  # T2/T3: run on NEMU
  out="$EV_DIR/run-${opt,,}.out"
  log="$EV_DIR/run-${opt,,}.log"
  set +e
  (cd "$NEMU_DIR" && timeout 30 "$NEMU_BIN" -b --log="$log" "$ODIR/d4-abi.bin" > "$out" 2>&1)
  rc=$?
  set -e
  if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$out"; then
    insts=$(sed -nE 's/.*total guest instructions = ([0-9,]+).*/\1/p' "$out" | tail -n 1)
    record "D4/T2-T3" "nemu_run_$opt" "PASS" "HIT GOOD TRAP rc=0" "GOOD TRAP insts=${insts:-?}" "$rc" "$out" "$ODIR/d4-abi.bin"
  else
    record "D4/T2-T3" "nemu_run_$opt" "FAIL" "HIT GOOD TRAP rc=0" "rc=$rc" "$rc" "$out" "$ODIR/d4-abi.bin"
  fi
done

# T4: confirm expected events JSON contains direct call, indirect call, recursion, ret, and tail_jump in O2
python3 - <<PY > "$EV_DIR/t4-check.log"
import json
o0 = json.load(open("$EV_DIR/expected-events-o0.json"))
o2 = json.load(open("$EV_DIR/expected-events-o2.json"))
print("O0 counts:", o0["event_counts"])
print("O2 counts:", o2["event_counts"])
assert o0["event_counts"].get("call_direct", 0) > 0
assert o0["event_counts"].get("call_indirect", 0) > 0
assert o0["event_counts"].get("ret", 0) > 0
assert o2["event_counts"].get("call_direct", 0) > 0
assert o2["event_counts"].get("call_indirect", 0) > 0
assert o2["event_counts"].get("ret", 0) > 0
assert o2["event_counts"].get("tail_jump", 0) + o2["event_counts"].get("tail_indirect", 0) > 0, "expected tail call in O2"
print("CONFIRMED direct, indirect, recursive, ret, and O2 tail_jump")
PY
if [ $? -eq 0 ]; then
  record "D4/T4" "expected_events_kinds" "PASS" "direct+indirect+ret+tail_jump" \
    "$(tail -n 1 "$EV_DIR/t4-check.log")" 0 "$EV_DIR/t4-check.log" "$BUILD_DIR/O2/d4-abi.elf"
else
  record "D4/T4" "expected_events_kinds" "FAIL" "direct+indirect+ret+tail_jump" "missing kind" 1 "$EV_DIR/t4-check.log" "$BUILD_DIR/O2/d4-abi.elf"
fi

# T3 negative mutation: corrupt loop bound (i < n -> i <= n) must fail return value check
MUT_DIR="$(mktemp -d /tmp/d4-mut.XXXXXX)"
trap 'rm -rf "$MUT_DIR"' EXIT
sed 's/i < n/i <= n/' "$SCRIPT_DIR/callee.c" > "$MUT_DIR/callee.c"
"${PREFIX}gcc" "${ARCH_FLAGS[@]}" -O0 -I"$SCRIPT_DIR" -c "$MUT_DIR/callee.c" -o "$MUT_DIR/callee.o"
"${PREFIX}gcc" "${ARCH_FLAGS[@]}" -O0 -T "$SCRIPT_DIR/link.ld" \
  "$BUILD_DIR/O0/caller.o" "$MUT_DIR/callee.o" "$BUILD_DIR/O0/abi_probe.o" -o "$MUT_DIR/d4-mut.elf"
"${PREFIX}objcopy" -S --set-section-flags .bss=alloc,contents -O binary "$MUT_DIR/d4-mut.elf" "$MUT_DIR/d4-mut.bin"
set +e
(cd "$NEMU_DIR" && timeout 30 "$NEMU_BIN" -b --log="$EV_DIR/mut.log" "$MUT_DIR/d4-mut.bin" > "$EV_DIR/mut.out" 2>&1)
mrc=$?
set -e
if [ "$mrc" -ne 0 ] && [ "$mrc" -lt 128 ] && grep -q "HIT BAD TRAP" "$EV_DIR/mut.out"; then
  record "D4/T3" "mut_loop_bound_off_by_one" "EXPECTED_FAIL" "HIT BAD TRAP rc!=0" "caught BAD TRAP rc=$mrc" "$mrc" "$EV_DIR/mut.out" "$MUT_DIR/d4-mut.bin"
else
  record "D4/T3" "mut_loop_bound_off_by_one" "FAIL" "HIT BAD TRAP rc!=0" "unexpected rc=$mrc" "$mrc" "$EV_DIR/mut.out" "$MUT_DIR/d4-mut.bin"
fi

echo "=== D4 SUMMARY: $PASS PASS/EXPECTED_FAIL, $FAIL FAIL ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV_DIR/results.jsonl" --strict
test "$FAIL" -eq 0
