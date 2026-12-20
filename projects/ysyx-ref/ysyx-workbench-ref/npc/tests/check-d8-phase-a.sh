#!/usr/bin/env bash
# D8 Phase A (T0-T8): Validate Commit v1 WaveDrom, SDB, Expr/Watchpoints, Trace/V11,
# NEMU .so REF lockstep, dual-REF switch, and ALL 4 mandatory T7 fault injections on minirv-npc.
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi
cd ${YSYX_HOME:?} || exit 2
test "$(pwd -P)" = "${YSYX_HOME:?}" || exit 2

WB_DIR="${YSYX_HOME:?}"
NPC_DIR="$WB_DIR/npc"
SIM="$NPC_DIR/build/minirv-npc/bin/npc-sim"
CAP_SO="$WB_DIR/nemu/tools/capstone/repo/libcapstone.so.5"
NEMU_SO="$WB_DIR/nemu/build-so/riscv32-nemu-interpreter-so"
CPU_TESTS_DIR="$WB_DIR/am-kernels/tests/cpu-tests"
EV="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d8-phase-a"
mkdir -p "$EV"
rm -f "$EV/results.jsonl"

test -x "$SIM" || make -C "$NPC_DIR" npc-build PROFILE=minirv-npc
test -f "$NEMU_SO" || bash "$WB_DIR/nemu/tools/build-nemu-so.sh"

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
  python3 "$WB_DIR/tools/verdict.py" emit --out "$EV/results.jsonl" \
    --stage-task "$task" --source "npc/tests/check-d8-phase-a.sh" --case "$case_name" \
    --profile "minirv-npc" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "minirv-npc/nemu-so-ref" --image "$img" \
    --command "check-d8-phase-a.sh" --expected "$expected" --observed "$observed" \
    --exit-code "$rc" --reason "$observed" --status "$status" --log-path "$log"
}

