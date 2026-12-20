#!/usr/bin/env bash
# Complete V01-V12 Mutation Matrix on riscv32e-npc (NPC-代码与验证规范.md §4)
# Every mutation runs in an isolated /tmp copy and must be caught semantically
# (build failure rc=98, patch failure rc=99, or timeout rc=124 NEVER count as caught).
# Also proves master verdict turns RED when a fault escapes, then restores GREEN.
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi
cd ${YSYX_HOME:?} || exit 2

WB_DIR="${YSYX_HOME:?}"
NPC_DIR="$WB_DIR/npc"
NEMU_SO="$WB_DIR/nemu/build-so/riscv32-nemu-interpreter-so"
SIM="$NPC_DIR/build/riscv32e-npc/bin/npc-sim"
D8_EV="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d8"
EDGE_BIN="$D8_EV/edge_rv32e.bin"
HELLO_BIN="$WB_DIR/am-kernels/kernels/hello/build/hello-riscv32e-npc.bin"
WRONG_BIN="$WB_DIR/am-kernels/tests/cpu-tests/build/wrong-riscv32e-npc.bin"
EV="$D8_EV/mutations"
mkdir -p "$EV"
rm -f "$EV/results.jsonl"

test -x "$SIM" || { echo "Missing $SIM" >&2; exit 2; }
test -f "$EDGE_BIN" || { echo "Missing $EDGE_BIN (run check-d8.sh first)" >&2; exit 2; }
test -f "$HELLO_BIN" || { echo "Missing $HELLO_BIN (run check-d8.sh first)" >&2; exit 2; }
test -f "$NEMU_SO" || { echo "Missing $NEMU_SO" >&2; exit 2; }

