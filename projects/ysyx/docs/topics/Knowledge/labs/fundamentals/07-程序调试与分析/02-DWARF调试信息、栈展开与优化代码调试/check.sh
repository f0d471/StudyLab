#!/usr/bin/env bash
set -u
export LC_ALL=C

PASS=0
FAIL=0
check() {
  local name="$1"; shift
  if "$@"; then
    echo "PASS  $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL  $name"
    FAIL=$((FAIL + 1))
  fi
}

rm -rf build && mkdir -p build

echo "=== 1. Compile O0, O2(-fomit-frame-pointer), g3, stripped+debuglink, RV32 ==="
check "compile dwarf_o0 (-O0 -g)" gcc -O0 -g -Wall -Wextra dwarf_demo.c -o build/dwarf_o0
check "compile dwarf_o2 (-O2 -g -fomit-frame-pointer)" gcc -O2 -g -fomit-frame-pointer -Wall -Wextra dwarf_demo.c -o build/dwarf_o2
check "compile dwarf_g3 (-O0 -g3)" gcc -O0 -g3 -Wall -Wextra dwarf_demo.c -o build/dwarf_g3
check "build separate debug file" objcopy --only-keep-debug build/dwarf_o0 build/dwarf_o0.debug
check "strip debug from copy" objcopy --strip-debug build/dwarf_o0 build/dwarf_stripped
cp build/dwarf_stripped build/dwarf_linked
check "attach .gnu_debuglink" objcopy --add-gnu-debuglink=build/dwarf_o0.debug build/dwarf_linked
check "compile RV32 dwarf_rv32 (-O0 -g)" riscv64-linux-gnu-gcc -DRV_FREESTANDING -march=rv32i -mabi=ilp32 -O0 -g -c dwarf_demo.c -o build/dwarf_rv32.o

echo "=== 2. Inspect ELF debug and eh_frame sections ==="
readelf -S build/dwarf_o0 > build/o0_sec.out
readelf -S build/dwarf_stripped > build/strip_sec.out
readelf -S build/dwarf_linked > build/linked_sec.out
check "O0 has .debug_info" grep -q '\.debug_info' build/o0_sec.out
check "O0 has .debug_abbrev" grep -q '\.debug_abbrev' build/o0_sec.out
check "O0 has .debug_line" grep -q '\.debug_line' build/o0_sec.out
check "O0 has .eh_frame" grep -q '\.eh_frame' build/o0_sec.out
check "stripped removes .debug_info" bash -c '! grep -q "\.debug_info" build/strip_sec.out'
check "stripped retains .eh_frame" grep -q '\.eh_frame' build/strip_sec.out
check "linked binary contains .gnu_debuglink" grep -q '\.gnu_debuglink' build/linked_sec.out

echo "=== 3. Inspect .debug_line and .debug_info DIEs ==="
readelf --debug-dump=decodedline build/dwarf_o0 > build/o0_line.out
readelf --debug-dump=info build/dwarf_o0 > build/o0_info.out
readelf --debug-dump=info build/dwarf_o2 > build/o2_info.out
check "decodedline maps dwarf_demo.c line 13" grep -qE 'dwarf_demo\.c[[:space:]]+13[[:space:]]+0x' build/o0_line.out
check "O0 info contains DW_TAG_subprogram" grep -q 'DW_TAG_subprogram' build/o0_info.out
check "O0 info contains DW_TAG_variable for mid" bash -c 'grep -A 4 "DW_TAG_variable" build/o0_info.out | grep -q "mid"'
check "O2 info records DW_TAG_inlined_subroutine" grep -q 'DW_TAG_inlined_subroutine' build/o2_info.out

echo "=== 4. Inspect .eh_frame CFI and stack unwinding without frame pointer ==="
readelf --debug-dump=frames-interp build/dwarf_o2 > build/o2_cfi.out
check "O2 eh_frame defines CFA based on rsp" grep -q 'rsp+8' build/o2_cfi.out
check "O2 eh_frame records saved ra at c-8" grep -q 'c-8' build/o2_cfi.out

gdb -q -batch -nx \
  -ex "break leaf_work" \
  -ex "run" \
  -ex "bt" \
  -ex "info args" \
  -ex "info locals" \
  -ex "info frame" \
  ./build/dwarf_o2 > build/gdb_o2.out 2>&1
check "O2 gdb unwinds caller main without frame pointer" grep -q '#1 .* in main () at dwarf_demo.c:' build/gdb_o2.out
check "O2 gdb shows entry value a@entry=5" grep -q 'a=a@entry=5' build/gdb_o2.out
check "O2 gdb marks local mid as <optimized out>" grep -q 'mid = <optimized out>' build/gdb_o2.out
check "O2 info frame reports saved rip" grep -q 'Saved registers:' build/gdb_o2.out

echo "=== 5. Compare O0 vs O2 output and -g3 macro info ==="
./build/dwarf_o0 > build/o0_run.out
./build/dwarf_o2 > build/o2_run.out
check "O0 computes r=46" grep -q '^r=46$' build/o0_run.out
check "O2 computes r=46" grep -q '^r=46$' build/o2_run.out

gdb -q -batch -nx -ex "break leaf_work" -ex "run" -ex "info macro SCALE_FACTOR" ./build/dwarf_o0 > build/g2_macro.out 2>&1
gdb -q -batch -nx -ex "break leaf_work" -ex "run" -ex "info macro SCALE_FACTOR" ./build/dwarf_g3 > build/g3_macro.out 2>&1
check "-g lacks SCALE_FACTOR macro definition" grep -q 'has no definition' build/g2_macro.out
check "-g3 resolves #define SCALE_FACTOR 3" grep -q '#define SCALE_FACTOR 3' build/g3_macro.out

echo "=== 6. Separate debuglink resolves symbols while stripped does not ==="
gdb -batch -nx -ex "list leaf_work" ./build/dwarf_stripped > build/gdb_strip.out 2>&1
gdb -q -batch -nx -ex "set debug-file-directory build" -ex "list leaf_work" ./build/dwarf_linked > build/gdb_linked.out 2>&1
check "stripped binary has no debugging symbols" grep -q 'No symbol table is loaded' build/gdb_strip.out
check "debuglink binary loads source lines" grep -q 'helper_mul(a, b)' build/gdb_linked.out

echo "=== 7. RV32 DWARF section check ==="
readelf -S build/dwarf_rv32.o > build/rv32_sec.out
readelf --debug-dump=info build/dwarf_rv32.o > build/rv32_info.out
check "RV32 object has .debug_info and .eh_frame" bash -c 'grep -q "\.debug_info" build/rv32_sec.out && grep -q "\.eh_frame" build/rv32_sec.out'
check "RV32 DWARF records DW_AT_location" grep -q 'DW_AT_location' build/rv32_info.out

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
