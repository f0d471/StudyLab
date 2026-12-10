#!/usr/bin/env bash
# 验证 00-整数类型、转换规则与不确定行为全目录 check.sh 的注错拦截能力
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

mut m01 "200+200 在 int 里得 400（提升救了它）|回窄才绕回：144" promote.c 's/uc \+ uc/uc + 0u/g'
mut m02 "300 到 unsigned char 得 44" conv.c 's/\(unsigned char\)300/(unsigned char)400/'
mut m03 "1u<<31 无符号左移永不溢出" shift.c 's/1u << 31/1u << 30/'
mut m04 "同样的加法落到 unsigned 就是取模" overflow.c 's/ub \+ 1u/ub + 2u/'
mut m05 "unsigned char + int -> int（小无符号升位后值保留）|unsigned short + int -> int|unsigned int + int -> unsigned int（同宽 unsigned 赢）|unsigned int + long -> long（LP64 的 long 装得下全部 uint）|unsigned int + unsigned long -> unsigned long|long + unsigned int -> long（对称行）|unsigned long + long -> unsigned long（long 装不下，取对应无符号）|unsigned int + long long -> long long|long long + unsigned long -> unsigned long long|unsigned long + long long -> unsigned long long（对称行）|int + unsigned long long -> unsigned long long|矩阵规模 121 行齐全" uaconv.c 's/-> %s/=> %s/'
mut m06 "常量 300 装不进 unsigned char：-Woverflow|常量窄化到 unsigned char 按 2^8 取模得 44" warnings.c 's/uc2 = 300/uc2 = 256/'
mut m07 "整数除零普通构建死在 SIGFPE（136）|模零同样 SIGFPE（136）|UBSan 点名除零（随后硬件照旧点火）|UBSan 点名模零" divzero.c 's/int z = 0;/int z = 1;/'
mut m08 "越界写在普通构建静默通过（a[3] 读回不变）|ASan 点名 stack-buffer-overflow|越界的是一次 4 字节写|报告指到具体对象与偏移|SUMMARY 行收口到源文件行号" oob.c 's/a\[4\] = 1;/a[3] = 1;/'
mut m09 "INT_MAX+1 静默回绕成 INT_MIN|UBSan 点名加法溢出" overflow.c 's/int v = big \+ one;/int v = big;/'
mut m10 "(int)1e10 得 x86 整数不定值 -2147483648|UBSan 点名浮点转整越界" conv.c 's/double d = 1e10;/double d = 1e9;/'
mut m11 "1<<31 静默折叠成 INT_MIN|UBSan 点名有符号左移溢出" shift.c 's/int sh = 31;/int sh = 30;/'

echo
echo "OK=$OK BAD=$BAD"
[ "$BAD" -eq 0 ]
