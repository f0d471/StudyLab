#!/usr/bin/env bash
set -u
export LC_ALL=C

mkdir -p build
export E4_NV_CACHE="$(mktemp -d "$PWD/build/nv-cache.XXXXXX")/nvboard"
OK=0
BAD=0

run_mut() {
  local name="$1"; local expect="$2"; shift 2
  local dir="build/mut/$name"
  rm -rf "$dir"
  mkdir -p "$dir"
  cp top.v top.nxdc main_sw.cpp light.v light.nxdc main_light.cpp tb_light.cpp Makefile.nv dpi_dev.sv tb_dpi_dev.cpp check.sh "$dir/"
  (
    cd "$dir"
    "$@"
    E4_CH06_REUSE_NV=1 bash check.sh > mut.log 2>&1
  )
  local rc=$?
  if [ "$expect" = "pass" ]; then
    if [ "$rc" -eq 0 ]; then echo "OK   $name (baseline passed)"; OK=$((OK + 1))
    else echo "BAD  $name (baseline failed)"; BAD=$((BAD + 1)); fi
  else
    if [ "$rc" -ne 0 ]; then echo "OK   $name (caught, rc=$rc)"; OK=$((OK + 1))
    else echo "BAD  $name (missed mutation!)"; BAD=$((BAD + 1)); fi
  fi
}

run_mut "00-baseline" pass true
run_mut "01-drop-pin-from-nxdc" fail sed -i '/^b SW1/d' top.nxdc
run_mut "02-break-light-reset-val" fail sed -i 's/led   <= 16'\''d1;/led   <= 16'\''d0;/' light.v
run_mut "03-break-light-divider" fail sed -i 's/5000000/1000000/' light.v
run_mut "04-break-dpi-rom-word" fail sed -i 's/0x22220001/0xdeadbeef/' tb_dpi_dev.cpp
run_mut "05-skip-nvboard-init" fail sed -i 's/nvboard_init();//' main_sw.cpp

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
