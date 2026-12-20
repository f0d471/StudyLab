#!/usr/bin/env bash
# D7 Mutation & Fault-Injection Self-Test (isolated temp copies; never corrupts main tree!)
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NEMU_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
WB_DIR="$(cd "$NEMU_DIR/.." && pwd)"
SPIKE_SO="$NEMU_DIR/tools/spike-diff/build/riscv32-spike-so"
EV="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d7"
mkdir -p "$EV"

TMP="$(mktemp -d /tmp/d7-mut.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

build_mut_diff() {
  local work="$1"
  rm -rf "$work"
  mkdir -p "$work/tools"
  cp -a "$NEMU_DIR/src" "$work/src"
  cp -a "$NEMU_DIR/include" "$work/include"
  cp -a "$NEMU_DIR/scripts" "$work/scripts"
  cp -a "$NEMU_DIR/Kconfig" "$work/Kconfig"
  cp -a "$NEMU_DIR/Makefile" "$work/Makefile"
  cp -a "$NEMU_DIR/tools/difftest.mk" "$work/tools/difftest.mk"
  cp -a "$NEMU_DIR/tools/kconfig" "$work/tools/kconfig"
  cp -a "$NEMU_DIR/tools/fixdep" "$work/tools/fixdep"
  ln -s "$NEMU_DIR/tools/capstone" "$work/tools/capstone"
  printf 'git_commit = @true\n' > "$work/parent.mk"
  sed -i 's|-include \$(NEMU_HOME)/\.\./Makefile|-include $(NEMU_HOME)/parent.mk|' "$work/scripts/native.mk"
  cat > "$work/.config" <<'EOF'
CONFIG_ISA_riscv=y
CONFIG_ISA="riscv32"
CONFIG_ENGINE_INTERPRETER=y
CONFIG_ENGINE="interpreter"
CONFIG_MODE_SYSTEM=y
CONFIG_TARGET_NATIVE_ELF=y
CONFIG_CC_GCC=y
CONFIG_CC="gcc"
CONFIG_CC_O2=y
CONFIG_CC_OPT="-O2"
CONFIG_TRACE=y
CONFIG_TRACE_START=0
CONFIG_TRACE_END=10000
CONFIG_ITRACE=y
CONFIG_ITRACE_COND="true"
CONFIG_WATCHPOINT=y
CONFIG_DIFFTEST=y
CONFIG_DIFFTEST_REF_SPIKE=y
CONFIG_DIFFTEST_REF_PATH="tools/spike-diff"
CONFIG_DIFFTEST_REF_NAME="spike"
CONFIG_MBASE=0x80000000
CONFIG_MSIZE=0x8000000
CONFIG_PC_RESET_OFFSET=0
CONFIG_PMEM_GARRAY=y
CONFIG_MEM_RANDOM=y
CONFIG_TIMER_GETTIMEOFDAY=y
CONFIG_RT_CHECK=y
EOF
}

# Small micro-binary exercising addi + sw + ebreak
cat > "$TMP/probe.S" <<'EOF'
.globl _start
_start:
  lui t0, 0x80001
  addi a0, zero, 42
  sw a0, 0(t0)
  addi a0, zero, 0
  ebreak
EOF
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles \
  -Wl,-Ttext=0x80000000 -Wl,--entry=_start "$TMP/probe.S" -o "$TMP/probe.elf"
riscv64-unknown-elf-objcopy -O binary "$TMP/probe.elf" "$TMP/probe.bin"

OK=0
BAD=0

