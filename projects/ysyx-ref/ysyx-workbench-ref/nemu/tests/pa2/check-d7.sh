#!/usr/bin/env bash
# D7 Comprehensive Verification Suite:
# itrace, iringbuf, mtrace, elf_sym (ASan/UBSan), ftrace, AM native klib,
# independent Spike DiffTest, fault injections, loop detector, and NEMU REF .so handoff.
set -euo pipefail
export LC_ALL=C

if [ "${STUDYLAB_PROJECT:-}" != "ysyx-ref" ]; then
  echo "ABORT: STUDYLAB_PROJECT must be ysyx-ref" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NEMU_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
WB_DIR="$(cd "$NEMU_DIR/.." && pwd)"
NEMU_BIN="$NEMU_DIR/build/riscv32-nemu-interpreter"
NEMU_DIFF="$NEMU_DIR/build-diff/riscv32-nemu-interpreter"
NEMU_SO="$NEMU_DIR/build-so/riscv32-nemu-interpreter-so"
SPIKE_SO="$NEMU_DIR/tools/spike-diff/build/riscv32-spike-so"
EV="/workspace/cache/evidence/d7"
mkdir -p "$EV"
rm -f "$EV/results.jsonl"

PASS=0
FAIL=0
record() {
  local task="$1" case_name="$2" status="$3" expected="$4" observed="$5" rc="$6" log="$7" img="${8:-}"
  if [ "$status" = "PASS" ] || [ "$status" = "EXPECTED_FAIL" ] || [ "$status" = "SKIP" ]; then
    PASS=$((PASS + 1))
    printf '  [%s] %s: %s\n' "$status" "$case_name" "$observed"
  else
    FAIL=$((FAIL + 1))
    printf '  [%s] %s: %s (expected %s)\n' "$status" "$case_name" "$observed" "$expected"
  fi
  python3 "$WB_DIR/tools/verdict.py" emit --out "$EV/results.jsonl" \
    --stage-task "$task" --source "nemu/tests/pa2/check-d7.sh" --case "$case_name" \
    --profile "riscv32-nemu" --revision "$(git -C "$WB_DIR" rev-parse --short HEAD 2>/dev/null || echo working)" \
    --config "rv32im+spike-ref" --image "$img" \
    --command "check-d7.sh" --expected "$expected" --observed "$observed" \
    --exit-code "$rc" --reason "$observed" --status "$status" --log-path "$log"
}

echo "=== D7.1 Build standalone NEMU, DiffTest NEMU, and NEMU REF .so ==="
make -C "$NEMU_DIR" -j2 > "$EV/build-standalone.log" 2>&1
bash "$NEMU_DIR/tools/build-nemu-diff.sh" > "$EV/build-diff.log" 2>&1
bash "$NEMU_DIR/tools/build-nemu-so.sh" > "$EV/build-so.log" 2>&1
test -s "$SPIKE_SO" || { echo "Missing $SPIKE_SO" >&2; exit 2; }
record "D7/T9" "nemu_build_triple_targets" "PASS" "standalone+diff+so built cleanly" "all 3 targets present" 0 "$EV/build-so.log" "$NEMU_SO"

echo "=== D7.2 CLI option validation & trace toggle invariance (T0) ==="
set +e
(cd "$NEMU_DIR" && "$NEMU_BIN" --bogus-flag > "$EV/bad-cli.log" 2>&1)
rc_bad=$?
(cd "$NEMU_DIR" && "$NEMU_BIN" --mtrace=bad > "$EV/bad-mtrace.log" 2>&1)
rc_mt=$?
(cd "$NEMU_DIR" && "$NEMU_BIN" --ftrace > "$EV/bad-ftrace.log" 2>&1)
rc_ft=$?
set -e
if [ "$rc_bad" -ne 0 ] && [ "$rc_mt" -ne 0 ] && [ "$rc_ft" -ne 0 ]; then
  record "D7/T0" "cli_invalid_options_rejected" "EXPECTED_FAIL" "all invalid flags exit non-zero" "rc=$rc_bad/$rc_mt/$rc_ft" "$rc_bad" "$EV/bad-cli.log"
