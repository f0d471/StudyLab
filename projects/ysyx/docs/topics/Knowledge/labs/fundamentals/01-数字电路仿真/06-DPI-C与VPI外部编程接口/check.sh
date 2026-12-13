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

command -v verilator >/dev/null 2>&1 || { echo "verilator missing"; exit 1; }

rm -rf build && mkdir -p build

echo "=== 1. DPI-C import & export static binding ==="
check "build dpi_top with DPI-C" \
  bash -c 'verilator --cc --exe --build -j 2 --Mdir build/obj_dpi dpi_top.sv tb_dpi.cpp > build/dpi_build.log 2>&1'
check "Verilator generates Vdpi_top__Dpi.h with C prototypes" \
  bash -c 'grep -q "int c_mem_op(" build/obj_dpi/Vdpi_top__Dpi.h && grep -q "int sv_read_dout(" build/obj_dpi/Vdpi_top__Dpi.h'
./build/obj_dpi/Vdpi_top > build/dpi.out
check "cycle1 DPI import computes 32+10=42 and export reads 42" grep -q '^cycle1 dout=42 export=42 calls=1$' build/dpi.out
check "cycle2 DPI import computes 90+10=100 and export reads 100" grep -q '^cycle2 dout=100 export=100 calls=2$' build/dpi.out

echo "=== 2. VPI dynamic reflection (--vpi) ==="
check "build vpi_top with --vpi" \
  bash -c 'verilator --cc --exe --build --vpi -j 2 --Mdir build/obj_vpi vpi_top.sv tb_vpi.cpp > build/vpi_build.log 2>&1'
./build/obj_vpi/Vvpi_top > build/vpi.out
check "VPI resolves TOP.vpi_top.y and reads 12+5=17" grep -q '^vpi_found=1 vpi_y=17$' build/vpi.out

echo "=== 3. Verify VPI requires public_flat_rd annotation ==="
sed 's|/\* verilator public_flat_rd \*/||' vpi_top.sv > build/vpi_priv.sv
check "build vpi_priv without public_flat_rd" \
  bash -c 'verilator --cc --exe --build --vpi -j 2 --top-module vpi_top --Mdir build/obj_vpi_priv build/vpi_priv.sv tb_vpi.cpp > build/vpi_priv_build.log 2>&1'
./build/obj_vpi_priv/Vvpi_top > build/vpi_priv.out
check "without public_flat_rd VPI lookup returns null (vpi_found=0)" grep -q '^vpi_found=0 ' build/vpi_priv.out

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
