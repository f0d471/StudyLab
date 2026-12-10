#!/usr/bin/env bash
# 验证 02-C库函数解析 check.sh 的注错拦截能力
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
mut m01 "tok_2=b：连续分隔符当一个用，b 是正常 token|tok_3=c：b 与 c 间双逗号没有产生空 token|token 恰 3 个|原串逐字节：两个逗号被换成 0，其余原样" strtok_probe.c 's/a,b,,c/a,b.c/'
mut m02 "base=0 认出 0x 前缀：31" strtol_probe.c 's/0x1f/0x2f/'
mut m03 "正溢出钳到 LONG_MAX 且 errno=ERANGE(34)|负溢出钳到 LONG_MIN" strtol_probe.c 's/99999999999999999999999/99999999999/'
mut m04 "全部匹配：返回 2" sscanf_probe.c 's/"si 4 0x10"/"si X 0x10"/'
mut m05 "零填充 %05d 连负号一起补" printf_probe.c 's/%05d/%04d/'
mut m06 "普通行原样返回|空行返回空串不是 NULL" readline_probe.c 's/read_%d=\[%s\]/read_%d=(%s)/'
mut m07 "未知选项返回 '?' 且 optopt 记下 q" getopt_probe.c 's/"n:x:h"/"n:x:hq"/'
mut m08 "%n 记下已消费字符数 6|format 里一个空格吞掉全部连续空白（5 个空格，n=10）" sscanf_probe.c 's/%15s %n/%15s%n/'
mut m09 "原串逐字节：两个逗号被换成 0，其余原样" strtok_probe.c 's/char s\[\] = "a,b,,c";/char s[] = "a,b,,c,";/'

echo
echo "OK=$OK BAD=$BAD"
[ "$BAD" -eq 0 ]
