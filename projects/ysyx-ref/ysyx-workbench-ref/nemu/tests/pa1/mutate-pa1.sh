#!/usr/bin/env bash
# Negative-Injection (Mutation) Verification for PA1 Check Suite
# Proves that check-pa1.sh catches classic PA1 bugs and Kconfig toggles work cleanly.

set -u

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT is '${STUDYLAB_PROJECT:-unset}', expected 'ysyx-ref'" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NEMU_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$NEMU_DIR" || exit 1

BK_DIR="$(mktemp -d /tmp/nemu-pa1-mut-bk.XXXXXX)"
cp src/monitor/sdb/sdb.c "$BK_DIR/sdb.c"
cp src/monitor/sdb/expr.c "$BK_DIR/expr.c"
cp src/monitor/sdb/watchpoint.c "$BK_DIR/watchpoint.c"
cp src/cpu/cpu-exec.c "$BK_DIR/cpu-exec.c"
cp .config "$BK_DIR/.config"

restore_all() {
  cp "$BK_DIR/sdb.c" src/monitor/sdb/sdb.c
  cp "$BK_DIR/expr.c" src/monitor/sdb/expr.c
  cp "$BK_DIR/watchpoint.c" src/monitor/sdb/watchpoint.c
  cp "$BK_DIR/cpu-exec.c" src/cpu/cpu-exec.c
  cp "$BK_DIR/.config" .config
  ./tools/kconfig/build/conf -s --syncconfig Kconfig >/dev/null 2>&1 || true
  make -s -j2 >/dev/null 2>&1 || true
  rm -rf "$BK_DIR"
}
trap restore_all EXIT INT TERM

OK=0
BAD=0

expect_red() {
  local name="$1"
  local stage="$2"
  if bash "$SCRIPT_DIR/check-pa1.sh" "$stage" > "$BK_DIR/mut.log" 2>&1; then
    BAD=$((BAD + 1))
    printf '  [BAD]  %s (check-pa1.sh %s unexpectedly PASSED!)\n' "$name" "$stage"
  else
    OK=$((OK + 1))
    printf '  [OK]   %s -> caught by stage %s\n' "$name" "$stage"
  fi
}

echo "=== PA1 Mutation & Kconfig Toggle Verification ==="

# M1: Remove NEMU_QUIT in cmd_q
sed -i 's/nemu_state.state = NEMU_QUIT;//' src/monitor/sdb/sdb.c
expect_red "M1: Omit NEMU_QUIT in cmd_q" "t1"
cp "$BK_DIR/sdb.c" src/monitor/sdb/sdb.c

# M2: Break left-associativity (make '-' and '/' right-associative)
sed -i 's/(prec == best_prec && prec <= 4)/false/' src/monitor/sdb/expr.c
expect_red "M2: Right-associative binary '-' and '/'" "t3"
cp "$BK_DIR/expr.c" src/monitor/sdb/expr.c

# M3: Classic sibling-parentheses bug ((1+2)*(3+4) treated as wrapped)
sed -i 's/if (i < q && depth == 0)/if (false)/' src/monitor/sdb/expr.c
expect_red "M3: Naive outer-parentheses check on (1+2)*(3+4)" "t3"
cp "$BK_DIR/expr.c" src/monitor/sdb/expr.c

# M4: Disable watchpoint check hook in trace_and_difftest
sed -i 's/wp_difftest_check(dnpc)/false/' src/cpu/cpu-exec.c
expect_red "M4: Bypass wp_difftest_check in cpu-exec.c" "t6"
cp "$BK_DIR/cpu-exec.c" src/cpu/cpu-exec.c

# M5: Break watchpoint free-list recycling (make free_wp a no-op)
sed -i 's/if (wp == NULL) {/if (true) {/' src/monitor/sdb/watchpoint.c
expect_red "M5: Break watchpoint free_wp pool recycling" "t6"
cp "$BK_DIR/watchpoint.c" src/monitor/sdb/watchpoint.c

# M6: Verify CONFIG_WATCHPOINT=n via Kconfig builds cleanly and disables watchpoint stops
sed -i 's/^CONFIG_WATCHPOINT=y/# CONFIG_WATCHPOINT is not set/' .config
./tools/kconfig/build/conf -s --syncconfig Kconfig
if make -s -j2 && ! bash "$SCRIPT_DIR/check-pa1.sh" t6 > "$BK_DIR/kcfg.log" 2>&1; then
  OK=$((OK + 1))
  printf '  [OK]   M6: CONFIG_WATCHPOINT=n builds cleanly and skips watchpoint stops\n'
else
  BAD=$((BAD + 1))
  printf '  [BAD]  M6: CONFIG_WATCHPOINT=n toggle failed\n'
fi

printf '\nMutation Summary: %d OK / %d BAD\n' "$OK" "$BAD"
[ "$BAD" -eq 0 ]
