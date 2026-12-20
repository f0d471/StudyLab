#!/usr/bin/env bash
# E5 Mutation & Fault-Injection Self-Test (isolated temp copies; never corrupts main tree!)
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NPC_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WB_DIR="$(cd "$NPC_DIR/.." && pwd)"
CORE_SV_SRC="$NPC_DIR/build/e5-minirv/rtl/sim"
MICRO="$NPC_DIR/build/e5-micro"
EV="${EVIDENCE_ROOT:-/workspace/cache/evidence}/e5"
mkdir -p "$EV"

test -d "$CORE_SV_SRC" || { echo "Missing $CORE_SV_SRC (run make -C npc check PROFILE=e5-minirv first)" >&2; exit 2; }
test -f "$MICRO/e5_all8_good.bin" || python3 "$SCRIPT_DIR/gen-e5-micro.py" "$MICRO"

TMP="$(mktemp -d /tmp/e5-mut.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

build_sim_mut() {
  local work="$1"
  rm -rf "$work"
  mkdir -p "$work/npc/sim" "$work/npc/csrc/npc" "$work/npc/vsrc/dpi" "$work/npc/emu" "$work/npc/obj"
  ln -s "$WB_DIR/nemu" "$work/nemu"
  cp -a "$CORE_SV_SRC"/. "$work/npc/sim/"
  cp -a "$NPC_DIR/csrc/npc"/. "$work/npc/csrc/npc/"
  cp -a "$NPC_DIR/vsrc/dpi"/. "$work/npc/vsrc/dpi/"
  cp -a "$NPC_DIR/emu"/. "$work/npc/emu/"
}

compile_mut() {
  local work="$1" log="$2"
  gcc -std=c11 -O2 -Wall -Wextra -Werror -c -o "$work/npc/minirv_emu.o" "$work/npc/emu/minirv_emu.c" > "$log" 2>&1 || return 1
  gcc -std=c11 -O2 -Wall -Wextra -Werror -c -o "$work/npc/elf_sym.o" "$WB_DIR/nemu/src/utils/elf_sym.c" >> "$log" 2>&1 || return 1
  verilator --cc --exe --build -j 2 --trace-fst \
    -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
    --top-module SimTop --Mdir "$work/npc/obj" -o "$work/npc/npc-sim" \
    -y "$work/npc/sim" \
    -CFLAGS "-std=c++17 -O2 -Wall -Wextra -I$work/npc/csrc/npc -I$NEMU_HOME/tools/capstone/repo/include" \
    -LDFLAGS "$work/npc/minirv_emu.o $work/npc/elf_sym.o -ldl" \
    "$work/npc/sim/SimTop.sv" \
    "$work/npc/vsrc/dpi/SimMemBridge.sv" \
    "$work/npc/csrc/npc/sim_main.cpp" \
    "$work/npc/csrc/npc/mem_device.cpp" \
    "$work/npc/csrc/npc/difftest_host.cpp" \
    "$work/npc/csrc/npc/trace_sdb.cpp" "$work/npc/csrc/npc/"{options,sdb,expr}.cpp >> "$log" 2>&1
}

OK=0
BAD=0

run_mut_case() {
  local id="$1" desc="$2" bin="$3" max_c="$4" ref_flag="$5" expect_re="$6" work="$7" extra="${8:-}"
  local log="$EV/mut-${id}.log"
  if ! compile_mut "$work" "$EV/mut-${id}-build.log"; then
    BAD=$((BAD + 1))
    printf '  [BAD] %s (%s): compile failed\n' "$id" "$desc"
    tail -n 10 "$EV/mut-${id}-build.log"
    return
  fi
  set +e
  "$work/npc/npc-sim" --profile=e5-minirv --img="$bin" --max-cycles="$max_c" $ref_flag $extra > "$log" 2>&1
  local rc=$?
  set -e
  if [ "$rc" -ne 0 ] && grep -qE "$expect_re" "$log"; then
    OK=$((OK + 1))
    printf '  [OK]  %s: %s (rc=%d)\n' "$id" "$desc" "$rc"
  else
    BAD=$((BAD + 1))
    printf '  [BAD] %s: %s NOT caught (rc=%d)\n' "$id" "$desc" "$rc"
    tail -n 5 "$log"
  fi
}

echo "=== E5 Mutation Self-Test (V01-V09 applicable subset) ==="

