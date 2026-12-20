#!/usr/bin/env bash
# D8 Phase B (T9-T15): Full RV32E (ILP32E) NPC verification against NEMU .so REF.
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
SIM="${NPC_SIM_OVERRIDE:-$NPC_DIR/build/riscv32e-npc/bin/npc-sim}"
NEMU_SO="$WB_DIR/nemu/build-so/riscv32-nemu-interpreter-so"
NEMU_DIFF="$WB_DIR/nemu/build-diff/riscv32-nemu-interpreter"
SPIKE_SO="$WB_DIR/nemu/tools/spike-diff/build/riscv32-spike-so"
CAP_SO="$WB_DIR/nemu/tools/capstone/repo/libcapstone.so.5"
AUDIT="$NPC_DIR/tools/audit-rv32e-elf.py"
CPU_TESTS_DIR="$WB_DIR/am-kernels/tests/cpu-tests"
EV="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d8"
mkdir -p "$EV" "$EV/bench"
rm -f "$EV/results.jsonl"

test -x "$SIM" || { echo "Missing $SIM" >&2; exit 2; }
test -f "$NEMU_SO" || { echo "Missing $NEMU_SO" >&2; exit 2; }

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
    --stage-task "$task" --source "npc/tests/check-d8.sh" --case "$case_name" \
    --profile "riscv32e-npc" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "rv32e/ilp32e/nemu-so-ref" --image "$img" \
    --command "check-d8.sh" --expected "$expected" --observed "$observed" \
    --exit-code "$rc" --reason "$observed" --status "$status" --log-path "$log"
}

