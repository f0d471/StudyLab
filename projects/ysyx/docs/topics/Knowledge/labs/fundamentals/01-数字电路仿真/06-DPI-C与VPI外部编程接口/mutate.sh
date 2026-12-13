#!/usr/bin/env bash
set -u
export LC_ALL=C

OK=0
BAD=0

run_mut() {
  local name="$1"; local expect="$2"; shift 2
  local dir="build/mut/$name"
  rm -rf "$dir"
  mkdir -p "$dir"
  cp dpi_top.sv tb_dpi.cpp vpi_top.sv tb_vpi.cpp check.sh "$dir/"
  (
    cd "$dir"
    "$@"
    bash check.sh > mut.log 2>&1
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
run_mut "01-dpi-wrong-delta" fail sed -i 's/32'\''d10/32'\''d11/' dpi_top.sv
run_mut "02-dpi-wrong-c-op" fail sed -i 's/addr + delta/addr - delta/' tb_dpi.cpp
run_mut "03-dpi-drop-svsetscope" fail sed -i 's/svSetScope(scope);//' tb_dpi.cpp
run_mut "04-vpi-wrong-path" fail sed -i 's/TOP\.vpi_top\.y/TOP.vpi_top.nope/' tb_vpi.cpp
run_mut "05-vpi-wrong-add" fail sed -i 's/8'\''d5/8'\''d6/' vpi_top.sv
run_mut "06-drop-vpi-flag" fail sed -i 's/--vpi//g' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
