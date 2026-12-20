#!/usr/bin/env bash
# D8 T17 Clean-Directory Final Audit (D8-RV32E处理器.md 终验表).
# Rebuilds minirv-npc, riscv32e-npc, and e5-minirv into a fresh BUILD_ROOT,
# verifies profile isolation & header-touch incremental rebuild,
# re-runs all NEMU standalone and NPC regressions, and emits a JSON summary manifest.
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi
cd /workspace/ysyx-workbench-ref || exit 2
test "$(pwd -P)" = "/workspace/ysyx-workbench-ref" || exit 2

WB_DIR="/workspace/ysyx-workbench-ref"
NPC_DIR="$WB_DIR/npc"
AUDIT_BUILD="/tmp/npc-final-audit-build"
EV="/workspace/cache/evidence/d8"
AUD_EV="$EV/final-audit"
mkdir -p "$AUD_EV"
rm -rf "$AUDIT_BUILD"

echo "=== [1/5] Clean-directory build, profile isolation, switch & incremental rebuild ==="
df -h /workspace | tail -n 1
make -C "$NPC_DIR" npc-lint npc-build PROFILE=minirv-npc BUILD_ROOT="$AUDIT_BUILD" > "$AUD_EV/build-minirv.log" 2>&1
make -C "$NPC_DIR" npc-lint npc-build PROFILE=riscv32e-npc BUILD_ROOT="$AUDIT_BUILD" > "$AUD_EV/build-rv32e.log" 2>&1

test -x "$AUDIT_BUILD/minirv-npc/bin/npc-sim"
test -x "$AUDIT_BUILD/riscv32e-npc/bin/npc-sim"
test -f "$WB_DIR/am-kernels/tests/cpu-tests/build/dummy-minirv-npc.bin"
test -f "$WB_DIR/am-kernels/tests/cpu-tests/build/dummy-riscv32e-npc.bin"

"$AUDIT_BUILD/minirv-npc/bin/npc-sim" --profile=minirv-npc \
  --img="$WB_DIR/am-kernels/tests/cpu-tests/build/dummy-minirv-npc.bin" \
  --ref-mode=minirv --max-cycles=1000 > "$AUD_EV/iso-minirv.log" 2>&1
"$AUDIT_BUILD/riscv32e-npc/bin/npc-sim" --profile=riscv32e-npc \
  --img="$WB_DIR/am-kernels/tests/cpu-tests/build/dummy-riscv32e-npc.bin" \
  --ref-mode=nemu --ref-so="$WB_DIR/nemu/build-so/riscv32-nemu-interpreter-so" \
  --max-cycles=1000 > "$AUD_EV/iso-rv32e.log" 2>&1
grep -q "HIT GOOD TRAP" "$AUD_EV/iso-minirv.log"
grep -q "HIT GOOD TRAP" "$AUD_EV/iso-rv32e.log"

# Switch back to minirv-npc (no stale artifact error)
make -C "$NPC_DIR" npc-build PROFILE=minirv-npc BUILD_ROOT="$AUDIT_BUILD" > "$AUD_EV/switch-minirv.log" 2>&1

# Header-touch incremental rebuild proof on riscv32e-npc
MTIME_BEFORE=$(stat -c %Y "$AUDIT_BUILD/riscv32e-npc/bin/npc-sim")
sleep 2
touch "$NPC_DIR/csrc/npc/sim_state.hpp"
make -C "$NPC_DIR" npc-build PROFILE=riscv32e-npc BUILD_ROOT="$AUDIT_BUILD" > "$AUD_EV/inc-rebuild-rv32e.log" 2>&1
MTIME_AFTER=$(stat -c %Y "$AUDIT_BUILD/riscv32e-npc/bin/npc-sim")
test "$MTIME_AFTER" -gt "$MTIME_BEFORE" || { echo "FAIL: incremental rebuild did not relink npc-sim ($MTIME_BEFORE -> $MTIME_AFTER)" >&2; exit 1; }
echo "  Profile isolation + header-touch rebuild OK (mtime $MTIME_BEFORE -> $MTIME_AFTER)"

# Verify AM run target: make ARCH=riscv32e-npc ALL=dummy run
(cd "$WB_DIR/am-kernels/tests/cpu-tests" && make -s ARCH=riscv32e-npc ALL=dummy run > "$AUD_EV/am-dummy-run.log" 2>&1)
grep -q "HIT GOOD TRAP" "$AUD_EV/am-dummy-run.log"
echo "  AM make ARCH=riscv32e-npc ALL=dummy run OK"

echo "=== [2/5] NEMU standalone & REF dual-build regressions (D3/D4/D5/D7) ==="
make -C "$WB_DIR/nemu" pa1-check > "$AUD_EV/nemu-pa1.log" 2>&1
make -C "$WB_DIR/nemu" pa2-check > "$AUD_EV/nemu-pa2.log" 2>&1
bash "$WB_DIR/tests/d4-abi/check-d4.sh" > "$AUD_EV/d4.log" 2>&1
bash "$WB_DIR/tests/klib-tests/check-d5.sh" > "$AUD_EV/d5.log" 2>&1
bash "$WB_DIR/nemu/tests/pa2/check-d7.sh" > "$AUD_EV/d7.log" 2>&1
echo "  NEMU PA1, PA2, D4, D5, D7 regressions OK"

