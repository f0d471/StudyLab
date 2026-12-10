#!/usr/bin/env bash
# 验证 01-调用约定与psABI check.sh 的注错拦截能力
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
  cp "$LAB_DIR/"*.S "$LAB_DIR/check.sh" "$d/" 2>/dev/null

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
mut m01 "三项保存责任验证全对（退出码 0）" preserve_probe.S 's/li s0, 0x5555/li s0, 0x5556/'
mut m02 "三项保存责任验证全对（退出码 0）|好callee 的保存恢复对（sw s0 与 lw s0）" preserve_probe.S '/sw s0, 12[(]sp[)]/d'
mut m03 "十参数求和全收（a0-a7 加栈上两个，退出码 55）" args_probe.S 's/li a5, 6/li a5, 7/'
mut m04 "十参数求和全收（a0-a7 加栈上两个，退出码 55）" args_probe.S 's/li t0, 9/li t0, 90/'
mut m05 "入口与压栈后两处 16 字节断言通过（退出码 0）" align_probe.S 's/addi sp, sp, -16/addi sp, sp, -15/'
mut m06 "对齐断言在指令流（andi sp,15）" align_probe.S '/andi t0, sp, 15/d'

echo
echo "OK=$OK BAD=$BAD"
[ "$BAD" -eq 0 ]