echo "=== D8.B0 Verify base FENCE alignment flips riscv-arch-test rv32i_m/I/fence-01 to PASS on NEMU+Spike ==="
(cd "$WB_DIR/riscv-arch-test" && make -s -f <(printf 'NAME = rv32i_fence01\nSRCS = riscv-test-suite/rv32i_m/I/src/fence-01.S\nINC_PATH += riscv-test-suite/env\ninclude %s/abstract-machine/Makefile\n' "$WB_DIR") ARCH=riscv32-nemu image > "$EV/fence01-build.log" 2>&1)
set +e
(cd "$WB_DIR/nemu" && "$NEMU_DIFF" -b --no-itrace --diff="$SPIKE_SO" "$WB_DIR/riscv-arch-test/build/rv32i_fence01-riscv32-nemu.bin" > "$EV/fence01-nemu.log" 2>&1)
rc_f=$?
set -e
if [ "$rc_f" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/fence01-nemu.log"; then
  record "D8/B0" "nemu_fence_01_with_spike" "PASS" "GOOD TRAP vs Spike" "fence-01 flipped PASS" 0 "$EV/fence01-nemu.log"
else
  record "D8/B0" "nemu_fence_01_with_spike" "FAIL" "GOOD TRAP vs Spike" "rc=$rc_f" "$rc_f" "$EV/fence01-nemu.log"
fi

echo "=== D8.B T9: ARCH=riscv32e-npc dummy build & strict EF_RISCV_RVE audit ==="
rm -rf "$WB_DIR/abstract-machine/am/build/riscv32e-npc"* "$WB_DIR/abstract-machine/klib/build/riscv32e-npc"*
mk_d=$(mktemp)
printf 'NAME = dummy\nSRCS = tests/dummy.c\ninclude $(AM_HOME)/Makefile\n' > "$mk_d"
(cd "$CPU_TESTS_DIR" && make -s -f "$mk_d" ARCH=riscv32e-npc image > "$EV/t9-dummy-build.log" 2>&1)
rm -f "$mk_d"
python3 "$AUDIT" "$CPU_TESTS_DIR/build/dummy-riscv32e-npc.elf" > "$EV/t9-dummy-audit.log" 2>&1
"$SIM" --profile=riscv32e-npc --img="$CPU_TESTS_DIR/build/dummy-riscv32e-npc.bin" \
  --ref-mode=nemu --ref-so="$NEMU_SO" --max-cycles=1000 > "$EV/t9-dummy-run.log" 2>&1
record "D8/T9" "rv32e_dummy_audit_and_run" "PASS" "EF_RISCV_RVE + GOOD TRAP vs NEMU .so" "$(cat "$EV/t9-dummy-audit.log")" 0 "$EV/t9-dummy-run.log" "$CPU_TESTS_DIR/build/dummy-riscv32e-npc.bin"

echo "=== D8.B T10-T13: edge_rv32e.S (37/37 ops + 12/12 branches + 0x807f2211 table + V02) ==="
cat > "$EV/edge_link.ld" <<'EOF'
ENTRY(_start)
SECTIONS {
  . = 0x80000000;
  .text : { *(.text.start) *(.text*) }
  .data : { *(.data*) *(.sdata*) }
}
EOF
riscv64-unknown-elf-gcc -march=rv32e -mabi=ilp32e -nostdlib -nostartfiles -ffreestanding \
  -T "$EV/edge_link.ld" -o "$EV/edge_rv32e.elf" "$NPC_DIR/tests/edge_rv32e.S"
riscv64-unknown-elf-objcopy -O binary "$EV/edge_rv32e.elf" "$EV/edge_rv32e.bin"
python3 "$AUDIT" "$EV/edge_rv32e.elf" > "$EV/edge_rv32e.audit.log" 2>&1
"$SIM" --profile=riscv32e-npc --img="$EV/edge_rv32e.bin" --itrace --capstone="$CAP_SO" \
  --ref-mode=nemu --ref-so="$NEMU_SO" --max-cycles=5000 > "$EV/edge_rv32e.log" 2>&1
python3 "$NPC_DIR/tools/coverage-rv32e.py" "$EV/edge_rv32e.log" --out "$EV/edge_rv32e_cov.json" --require-full > "$EV/edge_rv32e.cov.log" 2>&1
record "D8/T10-T13" "edge_rv32e_37of37_lockstep" "PASS" "37/37 ops, 6/6 branches both dirs, 0x807f2211 table" "$(cat "$EV/edge_rv32e.cov.log")" 0 "$EV/edge_rv32e.cov.log" "$EV/edge_rv32e.bin"

echo "=== D8.B T13: Negative fault micro-binaries (ECALL, MUL, FENCE.I, CSRRW, x16, misaligned, OOB) ==="
python3 - "$EV" <<'PY'
import struct, sys
from pathlib import Path
ev = Path(sys.argv[1])
def emit(name, words):
    (ev / name).write_bytes(b"".join(struct.pack("<I", w) for w in words))

# Illegal / unsupported encodings -> cause=2
emit("neg_ecall.bin",       [0x00000073])               # ECALL
emit("neg_mul.bin",         [0x022080b3])               # MUL x1, x1, x2 (M-ext)
emit("neg_fence_i.bin",     [0x0000100f])               # FENCE.I (funct3=001)
emit("neg_csrrw.bin",       [0x30009073])               # CSRRW
emit("neg_slli_sh5.bin",    [0x02109093])               # reserved SLLI shamt[5]=1
emit("neg_rd_x16.bin",      [0x00100813])               # addi x16, x0, 1
emit("neg_rs1_x16.bin",     [0x00180093])               # addi x1, x16, 1
emit("neg_rs2_x16.bin",     [0x010100b3])               # add x1, x2, x16
# Misaligned taken JAL (+2) -> cause=3
emit("neg_misalign_jal.bin",[0x002000ef])               # jal ra, +2
# Misaligned untaken branch (+2, beq x0, x1 when x1=1) -> MUST PASS!
emit("pos_untaken_misalign.bin", [0x00100093, 0x00100163, 0x00000513, 0x00100073])
# Misaligned LH/SH/LW/SW -> cause=4
emit("neg_misalign_lh.bin", [0x800012b7, 0x00129303])   # t0=0x80001000; lh t1, 1(t0)
emit("neg_misalign_sh.bin", [0x800012b7, 0x000290a3])   # t0=0x80001000; sh x0, 1(t0)
emit("neg_misalign_lw.bin", [0x800012b7, 0x0022a303])   # lw t1, 2(t0)
emit("neg_misalign_sw.bin", [0x800012b7, 0x0002a123])   # sw x0, 2(t0)
# OOB load (to x0!) -> cause=5, OOB store -> cause=6
emit("neg_oob_load_x0.bin", [0x900002b7, 0x0002a003])   # lw x0, 0(0x90000000)
emit("neg_oob_store.bin",   [0x900002b7, 0x0002a023])   # sw x0, 0(0x90000000)
PY

check_neg() {
  local file="$1" cause="$2" label="$3"
  set +e
  "$SIM" --profile=riscv32e-npc --img="$EV/$file" --max-cycles=20 > "$EV/${file}.log" 2>&1
  local rc=$?
  set -e
  if [ "$rc" -eq 3 ] && grep -q "FAULT cause=${cause} " "$EV/${file}.log"; then
    record "D8/T13" "$label" "EXPECTED_FAIL" "FAULT cause=$cause rc=3" "$(grep -m1 'FAULT cause=' "$EV/${file}.log")" "$rc" "$EV/${file}.log" "$EV/$file"
  else
    record "D8/T13" "$label" "FAIL" "FAULT cause=$cause rc=3" "rc=$rc" "$rc" "$EV/${file}.log"
  fi
}
check_neg neg_ecall.bin        2 "neg_ecall_cause2"
check_neg neg_mul.bin          2 "neg_mul_cause2"
check_neg neg_fence_i.bin      2 "neg_fence_i_cause2"
check_neg neg_csrrw.bin        2 "neg_csrrw_cause2"
check_neg neg_slli_sh5.bin     2 "neg_slli_sh5_cause2"
check_neg neg_rd_x16.bin       2 "neg_rd_x16_cause2"
check_neg neg_rs1_x16.bin      2 "neg_rs1_x16_cause2"
check_neg neg_rs2_x16.bin      2 "neg_rs2_x16_cause2"
check_neg neg_misalign_jal.bin 3 "neg_misalign_jal_cause3"
check_neg neg_misalign_lh.bin  4 "neg_misalign_lh_cause4"
check_neg neg_misalign_sh.bin  4 "neg_misalign_sh_cause4"
check_neg neg_misalign_lw.bin  4 "neg_misalign_lw_cause4"
check_neg neg_misalign_sw.bin  4 "neg_misalign_sw_cause4"
check_neg neg_oob_load_x0.bin  5 "neg_oob_load_x0_cause5"
check_neg neg_oob_store.bin    6 "neg_oob_store_cause6"

"$SIM" --profile=riscv32e-npc --img="$EV/pos_untaken_misalign.bin" --max-cycles=20 > "$EV/pos_untaken_misalign.log" 2>&1
record "D8/T13" "pos_untaken_misalign_branch_ok" "PASS" "GOOD TRAP (untaken target ignored)" "verified" 0 "$EV/pos_untaken_misalign.log" "$EV/pos_untaken_misalign.bin"

echo "=== D8.B T10: fun1 (signed) vs fun2 (unsigned) ADD identical disassembly ==="
cat > "$EV/fun_add.c" <<'EOF'
#include <stdint.h>
int32_t fun1(int32_t a, int32_t b) { return a + b; }
uint32_t fun2(uint32_t a, uint32_t b) { return a + b; }
EOF
riscv64-unknown-elf-gcc -c -march=rv32e -mabi=ilp32e -O2 -o "$EV/fun_add.o" "$EV/fun_add.c"
riscv64-unknown-elf-objdump -d "$EV/fun_add.o" > "$EV/fun_add.txt"
ADD_CNT=$(grep -cE "\badd\s+a0,a0,a1" "$EV/fun_add.txt")
if [ "$ADD_CNT" -eq 2 ]; then
  record "D8/T10" "fun1_fun2_same_add_insn" "PASS" "both compile to add a0,a0,a1" "ADD_CNT=2" 0 "$EV/fun_add.txt"
else
  record "D8/T10" "fun1_fun2_same_add_insn" "FAIL" "2 identical add insns" "ADD_CNT=$ADD_CNT" 1 "$EV/fun_add.txt"
fi

echo "=== D8.B T14: Software mul/div/mod (soft_muldiv.c) ==="
SM_DIR="$(mktemp -d /tmp/d8-sm-XXXXXX)"
printf 'NAME = soft_muldiv\nSRCS = %s/npc/tests/soft_muldiv.c\ninclude %s/abstract-machine/Makefile\n' "$WB_DIR" "$WB_DIR" > "$SM_DIR/Makefile"
(cd "$SM_DIR" && make -s ARCH=riscv32e-npc image > "$EV/t14-build.log" 2>&1)
python3 "$AUDIT" "$SM_DIR/build/soft_muldiv-riscv32e-npc.elf" > "$EV/t14-audit.log" 2>&1
"$SIM" --profile=riscv32e-npc --img="$SM_DIR/build/soft_muldiv-riscv32e-npc.bin" \
  --elf="$SM_DIR/build/soft_muldiv-riscv32e-npc.elf" --ftrace \
  --ref-mode=nemu --ref-so="$NEMU_SO" --max-cycles=50000 > "$EV/t14-run.log" 2>&1
if grep -q "HIT GOOD TRAP" "$EV/t14-run.log" && grep -q "helpers=\[" "$EV/t14-audit.log"; then
  record "D8/T14" "soft_muldiv_rv32e_helpers" "PASS" "0 M-ext + helper symbols + GOOD TRAP vs NEMU .so" "$(cat "$EV/t14-audit.log")" 0 "$EV/t14-run.log"
else
  record "D8/T14" "soft_muldiv_rv32e_helpers" "FAIL" "0 M-ext + GOOD TRAP" "check log" 1 "$EV/t14-run.log"
fi
rm -rf "$SM_DIR"

echo "=== D8.B T15.1: D4 ABI (O0 & O2) recompiled for rv32e/ilp32e (abi_probe adapted from s2->stack) ==="
cat > "$EV/abi_probe_rv32e.S" <<'EOF'
.section .text
.globl abi_probe_call
.type abi_probe_call, @function
abi_probe_call:
  addi sp, sp, -32
  sw   ra, 28(sp)
  sw   s0, 24(sp)
  sw   s1, 20(sp)
  sw   a3, 16(sp)
  li   s0, 0x12345678
  li   s1, 0x89abcdef
  sw   sp, 0(a3)
  sw   ra, 4(a3)
  call sum_and_scale
  lw   t0, 16(sp)
  sw   s0, 8(t0)
  sw   s1, 12(t0)
  sw   sp, 16(t0)
  sw   a0, 20(t0)
  lw   ra, 28(sp)
  lw   s0, 24(sp)
  lw   s1, 20(sp)
  addi sp, sp, 32
  ret
.size abi_probe_call, . - abi_probe_call
EOF
for opt in O0 O2; do
  sed 's/& 0xfu/\& 0x3u/g' "$WB_DIR/tests/d4-abi/caller.c" > "$EV/caller_rv32e.c"
  riscv64-unknown-elf-gcc -march=rv32e -mabi=ilp32e -$opt -fno-inline -nostdlib -nostartfiles -ffreestanding \
    -I"$WB_DIR/tests/d4-abi" \
    -T "$WB_DIR/tests/d4-abi/link.ld" -o "$EV/d4_${opt}.elf" \
    "$EV/caller_rv32e.c" "$WB_DIR/tests/d4-abi/callee.c" "$EV/abi_probe_rv32e.S" -lgcc
  riscv64-unknown-elf-objcopy -S --set-section-flags .bss=alloc,contents -O binary "$EV/d4_${opt}.elf" "$EV/d4_${opt}.bin"
  python3 "$AUDIT" "$EV/d4_${opt}.elf" > "$EV/d4_${opt}.audit.log" 2>&1
  "$SIM" --profile=riscv32e-npc --img="$EV/d4_${opt}.bin" --elf="$EV/d4_${opt}.elf" --ftrace \
    --ref-mode=nemu --ref-so="$NEMU_SO" --max-cycles=20000 > "$EV/d4_${opt}.run.log" 2>&1
  grep -q 'ftrace_mismatches=0$' "$EV/d4_${opt}.run.log"
  record "D8/T15" "d4_abi_rv32e_${opt}" "PASS" "GOOD TRAP + ftrace vs NEMU .so" "$(grep -m1 '^TRACE:' "$EV/d4_${opt}.run.log")" 0 "$EV/d4_${opt}.run.log" "$EV/d4_${opt}.bin"
done

echo "=== D8.B T15.2: klib-tests recompiled for ARCH=riscv32e-npc ==="
(cd "$WB_DIR/tests/klib-tests" && make -s ARCH=riscv32e-npc image > "$EV/klib-build.log" 2>&1)
python3 "$AUDIT" "$WB_DIR/tests/klib-tests/build/klib-tests-riscv32e-npc.elf" > "$EV/klib-audit.log" 2>&1
"$SIM" --profile=riscv32e-npc --img="$WB_DIR/tests/klib-tests/build/klib-tests-riscv32e-npc.bin" \
  --ref-mode=nemu --ref-so="$NEMU_SO" --max-cycles=5000000 > "$EV/klib-run.log" 2>&1
record "D8/T15" "klib_tests_rv32e" "PASS" "GOOD TRAP vs NEMU .so" "$(grep -m1 '^DIFFTEST:' "$EV/klib-run.log")" 0 "$EV/klib-run.log"

echo "=== D8.B T15.3: All 36 cpu-tests recompiled for ARCH=riscv32e-npc + NEMU .so REF ==="
CP=0; CE=0; CF=0
for src in "$CPU_TESTS_DIR"/tests/*.c; do
  name=$(basename "$src" .c)
  mk=$(mktemp)
  printf 'NAME = %s\nSRCS = tests/%s.c\ninclude $(AM_HOME)/Makefile\n' "$name" "$name" > "$mk"
  (cd "$CPU_TESTS_DIR" && make -s -f "$mk" ARCH=riscv32e-npc image > "$EV/build-cpu-$name.log" 2>&1)
  rm -f "$mk"
  elf="$CPU_TESTS_DIR/build/${name}-riscv32e-npc.elf"
  bin="$CPU_TESTS_DIR/build/${name}-riscv32e-npc.bin"
  python3 "$AUDIT" "$elf" > "$EV/audit-cpu-$name.log" 2>&1
  set +e
  "$SIM" --profile=riscv32e-npc --img="$bin" --ref-mode=nemu --ref-so="$NEMU_SO" --max-cycles=5000000 > "$EV/run-cpu-$name.log" 2>&1
  rrc=$?
  set -e
  if [ "$name" = "wrong" ]; then
    if [ "$rrc" -ne 0 ] && grep -q "HIT BAD TRAP" "$EV/run-cpu-$name.log"; then
      CE=$((CE + 1)); record "D8/T15" "cpu-test[$name]" "EXPECTED_FAIL" "BAD TRAP rc!=0" "BAD TRAP rc=$rrc" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    else
      CF=$((CF + 1)); record "D8/T15" "cpu-test[$name]" "FAIL" "BAD TRAP rc!=0" "rc=$rrc" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    fi
  elif [ "$name" = "unalign" ]; then
    # GCC 14 (-march=rv32e_zicsr -mabi=ilp32e) lowers unaligned volatile unsigned* on buf+3
    # to byte lbu/sb accesses, so unalign executes cleanly with HIT GOOD TRAP on RV32E.
    # Real misaligned hardware LH/SH/LW/SW trapping (cause=4) is verified by neg_misalign_*.bin.
    if [ "$rrc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/run-cpu-$name.log" && grep -qE "DIFFTEST: mode=nemu compared=[1-9]" "$EV/run-cpu-$name.log"; then
      CP=$((CP + 1)); record "D8/T15" "cpu-test[$name]" "PASS" "GOOD TRAP (GCC lowered buf+3 to lbu/sb) vs NEMU .so" "$(sed -nE 's/.*(retired=[0-9]+).*/\1/p' "$EV/run-cpu-$name.log" | tail -n 1)" 0 "$EV/run-cpu-$name.log" "$bin"
    elif [ "$rrc" -eq 3 ] && grep -q "FAULT cause=4 (data_misalign)" "$EV/run-cpu-$name.log"; then
      CE=$((CE + 1)); record "D8/T15" "cpu-test[$name]" "EXPECTED_FAIL" "FAULT cause=4 data_misalign" "$(grep -m1 'FAULT cause=4' "$EV/run-cpu-$name.log")" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    else
      CF=$((CF + 1)); record "D8/T15" "cpu-test[$name]" "FAIL" "GOOD TRAP (byte-lowered) or FAULT cause=4" "rc=$rrc" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    fi
  else
    if [ "$rrc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/run-cpu-$name.log" && grep -qE "DIFFTEST: mode=nemu compared=[1-9]" "$EV/run-cpu-$name.log"; then
      CP=$((CP + 1)); record "D8/T15" "cpu-test[$name]" "PASS" "GOOD TRAP vs NEMU .so" "$(sed -nE 's/.*(retired=[0-9]+).*/\1/p' "$EV/run-cpu-$name.log" | tail -n 1)" 0 "$EV/run-cpu-$name.log" "$bin"
    else
      CF=$((CF + 1)); record "D8/T15" "cpu-test[$name]" "FAIL" "GOOD TRAP vs NEMU .so" "rc=$rrc" "$rrc" "$EV/run-cpu-$name.log" "$bin"
    fi
  fi
done
echo "cpu-tests riscv32e-npc: PASS=$CP EXPECTED_FAIL=$CE FAIL=$CF"

echo "=== D8.B T15.4: hello polled UART & am-tests timer window ==="
(cd "$WB_DIR/am-kernels/kernels/hello" && make -s ARCH=riscv32e-npc image > "$EV/hello-build.log" 2>&1)
python3 "$AUDIT" "$WB_DIR/am-kernels/kernels/hello/build/hello-riscv32e-npc.elf" > "$EV/hello-audit.log" 2>&1
"$SIM" --profile=riscv32e-npc --img="$WB_DIR/am-kernels/kernels/hello/build/hello-riscv32e-npc.bin" \
  --uart-seq=0,0,1,0,1 --uart-out="$EV/hello-uart.txt" --ref-mode=nemu --ref-so="$NEMU_SO" \
  --max-cycles=500000 > "$EV/hello-run.log" 2>&1
if grep -q "Hello, AbstractMachine!" "$EV/hello-uart.txt"; then
  record "D8/T15" "hello_uart_rv32e_nemu_ref" "PASS" "Hello, AbstractMachine! + MMIO sync" "$(grep -m1 '^DIFFTEST:' "$EV/hello-run.log")" 0 "$EV/hello-run.log"
else
  record "D8/T15" "hello_uart_rv32e_nemu_ref" "FAIL" "Hello, AbstractMachine!" "missing output" 1 "$EV/hello-run.log"
fi

echo "=== D8.B T15.5: External ISA suites (riscv-tests-am + riscv-arch-test-am rv32e_m/I) ==="
set +e
python3 "$WB_DIR/nemu/tests/pa2/check-isa-suites.py" \
  --arch riscv32e-npc \
  --stage D8/T15 \
  --npc-sim "$SIM" \
  --ref-so "$NEMU_SO" \
  --audit-script "$AUDIT" \
  --audit-extra-arg=--allow-dead-unimp \
  --out "$EV/isa-suites-rv32e.jsonl" \
  --ev-dir "$EV/isa-logs" > "$EV/isa-suites-rv32e.log" 2>&1
isa_rc=$?
set -e
ISA_STATS="$(python3 - "$EV/isa-suites-rv32e.jsonl" <<'PY'
import json, sys
by = {}
tot = {"PASS": 0, "SKIP": 0, "FAIL": 0, "EXPECTED_FAIL": 0}
for l in open(sys.argv[1]):
    r = json.loads(l)
    k = r["source"]
    st = r["status"]
    by.setdefault(k, {})
    by[k][st] = by[k].get(st, 0) + 1
    tot[st] = tot.get(st, 0) + 1
for k in sorted(by):
    if any(st != "SKIP" for st in by[k]):
        print(f"  ISA_SUITE: {k} {by[k]}", file=sys.stderr)
print(f"{tot['PASS']} {tot['SKIP']} {tot['FAIL']}")
PY
)"
read -r ISA_PASS ISA_SKIP ISA_FAIL <<< "$ISA_STATS"
if [ "$isa_rc" -eq 0 ] && [ "$ISA_FAIL" -eq 0 ] && [ "$ISA_PASS" -eq 75 ] && [ "$ISA_SKIP" -eq 2126 ]; then
  record "D8/T15" "external_isa_suites_rv32e" "PASS" "75 PASS, 2126 SKIP, 0 FAIL" "PASS=$ISA_PASS SKIP=$ISA_SKIP FAIL=$ISA_FAIL" "$isa_rc" "$EV/isa-suites-rv32e.log"
else
  record "D8/T15" "external_isa_suites_rv32e" "FAIL" "75 PASS, 2126 SKIP, 0 FAIL" "rc=$isa_rc PASS=$ISA_PASS SKIP=$ISA_SKIP FAIL=$ISA_FAIL" "$isa_rc" "$EV/isa-suites-rv32e.log"
fi

echo "=== D8.B T15.6: Benchmarks (dhrystone, coremark, microbench, archbench 6/6 incl 202.llama2) ==="
run_rv32e_bench_scaled() {
  local name="$1" src_file="$2" sed_expr="$3" label="$4" max_cyc="$5" expect_re="$6"
  local tmp_dir
  tmp_dir="$(mktemp -d /tmp/d8-bench-XXXXXX)"
  cp -r "$WB_DIR/am-kernels/benchmarks/$name" "$tmp_dir/$name"
  rm -rf "$tmp_dir/$name/build"
  sed -i -E "$sed_expr" "$tmp_dir/$name/$src_file"
  (cd "$tmp_dir/$name" && make -s ARCH=riscv32e-npc image > "$EV/bench/build-${name}.log" 2>&1)
  python3 "$AUDIT" "$tmp_dir/$name/build/${name}-riscv32e-npc.elf" > "$EV/bench/audit-${name}.log" 2>&1
  "$SIM" --profile=riscv32e-npc --img="$tmp_dir/$name/build/${name}-riscv32e-npc.bin" \
    --uart-always-ready --clock-mode=cycle --freq-hz=100000000 \
    --uart-out="$EV/bench/uart-${name}.txt" --max-cycles="$max_cyc" > "$EV/bench/run-${name}.log" 2>&1
  if grep -q "HIT GOOD TRAP" "$EV/bench/run-${name}.log" && grep -qE "$expect_re" "$EV/bench/uart-${name}.txt"; then
    record "D8/T15" "bench[${name}_${label}]" "PASS" "GOOD TRAP + $expect_re" "$(grep -m1 '^STATS:' "$EV/bench/run-${name}.log" | sed -E 's/.*(retired=[0-9]+ cycles=[0-9]+ host_s=[0-9.]+).*/\1/')" 0 "$EV/bench/run-${name}.log"
  else
    record "D8/T15" "bench[${name}_${label}]" "FAIL" "GOOD TRAP + $expect_re" "check log" 1 "$EV/bench/run-${name}.log"
  fi
  rm -rf "$tmp_dir"
}
run_rv32e_bench_scaled "dhrystone" "dry.c" "s/#define NUMBER_OF_RUNS[[:space:]]+500000/#define NUMBER_OF_RUNS 1000/" "1000runs" 50000000 "Dhrystone"
run_rv32e_bench_scaled "coremark" "include/core_portme.h" "s/#define ITERATIONS 1000/#define ITERATIONS 2/" "2iter" 50000000 "CoreMark PASS"
(cd "$WB_DIR/am-kernels/benchmarks/microbench" && make -s ARCH=riscv32e-npc mainargs=test insert-arg > "$EV/bench/build-microbench.log" 2>&1)
python3 "$AUDIT" "$WB_DIR/am-kernels/benchmarks/microbench/build/microbench-riscv32e-npc.elf" > "$EV/bench/audit-microbench.log" 2>&1
"$SIM" --profile=riscv32e-npc --img="$WB_DIR/am-kernels/benchmarks/microbench/build/microbench-riscv32e-npc.bin" \
  --uart-always-ready --clock-mode=cycle --freq-hz=100000000 --uart-out="$EV/bench/uart-microbench.txt" \
  --max-cycles=50000000 > "$EV/bench/run-microbench.log" 2>&1
if grep -q "MicroBench PASS" "$EV/bench/uart-microbench.txt"; then
  record "D8/T15" "bench[microbench_test]" "PASS" "MicroBench PASS" "$(grep -m1 '^STATS:' "$EV/bench/run-microbench.log" | sed -E 's/.*(retired=[0-9]+ cycles=[0-9]+ host_s=[0-9.]+).*/\1/')" 0 "$EV/bench/run-microbench.log"
else
  record "D8/T15" "bench[microbench_test]" "FAIL" "MicroBench PASS" "missing marker" 1 "$EV/bench/run-microbench.log"
fi

# ArchBench test 6/6 (incl. 104.malloc & 202.llama2)
set +e
python3 "$NPC_DIR/tools/run-archbench.py" \
  --arch riscv32e-npc --dataset test --clock-mode cycle --freq-hz 100000000 \
  --max-cycles 100000000 --timeout 120 --audit-script "$AUDIT" \
  --only "000.hello,102.queen,104.malloc,105.bf,106.qsort,202.llama2" \
  --out "$EV/bench/archbench-test-rv32e.json" > "$EV/bench/archbench-test-rv32e.log" 2>&1
ab_test_rc=$?
set -e
cat "$EV/bench/archbench-test-rv32e.log"
ABP=$(python3 -c 'import json; print(json.loads(open("'"$EV"'/bench/archbench-test-rv32e.json").read())["passed"])')
record "D8/T15" "archbench_test_6_rv32e" "$([ "$ABP" -eq 6 ] && [ "$ab_test_rc" -eq 0 ] && echo PASS || echo FAIL)" "6/6 PASS" "passed=$ABP/6 rc=$ab_test_rc" "$ab_test_rc" "$EV/bench/archbench-test-rv32e.log"

# ArchBench train comparison subset (matches E6 minirv-npc!)
set +e
python3 "$NPC_DIR/tools/run-archbench.py" \
  --arch riscv32e-npc --dataset train --clock-mode cycle --freq-hz 100000000 \
  --max-cycles 100000000 --timeout 120 --audit-script "$AUDIT" \
  --only "000.hello,102.queen,106.qsort" \
  --out "$EV/bench/archbench-train-rv32e-100mhz.json" > "$EV/bench/archbench-train-rv32e.log" 2>&1
ab_train_rc=$?
set -e
cat "$EV/bench/archbench-train-rv32e.log"
ABT=$(python3 -c 'import json; print(json.loads(open("'"$EV"'/bench/archbench-train-rv32e-100mhz.json").read())["passed"])')
record "D8/T15" "archbench_train_3_rv32e" "$([ "$ABT" -eq 3 ] && [ "$ab_train_rc" -eq 0 ] && echo PASS || echo FAIL)" "3/3 PASS" "passed=$ABT/3 rc=$ab_train_rc" "$ab_train_rc" "$EV/bench/archbench-train-rv32e.log"

echo "=== D8 PHASE B SUMMARY: $PASS PASS/EXPECTED_FAIL/SKIP, $FAIL FAIL ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV/results.jsonl" --strict
test "$FAIL" -eq 0