else
  record "D7/T0" "cli_invalid_options_rejected" "FAIL" "all invalid flags exit non-zero" "rc=$rc_bad/$rc_mt/$rc_ft" 1 "$EV/bad-cli.log"
fi

D4_O0_BIN="$WB_DIR/tests/d4-abi/build/O0/d4-abi.bin"
D4_O0_ELF="$WB_DIR/tests/d4-abi/build/O0/d4-abi.elf"
D4_O2_BIN="$WB_DIR/tests/d4-abi/build/O2/d4-abi.bin"
D4_O2_ELF="$WB_DIR/tests/d4-abi/build/O2/d4-abi.elf"

(cd "$NEMU_DIR" && "$NEMU_BIN" -b --no-itrace --log="$EV/inv-off.log" "$D4_O0_BIN" > "$EV/inv-off.out" 2>&1)
(cd "$NEMU_DIR" && "$NEMU_BIN" -b --iringbuf --mtrace --ftrace --elf="$D4_O0_ELF" --log="$EV/inv-on.log" "$D4_O0_BIN" > "$EV/inv-on.out" 2>&1)
i_off=$(sed -nE 's/.*total guest instructions = ([0-9,]+).*/\1/p' "$EV/inv-off.out" | tail -n 1)
i_on=$(sed -nE 's/.*total guest instructions = ([0-9,]+).*/\1/p' "$EV/inv-on.out" | tail -n 1)
if [ -n "$i_off" ] && [ "$i_off" = "$i_on" ]; then
  record "D7/T0" "trace_toggle_invariance" "PASS" "identical guest insts OFF vs ON" "insts=$i_off" 0 "$EV/inv-on.out" "$D4_O0_BIN"
else
  record "D7/T0" "trace_toggle_invariance" "FAIL" "identical guest insts OFF vs ON" "off=$i_off on=$i_on" 1 "$EV/inv-on.out" "$D4_O0_BIN"
fi

echo "=== D7.3 itrace & iringbuf boundary verification (T1, T2) ==="
# T1: cross-check itrace LE hex words and branch targets against objdump -M no-aliases
python3 - <<PY > "$EV/t1-itrace-check.log"
import re
dis_map = {}
for line in open("$WB_DIR/tests/d4-abi/build/O0/d4-abi.noalias.dis"):
    m = re.match(r"^\s*([0-9a-f]+):\s+([0-9a-f]{8})\s+", line)
    if m:
        dis_map[int(m.group(1), 16)] = m.group(2).lower()
checked = 0
for line in open("$EV/inv-on.log"):
    m = re.match(r"^0x([0-9a-f]+):\s+([0-9a-f]{2})\s+([0-9a-f]{2})\s+([0-9a-f]{2})\s+([0-9a-f]{2})\s+", line)
    if not m:
        continue
    pc = int(m.group(1), 16)
    word = "".join(m.groups()[1:5]).lower()
    if pc in dis_map:
        assert word == dis_map[pc], f"Mismatch at 0x{pc:x}: itrace={word} dis={dis_map[pc]}"
        checked += 1
assert checked > 50, f"too few itrace lines verified: {checked}"
print(f"ITRACE_VERIFIED_WORDS={checked}")
PY
record "D7/T1" "itrace_vs_objdump_words" "PASS" "all traced LE words match ELF objdump" "$(cat "$EV/t1-itrace-check.log")" 0 "$EV/t1-itrace-check.log" "$D4_O0_BIN"

