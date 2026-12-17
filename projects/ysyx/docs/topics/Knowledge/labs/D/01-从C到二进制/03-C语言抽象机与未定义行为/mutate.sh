#!/usr/bin/env bash
# 验证 D/01-从C到二进制/03-C语言抽象机与未定义行为 check.sh 的注错拦截能力
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MUT_ROOT="$LAB_DIR/build/mut"
export SOURCES_DIR="$(cd "$LAB_DIR/../../../../../../sources" && pwd)"
export REGISTRY_DIR="$(cd "$LAB_DIR/../../../../../../registry" && pwd)"
OK=0; BAD=0

mut() {
  local name="$1"; shift
  local expect="$1"; shift
  local d="$MUT_ROOT/$name"
  rm -rf "$d" && mkdir -p "$d"
  cp "$LAB_DIR/"*.c "$LAB_DIR/check.sh" "$d/"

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
  local rc=0 expected_rc=0
  bash "$d/check.sh" >"$d/check.log" 2>&1 || rc=$?
  if [ -n "$expect" ]; then expected_rc=1; fi
  if [ "$rc" != "$expected_rc" ] || ! tail -1 "$d/check.log" | grep -Eq '^(PASS=[0-9]+ FAIL=[0-9]+ SKIP=0|[0-9]+ PASS / [0-9]+ FAIL / 0 SKIP)$'; then
    echo "  BAD   $name (rc=$rc, inspect $d/check.log)"
    tail -3 "$d/check.log"
    BAD=$((BAD+1))
    return
  fi
  got="$(cat "$d/check.log" | grep '^  FAIL  ' | sed 's/^  FAIL  //' | tr '\n' '|' | sed 's/|$//')"
  if [ "$got" = "$expect" ]; then
    echo "  OK    $name"
    OK=$((OK+1))
  else
    echo "  BAD   $name (期望 '$expect'，实得 '$got')"
    BAD=$((BAD+1))
  fi
}

rm -rf "$MUT_ROOT"
export MUT_PDF_CACHE="$MUT_ROOT/pdf"
mkdir -p "$MUT_PDF_CACHE" || exit 2
mut "00-原样对照" ""

mut "01-两个实参拆成常量" \
  "x86-64 GCC -O0 输出 x = 2, y = 1|x86-64 GCC -O2 输出 x = 2, y = 1|GCC -Wall 报 -Wsequence-point|clang 默认即报 -Wunsequenced|clang -Wall 同样报 -Wunsequenced|UBSan 构建照常输出 x = 2, y = 1，没有运行时报告|GCC 汇编：第一次读出的 i 放进 %edx|GCC 汇编：%edx 送进第二个参数寄存器 %esi|GCC 汇编：第二次读出的 i 送进第一个参数寄存器 %edi|clang 汇编：先读 i 进第一个参数寄存器 %edi，再读进 %esi" \
  "args.c" 's/f\(i \+\+, i \+\+\);/f(1, 2);/'

mut "02-show的两个实参对调" \
  "GCC：f()+g()*h() 依次调用 f g h，show(f(), g()) 先调用 g|clang：show(f(), g()) 先调用 f|RISC-V GCC：show(f(), g()) 先调用 f" \
  "call_order.c" 's/show\(f\(\), g\(\)\)/show(g(), f())/'

mut "03-去掉-funsigned-char" \
  "x86-64 加 -funsigned-char 后 (char)0xff 为 255|x86-64 加 -funsigned-char 后 char 的范围是 0 到 255" \
  "check.sh" 's/gcc -O0 -funsigned-char impl_defined\.c/gcc -O0 impl_defined.c/'

mut "04-负数改成-9" \
  "-8>>1 为 -4（算术右移）" \
  "impl_defined.c" 's/int neg = -8;/int neg = -9;/'

mut "05-UTF-8区域换成POSIX" \
  "C.UTF-8 区域：strlen 12，mbstowcs 数出 4 个字符" \
  "check.sh" 's#\./build/locale C\.UTF-8#./build/locale POSIX#'

mut "06-中文宏名改用c99检查" \
  "GCC -std=c89 -pedantic 拒绝中文宏名|GCC -std=c89 -pedantic 编译失败" \
  "check.sh" 's/gcc -std=c89 -pedantic -c zh\.c/gcc -std=c99 -pedantic -c zh.c/'

mut "07-不关栈保护" \
  "关掉栈保护后三次都读出 0" \
  "check.sh" 's/gcc -O0 -fno-stack-protector oob\.c/gcc -O0 oob.c/'

mut "08-越界下标改成9" \
  "默认构建三次运行读出的 a[10] 不全相同|汇编：a[10] 读的正是 -8(%rbp)|GCC -O2 -Wall 报 -Warray-bounds=|clang -O0 默认即报 -Warray-bounds|ASan 报 stack-buffer-overflow|ASan 报读 4 字节|ASan 指到 oob.c 第 4 行|ASan 让程序以退出码 1 结束" \
  "oob.c" 's/a\[10\]\);/a[9]);/'

mut "09-去掉-fwrapv" \
  "-O2 -fwrapv：改为与 INT_MAX 比较|-O2 -fwrapv：count_up 不再有死循环" \
  "check.sh" 's/gcc -O2 -fwrapv -S ub_opt\.c/gcc -O2 -S ub_opt.c/'

mut "10-溢出版本改回单表达式" \
  "-O2：plus_one_greater(INT_MAX) 为 1|clang -O2：plus_one_greater(INT_MAX) 为 1|两条语句版本的 UBSan 构建插入了溢出检查调用|UBSan 报有符号整数溢出" \
  "ub_run.c" 's/^  int y = x \+ 1;$/  int y = x;/'

mut "11-C23草案换成C11草案" \
  "C23 草案 SCHAR_MIN 下限 -128|C23 草案：有符号整数只用二进制补码" \
  "check.sh" 's#c-standard/n3220\.pdf#c-standard/n1570.pdf#'

mut "12-去掉-fno-delete-null-pointer-checks" \
  "-O2 -fno-delete-null-pointer-checks：deref_then_check 保留空指针检查" \
  "check.sh" 's/gcc -O2 -fno-delete-null-pointer-checks -S/gcc -O2 -S/'

mut "13-glibc源码行号错一行" \
  "glibc dl-osinfo.h 第 40 行把栈保护值最低字节清零" \
  "check.sh" 's/sed -n 40p/sed -n 41p/'

mut "14-无警告判据加上-Wall" \
  "GCC 不加 -Wall 时对 args.c 无警告" \
  "check.sh" 's#gcc -c args\.c -o /dev/null 2>&1#gcc -Wall -c args.c -o /dev/null 2>\&1#'

echo ""
echo "${OK} OK / ${BAD} BAD"
[ "$BAD" -eq 0 ]
