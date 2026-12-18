#!/usr/bin/env bash
# Build isolated NEMU executable DUT with CONFIG_DIFFTEST=y (nemu/build-diff/riscv32-nemu-interpreter)
# without clobbering standalone nemu/build/riscv32-nemu-interpreter or nemu/build-so/.
set -euo pipefail

NEMU_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$NEMU_DIR/build-diff"
OUT_BIN="$OUT_DIR/riscv32-nemu-interpreter"

WORK="$(mktemp -d /tmp/nemu-diff-build.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

cp -a "$NEMU_DIR/src" "$WORK/src"
cp -a "$NEMU_DIR/include" "$WORK/include"
cp -a "$NEMU_DIR/scripts" "$WORK/scripts"
cp -a "$NEMU_DIR/Kconfig" "$WORK/Kconfig"
cp -a "$NEMU_DIR/Makefile" "$WORK/Makefile"
mkdir -p "$WORK/tools"
cp -a "$NEMU_DIR/tools/difftest.mk" "$WORK/tools/difftest.mk"
cp -a "$NEMU_DIR/tools/kconfig" "$WORK/tools/kconfig"
cp -a "$NEMU_DIR/tools/fixdep" "$WORK/tools/fixdep"
# Symlink prebuilt capstone so we don't rebuild it
ln -s "$NEMU_DIR/tools/capstone" "$WORK/tools/capstone"

cat > "$WORK/parent.mk" <<'EOF'
git_commit = @true
EOF
sed -i 's|-include \$(NEMU_HOME)/\.\./Makefile|-include $(NEMU_HOME)/parent.mk|' "$WORK/scripts/native.mk"

cat > "$WORK/.config" <<'EOF'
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

mkdir -p "$WORK/configs"
cp "$WORK/.config" "$WORK/configs/tmp_defconfig"
NEMU_HOME="$WORK" make -C "$WORK" tmp_defconfig >/dev/null
NEMU_HOME="$WORK" make -C "$WORK" -j2 app

mkdir -p "$OUT_DIR"
cp -f "$WORK/build/riscv32-nemu-interpreter" "$OUT_BIN"
ls -la "$OUT_BIN"