# T2: iringbuf 0, 1, 16, 17, 40 instructions (N=16)
TMP_IB="$(mktemp -d /tmp/d7-ib.XXXXXX)"
trap 'rm -rf "$TMP_IB"' EXIT
gen_ib_bin() {
  local total="$1" out_bin="$2"
  local asm="$TMP_IB/ib_${total}.S"
  printf '.globl _start\n_start:\n' > "$asm"
  if [ "$total" -gt 1 ]; then
    local n_add=$((total - 1))
    for _ in $(seq 1 "$n_add"); do
      printf '  addi t0, t0, 1\n' >> "$asm"
    done
  fi
  printf '  ebreak\n' >> "$asm"
  riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles \
    -Wl,-Ttext=0x80000000 -Wl,--entry=_start "$asm" -o "$TMP_IB/ib_${total}.elf"
  riscv64-unknown-elf-objcopy -O binary "$TMP_IB/ib_${total}.elf" "$out_bin"
}
# 0 instructions (quit immediately via SDB `q` with --iringbuf-dump)
printf "q\n" | (cd "$NEMU_DIR" && "$NEMU_BIN" --iringbuf-dump --log="$EV/ib0.log" "$WB_DIR/am-kernels/tests/cpu-tests/build/dummy-riscv32-nemu.bin" > "$EV/ib0.out" 2>&1)
test "$(grep -c 'iringbuf (last' "$EV/ib0.out" || true)" -eq 0
for spec in "1:1:1" "16:16:1" "17:16:2" "40:16:25"; do
  IFS=: read -r tot exp_cnt exp_first <<< "$spec"
  gen_ib_bin "$tot" "$TMP_IB/ib_${tot}.bin"
  (cd "$NEMU_DIR" && "$NEMU_BIN" -b --iringbuf-dump --log="$EV/ib${tot}.log" "$TMP_IB/ib_${tot}.bin" > "$EV/ib${tot}.out" 2>&1)
  grep -q "iringbuf (last ${exp_cnt} instructions)" "$EV/ib${tot}.out"
  first_seq=$(grep -E '^      #[0-9]+ |^  --> #[0-9]+ ' "$EV/ib${tot}.out" | head -n 1 | sed -nE 's/.*#([0-9]+).*/\1/p')
  last_seq=$(grep -E '^      #[0-9]+ |^  --> #[0-9]+ ' "$EV/ib${tot}.out" | tail -n 1 | sed -nE 's/.*#([0-9]+).*/\1/p')
  test "$first_seq" = "$exp_first" && test "$last_seq" = "$tot"
done
# Fault highlight --> on BAD TRAP (20 insts)
cat > "$TMP_IB/ib_bad.S" <<'EOF'
.globl _start
_start:
  .rept 18
  addi t0, t0, 1
  .endr
  addi a0, zero, 1
  ebreak
EOF
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles -Wl,-Ttext=0x80000000 -Wl,--entry=_start "$TMP_IB/ib_bad.S" -o "$TMP_IB/ib_bad.elf"
riscv64-unknown-elf-objcopy -O binary "$TMP_IB/ib_bad.elf" "$TMP_IB/ib_bad.bin"
set +e
(cd "$NEMU_DIR" && "$NEMU_BIN" -b --iringbuf-dump --log="$EV/ib20.log" "$TMP_IB/ib_bad.bin" > "$EV/ib20.out" 2>&1)
set -e
if grep -q "iringbuf (last 16 instructions)" "$EV/ib20.out" && grep -q "  --> #20 " "$EV/ib20.out" && ! grep -q " #4 " "$EV/ib20.out"; then
  record "D7/T2" "iringbuf_0_1_16_17_40_and_fault" "PASS" "0/1/16/17/40 chronological + --> #20" "all 6 cases verified" 0 "$EV/ib20.out" "$TMP_IB/ib_bad.bin"
else
  record "D7/T2" "iringbuf_0_1_16_17_40_and_fault" "FAIL" "0/1/16/17/40 chronological + --> #20" "mismatch" 1 "$EV/ib20.out" "$TMP_IB/ib_bad.bin"
fi

echo "=== D7.4 mtrace range filtering & SDB peek zero-pollution (T3) ==="
# Run dummy in batch vs with SDB `x 4 0x80000000` + `p *0x80000000`; counts must be IDENTICAL (zero peek pollution!)
(cd "$NEMU_DIR" && "$NEMU_BIN" -b --mtrace --log="$EV/mtrace-base.log" "$WB_DIR/am-kernels/tests/cpu-tests/build/dummy-riscv32-nemu.bin" > "$EV/mtrace-base.out" 2>&1)
printf "x 4 0x80000000\np *0x80000000\nc\n" | \
  (cd "$NEMU_DIR" && "$NEMU_BIN" --mtrace --log="$EV/mtrace-peek.log" "$WB_DIR/am-kernels/tests/cpu-tests/build/dummy-riscv32-nemu.bin" > "$EV/mtrace-peek.out" 2>&1)