# M1: addi +1 caught by Spike REF at first addi PC
W1="$TMP/w1"
build_mut_diff "$W1"
python3 - <<PY
p = "$W1/src/isa/riscv32/inst.c"
s = open(p).read()
old = 'INSTPAT("??????? ????? ????? 000 ????? 00100 11", addi   , I, R(rd) = src1 + imm);'
new = 'INSTPAT("??????? ????? ????? 000 ????? 00100 11", addi   , I, R(rd) = src1 + imm + 1);'
assert old in s, "addi pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
mkdir -p "$W1/configs" && cp "$W1/.config" "$W1/configs/tmp_defconfig"
NEMU_HOME="$W1" make -s -C "$W1" tmp_defconfig >/dev/null
NEMU_HOME="$W1" make -s -C "$W1" -j2 app > "$EV/mut-d7-m1-build.log" 2>&1
set +e
(cd "$NEMU_DIR" && "$W1/build/riscv32-nemu-interpreter" -b --iringbuf --diff="$SPIKE_SO" --log="$EV/mut-d7-m1.log" "$TMP/probe.bin" > "$EV/mut-d7-m1.out" 2>&1)
rc1=$?
set -e
if [ "$rc1" -ne 0 ] && grep -q "DiffTest GPR" "$EV/mut-d7-m1.log" && grep -q "0x80000004" "$EV/mut-d7-m1.log" && grep -q "iringbuf" "$EV/mut-d7-m1.out"; then
  OK=$((OK + 1))
  printf '  [OK]  M1: addi+1 caught vs Spike at pc=0x80000004 with iringbuf (rc=%d)\n' "$rc1"
else
  BAD=$((BAD + 1))
  printf '  [BAD] M1: addi+1 NOT properly caught (rc=%d)\n' "$rc1"
fi

# M2: sw writes data ^ 0xff caught immediately by Spike DIFFTEST_TO_DUT store check
W2="$TMP/w2"
build_mut_diff "$W2"
python3 - <<PY
p = "$W2/src/isa/riscv32/inst.c"
s = open(p).read()
old = 'INSTPAT("??????? ????? ????? 010 ????? 01000 11", sw     , S, Mw(src1 + imm, 4, src2));'
new = 'INSTPAT("??????? ????? ????? 010 ????? 01000 11", sw     , S, Mw(src1 + imm, 4, src2 ^ 0xffu));'
assert old in s, "sw pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
mkdir -p "$W2/configs" && cp "$W2/.config" "$W2/configs/tmp_defconfig"
NEMU_HOME="$W2" make -s -C "$W2" tmp_defconfig >/dev/null
NEMU_HOME="$W2" make -s -C "$W2" -j2 app > "$EV/mut-d7-m2-build.log" 2>&1
set +e
(cd "$NEMU_DIR" && "$W2/build/riscv32-nemu-interpreter" -b --iringbuf --diff="$SPIKE_SO" --log="$EV/mut-d7-m2.log" "$TMP/probe.bin" > "$EV/mut-d7-m2.out" 2>&1)
rc2=$?
set -e
if [ "$rc2" -ne 0 ] && grep -q "DiffTest STORE mismatch" "$EV/mut-d7-m2.log" && grep -q "0x80000008" "$EV/mut-d7-m2.log"; then
  OK=$((OK + 1))
  printf '  [OK]  M2: sw data corruption caught vs Spike at pc=0x80000008 (rc=%d)\n' "$rc2"
else
  BAD=$((BAD + 1))
  printf '  [BAD] M2: sw corruption NOT properly caught (rc=%d)\n' "$rc2"
fi

# M3: iringbuf wrap-index corruption (omit start = g_iring_head) must fail chronological order
W3="$TMP/w3"
build_mut_diff "$W3"
python3 - <<PY
p = "$W3/src/utils/trace.c"
s = open(p).read()
old = 'size_t start = (g_iring_count == IRING_CAP) ? g_iring_head : 0;'
new = 'size_t start = 0;'
assert old in s, "iringbuf pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
sed -i 's/^CONFIG_DIFFTEST=y/# CONFIG_DIFFTEST is not set/' "$W3/.config"
mkdir -p "$W3/configs" && cp "$W3/.config" "$W3/configs/tmp_defconfig"
NEMU_HOME="$W3" make -s -C "$W3" tmp_defconfig >/dev/null
NEMU_HOME="$W3" make -s -C "$W3" -j2 app > "$EV/mut-d7-m3-build.log" 2>&1
cat > "$TMP/ib.S" <<'EOF'
.globl _start
_start:
  .rept 19
  addi t0, t0, 1
  .endr
  addi a0, zero, 1
  ebreak
