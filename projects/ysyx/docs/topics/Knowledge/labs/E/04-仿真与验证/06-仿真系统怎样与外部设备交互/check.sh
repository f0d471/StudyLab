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
test -d /workspace/ysyx-workbench/nvboard/scripts || { echo "nvboard missing"; exit 1; }

rm -rf build && mkdir -p build

NV="${E4_NV_CACHE:-$PWD/build/nv-cache}"
if [ "${E4_CH06_REUSE_NV:-0}" = "1" ] && [ -f "$NV/build/nvboard.a" ]; then
  cp -r "$NV" build/nvboard
else
  cp -r /workspace/ysyx-workbench/nvboard build/nvboard
  rm -rf build/nvboard/build build/nvboard/example/build
fi
export NVBOARD_HOME="$PWD/build/nvboard"

echo "=== 1. NVBoard pin binding & switch-to-LED headless run ==="
check "build top with NVBoard Makefile.nv" \
  bash -c 'make -f Makefile.nv TOPNAME=top NXDC=top.nxdc VSRC=top.v CSRC=main_sw.cpp > build/sw.log 2>&1'
check "auto_pin_bind.py emits 3 nvboard_bind_pin calls for a/b/f" \
  bash -c 'test "$(grep -c nvboard_bind_pin build/top/auto_bind.cpp)" -eq 3 && grep -q "&top->a, 1, SW0" build/top/auto_bind.cpp && grep -q "&top->f, 1, LD0" build/top/auto_bind.cpp'
check "NVBoard static archive build/nvboard.a built" test -s build/nvboard/build/nvboard.a
SDL_VIDEODRIVER=dummy timeout 2 build/top/top > build/top/run.log 2>&1
RC_SW=$?
check "top runs headlessly for 2s under SDL_VIDEODRIVER=dummy (rc=124)" test "$RC_SW" -eq 124

echo "=== 2. Shift-register LED model timing & NVBoard integration ==="
check "light.v passes verilator --lint-only -Wall" \
  bash -c 'verilator --lint-only -Wall light.v > build/light_lint.log 2>&1'
check "build light cycle-accurate model" \
  bash -c 'verilator --cc --exe --build -j 2 --top-module light --Mdir build/obj_light light.v tb_light.cpp > build/light_build.log 2>&1'
./build/obj_light/Vlight > build/light.out
check "reset initializes led=0001 count=0" grep -q '^after_reset led=0001 count=0$' build/light.out
check "first cycle shifts led to 0002" grep -q '^cycle1 led=0002 count=1$' build/light.out
check "every 5000001 cycles shifts led left: 0004 then 0008" \
  bash -c 'grep -q "^step1 led=0004 count=1$" build/light.out && grep -q "^step2 led=0008 count=1$" build/light.out'
./build/obj_light/Vlight noreset > build/light_noreset.out
check "without reset four samples are dark" \
  diff -u <(printf "%s led=0000\n" no_reset cycle1 step1 step2) <(cut -d" " -f1,2 build/light_noreset.out)

check "build light with NVBoard Makefile.nv" \
  bash -c 'make -f Makefile.nv TOPNAME=light NXDC=light.nxdc VSRC=light.v CSRC=main_light.cpp > build/lt.log 2>&1'
SDL_VIDEODRIVER=dummy timeout 2 build/light/light > build/light/run.log 2>&1
RC_LT=$?
check "light runs headlessly for 2s under SDL_VIDEODRIVER=dummy (rc=124)" test "$RC_LT" -eq 124

echo "=== 3. DPI-C software device model preview ==="
check "build dpi_dev with DPI-C ROM model" \
  bash -c 'verilator --cc --exe --build -Wall -j 2 --Mdir build/obj_dpi dpi_dev.sv tb_dpi_dev.cpp > build/dpi_build.log 2>&1'
./build/obj_dpi/Vdpi_dev > build/dpi.out
check "DPI-C device returns 4 ROM words across addresses 0x0..0xc" \
  diff -u <(printf '%s\n' 'addr=0x0 rdata=0x11110000' 'addr=0x4 rdata=0x22220001' 'addr=0x8 rdata=0x33330002' 'addr=0xc rdata=0x44440003') build/dpi.out

if [ "${E4_CH06_REUSE_NV:-0}" = "1" ]; then
  if [ ! -e "$NV" ]; then cp -r build/nvboard "$NV" || exit 1; fi
fi

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
