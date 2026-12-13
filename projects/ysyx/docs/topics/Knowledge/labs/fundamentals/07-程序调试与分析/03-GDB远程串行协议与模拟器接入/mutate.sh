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
  cp rv_rsp.c rsp_codec.c check.sh "$dir/"
  (
    cd "$dir"
    "$@"
    bash check.sh > mut.log 2>&1
  )
  local rc=$?
  if [ "$expect" = "pass" ]; then
    if [ "$rc" -eq 0 ]; then
      echo "OK   $name (baseline passed)"
      OK=$((OK + 1))
    else
      echo "BAD  $name (baseline failed)"
      BAD=$((BAD + 1))
    fi
  else
    if [ "$rc" -ne 0 ]; then
      echo "OK   $name (caught, rc=$rc)"
      OK=$((OK + 1))
    else
      echo "BAD  $name (missed mutation!)"
      BAD=$((BAD + 1))
    fi
  fi
}

run_mut "00-baseline" pass true
run_mut "01-checksum-mod-error" fail sed -i 's/& 0xffU/& 0x7fU/' rsp_codec.c
run_mut "02-endian-swap-bug" fail sed -i 's/(v >> 24)/(v >> 16)/' rsp_codec.c
run_mut "03-escape-xor-wrong" fail sed -i 's/raw \^ 0x20U/raw ^ 0x10U/' rsp_codec.c
run_mut "04-wrong-initial-gval" fail sed -i 's/0x1234/0x1230/' rv_rsp.c
run_mut "05-skip-increment" fail sed -i 's/g_val + 1/g_val + 2/' rv_rsp.c
run_mut "06-drop-breakpoint" fail sed -i '/break rv_rsp.c:5/d' check.sh

echo "MUTATE SUMMARY: $OK OK, $BAD BAD"
test "$BAD" -eq 0