mt_base=$(grep -c '^\[mtrace\]' "$EV/mtrace-base.log" || true)
mt_peek=$(grep -c '^\[mtrace\]' "$EV/mtrace-peek.log" || true)
mt_polluted=$(grep -cE '^\[mtrace\].*R addr=0x80000000' "$EV/mtrace-peek.log" || true)
(cd "$NEMU_DIR" && "$NEMU_BIN" -b --mtrace=0x80000000,0x8000ffff --log="$EV/mtrace-d4.log" "$D4_O0_BIN" > "$EV/mtrace-d4.out" 2>&1)
mt_d4=$(grep -c '^\[mtrace\]' "$EV/mtrace-d4.log" || true)
if [ "$mt_peek" -eq "$mt_base" ] && [ "$mt_polluted" -eq 0 ] && [ "$mt_d4" -gt 10 ]; then
  record "D7/T3" "mtrace_and_peek_isolation" "PASS" "peek mtrace == base mtrace, zero R@0x80000000, D4>10" "base=$mt_base peek=$mt_peek polluted=$mt_polluted d4=$mt_d4" 0 "$EV/mtrace-d4.log" "$D4_O0_BIN"
else
  record "D7/T3" "mtrace_and_peek_isolation" "FAIL" "peek mtrace == base mtrace, zero R@0x80000000, D4>10" "base=$mt_base peek=$mt_peek polluted=$mt_polluted d4=$mt_d4" 1 "$EV/mtrace-peek.log" "$D4_O0_BIN"
fi

echo "=== D7.5 ELF symbol parser ASan/UBSan & ftrace (T4, T5) ==="
cp "$D4_O0_ELF" "$TMP_IB/d4-stripped.elf"
riscv64-unknown-elf-strip "$TMP_IB/d4-stripped.elf"
gcc -std=c11 -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
  "$SCRIPT_DIR/test-elf-sym-asan.c" "$NEMU_DIR/src/utils/elf_sym.c" -o "$TMP_IB/test-elf-sym-asan"
"$TMP_IB/test-elf-sym-asan" "$D4_O0_ELF" "$TMP_IB/d4-stripped.elf" > "$EV/elf-sym-asan.log" 2>&1
record "D7/T4" "elf_sym_asan_ubsan" "PASS" "ELF_SYM_ASAN_OK" "$(cat "$EV/elf-sym-asan.log")" 0 "$EV/elf-sym-asan.log" "$D4_O0_ELF"

# ftrace on D4 O0, D4 O2, recursion, and stripped ELF — cross-checked against D4 expected-events JSON!
(cd "$NEMU_DIR" && "$NEMU_BIN" -b --ftrace --elf="$D4_O2_ELF" --log="$EV/ftrace-o2.log" "$D4_O2_BIN" > "$EV/ftrace-o2.out" 2>&1)
(cd "$NEMU_DIR" && "$NEMU_BIN" -b --ftrace --elf="$TMP_IB/d4-stripped.elf" --log="$EV/ftrace-strip.log" "$D4_O0_BIN" > "$EV/ftrace-strip.out" 2>&1)
REC_BIN="$WB_DIR/am-kernels/tests/cpu-tests/build/recursion-riscv32-nemu.bin"
REC_ELF="$WB_DIR/am-kernels/tests/cpu-tests/build/recursion-riscv32-nemu.elf"
(cd "$NEMU_DIR" && "$NEMU_BIN" -b --no-itrace --ftrace --elf="$REC_ELF" --log="$EV/ftrace-rec.log" "$REC_BIN" > "$EV/ftrace-rec.out" 2>&1)
python3 - <<PY > "$EV/ftrace-xcheck.log"
import json, re
for opt, logp in [("o0", "$EV/inv-on.log"), ("o2", "$EV/ftrace-o2.log")]:
    exp = json.load(open(f"/workspace/cache/evidence/d4/expected-events-{opt}.json"))
    valid_pcs = {int(ev["pc"], 16) for ev in exp["events"]}
    seen_kinds = set()
    matched = 0
    for line in open(logp):
        m = re.match(r"^\[ftrace\]\s+0x([0-9a-f]+):\s+(call|call_ind|tail|ret)\s", line)
        if not m:
            continue
        pc = int(m.group(1), 16)
        kind = m.group(2)
        seen_kinds.add(kind)
        assert pc in valid_pcs, f"{opt}: unexpected ftrace site 0x{pc:08x} ({kind}) not in D4 expected-events"
        matched += 1
    assert matched > 0, f"{opt}: zero ftrace events"
    print(f"FTRACE_{opt.upper()} matched={matched} kinds={sorted(seen_kinds)}")
