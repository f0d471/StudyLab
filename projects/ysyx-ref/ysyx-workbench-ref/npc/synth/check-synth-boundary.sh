#!/usr/bin/env bash
# D6 T2 (V12): Synthesis boundary audit for pure NpcCore + 3 negative mutations.
set -euo pipefail
export LC_ALL=C
test "${STUDYLAB_PROJECT:-}" = "ysyx-ref" || exit 2

PROFILE="${1:-minirv-npc}"
RTL_DIR="${2:-/workspace/ysyx-workbench-ref/npc/build/${PROFILE}/rtl/core}"
SIM_DIR="${3:-/workspace/ysyx-workbench-ref/npc/build/${PROFILE}/rtl/sim}"
OUT="${4:-/workspace/cache/evidence/d6/t2-${PROFILE}}"
mkdir -p "$OUT"

test -f "$RTL_DIR/NpcCore.sv" || { echo "Missing $RTL_DIR/NpcCore.sv" >&2; exit 2; }
SV_LIST=$(find "$RTL_DIR" -maxdepth 1 -name '*.sv' | sort | tr '\n' ' ')

check_top() {
  local top="$1" files="$2" log="$3"
  local ys="$OUT/check_${top}.ys"
  cat > "$ys" <<EOF
read_verilog -sv $files
hierarchy -check -top $top
flatten
proc
opt
check -assert
scc -expect 0
stat -width
EOF
  yosys -q -l "$log" -s "$ys" || return 1
  # Reject inferred latches, DPI calls, or unresolved blackboxes
  if grep -qE '\$dlatch|\$_DLATCH_|SimMemBridge|dpi' "$log"; then
    echo "BOUNDARY FAIL: latch/DPI/SimMemBridge found in $log" >&2
    return 1
  fi
  return 0
}

echo "=== [1] Clean NpcCore ($PROFILE) synthesis boundary ==="
check_top NpcCore "$SV_LIST" "$OUT/npccore_check.log"
# Compute exact FF bit count after techmap (32 PC + 480 RegFile = 512)
cat > "$OUT/ff_count.ys" <<EOF
read_verilog -sv $SV_LIST
hierarchy -check -top NpcCore
flatten; proc; opt; techmap; opt
stat
EOF
yosys -q -l "$OUT/ff_count.log" -s "$OUT/ff_count.ys"
FF_COUNT=$(python3 - "$OUT" <<'PY'
import re, sys
t = open(sys.argv[1] + "/ff_count.log").read()
sec = t.split("Printing statistics.")[-1]
bits = sum(int(m.group(1)) for m in re.finditer(r'\$_S?DFF[A-Z0-9_]*_\s+(\d+)', sec))
print(bits)
PY
)
echo "  NpcCore FF bits (exact post-techmap): $FF_COUNT (32 PC + 15x32 RegFile; x0 const-folded)"
test "$FF_COUNT" -eq 512 || { echo "FAIL: expected 512 FFs, got $FF_COUNT" >&2; exit 1; }
grep -E "Number of cells:|\$_S?DFF" "$OUT/ff_count.log" | tail -n 10

echo "=== [2] Negative Mutation A: Inferred Latch ==="
TMP_A="$(mktemp -d /tmp/d6-mut-a-XXXXXX)"
cat > "$TMP_A/bad_latch.sv" <<'EOF'
module bad_latch(input wire en, input wire d, output reg q);
  always @(*) begin
    if (en) q = d;
  end
endmodule
EOF
set +e
check_top bad_latch "$TMP_A/bad_latch.sv" "$OUT/mut_a_latch.log" > "$OUT/mut_a_out.log" 2>&1
rc_a=$?
set -e
rm -rf "$TMP_A"
test "$rc_a" -ne 0 || { echo "FAIL: latch mutation was NOT caught!" >&2; exit 1; }
echo "  [EXPECTED_FAIL] latch mutation caught (rc=$rc_a)"

echo "=== [3] Negative Mutation B: Combinational Loop ==="
TMP_B="$(mktemp -d /tmp/d6-mut-b-XXXXXX)"
cat > "$TMP_B/bad_loop.sv" <<'EOF'
module bad_loop(input wire a, output wire y);
  wire x, z;
  assign x = ~(z & a);
  assign z = ~x;
  assign y = z;
endmodule
EOF
set +e
check_top bad_loop "$TMP_B/bad_loop.sv" "$OUT/mut_b_loop.log" > "$OUT/mut_b_out.log" 2>&1
rc_b=$?
set -e
rm -rf "$TMP_B"
test "$rc_b" -ne 0 || { echo "FAIL: comb-loop mutation was NOT caught!" >&2; exit 1; }
echo "  [EXPECTED_FAIL] comb-loop mutation caught (rc=$rc_b)"

echo "=== [4] Negative Mutation C: SimTop with DPI SimMemBridge ==="
SIM_LIST=$(find "$SIM_DIR" -maxdepth 1 -name '*.sv' | sort | tr '\n' ' ')
set +e
check_top SimTop "$SIM_LIST /workspace/ysyx-workbench-ref/npc/vsrc/dpi/SimMemBridge.sv" "$OUT/mut_c_simtop.log" > "$OUT/mut_c_out.log" 2>&1
rc_c=$?
set -e
test "$rc_c" -ne 0 || { echo "FAIL: SimTop DPI mutation was NOT caught!" >&2; exit 1; }
echo "  [EXPECTED_FAIL] SimTop DPI boundary caught (rc=$rc_c)"

echo "D6_T2_BOUNDARY PASS ($PROFILE)"
