#!/usr/bin/env bash
# 验证 01-GCC与Binutils选项及Sanitizer全景 check.sh 的注错拦截能力
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MUT_ROOT="$LAB_DIR/build/mut"
OK=0; BAD=0

mut() {
  local name="$1"; shift
  local expect="$1"; shift
  local d="$MUT_ROOT/$name"
  rm -rf "$d" && mkdir -p "$d"
  cp "$LAB_DIR/"*.c "$LAB_DIR/check.sh" "$d/" 2>/dev/null

  if [ "$#" -gt 0 ]; then
    local f="$1"; local expr="$2"
    local before
    before="$(cat "$d/$f")"
    sed -i -E "$expr" "$d/$f"
    if [ "$before" = "$(cat "$d/$f")" ]; then
      echo "  BAD   $name (sed 未改到 $f)"
      BAD=$((BAD+1))
      return
    fi
  fi

  local got
  got="$(bash "$d/check.sh" 2>/dev/null | grep '^  FAIL  ' | sed 's/^  FAIL  //' | tr '\n' '|' | sed 's/|$//')"
  if [ "$got" = "$expect" ]; then
    echo "  OK    $name"
    OK=$((OK+1))
  else
    echo "  BAD   $name (期望 '$expect'，实得 '$got')"
    BAD=$((BAD+1))
  fi
}

mut m00 ""
mut m01 "落盘链产出的可执行文件照常运行" stage_probe.c 's/stage=ok/stage=changed/'
mut m02 "-Wall 档只踩 1 条（静态未用变量）|-Wall 抓 -Wunused-variable|-Wextra 档踩 2 条|-Wconversion 档踩 3 条" warn_probe.c '/static int unused_var = 7;/d'
mut m03 "-Wextra 档踩 2 条|-Wextra 抓 -Wsign-compare|-Wconversion 档踩 3 条" warn_probe.c 's/unsigned b/int b/'
mut m04 "-g 汇编里 8 条 .loc|-g3 汇编里同样 8 条 .loc" dbg_probe.c 's/int s = a \+ b;/int s = a + b;\n    int extra = s;/'
mut m05 "nm 视图：static_used 是局部数据 d" sym_probe.c 's/static_used/static_used2/g'
mut m06 "nm 视图：hidden 是局部文本符号 t|objdump -t：hidden 带局部标志 l F .text" sym_probe.c 's/static int hidden/int hidden/'
mut m07 "nm 视图：global_used 是全局数据 D" sym_probe.c 's/global_used/global_used2/g'
mut m08 "readelf -s：.symtab 列全 41 条" sym_probe.c 's/int global_unused = 3;/int global_unused = 3;\nint global_extra = 4;/'

echo
echo "OK=$OK BAD=$BAD"
[ "$BAD" -eq 0 ]