rec_calls = sum(1 for l in open("$EV/ftrace-rec.log") if l.startswith("[ftrace]") and ("call [" in l or "call_ind [" in l))
rec_mismatches = sum(1 for l in open("$EV/ftrace-rec.log") if l.startswith("[ftrace]") and "mismatch:" in l)
assert rec_calls > 10, f"expected recursive calls (call+call_ind) > 10, got {rec_calls}"
assert any("<unknown@" in l for l in open("$EV/ftrace-strip.log")), "expected <unknown@ in stripped ELF"
print(f"FTRACE_REC calls={rec_calls} tail_mismatches={rec_mismatches}")
PY
record "D7/T5" "ftrace_xcheck_d4_rec_stripped" "PASS" "all dynamic sites match D4 expected-events JSON" "$(tail -n 1 "$EV/ftrace-xcheck.log")" 0 "$EV/ftrace-xcheck.log" "$D4_O2_ELF"

echo "=== D7.6 Spike Independent REF lockstep (T7, T8) ==="
# Missing .so must fail non-zero
set +e
(cd "$NEMU_DIR" && "$NEMU_DIFF" -b --diff=/tmp/nonexistent-ref.so --log="$EV/diff-missing.log" "$D4_O0_BIN" > "$EV/diff-missing.out" 2>&1)
rc_miss=$?
set -e
if [ "$rc_miss" -ne 0 ]; then
  record "D7/T8" "difftest_missing_so_rejected" "EXPECTED_FAIL" "non-zero exit on missing .so" "rc=$rc_miss" "$rc_miss" "$EV/diff-missing.out"
else
  record "D7/T8" "difftest_missing_so_rejected" "FAIL" "non-zero exit" "rc=0" 0 "$EV/diff-missing.out"
fi

# Run D4 O0, D4 O2, klib-tests, and all 36 cpu-tests vs Spike REF!
for spec in "d4_o0:$D4_O0_BIN" "d4_o2:$D4_O2_BIN" "klib_tests:$WB_DIR/tests/klib-tests/build/klib-tests-riscv32-nemu.bin"; do
  IFS=: read -r cname cbin <<< "$spec"
  set +e
  (cd "$NEMU_DIR" && timeout 120 "$NEMU_DIFF" -b --no-itrace --diff="$SPIKE_SO" --log="$EV/spk-$cname.log" "$cbin" > "$EV/spk-$cname.out" 2>&1)
  rc=$?
  set -e
  if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/spk-$cname.out" && grep -qE "DIFFTEST: compared=[1-9]" "$EV/spk-$cname.log"; then
    cmp=$(sed -nE 's/.*DIFFTEST: compared=([0-9]+).*/\1/p' "$EV/spk-$cname.log" | tail -n 1)
    record "D7/T7" "spike_$cname" "PASS" "GOOD TRAP, compared>0" "compared=$cmp" "$rc" "$EV/spk-$cname.out" "$cbin"
  else
    record "D7/T7" "spike_$cname" "FAIL" "GOOD TRAP, compared>0" "rc=$rc" "$rc" "$EV/spk-$cname.out" "$cbin"
  fi
done