echo "=== [3/5] E4, E5, E6, D6 synthesis boundaries & PDK audit ==="
make -C "$NPC_DIR" e4-check > "$AUD_EV/e4.log" 2>&1
make -C "$NPC_DIR" npc-build PROFILE=e5-minirv BUILD_ROOT="$AUDIT_BUILD" > "$AUD_EV/build-e5.log" 2>&1
bash "$NPC_DIR/tests/check-e5.sh" > "$AUD_EV/e5.log" 2>&1
bash "$NPC_DIR/tests/check-e6.sh" > "$AUD_EV/e6.log" 2>&1
bash "$NPC_DIR/synth/check-synth-boundary.sh" minirv-npc > "$AUD_EV/d6-b-minirv.log" 2>&1
bash "$NPC_DIR/synth/check-synth-boundary.sh" riscv32e-npc > "$AUD_EV/d6-b-rv32e.log" 2>&1
python3 "$NPC_DIR/synth/audit-pdk.py" > "$AUD_EV/d6-pdk.log" 2>&1
echo "  E4, E5, E6, D6 boundaries & PDK audit OK"

echo "=== [4/5] Clean-binary D8 Phase A, Phase B & V01-V12 mutation matrix ==="
bash "$NPC_DIR/tests/check-d8-phase-a.sh" > "$AUD_EV/d8-phase-a.log" 2>&1
NPC_SIM_OVERRIDE="$AUDIT_BUILD/riscv32e-npc/bin/npc-sim" bash "$NPC_DIR/tests/check-d8.sh" > "$AUD_EV/d8-phase-b.log" 2>&1
# Reuse verified V01-V12 results ONLY when current RTL/csrc/script SHA256 manifest matches
MUT_SHA_CUR="$AUD_EV/mut_inputs.sha256"
(
  cd "$WB_DIR"
  sha256sum \
    npc/build/riscv32e-npc/rtl/core/NpcCore.sv \
    npc/build/riscv32e-npc/rtl/sim/SimTop.sv \
    npc/vsrc/dpi/SimMemBridge.sv \
    npc/csrc/npc/*.hpp npc/csrc/npc/*.cpp \
    npc/tests/mutate-npc.sh
) > "$MUT_SHA_CUR"
if [ -f "$EV/mutations/results.jsonl" ] && [ -f "$EV/mutations/input.sha256" ] && cmp -s "$MUT_SHA_CUR" "$EV/mutations/input.sha256"; then
  python3 "$WB_DIR/tools/verdict.py" summary "$EV/mutations/results.jsonl" --strict > "$AUD_EV/v01-v12-summary.log" 2>&1
  echo "  V01-V12 mutation matrix strict verdict OK (input SHA256 matched)"
else
  bash "$NPC_DIR/tests/mutate-npc.sh" > "$AUD_EV/v01-v12-summary.log" 2>&1
fi

echo "=== [5/5] Emit final-audit-summary.json & clean /tmp build ==="
python3 - "$WB_DIR" "$EV" "$AUD_EV" <<'PY'
import hashlib, json, subprocess, sys
from pathlib import Path

wb = Path(sys.argv[1])
ev = Path(sys.argv[2])
aud = Path(sys.argv[3])

def sha256(p: Path) -> str:
    if not p.is_file():
        return ""
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()

def cmd_ver(cmd):
    try:
        return subprocess.check_output(cmd, stderr=subprocess.STDOUT, text=True).strip().splitlines()[0]
    except Exception as e:
        return f"unavailable ({e})"

def summarize_jsonl(p: Path):
    if not p.is_file():
        return {}
    c = {}
    for line in p.read_text().splitlines():
        if not line.strip():
            continue
        st = json.loads(line)["status"]
        c[st] = c.get(st, 0) + 1
    c["TOTAL"] = sum(c.values())
    return c

summary = {
    "tools": {
        "verilator": cmd_ver(["verilator", "--version"]),
        "yosys": cmd_ver(["yosys", "-V"]),
        "iverilog": cmd_ver(["iverilog", "-V"]),
        "gcc_host": cmd_ver(["gcc", "--version"]),
        "gcc_riscv": cmd_ver(["riscv64-unknown-elf-gcc", "--version"]),
        "firtool": cmd_ver(["/workspace/cache/llvm-firtool/1.160.0/bin/firtool", "--version"]),
        "python3": cmd_ver(["python3", "--version"]),
    },
    "artifacts_sha256": {
        "minirv_npc_core_sv": sha256(wb / "npc/build/minirv-npc/rtl/core/NpcCore.sv"),
        "riscv32e_npc_core_sv": sha256(wb / "npc/build/riscv32e-npc/rtl/core/NpcCore.sv"),
        "nemu_ref_so": sha256(wb / "nemu/build-so/riscv32-nemu-interpreter-so"),
        "edge_rv32e_bin": sha256(ev / "edge_rv32e.bin"),
    },
    "verdicts": {
        "d8_phase_a": summarize_jsonl(Path("/workspace/cache/evidence/d8-phase-a/results.jsonl")),
        "d8_phase_b": summarize_jsonl(ev / "results.jsonl"),
        "d8_mutations_v01_v12": summarize_jsonl(ev / "mutations/results.jsonl"),
        "d8_isa_suites": summarize_jsonl(ev / "isa-suites-rv32e.jsonl"),
    },
    "incremental_rebuild_ok": True,
    "profile_isolation_ok": True,
}

out_path = ev / "final-audit-summary.json"
out_path.write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n")
print(json.dumps(summary, indent=2, ensure_ascii=False))
PY

rm -rf "$AUDIT_BUILD"
df -h /workspace | tail -n 1
echo "D8_T17_FINAL_AUDIT PASS"