OK=0
BAD=0
record() {
  local vid="$1" name="$2" status="$3" detail="$4" rc="$5" log="$6"
  local input="$EDGE_BIN"
  case "$vid/$name" in
    V02/v02a*) input="$D8_EV/neg_rd_x16.bin" ;;
    V06/v06a*) input="$D8_EV/neg_oob_load_x0.bin" ;;
    V06/v06b*) input="$EV/v06b_lh_nonzero.bin" ;;
    V07/*|V11/*) input="$HELLO_BIN" ;;
    V09/*) input="$WRONG_BIN" ;;
    V12/*) input="$NPC_DIR/build/riscv32e-npc/rtl/core/NpcCore.sv" ;;
  esac
  if [ "$status" = "EXPECTED_FAIL" ] || [ "$status" = "PASS" ]; then
    OK=$((OK + 1))
    printf '  [OK]  %-4s %-36s %s\n' "$vid" "$name" "$detail"
  else
    BAD=$((BAD + 1))
    printf '  [BAD] %-4s %-36s %s\n' "$vid" "$name" "$detail"
  fi
  python3 "$WB_DIR/tools/verdict.py" emit --out "$EV/results.jsonl" \
    --stage-task "D8/$vid" --source "npc/tests/mutate-npc.sh" --case "$name" \
    --profile "riscv32e-npc" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "mutation/$vid" --command "mutate-npc.sh" --image "$input" --expected "caught" \
    --observed "$detail" --exit-code "$rc" --reason "$detail" --status "$status" --log-path "$log"
}

prepare_mut_dir() {
  local mdir="$1"
  mkdir -p "$mdir/npc"
  ln -s "$WB_DIR/nemu" "$mdir/nemu"
  cp -r "$NPC_DIR/build/riscv32e-npc/rtl/sim" "$mdir/sim"
  cp "$NPC_DIR/vsrc/dpi/SimMemBridge.sv" "$mdir/SimMemBridge.sv"
  cp -r "$NPC_DIR/csrc" "$mdir/npc/csrc"
  cp -r "$NPC_DIR/emu" "$mdir/npc/emu"
}

build_mut_dir() {
  local mdir="$1" log="$2"
  verilator --cc --exe --build -j 2 --trace-fst \
    -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
    --top-module SimTop --Mdir "$mdir/obj_dir" -o "$mdir/npc-sim-mut" \
    -y "$mdir/sim" \
    -CFLAGS "-std=c++17 -O2 -I$mdir/npc/csrc/npc -I$WB_DIR/nemu/tools/capstone/repo/include" \
    -LDFLAGS "$NPC_DIR/build/riscv32e-npc/obj_c/minirv_emu.o $NPC_DIR/build/riscv32e-npc/obj_c/elf_sym.o -ldl" \
    "$mdir/sim/SimTop.sv" "$mdir/SimMemBridge.sv" \
    "$mdir/npc/csrc/npc/sim_main.cpp" "$mdir/npc/csrc/npc/mem_device.cpp" \
    "$mdir/npc/csrc/npc/difftest_host.cpp" "$mdir/npc/csrc/npc/trace_sdb.cpp" "$mdir/npc/csrc/npc/"{options,sdb,expr}.cpp > "$log" 2>&1
}

run_mut_expect_fail() {
  local vid="$1" name="$2" py_patch="$3" img="$4" extra_args="$5" exp_re="$6"
  local mdir
  mdir="$(mktemp -d /tmp/npc-mut-XXXXXX)"
  prepare_mut_dir "$mdir"
  if ! python3 -c "$py_patch" "$mdir" > "$EV/${name}.patch.log" 2>&1; then
    rm -rf "$mdir"
    record "$vid" "$name" "FAIL" "patch failed: $(tr '\n' ' ' < "$EV/${name}.patch.log")" 99 "$EV/${name}.patch.log"
    return
  fi
  if ! build_mut_dir "$mdir" "$EV/${name}.build.log"; then
    rm -rf "$mdir"
    record "$vid" "$name" "FAIL" "mutation build failed (cannot count as caught)" 98 "$EV/${name}.build.log"
    return
  fi
  set +e
  "$mdir/npc-sim-mut" --profile=riscv32e-npc --img="$img" $extra_args --max-cycles=5000 > "$EV/${name}.run.log" 2>&1
  local rc=$?
  set -e
  rm -rf "$mdir"
  if [ "$rc" -ne 0 ] && [ "$rc" -lt 124 ] && grep -qE "$exp_re" "$EV/${name}.run.log"; then
    record "$vid" "$name" "EXPECTED_FAIL" "$(grep -m1 -E "$exp_re" "$EV/${name}.run.log" | cut -c1-110)" "$rc" "$EV/${name}.run.log"
  else
    record "$vid" "$name" "FAIL" "not caught semantically (rc=$rc)" "$rc" "$EV/${name}.run.log"
  fi
}

echo "=== Running V01-V12 Mutation Matrix on riscv32e-npc ==="

# V01a: Allow write to x0 in both NpcCore realRdWrite and RegFile write/read hardwire
run_mut_expect_fail "V01" "v01a_allow_x0_write" '
import sys
from pathlib import Path
m = Path(sys.argv[1])
p1 = m / "sim/NpcCore.sv"
s1 = p1.read_text()
o1 = "(|(inst[10:7]))"
assert o1 in s1, "NpcCore x0 gate missing"
p1.write_text(s1.replace(o1, "1'\''h1", 1))
p2 = m / "sim/RegFile.sv"
s2 = p2.read_text()
for old, new in [
    ("if (_GEN_0 & ~_GEN)", "if (wen & ~_GEN)"),
    ("assign rdata1 = raddr1 == 4'\''h0 ? 32'\''h0 : casez_tmp;", "assign rdata1 = casez_tmp;"),
    ("assign rdata2 = raddr2 == 4'\''h0 ? 32'\''h0 : casez_tmp_0;", "assign rdata2 = casez_tmp_0;"),
]:
    assert old in s2, f"RegFile pattern missing: {old}"
    s2 = s2.replace(old, new, 1)
p2.write_text(s2)
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "illegal register write"

# V01b: Memory write during reset in SimMemBridge.sv
run_mut_expect_fail "V01" "v01b_write_during_reset" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "SimMemBridge.sv"
s = p.read_text()
old = "    if (!reset && dmem_valid && dmem_write && !dmem_fault) begin\n      npc_dmem_write(dmem_addr, dmem_wdata, {4'\''b0, dmem_mask}, cycle_id);\n    end"
new = "    if (reset) begin\n      npc_dmem_write(32'\''h80000000, 32'\''hffffffff, 8'\''h0f, cycle_id);\n    end else if (!reset && dmem_valid && dmem_write && !dmem_fault) begin\n      npc_dmem_write(dmem_addr, dmem_wdata, {4'\''b0, dmem_mask}, cycle_id);\n    end"
assert old in s, "SimMemBridge posedge write block missing"
p.write_text(s.replace(old, new, 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "memory write occurred during reset"

# V02a: Drop RV32E bit4 check -> clean neg_rd_x16_cause2 check catches mutant slipping past pc=0x80000000
{
  mdir="$(mktemp -d /tmp/npc-v02a-XXXXXX)"
  prepare_mut_dir "$mdir"
  python3 - "$mdir/sim/NpcCore.sv" <<'PY' > "$EV/v02a_drop_x16.patch.log" 2>&1
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
old = "(~_idu_out_legal | _idu_out_usesRs1 & inst[19] | _idu_out_usesRs2 & inst[24]\n       | _idu_out_writesRd & inst[11] | _idu_out_isEcall)"
assert old in s, "NpcCore illegalFault RV32E bit4 block missing"
p.write_text(s.replace(old, "(~_idu_out_legal | _idu_out_isEcall)", 1))
PY
  if ! build_mut_dir "$mdir" "$EV/v02a_drop_x16.build.log"; then
    rm -rf "$mdir"
    record "V02" "v02a_drop_x16_bit4_check" "FAIL" "build failed" 98 "$EV/v02a_drop_x16.build.log"
  else
    set +e
    "$mdir/npc-sim-mut" --profile=riscv32e-npc --img="$D8_EV/neg_rd_x16.bin" --max-cycles=5 > "$EV/v02a_drop_x16.run.log" 2>&1
    rc=$?
    set -e
    rm -rf "$mdir"
    if [ "$rc" -eq 3 ] && grep -q "FAULT cause=2 .* at pc = 0x80000004" "$EV/v02a_drop_x16.run.log"; then
      record "V02" "v02a_drop_x16_bit4_check" "EXPECTED_FAIL" "mutant let x16 slip past pc=0x80000000 (clean caught cause=2)" "$rc" "$EV/v02a_drop_x16.run.log"
    else
      record "V02" "v02a_drop_x16_bit4_check" "FAIL" "mutant still stopped with cause=2 at pc=0x80000000 (rc=$rc)" "$rc" "$EV/v02a_drop_x16.run.log"
    fi
  fi
}

# V02b: Over-reject legal I-type instruction with imm[4]=1 (inst[24]=1)
run_mut_expect_fail "V02" "v02b_overreject_imm_bit4" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "sim/NpcCore.sv"
s = p.read_text()
old = "_idu_out_usesRs2 & inst[24]"
assert old in s, "NpcCore usesRs2 bit4 missing"
p.write_text(s.replace(old, "inst[24]", 1))
' "$EDGE_BIN" "" "FAULT cause=2"

# V03a: ADDI immediate + 1 bias
run_mut_expect_fail "V03" "v03a_addi_plus1" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "sim/NpcCore.sv"
s = p.read_text()
old = ".b  (_idu_out_srcBSel ? _idu_imm : _rf_rdata2),"
new = ".b  (_idu_out_srcBSel ? (_idu_imm + {31{q}b0, inst[6:0] == 7{q}h13 && inst[14:12] == 3{q}h0}) : _rf_rdata2),".replace("{q}", chr(39))
assert old in s, "NpcCore ALU port b missing"
p.write_text(s.replace(old, new, 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "GPR x5 mismatch at pc=0x80000008 inst=0xeef28293 DUT=0xdeadbef0 REF=0xdeadbeef"

# V03b: ALU SLT/SLTU swap
run_mut_expect_fail "V03" "v03b_slt_sltu_swap" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "sim/NpcAlu.sv"
s = p.read_text()
o1 = "wire        _y_T_17 = op == 4'\''h3;"
o2 = "wire        _y_T_19 = op == 4'\''h4;"
assert o1 in s and o2 in s, "NpcAlu SLT/SLTU missing"
s = s.replace(o1, "wire        _y_T_17 = op == 4'\''h4;", 1)
s = s.replace(o2, "wire        _y_T_19 = op == 4'\''h3;", 1)
p.write_text(s)
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "DIFFTEST FAIL at pc = 0x80000068"

# V03c: ALU SRA -> SRL
run_mut_expect_fail "V03" "v03c_sra_to_srl" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "sim/NpcAlu.sv"
s = p.read_text()
old = "$signed($signed(a) >>> _GEN)"
assert old in s, "NpcAlu SRA missing"
p.write_text(s.replace(old, "(a >> _GEN)", 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "DIFFTEST FAIL at pc = 0x80000104"

# V04a: JALR drop bit0 clearing
run_mut_expect_fail "V04" "v04a_jalr_no_clear_bit0" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "sim/NpcCore.sv"
s = p.read_text()
old = "{_ea_T[31:1], 1'\''h0}"
assert old in s, "NpcCore JALR bit0 clear missing"
p.write_text(s.replace(old, "_ea_T", 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "FAULT cause=3 .* at pc = 0x80000268"

# V04b: Branch/JAL base PC+4 instead of PC
run_mut_expect_fail "V04" "v04b_branch_pc_plus4_base" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "sim/NpcCore.sv"
s = p.read_text()
old = "? pc + _idu_imm : _snpc_T;"
assert old in s, "NpcCore branch target missing"
p.write_text(s.replace(old, "? _snpc_T + _idu_imm : _snpc_T;", 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "DIFFTEST FAIL at pc = 0x800001e4"

# V05a: LB zero-extend instead of sign-extend
run_mut_expect_fail "V05" "v05a_lb_zero_extend" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "sim/NpcCore.sv"
s = p.read_text()
old = "{24{shiftedWord[7]}}"
assert old in s, "NpcCore LB sign-extend missing"
p.write_text(s.replace(old, "24'\''h0", 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "DIFFTEST FAIL at pc = 0x800002a4"

# V05b: Flip store write-byte mask order
run_mut_expect_fail "V05" "v05b_flip_store_wmask" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "sim/NpcCore.sv"
s = p.read_text()
old = "assign dmem_mask = isMem ? _wmask_T[3:0] : 4'\''h0;"
new = "assign dmem_mask = isMem ? {_wmask_T[0], _wmask_T[1], _wmask_T[2], _wmask_T[3]} : 4'\''h0;"
assert old in s, "NpcCore dmem_mask missing"
p.write_text(s.replace(old, new, 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "Store RAM mismatch at pc=0x8000030c"

# V06a: Swallow OOB loadBusFault (to x0) -> clean neg_oob_load_x0 check catches missing cause=5
{
  mdir="$(mktemp -d /tmp/npc-v06a-XXXXXX)"
  prepare_mut_dir "$mdir"
  python3 - "$mdir/sim/NpcCore.sv" <<'PY' > "$EV/v06a_oob.patch.log" 2>&1
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
old = "wire        loadBusFault = ~preMemFault & ~isTrap & isLoad & dmem_fault;"
assert old in s, "NpcCore loadBusFault missing"
p.write_text(s.replace(old, "wire        loadBusFault = 1'h0;", 1))
PY
  if ! build_mut_dir "$mdir" "$EV/v06a_oob.build.log"; then
    rm -rf "$mdir"
    record "V06" "v06a_swallow_oob_load_x0" "FAIL" "build failed" 98 "$EV/v06a_oob.build.log"
  else
    set +e
    "$mdir/npc-sim-mut" --profile=riscv32e-npc --img="$D8_EV/neg_oob_load_x0.bin" --max-cycles=10 > "$EV/v06a_oob.run.log" 2>&1
    rc=$?
    set -e
    rm -rf "$mdir"
    if [ "$rc" -eq 3 ] && grep -q "FAULT cause=2 .* at pc = 0x80000008" "$EV/v06a_oob.run.log"; then
      record "V06" "v06a_swallow_oob_load_x0" "EXPECTED_FAIL" "mutant swallowed OOB load to x0 (clean caught cause=5)" "$rc" "$EV/v06a_oob.run.log"
    else
      record "V06" "v06a_swallow_oob_load_x0" "FAIL" "mutant still raised cause=5 (rc=$rc)" "$rc" "$EV/v06a_oob.run.log"
    fi
  fi
}

# V06b: Faulted misaligned load still writes rd -> clean preserves t1=0x55 whereas mutant overwrites t1=0x0
{
  python3 - "$EV/v06b_lh_nonzero.bin" <<'PY'
import struct, sys
from pathlib import Path
def enc_u(imm20, rd, op): return ((imm20 & 0xfffff) << 12) | (rd << 7) | op
def enc_i(imm, rs1, f3, rd, op): return ((imm & 0xfff) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op
words = [
    enc_u(0x80001, 5, 0x37),     # lui t0, 0x80001
    enc_i(0x55, 0, 0, 6, 0x13),  # addi t1, x0, 0x55
    enc_i(1, 5, 1, 6, 0x03),     # lh t1, 1(t0) -> misaligned cause=4, must NOT overwrite t1
]
Path(sys.argv[1]).write_bytes(b"".join(struct.pack("<I", w) for w in words))
PY
  probe_clean="$(mktemp -d /tmp/npc-v06b-c-XXXXXX)"
  prepare_mut_dir "$probe_clean"
  python3 - "$probe_clean/npc/csrc/npc/sim_main.cpp" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
old = '    case StopState::FAULT:\n      printf("NPC: FAULT cause=%u (%s) at pc = 0x%08x (%s)\\n",'
new = '    case StopState::FAULT:\n      printf("POST_FAULT_T1=0x%08x\\n", top.dbgGpr_6);\n      printf("NPC: FAULT cause=%u (%s) at pc = 0x%08x (%s)\\n",'
assert old in s, "sim_main FAULT case missing"
p.write_text(s.replace(old, new, 1))
PY
  mdir="$(mktemp -d /tmp/npc-v06b-m-XXXXXX)"
  prepare_mut_dir "$mdir"
  python3 - "$mdir/sim/NpcCore.sv" "$mdir/npc/csrc/npc/sim_main.cpp" <<'PY' > "$EV/v06b_fault_wr.patch.log" 2>&1
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
old = "wire        realRdWrite_layerCapture =\n    isValid_layerCapture & _idu_out_writesRd & (|(inst[10:7]));"
new = "wire        realRdWrite_layerCapture =\n    ~reset & _idu_out_writesRd & (|(inst[10:7]));"
assert old in s, "NpcCore realRdWrite missing"
p.write_text(s.replace(old, new, 1))
p2 = Path(sys.argv[2])
s2 = p2.read_text()
old2 = '    case StopState::FAULT:\n      printf("NPC: FAULT cause=%u (%s) at pc = 0x%08x (%s)\\n",'
new2 = '    case StopState::FAULT:\n      printf("POST_FAULT_T1=0x%08x\\n", top.dbgGpr_6);\n      printf("NPC: FAULT cause=%u (%s) at pc = 0x%08x (%s)\\n",'
assert old2 in s2, "sim_main FAULT case missing"
p2.write_text(s2.replace(old2, new2, 1))
PY
  if ! build_mut_dir "$probe_clean" "$EV/v06b_clean.build.log" || ! build_mut_dir "$mdir" "$EV/v06b_fault_wr.build.log"; then
    rm -rf "$probe_clean" "$mdir"
    record "V06" "v06b_fault_writes_rd" "FAIL" "build failed" 98 "$EV/v06b_fault_wr.build.log"
  else
    set +e
    "$probe_clean/npc-sim-mut" --profile=riscv32e-npc --img="$EV/v06b_lh_nonzero.bin" --max-cycles=10 > "$EV/v06b_clean.run.log" 2>&1
    "$mdir/npc-sim-mut" --profile=riscv32e-npc --img="$EV/v06b_lh_nonzero.bin" --max-cycles=10 > "$EV/v06b_fault_wr.run.log" 2>&1
    rc=$?
    set -e
    rm -rf "$probe_clean" "$mdir"
    CT1=$(grep -oE 'POST_FAULT_T1=0x[0-9a-f]+' "$EV/v06b_clean.run.log" || echo "")
    MT1=$(grep -oE 'POST_FAULT_T1=0x[0-9a-f]+' "$EV/v06b_fault_wr.run.log" || echo "")
    if [ "$rc" -eq 4 ] && [ "$CT1" = "POST_FAULT_T1=0x00000055" ] && grep -q "terminal event changed state" "$EV/v06b_fault_wr.run.log"; then
      record "V06" "v06b_fault_writes_rd" "EXPECTED_FAIL" "clean $CT1 preserved; mutant triggered terminal invariant" "$rc" "$EV/v06b_fault_wr.run.log"
    else
      record "V06" "v06b_fault_writes_rd" "FAIL" "not distinguished: clean=$CT1 mut=$MT1 rc=$rc" "$rc" "$EV/v06b_fault_wr.run.log"
    fi
  fi
}

# V07: Duplicate MMIO UART TX write in mem_device.cpp -> transaction count & output assertion must reject
{
  mdir="$(mktemp -d /tmp/npc-v07-XXXXXX)"
  prepare_mut_dir "$mdir"
  python3 - "$mdir/npc/csrc/npc/mem_device.cpp" <<'PY' > "$EV/v07_dup_uart.patch.log" 2>&1
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
old = "    uart_bytes_.push_back(ch);\n    uart_writes_++;"
new = "    uart_bytes_.push_back(ch);\n    uart_bytes_.push_back(ch);\n    uart_writes_ += 2;"
assert old in s, "mem_device UART push missing"
p.write_text(s.replace(old, new, 1))
PY
  if ! build_mut_dir "$mdir" "$EV/v07_dup_uart.build.log"; then
    rm -rf "$mdir"
    record "V07" "v07_dup_mmio_uart_write" "FAIL" "build failed" 98 "$EV/v07_dup_uart.build.log"
  else
    set +e
    "$mdir/npc-sim-mut" --profile=riscv32e-npc --img="$HELLO_BIN" --uart-seq=0,0,1,0,1 \
      --uart-out="$EV/v07_dup.txt" --max-cycles=500000 > "$EV/v07_dup_uart.run.log" 2>&1
    rc=$?
    set -e
    rm -rf "$mdir"
    CLEAN_UW=$(grep -oE 'uart_writes=[0-9]+' "$D8_EV/hello-run.log" | tail -n 1 || echo "")
    MUT_UW=$(grep -oE 'uart_writes=[0-9]+' "$EV/v07_dup_uart.run.log" | tail -n 1 || echo "")
    if [ "$rc" -eq 0 ] && [ -n "$CLEAN_UW" ] && [ -n "$MUT_UW" ] && [ "$CLEAN_UW" != "$MUT_UW" ] && ! cmp -s "$D8_EV/hello-uart.txt" "$EV/v07_dup.txt"; then
      record "V07" "v07_dup_mmio_uart_write" "EXPECTED_FAIL" "caught by tx count & byte hash: clean=$CLEAN_UW mut=$MUT_UW" 1 "$EV/v07_dup_uart.run.log"
    else
      record "V07" "v07_dup_mmio_uart_write" "FAIL" "not caught: clean=$CLEAN_UW mut=$MUT_UW rc=$rc" "$rc" "$EV/v07_dup_uart.run.log"
    fi
  fi
}

# V08a: Dropped Store in PMEM caught by NEMU .so per-Store RAM check
run_mut_expect_fail "V08" "v08a_dropped_store_ram" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "npc/csrc/npc/mem_device.cpp"
s = p.read_text()
old = "if ((mask >> lane) & 1u) {"
assert old in s, "mem_device store mask missing"
p.write_text(s.replace(old, "if (0 && ((mask >> lane) & 1u)) {", 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "Store RAM mismatch"

# V08b: Off-by-one PC sampling (compare pre-edge snap.pc instead of post_pc)
run_mut_expect_fail "V08" "v08b_off_by_one_pc_sample" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "npc/csrc/npc/sim_main.cpp"
s = p.read_text()
old = "difftest.step_and_check(snap, committed_mmio, post_gpr, post_pc, mem, diff_diag)"
new = "difftest.step_and_check(snap, committed_mmio, post_gpr, snap.pc, mem, diff_diag)"
assert old in s, "sim_main step_and_check call missing"
p.write_text(s.replace(old, new, 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "PC mismatch|PC/inst mismatch"

# V09: Master verdict turns RED on a single FAIL and restores GREEN; wrong exits nonzero
{
  TMP_V="$EV/v09_corrupted.jsonl"
  cp "$D8_EV/results.jsonl" "$TMP_V"
  python3 "$WB_DIR/tools/verdict.py" emit --out "$TMP_V" --stage-task "V09" --source "mutate-npc.sh" \
    --case "forced_bad_escape" --profile "riscv32e-npc" --revision "test" --config "test" \
    --command "test" --expected "PASS" --observed "BAD disguised as fail" --exit-code 1 --reason "V09 probe" \
    --status "FAIL" --log-path "$TMP_V"
  set +e
  python3 "$WB_DIR/tools/verdict.py" summary "$TMP_V" --strict > "$EV/v09_red.log" 2>&1
  rc_red=$?
  python3 "$WB_DIR/tools/verdict.py" summary "$D8_EV/results.jsonl" --strict > "$EV/v09_green.log" 2>&1
  rc_green=$?
  "$SIM" --profile=riscv32e-npc --img="$WRONG_BIN" --max-cycles=100000 > "$EV/v09_wrong.log" 2>&1
  rc_wrong=$?
  set -e
  if [ "$rc_red" -ne 0 ] && [ "$rc_green" -eq 0 ] && [ "$rc_wrong" -ne 0 ] && grep -q "HIT BAD TRAP" "$EV/v09_wrong.log"; then
    record "V09" "v09_master_verdict_red_and_restore" "EXPECTED_FAIL" "red_rc=$rc_red green_rc=$rc_green wrong_rc=$rc_wrong" "$rc_red" "$EV/v09_red.log"
  else
    record "V09" "v09_master_verdict_red_and_restore" "FAIL" "red=$rc_red green=$rc_green wrong=$rc_wrong" 1 "$EV/v09_red.log"
  fi
}

# V10a: Wrong regcpy direction caught at round-trip
run_mut_expect_fail "V10" "v10a_wrong_regcpy_dir" '
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "npc/csrc/npc/difftest_host.cpp"
s = p.read_text()
old = "ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToRef);"
assert old in s, "difftest_host regcpy missing"
p.write_text(s.replace(old, "ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToDut);", 1))
' "$EDGE_BIN" "--ref-mode=nemu --ref-so=$NEMU_SO" "round-trip|sentinel|mismatch"

# V10b: Missing REF SO rejected nonzero
set +e
"$SIM" --profile=riscv32e-npc --img="$EDGE_BIN" --ref-mode=nemu --ref-so=/tmp/does-not-exist-ref.so --max-cycles=10 > "$EV/v10b_missing_so.log" 2>&1
rc_ms=$?
set -e
if [ "$rc_ms" -ne 0 ] && [ "$rc_ms" -ne 124 ] && [ "$rc_ms" -lt 128 ] && grep -qiE "dlopen failed|cannot open" "$EV/v10b_missing_so.log"; then
  record "V10" "v10b_missing_ref_so_rejected" "EXPECTED_FAIL" "missing .so rejected rc=$rc_ms" "$rc_ms" "$EV/v10b_missing_so.log"
else
  record "V10" "v10b_missing_ref_so_rejected" "FAIL" "expected nonzero rc, got $rc_ms" "$rc_ms" "$EV/v10b_missing_so.log"
fi

# V11: Clean 5-way invariance verified + mutated itrace MMIO poll side-effect caught
{
  mdir="$(mktemp -d /tmp/npc-v11-XXXXXX)"
  prepare_mut_dir "$mdir"
  python3 - "$mdir/npc/csrc/npc/sim_main.cpp" <<'PY' > "$EV/v11_side_eff.patch.log" 2>&1
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
old = "    tracer.record_commit(retired, snap);"
new = "    if (opts.itrace) { int _f = 0; mem.set_side_effect_eval(true); mem.dmem_read(kUartStatusAddr, 0x1, non_reset_cycles + 1000000ULL, _f); mem.set_side_effect_eval(false); }\n    tracer.record_commit(retired, snap);"
assert old in s, "sim_main record_commit hook missing"
p.write_text(s.replace(old, new, 1))
PY
  if ! build_mut_dir "$mdir" "$EV/v11_side_eff.build.log"; then
    rm -rf "$mdir"
    record "V11" "v11_invariance_and_side_eff_mut" "FAIL" "build failed" 98 "$EV/v11_side_eff.build.log"
  else
    set +e
    "$mdir/npc-sim-mut" --profile=riscv32e-npc --img="$HELLO_BIN" --uart-seq=0,0,1,0,1 --print-digest --max-cycles=500000 > "$EV/v11_mut_off.log" 2>&1
    rc_off=$?
    "$mdir/npc-sim-mut" --profile=riscv32e-npc --img="$HELLO_BIN" --uart-seq=0,0,1,0,1 --itrace --print-digest --max-cycles=500000 > "$EV/v11_mut_on.log" 2>&1
    rc_on=$?
    set -e
    rm -rf "$mdir"
    P_OFF=$(grep -oE 'uart_polls=[0-9]+' "$EV/v11_mut_off.log" | tail -n 1 || echo "")
    P_ON=$(grep -oE 'uart_polls=[0-9]+' "$EV/v11_mut_on.log" | tail -n 1 || echo "")
    D_OFF=$(grep -oE 'commit=0x[0-9a-f]+' "$EV/v11_mut_off.log" | tail -n 1 || echo "")
    D_ON=$(grep -oE 'commit=0x[0-9a-f]+' "$EV/v11_mut_on.log" | tail -n 1 || echo "")
    if grep -q "V11_INVARIANCE_OK" ${EVIDENCE_ROOT:-/workspace/cache/evidence}/d8-phase-a/v11_summary.log && [ "$rc_off" -eq 0 ] && [ "$rc_on" -eq 3 ] && [ -n "$P_OFF" ] && [ -n "$P_ON" ] && [ "$P_OFF" != "$P_ON" ] && [ "$D_OFF" != "$D_ON" ]; then
      record "V11" "v11_invariance_and_side_eff_mut" "EXPECTED_FAIL" "clean 5-way OK; mutated itrace polluted polls ($P_OFF vs $P_ON, rc_on=$rc_on, digest $D_OFF vs $D_ON)" 1 "$EV/v11_mut_on.log"
    else
      record "V11" "v11_invariance_and_side_eff_mut" "FAIL" "clean or mutant check failed ($P_OFF vs $P_ON, rc_off=$rc_off rc_on=$rc_on, $D_OFF vs $D_ON)" 1 "$EV/v11_mut_on.log"
    fi
  fi
}

# V12: Synthesis boundary check rejects latch, comb-loop, and DPI in synthesis top
if bash "$NPC_DIR/synth/check-synth-boundary.sh" riscv32e-npc > "$EV/v12_boundary.log" 2>&1; then
  record "V12" "v12_synth_boundary_3_muts" "PASS" "clean 512 FFs + 3 mutations caught" 0 "$EV/v12_boundary.log"
else
  record "V12" "v12_synth_boundary_3_muts" "FAIL" "boundary check failed" 1 "$EV/v12_boundary.log"
fi

echo "=== V01-V12 MUTATION SUMMARY: $OK OK, $BAD BAD ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV/results.jsonl" --strict
test "$BAD" -eq 0
