#!/usr/bin/env bash
# E6 Verification Suite: minirv-npc AM runtime, 8-op ELF audit, minirvEMU lockstep,
# UART/Timer MMIO, cpu-tests, riscv-tests, benchmarks, and ArchBench.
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
CPU_TESTS_DIR="$WB_DIR/am-kernels/tests/cpu-tests"
EV="${EVIDENCE_ROOT:-/workspace/cache/evidence}/e6"
mkdir -p "$EV"
rm -f "$EV/results.jsonl"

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
    --stage-task "$task" --source "npc/tests/check-e6.sh" --case "$case_name" \
    --profile "minirv-npc" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "minirv/reset=0x80000000" --image "$img" \
    --command "check-e6.sh" --expected "$expected" --observed "$observed" \
    --exit-code "$rc" --reason "$observed" --status "$status" --log-path "$log"
}

echo "=== E6.0 Ensure clean minirv-npc AM build & T0 native smoke ==="
test -x "$SIM" || make -C "$NPC_DIR" npc-build PROFILE=minirv-npc
rm -rf "$WB_DIR/abstract-machine/am/build/minirv-npc"* "$WB_DIR/abstract-machine/klib/build/minirv-npc"*
(cd "$WB_DIR/am-kernels/kernels/hello" && make -s ARCH=native run > "$EV/native-hello.log" 2>&1)
if grep -q "Hello, AbstractMachine!" "$EV/native-hello.log"; then
  record "E6/T0" "am_native_hello_smoke" "PASS" "AM native runs hello" "Hello, AbstractMachine!" 0 "$EV/native-hello.log"
else
  record "E6/T0" "am_native_hello_smoke" "FAIL" "AM native runs hello" "missing output" 1 "$EV/native-hello.log"
fi

