#!/usr/bin/env bash
# Build isolated NEMU shared-object REF (nemu/build-so/riscv32-nemu-interpreter-so)
# without clobbering the standalone executable DUT (nemu/build/riscv32-nemu-interpreter).
set -euo pipefail

NEMU_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$NEMU_DIR/build-so"
OUT_SO="$OUT_DIR/riscv32-nemu-interpreter-so"

WORK="$(mktemp -d /tmp/nemu-so-build.XXXXXX)"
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
# Dummy parent Makefile to satisfy -include $(NEMU_HOME)/../Makefile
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
CONFIG_TARGET_SHARE=y
CONFIG_CC_GCC=y
CONFIG_CC="gcc"
CONFIG_CC_O2=y
CONFIG_CC_OPT="-O2"
CONFIG_MBASE=0x80000000
CONFIG_MSIZE=0x8000000
CONFIG_PC_RESET_OFFSET=0
CONFIG_PMEM_GARRAY=y
CONFIG_TIMER_GETTIMEOFDAY=y
CONFIG_RT_CHECK=y
EOF

mkdir -p "$WORK/configs"
cp "$WORK/.config" "$WORK/configs/tmp_defconfig"
NEMU_HOME="$WORK" make -C "$WORK" tmp_defconfig >/dev/null
NEMU_HOME="$WORK" make -C "$WORK" -j2 SHARE=1

mkdir -p "$OUT_DIR"
cp -f "$WORK/build/riscv32-nemu-interpreter-so" "$OUT_SO"
ls -la "$OUT_SO"
nm -D "$OUT_SO" | grep -E "difftest_(init|memcpy|regcpy|exec|raise_intr)$"