EOF
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles -Wl,-Ttext=0x80000000 -Wl,--entry=_start "$TMP/ib.S" -o "$TMP/ib.elf"
riscv64-unknown-elf-objcopy -O binary "$TMP/ib.elf" "$TMP/ib.bin"
set +e
(cd "$NEMU_DIR" && "$W3/build/riscv32-nemu-interpreter" -b --iringbuf-dump --log="$EV/mut-d7-m3.log" "$TMP/ib.bin" > "$EV/mut-d7-m3.out" 2>&1)
set -e
if grep -qF -- "--> #20 " "$EV/mut-d7-m3.out"; then
  BAD=$((BAD + 1))
  printf '  [BAD] M3: corrupted iringbuf start index was NOT detected\n'
else
  OK=$((OK + 1))
  printf '  [OK]  M3: corrupted iringbuf wrap index breaks chronological --> #20 marker\n'
fi

# M4: mtrace polluted by paddr_peek must fail peek isolation check
W4="$TMP/w4"
build_mut_diff "$W4"
python3 - <<PY
p = "$W4/src/memory/paddr.c"
s = open(p).read()
old = '  if (out != NULL) *out = pmem_read(addr, len);\n  return true;'
new = '  word_t v = pmem_read(addr, len);\n  trace_mtrace_record(false, addr, len, v);\n  if (out != NULL) *out = v;\n  return true;'
assert old in s, "paddr_peek pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
sed -i 's/^CONFIG_DIFFTEST=y/# CONFIG_DIFFTEST is not set/' "$W4/.config"
mkdir -p "$W4/configs" && cp "$W4/.config" "$W4/configs/tmp_defconfig"
NEMU_HOME="$W4" make -s -C "$W4" tmp_defconfig >/dev/null
NEMU_HOME="$W4" make -s -C "$W4" -j2 app > "$EV/mut-d7-m4-build.log" 2>&1
printf "x 4 0x80000000\nc\n" | (cd "$NEMU_DIR" && "$W4/build/riscv32-nemu-interpreter" --mtrace --log="$EV/mut-d7-m4.log" "$WB_DIR/am-kernels/tests/cpu-tests/build/dummy-riscv32-nemu.bin" > "$EV/mut-d7-m4.out" 2>&1) || true
mcnt=$(grep -c '^\[mtrace\]' "$EV/mut-d7-m4.log" || true)
if [ "$mcnt" -gt 0 ]; then
  OK=$((OK + 1))
  printf '  [OK]  M4: peek mtrace pollution detected (mtrace lines=%d > 0)\n' "$mcnt"
else
  BAD=$((BAD + 1))
  printf '  [BAD] M4: peek mtrace pollution NOT detected\n'
fi

# M5: ftrace return mismatch / underflow diagnostic
cat > "$TMP/ft_bad.S" <<'EOF'
.globl _start
_start:
  jalr zero, ra, 0
  ebreak
EOF
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles -Wl,-Ttext=0x80000000 -Wl,--entry=_start "$TMP/ft_bad.S" -o "$TMP/ft_bad.elf"
riscv64-unknown-elf-objcopy -O binary "$TMP/ft_bad.elf" "$TMP/ft_bad.bin"
set +e
(cd "$NEMU_DIR" && timeout 5 "$NEMU_DIR/build/riscv32-nemu-interpreter" -b --ftrace --elf="$TMP/ft_bad.elf" --log="$EV/mut-d7-m5.log" "$TMP/ft_bad.bin" > "$EV/mut-d7-m5.out" 2>&1)
set -e
if grep -q "stack underflow" "$EV/mut-d7-m5.log"; then
  OK=$((OK + 1))
  printf '  [OK]  M5: ftrace stack underflow diagnostic emitted cleanly\n'
else
  BAD=$((BAD + 1))
  printf '  [BAD] M5: ftrace stack underflow NOT detected\n'
fi

echo "=== D7 MUTATION SUMMARY: $OK OK / $BAD BAD ==="
test "$BAD" -eq 0