echo "=== D8.A T0: Commit v1 ALU+Store+ebreak microprogram + FST + WaveDrom ==="
python3 - <<PY
import struct
def enc_i(imm, rs1, f3, rd, op): return ((imm&0xfff)<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op
def enc_s(imm, rs2, rs1, f3, op):
    im = imm&0xfff
    return ((im>>5)<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|((im&0x1f)<<7)|op
def enc_u(imm20, rd, op): return ((imm20&0xfffff)<<12)|(rd<<7)|op
words = [
    enc_u(0x80001, 5, 0x37),    # 0x80000000: lui t0, 0x80001
    enc_i(7, 0, 0, 6, 0x13),    # 0x80000004: addi t1, x0, 7
    enc_i(0, 0, 0, 10, 0x13),   # 0x80000008: addi a0, x0, 0
    enc_s(0, 6, 5, 2, 0x23),    # 0x8000000c: sw t1, 0(t0)
    0x00100073,                 # 0x80000010: ebreak
]
with open("$EV/t0_commit.bin", "wb") as f:
    for w in words: f.write(struct.pack("<I", w))
PY
"$SIM" --profile=minirv-npc --img="$EV/t0_commit.bin" --itrace --mtrace --capstone="$CAP_SO" \
  --fst="$EV/t0_commit.fst" --ref-mode=nemu --ref-so="$NEMU_SO" --check-word=0x80001000:7 \
  --max-cycles=20 > "$EV/t0_commit.log" 2>&1
python3 "$NPC_DIR/tools/gen-commit-wavedrom.py" "$EV/02-commit-v1-timing.json" "$EV/02-commit-v1-timing.svg" "$EV/t0_commit.log" > "$EV/t0_wave.log" 2>&1
if grep -q "HIT GOOD TRAP" "$EV/t0_commit.log" && test -s "$EV/t0_commit.fst" && test -s "$EV/02-commit-v1-timing.svg"; then
  record "D8/T0" "commit_v1_fst_and_wavedrom" "PASS" "GOOD TRAP + FST + WaveDrom" "verified" 0 "$EV/t0_commit.log" "$EV/t0_commit.bin"
else
  record "D8/T0" "commit_v1_fst_and_wavedrom" "FAIL" "GOOD TRAP + FST + WaveDrom" "missing artifact" 1 "$EV/t0_commit.log"
fi

echo "=== D8.A T1-T3: SDB commands, peek isolation, short-circuit expr, watchpoint 0xdeadbeef->0xdeadbe00 & pool ==="
# Microprogram writing 0xdeadbeef to 0x80001000 then sb zero, 0(t0) -> 0xdeadbe00
python3 - <<PY
import struct
def enc_i(imm, rs1, f3, rd, op): return ((imm&0xfff)<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op
def enc_s(imm, rs2, rs1, f3, op):
    im = imm&0xfff
    return ((im>>5)<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|((im&0x1f)<<7)|op
def enc_u(imm20, rd, op): return ((imm20&0xfffff)<<12)|(rd<<7)|op
# 0xdeadbeef = lui(0xdeadc) + addi(-273 = 0xeef)
words = [
    enc_u(0x80001, 5, 0x37),       # t0 = 0x80001000
    enc_u(0xdeadc, 6, 0x37),       # t1 = 0xdeadc000
    enc_i(-273, 6, 0, 6, 0x13),    # t1 = 0xdeadbeef
    enc_s(0, 6, 5, 2, 0x23),       # sw t1, 0(t0) -> 0xdeadbeef
    enc_s(0, 0, 5, 0, 0x23),       # sb zero, 0(t0) -> 0xdeadbe00
    enc_i(0, 0, 0, 10, 0x13),      # a0 = 0
    0x00100073,                    # ebreak
]
with open("$EV/t3_wp.bin", "wb") as f:
    for w in words: f.write(struct.pack("<I", w))
PY

# T1-T2: si bad args, info r, x near OOB & MMIO (zero poll), short-circuit expr, EOF quit
set +e
printf "si 0\nsi -1\nsi abc\ninfo r\nx 2 0x10000004\nx 2 0x87fffffc\np 0 && (1/0)\np 0 && *0x0\np \$pc\nsi 2\np \$t1\n" | \
  "$SIM" --profile=minirv-npc --img="$EV/t3_wp.bin" --sdb --mtrace --max-cycles=20 > "$EV/t1_sdb.log" 2>&1
rc_eof=$?
set -e
if [ "$rc_eof" -eq 10 ] && grep -q "Usage: si" "$EV/t1_sdb.log" && grep -q "out of bounds" "$EV/t1_sdb.log" \
   && grep -q "uart_polls=0" "$EV/t1_sdb.log" && grep -q "0x00000000 (0)" "$EV/t1_sdb.log"; then
  record "D8/T1-T2" "sdb_si_info_peek_expr_eof" "PASS" "rc=10 EOF, bad si rejected, peek zero MMIO poll, short-circuit ok" "verified" "$rc_eof" "$EV/t1_sdb.log"
else
  record "D8/T1-T2" "sdb_si_info_peek_expr_eof" "FAIL" "SDB checks" "rc=$rc_eof" "$rc_eof" "$EV/t1_sdb.log"
fi

# T3: Watchpoint 0xdeadbeef -> 0xdeadbe00 + w $pc across ebreak preserving GOOD TRAP
printf "si 4\nx 1 0x80001000\nw *0x80001000\nc\ninfo w\nd 0\ninfo w\nw \$pc\nc\nc\n" | \
  "$SIM" --profile=minirv-npc --img="$EV/t3_wp.bin" --sdb --max-cycles=30 > "$EV/t3_wp.log" 2>&1
if grep -q "changed 0xdeadbeef -> 0xdeadbe00" "$EV/t3_wp.log" && grep -q "HIT GOOD TRAP" "$EV/t3_wp.log"; then
  record "D8/T3" "sdb_watchpoint_byte_change_and_trap" "PASS" "0xdeadbeef->0xdeadbe00 + GOOD TRAP preserved" "verified" 0 "$EV/t3_wp.log"
else
  record "D8/T3" "sdb_watchpoint_byte_change_and_trap" "FAIL" "0xdeadbeef->0xdeadbe00 + GOOD TRAP" "missing match" 1 "$EV/t3_wp.log"
fi

# T3b: 32-slot watchpoint pool exhaustion & slot recycling
{
  for i in $(seq 0 31); do echo "w 0x80000000 + $i"; done
  echo "w 0x80000040"
  echo "d 5"
  echo "w 0x80000044"
  echo "q"
} | "$SIM" --profile=minirv-npc --img="$EV/t3_wp.bin" --sdb --max-cycles=10 > "$EV/t3_pool.log" 2>&1 || true
if grep -q "Watchpoint pool full" "$EV/t3_pool.log" && grep -q "Deleted watchpoint 5" "$EV/t3_pool.log" && grep -q "Set watchpoint 5:" "$EV/t3_pool.log"; then
  record "D8/T3" "sdb_watchpoint_32_pool_recycle" "PASS" "full at 32, slot 5 recycled" "verified" 0 "$EV/t3_pool.log"
else
  record "D8/T3" "sdb_watchpoint_32_pool_recycle" "FAIL" "full + recycle" "missing marker" 1 "$EV/t3_pool.log"
fi

echo "=== D8.A T4: Trace (itrace/mtrace/ftrace) & V11 5-way commit_digest/uart_hash invariance ==="
HELLO_BIN="$WB_DIR/am-kernels/kernels/hello/build/hello-minirv-npc.bin"
HELLO_ELF="$WB_DIR/am-kernels/kernels/hello/build/hello-minirv-npc.elf"
test -f "$HELLO_BIN" || (cd "$WB_DIR/am-kernels/kernels/hello" && make -s ARCH=minirv-npc image)
BASE_RUN=$("$SIM" --profile=minirv-npc --img="$HELLO_BIN" --uart-seq=0,0,1,0,1 --print-digest --max-cycles=2000000)
echo "$BASE_RUN" > "$EV/v11_base.log"
TRACE_RUN=$("$SIM" --profile=minirv-npc --img="$HELLO_BIN" --elf="$HELLO_ELF" --uart-seq=0,0,1,0,1 --itrace --mtrace=0x80000000,0x80010000 --ftrace --capstone="$CAP_SO" --print-digest --max-cycles=2000000)
echo "$TRACE_RUN" > "$EV/v11_trace.log"
FST_RUN=$("$SIM" --profile=minirv-npc --img="$HELLO_BIN" --uart-seq=0,0,1,0,1 --fst="$EV/v11_hello.fst" --print-digest --max-cycles=2000000)
echo "$FST_RUN" > "$EV/v11_fst.log"
WP_RUN=$("$SIM" --profile=minirv-npc --img="$HELLO_BIN" --uart-seq=0,0,1,0,1 --watchpoint --print-digest --max-cycles=2000000)
echo "$WP_RUN" > "$EV/v11_wp.log"
SDB_RUN=$(printf "si 10\nx 2 0x80000000\nc\n" | "$SIM" --profile=minirv-npc --img="$HELLO_BIN" --uart-seq=0,0,1,0,1 --sdb --print-digest --max-cycles=2000000)
echo "$SDB_RUN" > "$EV/v11_sdb.log"

python3 - "$EV" <<'PY' > "$EV/v11_summary.log"
import re, sys
from pathlib import Path
ev = Path(sys.argv[1])
digests = {}
for tag in ("base", "trace", "fst", "wp", "sdb"):
    t = (ev / f"v11_{tag}.log").read_text()
    md = re.search(r"DIGEST:\s+commit=(0x[0-9a-f]+)", t)
    mu = re.search(r"uart_hash=(0x[0-9a-f]+)", t)
    ram = re.search(r"RAM: hash=(0x[0-9a-f]+)", t)
    assert md and mu and ram, f"missing digest/uart_hash in {tag}"
    digests[tag] = (md.group(1), mu.group(1), ram.group(1))
vals = set(digests.values())
assert len(vals) == 1, f"V11 invariance violated: {digests}"
tr = (ev / "v11_trace.log").read_text()
assert "[itrace]" in tr and "[mtrace]" in tr and "[ftrace]" in tr, "missing trace tags"
print("V11_INVARIANCE_OK", next(iter(vals)))
PY
record "D8/T4" "v11_5way_trace_fst_wp_sdb_invariance" "PASS" "identical digest & uart_hash across 5 modes" "$(cat "$EV/v11_summary.log")" 0 "$EV/v11_summary.log" "$HELLO_BIN"

echo "=== D8.A T5-T6: minirv-npc vs NEMU .so REF + dual-REF minirvEMU switch + negatives ==="
for name in dummy add hello; do
  if [ "$name" = "hello" ]; then
    bin="$HELLO_BIN"
    extra="--uart-seq=0,0,1,0,1"
  else
    bin="$CPU_TESTS_DIR/build/${name}-minirv-npc.bin"
    extra=""
  fi
  "$SIM" --profile=minirv-npc --img="$bin" $extra --ref-mode=nemu --ref-so="$NEMU_SO" --print-digest --max-cycles=2000000 > "$EV/t6_nemu_${name}.log" 2>&1
  "$SIM" --profile=minirv-npc --img="$bin" $extra --ref-mode=minirv --print-digest --max-cycles=2000000 > "$EV/t6_minirv_${name}.log" 2>&1
  d_n=$(grep -oE 'commit=0x[0-9a-f]+' "$EV/t6_nemu_${name}.log")
  d_m=$(grep -oE 'commit=0x[0-9a-f]+' "$EV/t6_minirv_${name}.log")
  if [ "$d_n" = "$d_m" ] && grep -qE "DIFFTEST: mode=nemu compared=[1-9]" "$EV/t6_nemu_${name}.log"; then
    record "D8/T6" "dual_ref_${name}" "PASS" "NEMU .so & minirvEMU identical digest" "$d_n" 0 "$EV/t6_nemu_${name}.log" "$bin"
  else
    record "D8/T6" "dual_ref_${name}" "FAIL" "identical digest" "nemu=$d_n minirv=$d_m" 1 "$EV/t6_nemu_${name}.log"
  fi
done

# Missing REF SO and zero-comparison rejection (V10)
set +e
"$SIM" --profile=minirv-npc --img="$EV/t0_commit.bin" --ref-mode=nemu --ref-so=/tmp/missing-ref.so --max-cycles=10 > "$EV/t5_missing_so.log" 2>&1
rc_ms=$?
"$SIM" --profile=minirv-npc --img="$EV/t0_commit.bin" --ref-mode=nemu --ref-so="$NEMU_SO" --inject-diff-skip --max-cycles=20 > "$EV/t5_zero_cmp.log" 2>&1
rc_zc=$?
set -e
if [ "$rc_ms" -ne 0 ] && [ "$rc_zc" -eq 4 ]; then
  record "D8/T5" "v10_missing_so_and_zero_cmp_rejected" "EXPECTED_FAIL" "missing_so!=0 zero_cmp==4" "ms=$rc_ms zc=$rc_zc" "$rc_zc" "$EV/t5_zero_cmp.log"
else
  record "D8/T5" "v10_missing_so_and_zero_cmp_rejected" "FAIL" "ms!=0 zc=4" "ms=$rc_ms zc=$rc_zc" 1 "$EV/t5_zero_cmp.log"
fi

echo "=== D8.A T7: All 4 mandatory fault injections caught by NEMU .so REF ==="
build_and_run_mut() {
  local label="$1" target_rel="$2" py_patch="$3" img="$4" exp_re="$5"
  local mdir
  mdir="$(mktemp -d /tmp/d8a-mut-XXXXXX)"
  mkdir -p "$mdir/npc"
  ln -s "$WB_DIR/nemu" "$mdir/nemu"
  cp -r "$NPC_DIR/build/minirv-npc/rtl/sim" "$mdir/sim"
  cp -r "$NPC_DIR/csrc" "$mdir/npc/csrc"
  cp -r "$NPC_DIR/emu" "$mdir/npc/emu"
  python3 -c "$py_patch" "$mdir/$target_rel"
  verilator --cc --exe --build -j 2 --trace-fst \
    -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
    --top-module SimTop --Mdir "$mdir/obj_dir" -o "$mdir/npc-sim-mut" \
    -y "$mdir/sim" \
    -CFLAGS "-std=c++17 -O2 -I$mdir/npc/csrc/npc -I$WB_DIR/nemu/tools/capstone/repo/include" \
    -LDFLAGS "$NPC_DIR/build/minirv-npc/obj_c/minirv_emu.o $NPC_DIR/build/minirv-npc/obj_c/elf_sym.o -ldl" \
    "$mdir/sim/SimTop.sv" "$NPC_DIR/vsrc/dpi/SimMemBridge.sv" \
    "$mdir/npc/csrc/npc/sim_main.cpp" "$mdir/npc/csrc/npc/mem_device.cpp" \
    "$mdir/npc/csrc/npc/difftest_host.cpp" "$mdir/npc/csrc/npc/trace_sdb.cpp" "$mdir/npc/csrc/npc/"{options,sdb,expr}.cpp > "$EV/t7_${label}_build.log" 2>&1
  set +e
  "$mdir/npc-sim-mut" --profile=minirv-npc --img="$img" --ref-mode=nemu --ref-so="$NEMU_SO" --max-cycles=10000 > "$EV/t7_${label}_run.log" 2>&1
  local rc=$?
  set -e
  rm -rf "$mdir"
  if [ "$rc" -gt 0 ] && [ "$rc" -lt 124 ] && grep -qE "$exp_re" "$EV/t7_${label}_run.log"; then
    local msg
    msg=$(grep -m1 -E "$exp_re" "$EV/t7_${label}_run.log")
    record "D8/T7" "fault_inj_${label}" "EXPECTED_FAIL" "$exp_re" "$msg" "$rc" "$EV/t7_${label}_run.log" "$img"
  else
    record "D8/T7" "fault_inj_${label}" "FAIL" "$exp_re" "rc=$rc $(tail -n 2 "$EV/t7_${label}_run.log" | tr '\n' ' ')" "$rc" "$EV/t7_${label}_run.log"
  fi
}

# 1. addi + 1
build_and_run_mut "addi_plus1" "sim/NpcAlu.sv" \
  "import sys; p=sys.argv[1]; s=open(p).read(); s2=s.replace('assign y = a + b;', 'assign y = a + b + 32\'h1;', 1); assert s2!=s; open(p,'w').write(s2)" \
  "$CPU_TESTS_DIR/build/add-minirv-npc.bin" "GPR .* mismatch"

# 2. wrong next_pc (pc + 8 instead of pc + 4)
build_and_run_mut "wrong_next_pc" "sim/NpcCore.sv" \
  "import sys,re; p=sys.argv[1]; s=open(p).read(); s2,n=re.subn(r'pc \+ 32\'h4', \"pc + 32'h8\", s, count=1); assert n==1; open(p,'w').write(s2)" \
  "$CPU_TESTS_DIR/build/add-minirv-npc.bin" "PC mismatch|post-edge PC mismatch"

# 3. dropped Store (suppress dmem_write)
build_and_run_mut "dropped_store" "npc/csrc/npc/mem_device.cpp" \
  "import sys; p=sys.argv[1]; s=open(p).read(); old='if ((mask >> lane) & 1u) {'; assert old in s; s=s.replace(old, 'if (0 && ((mask >> lane) & 1u)) {', 1); open(p,'w').write(s)" \
  "$EV/t0_commit.bin" "Store RAM mismatch"

# 4. wrong regcpy direction (swap kDiffToRef -> kDiffToDut in init)
build_and_run_mut "wrong_regcpy_dir" "npc/csrc/npc/difftest_host.cpp" \
  "import sys; p=sys.argv[1]; s=open(p).read(); old='ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToRef);'; assert old in s; s=s.replace(old, 'ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToDut);', 1); open(p,'w').write(s)" \
  "$EV/t0_commit.bin" "round-trip PC mismatch|sentinel|mismatch"

echo "=== D8 PHASE A SUMMARY: $PASS PASS/EXPECTED_FAIL, $FAIL FAIL ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV/results.jsonl" --strict
test "$FAIL" -eq 0