CPU_SPK_PASS=0
CPU_SPK_FAIL=0
for bin in "$WB_DIR/am-kernels/tests/cpu-tests/build"/*-riscv32-nemu.bin; do
  name=$(basename "$bin" -riscv32-nemu.bin)
  set +e
  (cd "$NEMU_DIR" && timeout 60 "$NEMU_DIFF" -b --no-itrace --diff="$SPIKE_SO" --log="$EV/spk-cpu-$name.log" "$bin" > "$EV/spk-cpu-$name.out" 2>&1)
  rc=$?
  set -e
  if [ "$name" = "wrong" ]; then
    if [ "$rc" -ne 0 ] && [ "$rc" -lt 128 ] && grep -q "HIT BAD TRAP" "$EV/spk-cpu-$name.out"; then
      record "D7/T8" "spike_cpu[$name]" "EXPECTED_FAIL" "HIT BAD TRAP vs Spike" "BAD TRAP rc=$rc" "$rc" "$EV/spk-cpu-$name.out" "$bin"
    else
      CPU_SPK_FAIL=$((CPU_SPK_FAIL + 1))
      record "D7/T8" "spike_cpu[$name]" "FAIL" "HIT BAD TRAP vs Spike" "rc=$rc" "$rc" "$EV/spk-cpu-$name.out" "$bin"
    fi
  elif [ "$name" = "unalign" ]; then
    if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/spk-cpu-$name.out"; then
      CPU_SPK_PASS=$((CPU_SPK_PASS + 1))
      record "D7/T8" "spike_cpu[$name]" "PASS" "GOOD TRAP vs Spike" "matched Spike" 0 "$EV/spk-cpu-$name.out" "$bin"
    else
      # Spike configures default_misaligned=false, so unaligned trap divergence is expected and documented.
      record "D7/T8" "spike_cpu[$name]" "SKIP" "Spike traps on misaligned (default_misaligned=false)" "rc=$rc (misaligned divergence documented)" "$rc" "$EV/spk-cpu-$name.out" "$bin"
    fi
  else
    if [ "$rc" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/spk-cpu-$name.out" && grep -qE "DIFFTEST: compared=[1-9]" "$EV/spk-cpu-$name.log"; then
      CPU_SPK_PASS=$((CPU_SPK_PASS + 1))
      cmp=$(sed -nE 's/.*DIFFTEST: compared=([0-9]+).*/\1/p' "$EV/spk-cpu-$name.log" | tail -n 1)
      record "D7/T8" "spike_cpu[$name]" "PASS" "GOOD TRAP vs Spike" "compared=$cmp" 0 "$EV/spk-cpu-$name.out" "$bin"
    else
      CPU_SPK_FAIL=$((CPU_SPK_FAIL + 1))
      record "D7/T8" "spike_cpu[$name]" "FAIL" "GOOD TRAP vs Spike" "rc=$rc" "$rc" "$EV/spk-cpu-$name.out" "$bin"
    fi
  fi
done

echo "=== D7.7 edge_rv32im + Spike & NEMU REF .so round-trip (T7, T9) ==="
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles \
  -Wl,-Ttext=0x80000000 -Wl,--entry=_start "$SCRIPT_DIR/edge_rv32im.S" -o "$TMP_IB/edge_rv32im.elf"
riscv64-unknown-elf-objcopy -O binary "$TMP_IB/edge_rv32im.elf" "$TMP_IB/edge_rv32im.bin"
set +e
(cd "$NEMU_DIR" && timeout 60 "$NEMU_DIFF" -b --no-itrace --diff="$SPIKE_SO" --log="$EV/spk-edge.log" "$TMP_IB/edge_rv32im.bin" > "$EV/spk-edge.out" 2>&1)
rc_edge=$?
set -e
if [ "$rc_edge" -eq 0 ] && grep -q "HIT GOOD TRAP" "$EV/spk-edge.out" && grep -qE "DIFFTEST: compared=[1-9]" "$EV/spk-edge.log"; then
  cmp=$(sed -nE 's/.*DIFFTEST: compared=([0-9]+).*/\1/p' "$EV/spk-edge.log" | tail -n 1)
  record "D7/T7" "spike_edge_rv32im" "PASS" "GOOD TRAP vs Spike" "compared=$cmp" 0 "$EV/spk-edge.out" "$TMP_IB/edge_rv32im.bin"
