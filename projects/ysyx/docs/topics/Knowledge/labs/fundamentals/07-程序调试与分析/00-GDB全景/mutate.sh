#!/usr/bin/env bash
# 验证 00-GDB全景 check.sh 的注错拦截能力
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
mut m01 "调用方帧的局部数组原值|next 2 过初始化行后 x/4xw 读出 1 2 3 4（小端字）|x/4dw 按十进制有符号字读出 1 2 3 4" dbg_target.c 's/3, 4};/3, 9};/'
mut m02 "第一次触发：acc 0 变 2|第二次触发：acc 2 变 6" dbg_target.c 's/return v \* 2;/return v * 3;/'
mut m03 "断点落在 accumulate 函数|print n 求值参数|bt 第二帧是 accumulate|调用方帧的参数 n=3" dbg_target.c 's/accumulate[(]3[)]/accumulate(2)/'
mut m04 "第一次触发：acc 0 变 2|第二次触发：acc 2 变 6|bt 列出三帧（scale/accumulate/main）|调用方帧的局部数组原值|next 2 过初始化行后 x/4xw 读出 1 2 3 4（小端字）|x/4dw 按十进制有符号字读出 1 2 3 4|x/1s 读 buf 首字节（非打印显示 \001）" dbg_target.c 's/= \{1, 2, 3, 4\};/= \{9, 2, 3, 4\};/'
mut m05 "第二个断点后 x=0x1235（十进制 4661）" rv_target.c 's/x = x \+ 1;/x = x + 2;/'

echo
echo "OK=$OK BAD=$BAD"
[ "$BAD" -eq 0 ]