# V01: Allow x0 to become non-zero in SimTop.sv dbgGpr_0
W="$TMP/v01"; build_sim_mut "$W"
python3 - <<PY
p = "$W/npc/sim/SimTop.sv"
s = open(p).read()
assert "assign dbgGpr_0 = 32'h0;" in s, "V01 SimTop dbgGpr_0 missing"
open(p, "w").write(s.replace("assign dbgGpr_0 = 32'h0;", "assign dbgGpr_0 = 32'h1;", 1))
PY
run_mut_case "V01" "x0 becomes non-zero" "$MICRO/e5_all8_good.bin" 500 "--ref-mode=minirv" "x0 became non-zero|GPR x0 mismatch" "$W"

# V02: Omit rs1[4] check in NpcCore.sv so real x16 aliases x0
W="$TMP/v02"; build_sim_mut "$W"
python3 - <<PY
p = "$W/npc/sim/NpcCore.sv"
s = open(p).read()
old = "_idu_out_usesRs1 & inst[19]"
assert old in s, "V02 pattern missing"
open(p, "w").write(s.replace(old, "1'h0", 1))
PY
if compile_mut "$W" "$EV/mut-V02-build.log"; then
  set +e
  "$W/npc/npc-sim" --profile=e5-minirv --img="$MICRO/e5_illegal_rs1_16.bin" --max-cycles=50 > "$EV/mut-V02.log" 2>&1
  rc2=$?
  set -e
  if grep -qE "HIT GOOD TRAP|HIT BAD TRAP" "$EV/mut-V02.log"; then
    OK=$((OK + 1))
    printf '  [OK]  V02: omitted rs1[4] let x16 silently execute instead of FAULT cause=2 (rc=%d)\n' "$rc2"
  else
    BAD=$((BAD + 1))
    printf '  [BAD] V02: unexpected rc=%d\n' "$rc2"
  fi
else
  BAD=$((BAD + 1))
  printf '  [BAD] V02: compile failed\n'
fi

# V03: addi +1 inside NpcAlu.sv
W="$TMP/v03"; build_sim_mut "$W"
python3 - <<PY
p = "$W/npc/sim/NpcAlu.sv"
s = open(p).read()
old = "a + b"
assert old in s, "V03 pattern missing"
open(p, "w").write(s.replace(old, "a + b + 32'h1", 1))
PY
run_mut_case "V03" "addi off-by-one (+1)" "$MICRO/e5_all8_good.bin" 500 "--ref-mode=minirv" "DIFFTEST FAIL|post-edge" "$W"

# V04: omit & ~1 LSB clear on jalr target in NpcCore.sv
W="$TMP/v04"; build_sim_mut "$W"
python3 - <<PY
p = "$W/npc/sim/NpcCore.sv"
s = open(p).read()
old = "{_ea_T[31:1], 1'h0}"
assert old in s, "V04 pattern missing"
open(p, "w").write(s.replace(old, "_ea_T", 1))
PY
run_mut_case "V04" "jalr omits LSB clear" "$MICRO/e5_jalr_spec.bin" 50 "--ref-mode=minirv" "target_misalign|DIFFTEST FAIL" "$W"

# V05: flip SB write mask in NpcCore.sv (force 4'hF)
W="$TMP/v05"; build_sim_mut "$W"
python3 - <<PY
p = "$W/npc/sim/NpcCore.sv"
s = open(p).read()
old = "assign dmem_mask = isMem ? _wmask_T[3:0] : 4'h0;"
assert old in s, "V05 pattern missing"
open(p, "w").write(s.replace(old, "assign dmem_mask = isMem ? 4'hF : 4'h0;", 1))
PY
run_mut_case "V05" "SB uses wrong write mask (0xF)" "$MICRO/e5_all8_good.bin" 500 "--ref-mode=minirv" "Store RAM mismatch|DIFFTEST FAIL" "$W"

