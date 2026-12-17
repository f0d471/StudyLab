#!/usr/bin/env bash
# Negative-Injection (Mutation) Self-Test for D3 / PA2.1 Verification Suite
# Proves that check-pa2.sh catches:
#   - ISA decoding/execution bugs (B/J imm, sra, lb, jalr LSB, mulhsu, div-by-zero)
#   - A corrupted positive cpu-test image (overall verdict MUST turn red)
#   - A wrong image that aborts via invalid opcode instead of hitting BAD TRAP

set -u
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT is '${STUDYLAB_PROJECT:-unset}', expected 'ysyx-ref'" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NEMU_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
WB_DIR="$(cd "$NEMU_DIR/.." && pwd)"
IMG_ORIG="$WB_DIR/am-kernels/tests/cpu-tests/build"
cd "$NEMU_DIR" || exit 1

BK_DIR="$(mktemp -d /tmp/nemu-pa2-mut-bk.XXXXXX)"
cp src/isa/riscv32/inst.c "$BK_DIR/inst.c"

restore_all() {
  cp "$BK_DIR/inst.c" src/isa/riscv32/inst.c
  make -s -C "$NEMU_DIR" -j2 >/dev/null 2>&1 || true
  rm -rf "$BK_DIR"
}
trap restore_all EXIT INT TERM

OK=0
BAD=0

expect_red_stage() {
  local name="$1"
  local stage="$2"
  local extra_env="${3:-}"
  if env $extra_env bash "$SCRIPT_DIR/check-pa2.sh" "$stage" > "$BK_DIR/mut.log" 2>&1; then
    BAD=$((BAD + 1))
    printf '  [BAD]  %s (check-pa2.sh %s unexpectedly PASSED!)\n' "$name" "$stage"
  elif ! grep -q "\[PASS\] NEMU builds cleanly" "$BK_DIR/mut.log"; then
    BAD=$((BAD + 1))
    printf '  [BAD]  %s (mutation broke compilation instead of failing test stage %s!)\n' "$name" "$stage"
  else
    OK=$((OK + 1))
    printf '  [OK]   %s -> caught by stage %s\n' "$name" "$stage"
  fi
}

echo "=== D3 / PA2.1 Mutation & Framework Self-Test ==="

# M1: Mis-shift J-type immediate (drop bit[1] alignment)
python3 - <<'PY'
p = "src/isa/riscv32/inst.c"
s = open(p).read()
assert "immJ()" in s
s2 = s.replace("BITS(i, 30, 21) << 1", "BITS(i, 30, 21) << 2", 1)
assert s2 != s, "M1 patch did not match"
open(p, "w").write(s2)
PY
expect_red_stage "M1: Mis-shifted immJ bit[10:1] field" "t1"
cp "$BK_DIR/inst.c" src/isa/riscv32/inst.c

# M2: Turn arithmetic right shift (srai) into logical right shift
python3 - <<'PY'
p = "src/isa/riscv32/inst.c"
s = open(p).read()
s2 = s.replace("(sword_t)src1 >> BITS(imm, 4, 0)", "src1 >> BITS(imm, 4, 0)", 1)
assert s2 != s, "M2 patch did not match"
open(p, "w").write(s2)
PY
expect_red_stage "M2: Logical right shift in srai (missing sign extension)" "edge"
cp "$BK_DIR/inst.c" src/isa/riscv32/inst.c

# M3: Drop sign-extension on lb
python3 - <<'PY'
p = "src/isa/riscv32/inst.c"
s = open(p).read()
s2 = s.replace("SEXT(Mr(src1 + imm, 1), 8)", "Mr(src1 + imm, 1)", 1)
assert s2 != s, "M3 patch did not match"
open(p, "w").write(s2)
PY
expect_red_stage "M3: Zero-extended lb instead of sign-extended" "edge"
cp "$BK_DIR/inst.c" src/isa/riscv32/inst.c

# M4: Omit LSB clearing (& ~1) in jalr
python3 - <<'PY'
p = "src/isa/riscv32/inst.c"
s = open(p).read()
s2 = s.replace("(src1 + imm) & ~(word_t)1", "(src1 + imm)", 1)
assert s2 != s, "M4 patch did not match"
open(p, "w").write(s2)
PY
expect_red_stage "M4: Omit LSB clear (& ~1) in jalr target address" "edge"
cp "$BK_DIR/inst.c" src/isa/riscv32/inst.c

# M5: Mistakenly sign-extend rs2 in mulhsu
python3 - <<'PY'
p = "src/isa/riscv32/inst.c"
s = open(p).read()
s2 = s.replace("(uint64_t)(word_t)src2", "(int64_t)(sword_t)src2", 1)
assert s2 != s, "M5 patch did not match"
open(p, "w").write(s2)
PY
expect_red_stage "M5: Sign-extend rs2 in mulhsu (signed*signed bug)" "edge"
cp "$BK_DIR/inst.c" src/isa/riscv32/inst.c

# M6: Wrong divide-by-zero return value in div (return 0 instead of -1)
python3 - <<'PY'
p = "src/isa/riscv32/inst.c"
s = open(p).read()
s2 = s.replace("src2 == 0 ? (word_t)-1 :", "src2 == 0 ? (word_t)0 :", 1)
assert s2 != s, "M6 patch did not match"
open(p, "w").write(s2)
PY
expect_red_stage "M6: div-by-zero returns 0 instead of -1" "edge"
cp "$BK_DIR/inst.c" src/isa/riscv32/inst.c

# Rebuild clean NEMU before framework image-level mutations
make -s -C "$NEMU_DIR" -j2 >/dev/null 2>&1

# M7: Intentionally corrupt one positive cpu-test (replace dummy image with wrong image)
# Proves overall t5 batch verdict genuinely turns RED (no upstream grep -q false-green)
mkdir -p "$BK_DIR/imgs_m7"
cp "$IMG_ORIG"/*-riscv32-nemu.bin "$BK_DIR/imgs_m7/"
cp "$IMG_ORIG/wrong-riscv32-nemu.bin" "$BK_DIR/imgs_m7/dummy-riscv32-nemu.bin"
expect_red_stage "M7: Corrupted positive test (dummy -> BAD TRAP) fails full t5 batch" "t5" "PA2_IMG_DIR=$BK_DIR/imgs_m7"

# M8: Corrupt wrong image with illegal opcode 0x00000000 at PC=0x80000000
# Proves wrong hitting ABORT/invalid-opcode is treated as framework FAILURE, not expected BAD TRAP
mkdir -p "$BK_DIR/imgs_m8"
cp "$IMG_ORIG"/*-riscv32-nemu.bin "$BK_DIR/imgs_m8/"
printf '\x00\x00\x00\x00' > "$BK_DIR/imgs_m8/wrong-riscv32-nemu.bin"
expect_red_stage "M8: wrong aborting with illegal opcode rejected as failure" "t1" "PA2_IMG_DIR=$BK_DIR/imgs_m8"

printf '\nMutation Summary: %d OK / %d BAD\n' "$OK" "$BAD"
[ "$BAD" -eq 0 ]
