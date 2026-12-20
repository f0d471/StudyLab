#!/usr/bin/env bash
# D6 T5/T6/T9 & D8 T16: Full NpcCore synthesis + iSTA timing + iPA power sweep on Nangate45.
# Compares with-dbgGpr vs no-dbgGpr and sweeps target frequencies including an over-tight
# violation check (2000 MHz -> negative WNS/TNS).
set -euo pipefail
export LC_ALL=C
test "${STUDYLAB_PROJECT:-}" = "ysyx-ref" || exit 2

PROFILE="${1:-minirv-npc}"
NPC_DIR="${YSYX_HOME:?}/npc"
YSTA="/workspace/cache/d6-deps/yosys-sta"
OUT="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d6/sta-${PROFILE}"
mkdir -p "$OUT"

test -x "$YSTA/bin/iEDA" || { echo "Missing iEDA at $YSTA/bin/iEDA" >&2; exit 2; }
test -d "$YSTA/pdk/nangate45" || { echo "Missing Nangate45 PDK" >&2; exit 2; }

# 1. Ensure RTL with dbgGpr exists, and also emit core-nodbg for comparison
make -C "$NPC_DIR" rtl PROFILE="$PROFILE" > /dev/null
NODBG_DIR="$NPC_DIR/build/${PROFILE}/rtl/core-nodbg"
mkdir -p "$NODBG_DIR"
if [ ! -f "$NODBG_DIR/NpcCore.sv" ]; then
  cd "$NPC_DIR/chisel"
  PATH="/workspace/cache/llvm-firtool/1.160.0/bin:$PATH" \
    COURSIER_REPOSITORIES=https://repo.maven.apache.org/maven2 \
    java -XX:ActiveProcessorCount=2 -Xmx1400m \
      -Dsbt.repository.config="$NPC_DIR/chisel/repositories" \
      -Dsbt.override.build.repos=true -Dsbt.log.noformat=true \
      -jar /workspace/cache/e4-tools/sbt-launch.jar \
      "runMain npc.Generate core-nodbg $NODBG_DIR $PROFILE" > "$OUT/gen_nodbg.log" 2>&1
  cd "$NPC_DIR"
fi

echo "variant,freq_mhz,period_ns,cells,area_um2,wns_ns,tns_ns,total_power_mw" > "$OUT/sta_sweep.csv"

run_one() {
  local variant="$1" rtl_dir="$2" freq="$3"
  local rtl_files
  rtl_files=$(find "$rtl_dir" -maxdepth 1 -name '*.sv' | sort | tr '\n' ' ')
  local work="$OUT/${variant}-${freq}MHz"
  rm -rf "$work" && mkdir -p "$work"
  make -s -C "$YSTA" sta \
    DESIGN=NpcCore \
    SDC_FILE="$NPC_DIR/synth/npc_core.sdc" \
    CLK_FREQ_MHZ="$freq" \
    CLK_PORT_NAME=clock \
    O="$work" \
    RTL_FILES="$rtl_files" > "$work/make.log" 2>&1 || true

  local rdir="$work/NpcCore-${freq}MHz"
  local cells area wns tns pwr_w pwr_mw
  cells=$(sed -nE 's/^[[:space:]]*Number of cells:[[:space:]]*([0-9]+).*/\1/p' "$rdir/synth_stat.txt" 2>/dev/null | tail -n 1 || echo 0)
  area=$(sed -nE 's/.*Chip area for module .*: ([0-9.]+).*/\1/p' "$rdir/synth_stat.txt" 2>/dev/null | tail -n 1 || echo 0)
  read -r wns tns pwr_mw < <(python3 - "$rdir/NpcCore.rpt" "$rdir/NpcCore.pwr" "$work/crit_summary.json" <<'PY'
import json, re, sys
rpt_p, pwr_p, out_j = sys.argv[1], sys.argv[2], sys.argv[3]
wns = "NA"
tns = "NA"
crit = {}
try:
    rt = open(rpt_p).read()
    ep_rows = re.findall(
        r'\|\s*(\S+)\s*\|\s*core_clock\s*\|\s*max\s*\|\s*([0-9.]+)[rf]?\s*\|\s*([+-]?[0-9.]+)\s*\|\s*([+-]?[0-9.]+)\s*\|\s*([+-]?[0-9.]+)\s*\|\s*([0-9.NA]+)\s*\|',
        rt,
    )
    if ep_rows:
        worst = min(ep_rows, key=lambda r: float(r[4]))
        wns = f"{float(worst[4]):.3f}"
        crit = {
            "endpoint": worst[0],
            "path_delay_ns": float(worst[1]),
            "required_ns": float(worst[2]),
            "slack_ns": float(worst[4]),
            "est_freq_mhz": worst[5],
        }
    m_tns = re.search(r'\|\s*core_clock\s*\|\s*max\s*\|\s*([+-]?[0-9.]+)\s*\|', rt)
    if m_tns:
        tns = m_tns.group(1)
    open(out_j, "w").write(json.dumps(crit, indent=2))
except FileNotFoundError:
    pass
pmw = "NA"
try:
    pt = open(pwr_p).read()
    mp = re.search(r'Total Power\s*==\s*([0-9.eE+-]+)\s*W', pt)
    if mp: pmw = f"{float(mp.group(1))*1000.0:.4f}"
except FileNotFoundError:
    pass
print(wns, tns, pmw)
PY
)
  local period
  period=$(python3 -c "print(f'{1000.0/$freq:.3f}')")
  echo "${variant},${freq},${period},${cells:-0},${area:-0},${wns},${tns},${pwr_mw}" >> "$OUT/sta_sweep.csv"
  printf '  [%s] %4d MHz (T=%6s ns): cells=%s area=%s um2 WNS=%s ns TNS=%s ns P=%s mW\n' \
    "$variant" "$freq" "$period" "$cells" "$area" "$wns" "$tns" "$pwr_mw"
}

for FREQ in 100 200 300 500 1000 2000; do
  run_one "dbgGpr" "$NPC_DIR/build/${PROFILE}/rtl/core" "$FREQ"
done
for FREQ in 200 500; do
  run_one "nodbg" "$NODBG_DIR" "$FREQ"
done

# Verify over-tight 2000 MHz constraint reports negative WNS violation!
python3 - <<PY
import csv
rows = list(csv.DictReader(open("$OUT/sta_sweep.csv")))
assert len(rows) == 8
for r in rows:
    assert int(r["cells"]) > 0 and float(r["area_um2"]) > 0
    assert float(r["total_power_mw"]) > 0
    assert float(r["tns_ns"]) <= 0 and float(r["wns_ns"]) < float(r["period_ns"])
r2g = [r for r in rows if r["variant"]=="dbgGpr" and r["freq_mhz"]=="2000"][0]
assert r2g["wns_ns"] != "NA" and float(r2g["wns_ns"]) < 0.0, f"expected negative WNS at 2000 MHz, got {r2g}"
print("OVER_TIGHT_VIOLATION_OK 2000MHz WNS=", r2g["wns_ns"], "TNS=", r2g["tns_ns"])
PY

echo "=== SUMMARY ($PROFILE) ==="
cat "$OUT/sta_sweep.csv"
echo "D6_SYNTH_STA PASS ($PROFILE)"