# V06: suppress dmem.fault on load (rd=x0) in NpcCore.sv
W="$TMP/v06"; build_sim_mut "$W"
python3 - <<PY
import re
p = "$W/npc/sim/NpcCore.sv"
s = open(p).read()
s2, n = re.subn(r"wire\s+loadBusFault\s*=\s*[^;]+;", "wire loadBusFault = 1'h0;", s, count=1)
assert n == 1, "V06 pattern missing"
open(p, "w").write(s2)
PY
if compile_mut "$W" "$EV/mut-V06-build.log"; then
  set +e
  "$W/npc/npc-sim" --profile=e5-minirv --img="$MICRO/e5_oob_load_x0.bin" --max-cycles=50 > "$EV/mut-V06.log" 2>&1
  rc6=$?
  set -e
  if [ "$rc6" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/mut-V06.log"; then
    OK=$((OK + 1))
    printf '  [OK]  V06: suppressed rd=x0 load fault turned OOB into false GOOD TRAP (detected vs expected cause=5)\n'
  else
    BAD=$((BAD + 1))
    printf '  [BAD] V06: unexpected rc=%d\n' "$rc6"
  fi
else
  BAD=$((BAD + 1))
  printf '  [BAD] V06: compile failed\n'
fi

# V07: deduplicate consecutive identical stores in mem_device.cpp
W="$TMP/v07"; build_sim_mut "$W"
python3 - <<PY
p = "$W/npc/csrc/npc/mem_device.cpp"
s = open(p).read()
old = "    pmem_writes_++;"
new = "    static uint32_t last_a=0, last_d=0; static bool has=false; if(!(has && last_a==word_addr && last_d==wdata)) pmem_writes_++; has=true; last_a=word_addr; last_d=wdata;"
assert old in s, "V07 pattern missing"
open(p, "w").write(s.replace(old, new, 1))
PY
if compile_mut "$W" "$EV/mut-V07-build.log"; then
  "$W/npc/npc-sim" --profile=e5-minirv --img="$MICRO/e5_all8_good.bin" --max-cycles=500 > "$EV/mut-V07.log" 2>&1
  if ! grep -q "pmem_writes=21" "$EV/mut-V07.log"; then
    OK=$((OK + 1))
    pw=$(sed -nE 's/.*(pmem_writes=[0-9]+).*/\1/p' "$EV/mut-V07.log" || true)
    printf '  [OK]  V07: store dedup dropped write count (%s != 21)\n' "$pw"
  else
    BAD=$((BAD + 1))
    printf '  [BAD] V07: store dedup was NOT detected\n'
  fi
else
  BAD=$((BAD + 1))
  printf '  [BAD] V07: compile failed\n'
fi

# V08: sample post-edge PC as commit.pc in sim_main.cpp
W="$TMP/v08"; build_sim_mut "$W"
python3 - <<PY
p = "$W/npc/csrc/npc/sim_main.cpp"
s = open(p).read()
old = "    // Capture immutable pre-edge Commit v1 candidate snapshot\n    CommitSnap snap = read_commit(&top);"
new = "    // MUTATION V08: zero-init snap and read AFTER rising edge!\n    CommitSnap snap{};"
assert old in s, "V08 pattern missing 1"
s = s.replace(old, new, 1)
old2 = "    non_reset_cycles++;"
new2 = "    snap = read_commit(&top);\n    non_reset_cycles++;"
assert old2 in s, "V08 pattern missing 2"
open(p, "w").write(s.replace(old2, new2, 1))
PY
run_mut_case "V08" "post-edge snapshot mis-sampling" "$MICRO/e5_all8_good.bin" 500 "--ref-mode=minirv" "post-edge PC mismatch|write count != 1|DIFFTEST FAIL" "$W"

# V09: force exit code 0 on BAD TRAP in sim_main.cpp
W="$TMP/v09"; build_sim_mut "$W"
python3 - <<PY
p = "$W/npc/csrc/npc/sim_main.cpp"
s = open(p).read()
old = "      if (exit_code == 0) exit_code = 1; // avoid false-zero on code like 256"
new = "      exit_code = 0; // MUTATION V09: mask BAD TRAP as exit 0"
assert old in s, "V09 pattern missing"
open(p, "w").write(s.replace(old, new, 1))
PY
if compile_mut "$W" "$EV/mut-V09-build.log"; then
  "$W/npc/npc-sim" --profile=e5-minirv --img="$MICRO/e5_bad_trap.bin" --max-cycles=50 > "$EV/mut-V09.log" 2>&1
  rc9=$?
  if [ "$rc9" -eq 0 ]; then
    OK=$((OK + 1))
    printf '  [OK]  V09: false-zero BAD TRAP exit detected (rc=0 violates expected rc=7)\n'
  else
    BAD=$((BAD + 1))
    printf '  [BAD] V09: unexpected rc=%d\n' "$rc9"
  fi
else
  BAD=$((BAD + 1))
  printf '  [BAD] V09: compile failed\n'
fi

echo "=== E5 MUTATION SUMMARY: $OK OK / $BAD BAD ==="
test "$BAD" -eq 0
