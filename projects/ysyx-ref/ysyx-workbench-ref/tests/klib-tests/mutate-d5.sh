#!/usr/bin/env bash
# D5 klib Negative-Injection (Mutation) Self-Test
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WB_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
AM_DIR="$WB_DIR/abstract-machine"
STR_C="$AM_DIR/klib/src/string.c"
STDIO_C="$AM_DIR/klib/src/stdio.c"
NEMU_DIR="$WB_DIR/nemu"
NEMU_BIN="$NEMU_DIR/build/riscv32-nemu-interpreter"

BK="$(mktemp -d /tmp/d5-mut-bk.XXXXXX)"
cp "$STR_C" "$BK/string.c"
cp "$STDIO_C" "$BK/stdio.c"
restore() {
  cp "$BK/string.c" "$STR_C"
  cp "$BK/stdio.c" "$STDIO_C"
  rm -rf "$AM_DIR/klib/build" "$SCRIPT_DIR/build"
  make -s -C "$SCRIPT_DIR" ARCH=riscv32-nemu image >/dev/null 2>&1 || true
  rm -rf "$BK"
}
trap restore EXIT INT TERM

OK=0
BAD=0

run_mut() {
  local name="$1"
  rm -rf "$AM_DIR/klib/build" "$SCRIPT_DIR/build"
  if ! make -s -C "$SCRIPT_DIR" ARCH=riscv32-nemu image > "$BK/build.log" 2>&1; then
    BAD=$((BAD + 1))
    printf '  [BAD] %s (failed to compile)\n' "$name"
    cat "$BK/build.log" | tail -n 10
    cp "$BK/string.c" "$STR_C"
    cp "$BK/stdio.c" "$STDIO_C"
    return
  fi
  set +e
  (cd "$NEMU_DIR" && timeout 30 "$NEMU_BIN" -b --log="$BK/nemu.log" "$SCRIPT_DIR/build/klib-tests-riscv32-nemu.bin" > "$BK/nemu.out" 2>&1)
  rc=$?
  set -e
  if [ "$rc" -ne 0 ] && [ "$rc" -lt 128 ] && grep -q "HIT BAD TRAP" "$BK/nemu.out"; then
    OK=$((OK + 1))
    printf '  [OK]  %s -> caught (BAD TRAP rc=%d)\n' "$name" "$rc"
  else
    BAD=$((BAD + 1))
    printf '  [BAD] %s -> NOT caught (rc=%d)\n' "$name" "$rc"
  fi
  cp "$BK/string.c" "$STR_C"
  cp "$BK/stdio.c" "$STDIO_C"
}

echo "=== D5 klib Mutation Self-Test ==="

# M1: omit NUL terminator in strcpy
STR_C="$STR_C" python3 - <<'PY'
import os
p = os.environ["STR_C"]
s = open(p).read()
old = """char *strcpy(char *dst, const char *src) {
  char *d = dst;
  while ((*d++ = *src++) != '\\0') {
  }
  return dst;
}"""
new = """char *strcpy(char *dst, const char *src) {
  char *d = dst;
  while (*src != '\\0') {
    *d++ = *src++;
  }
  return dst;
}"""
assert old in s, "M1 pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
run_mut "M1: strcpy omits trailing NUL"

# M2: signed char comparison in strcmp (breaks 0x80 > 0x7f)
STR_C="$STR_C" python3 - <<'PY'
import os
p = os.environ["STR_C"]
s = open(p).read()
old = "const unsigned char *p1 = (const unsigned char *)s1;\n  const unsigned char *p2 = (const unsigned char *)s2;"
new = "const signed char *p1 = (const signed char *)s1;\n  const signed char *p2 = (const signed char *)s2;"
assert old in s, "M2 pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
run_mut "M2: strcmp uses signed char (0x80 < 0x7f)"

# M3: reverse memmove overlap direction when d > s
STR_C="$STR_C" python3 - <<'PY'
import os
p = os.environ["STR_C"]
s = open(p).read()
old = "if (d < s) {"
new = "if (1) {"
assert old in s, "M3 pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
run_mut "M3: memmove copies forward on d > s overlap"

# M4: corrupt sprintf return length (+1)
STDIO_C="$STDIO_C" python3 - <<'PY'
import os
p = os.environ["STDIO_C"]
s = open(p).read()
old = "  int r = format_core(emit_buf, &ctx, fmt, ap);\n  out[ctx.written] = '\\0';\n  return r;"
new = "  int r = format_core(emit_buf, &ctx, fmt, ap);\n  out[ctx.written] = '\\0';\n  return r + 1;"
assert old in s, "M4 pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
run_mut "M4: sprintf returns length+1"

# M5: break INT_MIN formatting (off-by-one magnitude)
STDIO_C="$STDIO_C" python3 - <<'PY'
import os
p = os.environ["STDIO_C"]
s = open(p).read()
old = "uval = 0ULL - (unsigned long long)sval;"
new = "uval = (unsigned long long)(-(sval + 1));"
assert old in s, "M5 pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
run_mut "M5: stdio INT_MIN magnitude off-by-one"

# M6: verify same sprintf mutation is caught under ARCH=native USE_KLIB=1
STDIO_C="$STDIO_C" python3 - <<'PY'
import os
p = os.environ["STDIO_C"]
s = open(p).read()
old = "  int r = format_core(emit_buf, &ctx, fmt, ap);\n  out[ctx.written] = '\\0';\n  return r;"
new = "  int r = format_core(emit_buf, &ctx, fmt, ap);\n  out[ctx.written] = '\\0';\n  return r + 1;"
assert old in s, "M6 pattern not found"
open(p, "w").write(s.replace(old, new, 1))
PY
rm -rf "$AM_DIR/klib/build" "$SCRIPT_DIR/build"
set +e
timeout 30 make -s -C "$SCRIPT_DIR" ARCH=native USE_KLIB=1 run > "$BK/native-mut.log" 2>&1
nrc=$?
set -e
cp "$BK/stdio.c" "$STDIO_C"
if [ "$nrc" -ne 0 ] && [ "$nrc" -lt 128 ]; then
  OK=$((OK + 1))
  printf '  [OK]  M6: native self-klib catches sprintf length+1 (rc=%d)\n' "$nrc"
else
  BAD=$((BAD + 1))
  printf '  [BAD] M6: native self-klib did NOT catch sprintf length+1 (rc=%d)\n' "$nrc"
fi

echo "=== D5 MUTATION SUMMARY: $OK OK / $BAD BAD ==="
test "$BAD" -eq 0