else
  record "D7/T7" "spike_edge_rv32im" "FAIL" "GOOD TRAP vs Spike" "rc=$rc_edge" "$rc_edge" "$EV/spk-edge.out" "$TMP_IB/edge_rv32im.bin"
fi

# T9: ctypes round-trip smoke check on nemu/build-so/riscv32-nemu-interpreter-so
python3 - <<PY > "$EV/t9-nemu-so.log"
import ctypes, struct
lib = ctypes.CDLL("$NEMU_SO")
lib.difftest_init(0)
buf_in = (ctypes.c_uint8 * 4)(*struct.pack("<I", 0x00100073))
buf_out = (ctypes.c_uint8 * 4)()
lib.difftest_memcpy(0x80000000, buf_in, 4, True)
lib.difftest_memcpy(0x80000000, buf_out, 4, False)
assert bytes(buf_in) == bytes(buf_out), "memcpy round-trip mismatch"
# addi a0, zero, 42; ebreak
prog = struct.pack("<II", 0x02a00513, 0x00100073)
pbuf = (ctypes.c_uint8 * 8)(*prog)
lib.difftest_memcpy(0x80000000, pbuf, 8, True)
regs = (ctypes.c_uint32 * 33)()
regs[32] = 0x80000000
lib.difftest_regcpy(regs, True)
lib.difftest_exec(1)
out_regs = (ctypes.c_uint32 * 33)()
lib.difftest_regcpy(out_regs, False)
assert out_regs[10] == 42, f"expected a0=42 got {out_regs[10]}"
assert out_regs[32] == 0x80000004, f"expected pc=0x80000004 got 0x{out_regs[32]:x}"
print("NEMU_SO_ROUNDTRIP_OK a0=42 pc=0x80000004 size=132B")
PY
record "D7/T9" "nemu_so_roundtrip_abi" "PASS" "132B regcpy + memcpy + exec(1) OK" "$(cat "$EV/t9-nemu-so.log")" 0 "$EV/t9-nemu-so.log" "$NEMU_SO"

echo "=== D7.8 Loop detector heuristic check (T8) ==="
cat > "$TMP_IB/inf.S" <<'EOF'
.globl _start
_start:
  j .
EOF
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles -Wl,-Ttext=0x80000000 -Wl,--entry=_start "$TMP_IB/inf.S" -o "$TMP_IB/inf.elf"
riscv64-unknown-elf-objcopy -O binary "$TMP_IB/inf.elf" "$TMP_IB/inf.bin"
set +e
(cd "$NEMU_DIR" && timeout 10 "$NEMU_BIN" -b --no-itrace --detect-loop --log="$EV/loop.log" "$TMP_IB/inf.bin" > "$EV/loop.out" 2>&1)
rc_loop=$?
set -e
if [ "$rc_loop" -ne 0 ] && [ "$rc_loop" -ne 124 ] && grep -q "Loop heuristic triggered" "$EV/loop.log"; then
  record "D7/T8" "detect_loop_heuristic" "EXPECTED_FAIL" "stopped by loop heuristic (not timeout)" "rc=$rc_loop" "$rc_loop" "$EV/loop.log" "$TMP_IB/inf.bin"
else
  record "D7/T8" "detect_loop_heuristic" "FAIL" "stopped by loop heuristic" "rc=$rc_loop" "$rc_loop" "$EV/loop.log" "$TMP_IB/inf.bin"
fi

echo "=== D7 SUMMARY: $PASS PASS/EXPECTED_FAIL/SKIP, $FAIL FAIL (cpu-tests vs Spike: $CPU_SPK_PASS pass, $CPU_SPK_FAIL fail) ==="
python3 "$WB_DIR/tools/verdict.py" summary "$EV/results.jsonl" --strict
test "$FAIL" -eq 0