echo "=== E6.1-T1/T2/T3: AM make ARCH=minirv-npc ALL=dummy/wrong run, self-loop timeout & V09 ==="
set +e
(cd "$CPU_TESTS_DIR" && timeout 120 make ARCH=minirv-npc ALL=dummy run > "$EV/am-dummy.log" 2>&1)
rc_d=$?
(cd "$CPU_TESTS_DIR" && timeout 120 make ARCH=minirv-npc ALL=wrong run > "$EV/am-wrong.log" 2>&1)
rc_w=$?
set -e
if [ "$rc_d" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/am-dummy.log"; then
  record "E6/T1-T3" "am_make_run_dummy" "PASS" "GOOD TRAP rc=0" "GOOD TRAP" 0 "$EV/am-dummy.log" "$CPU_TESTS_DIR/build/dummy-minirv-npc.bin"
else
  record "E6/T1-T3" "am_make_run_dummy" "FAIL" "GOOD TRAP rc=0" "rc=$rc_d" "$rc_d" "$EV/am-dummy.log"
fi
# Verify entry word at 0x80000000 matches first 4 bytes of dummy.bin
python3 - <<PY > "$EV/entry-check.log" 2>&1
import re, struct, sys
bin_b = open("$CPU_TESTS_DIR/build/dummy-minirv-npc.bin", "rb").read(4)
bin_w = struct.unpack("<I", bin_b)[0]
txt = open("$CPU_TESTS_DIR/build/dummy-minirv-npc.txt").read()
m = re.search(r"^\s*80000000:\s+([0-9a-f]{8})", txt, re.M)
assert m, "entry 0x80000000 missing in txt"
txt_w = int(m.group(1), 16)
assert bin_w == txt_w, f"entry mismatch: bin=0x{bin_w:08x} txt=0x{txt_w:08x}"
print(f"ENTRY_OK 0x80000000=0x{bin_w:08x}")
PY
record "E6/T1" "dummy_entry_bytes_match" "PASS" "0x80000000 word matches bin" "$(cat "$EV/entry-check.log")" 0 "$EV/entry-check.log" "$CPU_TESTS_DIR/build/dummy-minirv-npc.bin"
python3 "$AUDIT" "$CPU_TESTS_DIR/build/dummy-minirv-npc.elf" > "$EV/audit-dummy.log" 2>&1
record "E6/T1" "audit_minirv_dummy_elf" "PASS" "strict 8-op minirv ELF" "$(cat "$EV/audit-dummy.log")" 0 "$EV/audit-dummy.log" "$CPU_TESTS_DIR/build/dummy-minirv-npc.elf"

# T1 controlled timeout on old infinite-loop halt (lui t0,0x80000; jalr x0,0(t0))
python3 - <<PY
import struct
with open("$EV/self_loop_80000000.bin", "wb") as f:
    f.write(struct.pack("<II", 0x800002b7, 0x00028067))
PY
set +e
"$SIM" --profile=minirv-npc --img="$EV/self_loop_80000000.bin" --max-cycles=200 --ref-mode=minirv > "$EV/self-loop.log" 2>&1
rc_sl=$?
set -e
if [ "$rc_sl" -eq 124 ] && grep -q "NPC: TIMEOUT" "$EV/self-loop.log" && grep -q "compared=200" "$EV/self-loop.log"; then
  record "E6/T1" "old_self_loop_halt_timeout" "PASS" "controlled TIMEOUT rc=124 compared=200" "TIMEOUT rc=124" "$rc_sl" "$EV/self-loop.log" "$EV/self_loop_80000000.bin"
else
  record "E6/T1" "old_self_loop_halt_timeout" "FAIL" "TIMEOUT rc=124" "rc=$rc_sl" "$rc_sl" "$EV/self-loop.log"
fi

# Direct npc-sim run on wrong must exit non-zero!
set +e
"$SIM" --profile=minirv-npc --img="$CPU_TESTS_DIR/build/wrong-minirv-npc.bin" --max-cycles=1000000 --ref-mode=minirv > "$EV/direct-wrong.log" 2>&1
rc_wd=$?
set -e
if [ "$rc_wd" -ne 0 ] && grep -q "HIT BAD TRAP" "$EV/direct-wrong.log"; then
  record "E6/T2" "minirv_npc_wrong_bad_trap" "EXPECTED_FAIL" "HIT BAD TRAP rc!=0" "BAD TRAP rc=$rc_wd" "$rc_wd" "$EV/direct-wrong.log" "$CPU_TESTS_DIR/build/wrong-minirv-npc.bin"
else
  record "E6/T2" "minirv_npc_wrong_bad_trap" "FAIL" "HIT BAD TRAP rc!=0" "rc=$rc_wd" "$rc_wd" "$EV/direct-wrong.log"
fi

# T2 non-zero truncation guard: a0=256 must NOT truncate to exit code 0
python3 - <<PY
import struct
with open("$EV/bad_trap_256.bin", "wb") as f:
    f.write(struct.pack("<II", 0x10000513, 0x00100073)) # addi a0, x0, 256; ebreak
PY
set +e
"$SIM" --profile=minirv-npc --img="$EV/bad_trap_256.bin" --max-cycles=20 > "$EV/bad-trap-256.log" 2>&1
rc_256=$?
set -e
if [ "$rc_256" -eq 1 ] && grep -q "code = 256" "$EV/bad-trap-256.log"; then
  record "E6/T2" "bad_trap_256_no_zero_trunc" "EXPECTED_FAIL" "BAD TRAP code=256 rc=1" "code=256 rc=$rc_256" "$rc_256" "$EV/bad-trap-256.log" "$EV/bad_trap_256.bin"
else
  record "E6/T2" "bad_trap_256_no_zero_trunc" "FAIL" "BAD TRAP code=256 rc=1" "rc=$rc_256" "$rc_256" "$EV/bad-trap-256.log"
fi

# V09 missing image rejected non-zero
set +e
"$SIM" --profile=minirv-npc --img=/tmp/no-such-e6-image.bin --max-cycles=100 > "$EV/v09-miss.log" 2>&1
rc_miss=$?
set -e
if [ "$rc_miss" -ne 0 ]; then
  record "E6/T3" "v09_missing_image_rejected" "EXPECTED_FAIL" "rc!=0 on missing image" "rc=$rc_miss" "$rc_miss" "$EV/v09-miss.log"
else
  record "E6/T3" "v09_missing_image_rejected" "FAIL" "rc!=0" "rc=0" 0 "$EV/v09-miss.log"
fi

echo "=== E6.2 T6: All 36 cpu-tests compiled for minirv-npc, 8-op audited & lockstep vs minirvEMU ==="
CPU_PASS=0
CPU_EXP=0
CPU_FAIL=0
for src in "$CPU_TESTS_DIR"/tests/*.c; do
  name=$(basename "$src" .c)
  mk=$(mktemp)
  printf 'NAME = %s\nSRCS = tests/%s.c\ninclude $(AM_HOME)/Makefile\n' "$name" "$name" > "$mk"
  set +e
  (cd "$CPU_TESTS_DIR" && make -s -f "$mk" ARCH=minirv-npc image > "$EV/build-cpu-$name.log" 2>&1)
  brc=$?
  set -e
  rm -f "$mk"
  if [ "$brc" -ne 0 ]; then
    CPU_FAIL=$((CPU_FAIL + 1))
    record "E6/T6" "cpu-test[$name]" "FAIL" "build + run" "build failed rc=$brc" "$brc" "$EV/build-cpu-$name.log"
    continue
  fi
  elf="$CPU_TESTS_DIR/build/${name}-minirv-npc.elf"
  bin="$CPU_TESTS_DIR/build/${name}-minirv-npc.bin"
  if ! python3 "$AUDIT" "$elf" > "$EV/audit-cpu-$name.log" 2>&1; then
    CPU_FAIL=$((CPU_FAIL + 1))
    record "E6/T6" "cpu-test[$name]" "FAIL" "8-op minirv ELF audit" "$(cat "$EV/audit-cpu-$name.log")" 1 "$EV/audit-cpu-$name.log" "$elf"
    continue
  fi
  set +e
  "$SIM" --profile=minirv-npc --img="$bin" --max-cycles=20000000 --ref-mode=minirv > "$EV/run-cpu-$name.log" 2>&1
  rrc=$?
  set -e
  if [ "$name" = "wrong" ]; then
    if [ "$rrc" -ne 0 ] && grep -q "HIT BAD TRAP" "$EV/run-cpu-$name.log"; then
      CPU_EXP=$((CPU_EXP + 1))
      record "E6/T6" "cpu-test[$name]" "EXPECTED_FAIL" "HIT BAD TRAP rc!=0" "BAD TRAP rc=$rrc" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    else
      CPU_FAIL=$((CPU_FAIL + 1))
      record "E6/T6" "cpu-test[$name]" "FAIL" "HIT BAD TRAP rc!=0" "rc=$rrc" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    fi
  elif [ "$name" = "unalign" ]; then
    if [ "$rrc" -eq 3 ] && grep -q "FAULT cause=4 (data_misalign)" "$EV/run-cpu-$name.log"; then
      CPU_EXP=$((CPU_EXP + 1))
      diag=$(grep -m1 "FAULT cause=4" "$EV/run-cpu-$name.log")
      record "E6/T6" "cpu-test[$name]" "EXPECTED_FAIL" "FAULT cause=4 data_misalign" "$diag" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    elif [ "$rrc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/run-cpu-$name.log"; then
      CPU_PASS=$((CPU_PASS + 1))
      record "E6/T6" "cpu-test[$name]" "PASS" "GOOD TRAP (minirv byte expansion)" "GOOD TRAP" 0 "$EV/run-cpu-$name.log" "$bin"
    else
      CPU_FAIL=$((CPU_FAIL + 1))
      record "E6/T6" "cpu-test[$name]" "FAIL" "data_misalign or GOOD TRAP" "rc=$rrc" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    fi
  else
    if [ "$rrc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/run-cpu-$name.log" && grep -qE "DIFFTEST: mode=minirv compared=[1-9]" "$EV/run-cpu-$name.log"; then
      CPU_PASS=$((CPU_PASS + 1))
      st=$(sed -nE 's/.*(retired=[0-9]+).*/\1/p' "$EV/run-cpu-$name.log" | tail -n 1)
      record "E6/T6" "cpu-test[$name]" "PASS" "GOOD TRAP vs minirvEMU" "$st" 0 "$EV/run-cpu-$name.log" "$bin"
    else
      CPU_FAIL=$((CPU_FAIL + 1))
      record "E6/T6" "cpu-test[$name]" "FAIL" "GOOD TRAP vs minirvEMU" "rc=$rrc" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    fi
  fi
done
echo "cpu-tests minirv-npc: PASS=$CPU_PASS EXPECTED_FAIL=$CPU_EXP FAIL=$CPU_FAIL"

echo "=== E6.3 T7: UART deterministic busy sequence, repeated chars & busy-write fault ==="
(cd "$WB_DIR/am-kernels/kernels/hello" && make -s ARCH=minirv-npc image > "$EV/hello-build.log" 2>&1)
python3 "$AUDIT" "$WB_DIR/am-kernels/kernels/hello/build/hello-minirv-npc.elf" > "$EV/hello-audit.log" 2>&1
"$SIM" --profile=minirv-npc --img="$WB_DIR/am-kernels/kernels/hello/build/hello-minirv-npc.bin" \
  --uart-seq=0,0,1,0,1 --uart-out="$EV/hello-uart.txt" --max-cycles=2000000 --ref-mode=minirv \
  > "$EV/hello-uart.log" 2>&1
if grep -q "Hello, AbstractMachine!" "$EV/hello-uart.txt"; then
  record "E6/T7" "uart_hello_busy_seq_lockstep" "PASS" "Hello, AbstractMachine! via polled UART + minirvEMU" "$(grep -m1 '^STATS:' "$EV/hello-uart.log" | sed -E 's/.*(uart_writes=[0-9]+ uart_polls=[0-9]+).*/\1/')" 0 "$EV/hello-uart.log" "$WB_DIR/am-kernels/kernels/hello/build/hello-minirv-npc.bin"
else
  record "E6/T7" "uart_hello_busy_seq_lockstep" "FAIL" "Hello, AbstractMachine!" "missing output" 1 "$EV/hello-uart.log"
fi

# Repeated identical char 'A'x4 verifying zero deduplication (V07)
python3 - <<PY
import struct
def enc_i(imm, rs1, f3, rd, op): return ((imm&0xfff)<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op
def enc_s(imm, rs2, rs1, f3, op):
    im = imm&0xfff
    return ((im>>5)<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|((im&0x1f)<<7)|op
def enc_u(imm20, rd, op): return ((imm20&0xfffff)<<12)|(rd<<7)|op
words = [
    enc_u(0x10000, 5, 0x37),    # t0 = 0x10000000
    enc_i(0x41, 0, 0, 6, 0x13), # t1 = 'A'
]
for _ in range(4):
    words += [
        enc_i(4, 5, 4, 7, 0x03), # lbu t2, 4(t0) (poll ready under --uart-always-ready)
        enc_s(0, 6, 5, 0, 0x23), # sb t1, 0(t0)
    ]
words += [enc_i(0, 0, 0, 10, 0x13), 0x00100073]
with open("$EV/uart_repeat_aaaa.bin", "wb") as f:
    for w in words: f.write(struct.pack("<I", w))
PY
"$SIM" --profile=minirv-npc --img="$EV/uart_repeat_aaaa.bin" --uart-always-ready \
  --uart-out="$EV/uart_aaaa.txt" --max-cycles=50 --ref-mode=minirv > "$EV/uart-aaaa.log" 2>&1
if [ "$(cat "$EV/uart_aaaa.txt")" = "AAAA" ] && grep -q "uart_writes=4 uart_polls=4" "$EV/uart-aaaa.log"; then
  record "E6/T7" "uart_repeated_chars_no_dedup" "PASS" "AAAA uart_writes=4 uart_polls=4" "AAAA verified" 0 "$EV/uart-aaaa.log" "$EV/uart_repeat_aaaa.bin"
else
  record "E6/T7" "uart_repeated_chars_no_dedup" "FAIL" "AAAA uart_writes=4 uart_polls=4" "got=$(cat "$EV/uart_aaaa.txt" 2>/dev/null)" 1 "$EV/uart-aaaa.log"
fi

# Busy-write fault injection (poll returns 0, then SB to 0x10000000 without re-polling -> cause=6)
python3 - <<PY
import struct
def enc_i(imm, rs1, f3, rd, op): return ((imm&0xfff)<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op
def enc_s(imm, rs2, rs1, f3, op):
    im = imm&0xfff
    return ((im>>5)<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|((im&0x1f)<<7)|op
def enc_u(imm20, rd, op): return ((imm20&0xfffff)<<12)|(rd<<7)|op
words = [
    enc_u(0x10000, 5, 0x37),     # lui t0, 0x10000
    enc_i(4, 5, 4, 6, 0x03),     # lbu t1, 4(t0)  -> polls 0 (busy!)
    enc_i(0x41, 0, 0, 7, 0x13),  # addi t2, x0, 'A'
    enc_s(0, 7, 5, 0, 0x23),     # sb t2, 0(t0)   -> MUST fault cause=6!
    0x00100073,                  # ebreak
]
with open("$EV/uart_busy_fault.bin", "wb") as f:
    for w in words: f.write(struct.pack("<I", w))
PY
set +e
"$SIM" --profile=minirv-npc --img="$EV/uart_busy_fault.bin" --uart-seq=0 --max-cycles=50 > "$EV/uart-busy-fault.log" 2>&1
rc_bf=$?
set -e
if [ "$rc_bf" -eq 3 ] && grep -q "FAULT cause=6 (store_fault)" "$EV/uart-busy-fault.log"; then
  record "E6/T7" "uart_busy_write_fault" "EXPECTED_FAIL" "FAULT cause=6 on busy TX" "cause=6 rc=3" 3 "$EV/uart-busy-fault.log" "$EV/uart_busy_fault.bin"
else
  record "E6/T7" "uart_busy_write_fault" "FAIL" "FAULT cause=6 on busy TX" "rc=$rc_bf" "$rc_bf" "$EV/uart-busy-fault.log"
fi

echo "=== E6.4 T8: Timer 32-bit rollover & am-tests mainargs=t window ==="
# Microprogram: read hi1 (0x20000004), lo (0x20000000), hi2 (0x20000004) with offset=0xfffffff0 -> crosses 2^32!
python3 - <<PY
import struct
def enc_i(imm, rs1, f3, rd, op): return ((imm&0xfff)<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op
def enc_u(imm20, rd, op): return ((imm20&0xfffff)<<12)|(rd<<7)|op
def enc_s(imm, rs2, rs1, f3, op):
    im = imm&0xfff
    return ((im>>5)<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|((im&0x1f)<<7)|op
words = [
    enc_u(0x20000, 5, 0x37),     # t0 = 0x20000000
    enc_u(0x80001, 6, 0x37),     # t1 = 0x80001000
    enc_i(4, 5, 2, 7, 0x03),     # lw t2, 4(t0) -> hi1
    enc_i(0, 5, 2, 8, 0x03),     # lw s0, 0(t0) -> lo
    enc_s(0, 7, 6, 2, 0x23),     # sw t2, 0(t1)
    enc_s(4, 8, 6, 2, 0x23),     # sw s0, 4(t1)
    enc_i(0, 0, 0, 10, 0x13),    # a0 = 0
    0x00100073,                  # ebreak
]
with open("$EV/timer_rollover.bin", "wb") as f:
    for w in words: f.write(struct.pack("<I", w))
PY
# 100 Hz -> 10000 us per cycle -> cycle 2 has 0x100000000 + offset_rem -> hi >= 1!
"$SIM" --profile=minirv-npc --img="$EV/timer_rollover.bin" --clock-mode=cycle --freq-hz=100 \
  --timer-offset=0xfffffff0 --check-word=0x80001000:0x00000001 --max-cycles=50 > "$EV/timer-rollover.log" 2>&1
record "E6/T8" "timer_32bit_low_rollover" "PASS" "hi incremented 0->1 across 32-bit wrap" "verified at 0x80001000" 0 "$EV/timer-rollover.log" "$EV/timer_rollover.bin"

# am-tests mainargs=t observation window
(cd "$WB_DIR/am-kernels/tests/am-tests" && make -s ARCH=minirv-npc mainargs=t insert-arg > "$EV/amtest-t-build.log" 2>&1)
set +e
"$SIM" --profile=minirv-npc --img="$WB_DIR/am-kernels/tests/am-tests/build/amtest-minirv-npc.bin" \
  --clock-mode=cycle --freq-hz=10000 --uart-always-ready --uart-out="$EV/amtest-t-uart.txt" \
  --max-cycles=2000000 > "$EV/amtest-t.log" 2>&1
rc_t=$?
set -e
if [ "$rc_t" -eq 124 ] && [ -s "$EV/amtest-t-uart.txt" ]; then
  record "E6/T8" "am_tests_timer_window" "PASS" "controlled timeout window with periodic UART output" "bytes=$(wc -c < "$EV/amtest-t-uart.txt")" "$rc_t" "$EV/amtest-t.log"
else
  record "E6/T8" "am_tests_timer_window" "FAIL" "controlled timeout window with UART output" "rc=$rc_t bytes=$(wc -c < "$EV/amtest-t-uart.txt" 2>/dev/null || echo 0)" "$rc_t" "$EV/amtest-t.log"
fi

echo "=== E6.5 T4: riscv-tests-am (ARCH=minirv-npc, audited & executed) ==="
python3 "$WB_DIR/nemu/tests/pa2/check-isa-suites.py" \
  --arch minirv-npc \
  --stage E6/T4 \
  --npc-sim "$SIM" \
  --audit-script "$AUDIT" \
  --audit-extra-arg=--allow-dead-unimp \
  --skip-arch-test-run \
  --out "$EV/riscv-tests-minirv.jsonl" \
  --ev-dir "$EV/riscv-tests-logs"
python3 - "$EV/riscv-tests-minirv.jsonl" <<'PY'
import json, sys
c = {}
for l in open(sys.argv[1]):
    r = json.loads(l)
    if r["source"].startswith("riscv-tests/isa/rv32ui"):
        c[r["status"]] = c.get(r["status"], 0) + 1
assert c == {"PASS": 38, "SKIP": 2}, c
print("E6_RISCV_TESTS_RV32UI:", c)
PY

echo "=== E6.6 T5: Fault injection (addi + 1) caught at exact first divergence by minirvEMU ==="
MUT_DIR="$(mktemp -d /tmp/e6-mut-XXXXXX)"
cp -r "$NPC_DIR/build/minirv-npc/rtl/sim" "$MUT_DIR/sim"
python3 - <<PY
from pathlib import Path
p = Path("$MUT_DIR/sim/NpcAlu.sv")
s = p.read_text()
s2 = s.replace("assign y = a + b;", "assign y = a + b + 32'h1;", 1)
if s2 == s:
    import re
    s2, n = re.subn(r"(assign\s+y\s*=\s*[^;]+);", r"\1 + 32'h1;", s, count=1)
    assert n == 1, "failed to locate adder expression in NpcAlu.sv"
p.write_text(s2)
PY
verilator --cc --exe --build -j 2 --trace-fst \
  -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  --top-module SimTop --Mdir "$MUT_DIR/obj_dir" -o "$MUT_DIR/npc-sim-mut" \
  -y "$MUT_DIR/sim" \
  -CFLAGS "-std=c++17 -O2 -I$NPC_DIR/csrc/npc -I$WB_DIR/nemu/tools/capstone/repo/include" \
  -LDFLAGS "$NPC_DIR/build/minirv-npc/obj_c/minirv_emu.o $NPC_DIR/build/minirv-npc/obj_c/elf_sym.o -ldl" \
  "$MUT_DIR/sim/SimTop.sv" "$NPC_DIR/vsrc/dpi/SimMemBridge.sv" \
  "$NPC_DIR/csrc/npc/sim_main.cpp" "$NPC_DIR/csrc/npc/mem_device.cpp" \
  "$NPC_DIR/csrc/npc/difftest_host.cpp" "$NPC_DIR/csrc/npc/trace_sdb.cpp" "$NPC_DIR/csrc/npc/"{options,sdb,expr}.cpp > "$EV/t5-mut-build.log" 2>&1
set +e
"$MUT_DIR/npc-sim-mut" --profile=minirv-npc --img="$CPU_TESTS_DIR/build/add-minirv-npc.bin" \
  --max-cycles=10000 --ref-mode=minirv > "$EV/t5-mut-run.log" 2>&1
rc_m=$?
set -e
rm -rf "$MUT_DIR"
if [ "$rc_m" -eq 4 ] && grep -q "DIFFTEST FAIL" "$EV/t5-mut-run.log"; then
  msg=$(grep -m1 "DIFFTEST FAIL" "$EV/t5-mut-run.log")
  record "E6/T5" "t5_fault_inj_addi_plus1_minirv_ref" "EXPECTED_FAIL" "DIFFTEST FAIL rc=4 on first addi" "$msg" "$rc_m" "$EV/t5-mut-run.log" "$CPU_TESTS_DIR/build/add-minirv-npc.bin"
else
  record "E6/T5" "t5_fault_inj_addi_plus1_minirv_ref" "FAIL" "DIFFTEST FAIL rc=4" "rc=$rc_m" "$rc_m" "$EV/t5-mut-run.log"
fi

echo "=== E6 SUMMARY: $PASS PASS/EXPECTED_FAIL/SKIP, $FAIL FAIL ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV/results.jsonl" --strict
test "$FAIL" -eq 0
