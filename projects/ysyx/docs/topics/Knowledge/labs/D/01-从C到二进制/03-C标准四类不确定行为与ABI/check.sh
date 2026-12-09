#!/usr/bin/env bash
# 核对教程 D/01-从C到二进制/03-C标准四类不确定行为与ABI.md
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$LAB_DIR"
SRC="${SOURCES_DIR:-$(cd "$LAB_DIR/../../../../../../sources" && pwd)}"
REG="${REGISTRY_DIR:-$(cd "$LAB_DIR/../../../../../../registry" && pwd)}"

PASS=0; FAIL=0; SKIP=0
ok()    { PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
no()    { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; }
skip()  { SKIP=$((SKIP+1)); printf '  SKIP  %s\n' "$1"; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "期望 $3，实得 $2"; fi; }
has()   { if grep -qE -e "$3" <<< "$2"; then ok "$1"; else no "$1" "输出里找不到 $3"; fi; }
hasnt() { if grep -qE -e "$3" <<< "$2"; then no "$1" "输出里不该有 $3"; else ok "$1"; fi; }

for tool in gcc clang riscv64-linux-gnu-gcc riscv64-linux-gnu-objdump riscv64-linux-gnu-readelf riscv64-linux-gnu-ld \
            qemu-riscv64 nm objdump pdftotext awk; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "缺少必需工具: $tool"
    exit 1
  fi
done

RV=riscv64-linux-gnu
RVLIB=/usr/riscv64-linux-gnu
rvrun() { qemu-riscv64 -L "$RVLIB" "$@"; }

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"
has "RISC-V 交叉 GCC 15.2.0 在位" "$($RV-gcc --version | head -n1)" "riscv64-linux-gnu-gcc .* 15\.2\.0"
has "clang 21.1.8 在位" "$(clang --version | head -n1)" "clang version 21\.1\.8"
has "qemu-riscv64 10.2.1 在位" "$(qemu-riscv64 --version | head -n1)" "qemu-riscv64 version 10\.2\.1"
has "glibc 2.43 在位" "$(ldd --version | head -n1)" "GLIBC 2\.43-.*\) 2\.43$"
has "pdftotext 在位" "$(pdftotext -v 2>&1 | head -n1)" "^pdftotext version [0-9]"

echo "=== 第 0 节 起点：同一份 f(i++, i++) ==="
gcc -O0 args.c -o build/args.gcc 2>/dev/null
gcc -O2 args.c -o build/args.gcc2 2>/dev/null
clang -O0 args.c -o build/args.clang 2>/dev/null
clang -O2 args.c -o build/args.clang2 2>/dev/null
$RV-gcc -O0 args.c -o build/args.rv 2>/dev/null
eq "x86-64 GCC -O0 输出 x = 2, y = 1" "$(./build/args.gcc)" "x = 2, y = 1"
eq "x86-64 GCC -O2 输出 x = 2, y = 1" "$(./build/args.gcc2)" "x = 2, y = 1"
eq "x86-64 clang -O0 输出 x = 1, y = 2" "$(./build/args.clang)" "x = 1, y = 2"
eq "x86-64 clang -O2 输出 x = 1, y = 2" "$(./build/args.clang2)" "x = 1, y = 2"
eq "RISC-V GCC -O0 输出 x = 1, y = 2" "$(rvrun ./build/args.rv)" "x = 1, y = 2"

echo "=== 第 1 节 标准与行为分类 ==="
has "GCC 不加 -std 默认按 gnu23 编译" "$(gcc -dM -E - < /dev/null | grep __STDC_VERSION__)" "#define __STDC_VERSION__ 202311L"
pdftotext -layout "$SRC/c-standard/n1256.pdf" build/n1256.txt
N1256="$(cat build/n1256.txt)"
has "C99 3.4.1 实现定义行为定义" "$N1256" "^1 +implementation-defined behavior$"
has "C99 3.4.1 例子：有符号数右移时高位的传播" "$N1256" "propagation of the high-order bit"
has "C99 3.4.2 区域特定行为定义" "$N1256" "^1 +locale-specific behavior$"
has "C99 3.4.3 未定义行为定义" "$N1256" "^1 +undefined behavior$"
has "C99 3.4.3 例子：整数溢出" "$N1256" "An example of undefined behavior is the behavior on integer overflow"
has "C99 3.4.4 未指定行为定义" "$N1256" "^1 +unspecified behavior$"
has "C99 3.4.4 例子：实参求值顺序" "$N1256" "An example of unspecified behavior is the order in which the arguments to a function are"
has "C99 3.4.2 例子：islower 对 26 个小写拉丁字母以外的字符" "$N1256" "whether the islower function returns true for"
has "C99 3.12：实现是一组特定软件" "$N1256" "particular set of software, running in a particular translation environment under particular"
has "C99 第 4 章第 2 段：违反约束以外的 shall 即未定义行为" "$N1256" "requirement that appears outside of a constraint is violated, the"
has "C99 5.1.1.3：违反语法规则或约束至少给出一条诊断" "$N1256" "contains a violation of any syntax rule or constraint"
awk '/^ +J\.1 Unspecified behavior$/{s=1} /^ +J\.2 Undefined behavior$/{s=2} /^ +J\.3 Implementation-defined behavior$/{s=3} /^ +J\.4 Locale-specific behavior$/{s=4} /^ +J\.5 Common extensions$/{s=5} s>0 && s<5 && /^ *(1 +)?— /{c[s]++} END{for(i=1;i<=4;i++) printf "J.%d=%d\n", i, c[i]}' build/n1256.txt > build/annexj.txt
eq "C99 附录 J 四类条目数：J.1 54、J.2 191、J.3 112、J.4 15" "$(tr '\n' ' ' < build/annexj.txt)" "J.1=54 J.2=191 J.3=112 J.4=15 "
has "C99 3.4.1：实现定义是写进文档的未指定行为" "$N1256" "unspecified behavior where each implementation documents how the choice is made"
has "C99 6.5.6 约束：加法的两个操作数要么都有算术类型" "$N1256" "For addition, either both operands shall have arithmetic type"
has "登记文件：N1256 草案日期 2007-09-07" "$(cat "$REG/c-standard-source.json")" "WG14/N1256, Committee Draft, 2007-09-07"
has "登记文件：N1570 草案日期 2011-04-12" "$(cat "$REG/c-standard-source.json")" "WG14/N1570, Committee Draft, 2011-04-12"
has "登记文件：N3220 草案日期 2024-02-22" "$(cat "$REG/c-standard-source.json")" "WG14/N3220, working draft, 2024-02-22"

echo "=== 第 2 节 程序执行的语义：副作用与序列点 ==="
has "C99 6.5.2.2p10：实参求值顺序未指定，调用前有序列点" "$N1256" "subexpressions within the actual arguments is unspecified, but there is a sequence point"
has "C99 附录 C：完整表达式末尾是序列点" "$N1256" "The end of a full expression"
has "C99 附录 C：&&、||、?: 与逗号运算符的第一个操作数之后是序列点" "$N1256" "logical OR \|\| \(6\.5\.14\); conditional \? \(6\.5\.15\); comma , \(6\.5\.17\)"
has "C99 5.1.2.3p2：序列点处之前的副作用全部完成" "$N1256" "certain specified points in the execution sequence called sequence points, all side effects"
has "C99 5.1.2.3p3：值未被使用且无需要的副作用时可不求值" "$N1256" "need not evaluate part of an expression"
has "C99 6.5p3：子表达式求值顺序与副作用发生顺序都未指定" "$N1256" "of subexpressions and the order in which side effects take place are both unspecified"
N1570_EARLY="$(pdftotext -layout "$SRC/c-standard/n1570.pdf" - )"
has "C11 5.1.2.3p3：前序于关系" "$N1570_EARLY" "Sequenced before is an asymmetric, transitive, pair-wise relation between evaluations"
has "C11 6.5.2.2p10：调用者里的其他求值与被调函数不确定序" "$N1570_EARLY" "is indeterminately sequenced with respect to"
hasnt "C99 正文没有前序于关系" "$N1256" "Sequenced before is an asymmetric"
has "C11 5.1.2.3p5：信号处理一段提到无锁原子对象" "$N1570_EARLY" "neither lock-free atomic objects nor of type volatile"
gcc -O0 call_order.c -o build/order.gcc
clang -O0 call_order.c -o build/order.clang
$RV-gcc -O0 call_order.c -o build/order.rv
ORD_GCC="$(./build/order.gcc | tr '\n' '|')"
ORD_CLANG="$(./build/order.clang | tr '\n' '|')"
ORD_RV="$(rvrun ./build/order.rv | tr '\n' '|')"
eq "GCC：f()+g()*h() 依次调用 f g h，show(f(), g()) 先调用 g" "$ORD_GCC" "in f()|in g()|in h()|result = 7|---|in g()|in f()|sum = 3|"
eq "clang：show(f(), g()) 先调用 f" "$ORD_CLANG" "in f()|in g()|in h()|result = 7|---|in f()|in g()|sum = 3|"
eq "RISC-V GCC：show(f(), g()) 先调用 f" "$ORD_RV" "in f()|in g()|in h()|result = 7|---|in f()|in g()|sum = 3|"

echo "=== 第 3 节 f(i++, i++) 属于哪一类 ==="
has "C99 6.5p2：两个序列点之间对象至多被修改一次" "$N1256" "Between the previous and next sequence point an object shall have its stored value"
has "C99 附录 J.2 收录这一条" "$N1256" "Between two sequence points, an object is modified more than once, or is modified"
has "C99 6.5p2 脚注 73：i = ++i + 1 属于未定义" "$N1256" "This paragraph renders undefined statement expressions such as"
pdftotext -layout "$SRC/c-standard/n1570.pdf" build/n1570.txt
has "C11 6.5p2 改用未定序的副作用表述" "$(cat build/n1570.txt)" "If a side effect on a scalar object is unsequenced relative to either a different side effect"
GCC_W="$(gcc -Wall -c args.c -o /dev/null 2>&1)"
CLANG_W="$(clang -Wall -c args.c -o /dev/null 2>&1)"
has "GCC -Wall 报 -Wsequence-point" "$GCC_W" "args\.c:7:13: warning: operation on .i. may be undefined \[-Wsequence-point\]"
has "clang 默认即报 -Wunsequenced" "$(clang -c args.c -o /dev/null 2>&1)" "args\.c:7:7: warning: multiple unsequenced modifications to 'i' \[-Wunsequenced\]"
eq "GCC 不加 -Wall 时对 args.c 无警告" "$(gcc -c args.c -o /dev/null 2>&1)" ""
has "clang -Wall 同样报 -Wunsequenced" "$CLANG_W" "\[-Wunsequenced\]"
gcc -O0 -fsanitize=undefined args.c -o build/args.ubsan 2>/dev/null
UB_OUT="$(./build/args.ubsan 2>&1)"
eq "UBSan 构建照常输出 x = 2, y = 1，没有运行时报告" "$UB_OUT" "x = 2, y = 1"
gcc -O0 -S args.c -o build/args.gcc.s
clang -O0 -S args.c -o build/args.clang.s 2>/dev/null
$RV-gcc -O0 -S args.c -o build/args.rv.s
GS="$(sed -n '/^main:/,/call\tf/p' build/args.gcc.s)"
CS="$(sed -n '/^main:/,/callq\tf/p' build/args.clang.s)"
has "GCC 汇编：第一次读出的 i 放进 %edx" "$GS" $'^\tmovl\t-4\\(%rbp\\), %edx$'
has "GCC 汇编：%edx 送进第二个参数寄存器 %esi" "$GS" $'^\tmovl\t%edx, %esi$'
has "GCC 汇编：第二次读出的 i 送进第一个参数寄存器 %edi" "$GS" $'^\tmovl\t%eax, %edi$'
eq "clang 汇编：先读 i 进第一个参数寄存器 %edi，再读进 %esi" "$(grep -E $'^\tmovl\t-8\\(%rbp\\), %e(di|si)$' <<< "$CS" | tr '\n' '|')" $'\tmovl\t-8(%rbp), %edi|\tmovl\t-8(%rbp), %esi|'
gcc -O0 args_fixed.c -o build/fixed.gcc
clang -O0 args_fixed.c -o build/fixed.clang
$RV-gcc -O0 args_fixed.c -o build/fixed.rv
eq "改写后三种编译都输出 x = 1, y = 2" "$(./build/fixed.gcc)/$(./build/fixed.clang)/$(rvrun ./build/fixed.rv)" "x = 1, y = 2/x = 1, y = 2/x = 1, y = 2"
eq "改写后 GCC -Wall 没有警告" "$(gcc -Wall -c args_fixed.c -o /dev/null 2>&1)" ""

echo "=== 第 4 节 实现定义行为 ==="
has "C99 5.2.4.2.1：SCHAR_MIN 下限 -127" "$N1256" "SCHAR_MIN +-127 // "
has "C99 5.2.4.2.1：CHAR_BIT 至少 8" "$N1256" "^ *CHAR_BIT +8$"
has "C99 5.2.4.2.1：LONG_MIN 下限 -2147483647" "$N1256" "LONG_MIN +-2147483647 // "
has "C99 3.6 注 2：一个字节的位数由实现定义" "$N1256" "A byte is composed of a contiguous sequence of bits, the number of which is implementation-"
has "C99 3.6：字节大到能放下执行环境基本字符集的任意成员" "$N1256" "large enough to hold any member of the basic character"
has "C99 6.2.6.2p2：有符号整数三种表示之一，原码" "$N1256" "\(sign and magnitude\);$"
has "C99 6.2.6.1p5：某些表示不代表值，读它是未定义" "$N1256" "read by an lvalue expression that does"
has "C99 6.2.5p15：char 与 signed char 或 unsigned char 之一相同" "$N1256" "The implementation shall define char to have the same range"
has "C99 6.3.1.3p3：转换到装不下的有符号类型，结果由实现定义" "$N1256" "result is implementation-defined or an implementation-defined signal is raised"
has "C99 6.5.7p5：负数右移结果由实现定义" "$N1256" "If E1 has a signed type and a negative value, the"
has "C99 6.5.5p6：整数除法舍去小数部分" "$N1256" "the result of the / operator is the algebraic quotient with any"
pdftotext -layout "$SRC/c-standard/n3220.pdf" build/n3220.txt
N3220="$(cat build/n3220.txt)"
has "C23 草案 SCHAR_MIN 下限 -128" "$N3220" "#define SCHAR_MIN +-128 "
has "C23 草案：有符号整数只用二进制补码" "$N3220" "The sign representation defined in this document is called two.{1,3}s complement"
gcc -O0 impl_defined.c -o build/impl.gcc
clang -O0 impl_defined.c -o build/impl.clang
gcc -O0 -funsigned-char impl_defined.c -o build/impl.gcc.u
$RV-gcc -O0 impl_defined.c -o build/impl.rv
IG="$(./build/impl.gcc)"; IC="$(./build/impl.clang)"; IU="$(./build/impl.gcc.u)"; IR="$(rvrun ./build/impl.rv)"
printf '%s\n' "$IG" > build/impl.gcc.out; printf '%s\n' "$IR" > build/impl.rv.out
eq "x86-64 GCC 与 clang 的实现定义选择一致" "$IG" "$IC"
has "x86-64：CHAR_BIT 8，char 范围 -128 到 127" "$IG" "^CHAR_BIT=8 CHAR_MIN=-128 CHAR_MAX=127$"
has "x86-64：(char)0xff 为 -1" "$IG" "^\(char\)0xff=-1$"
has "RISC-V：char 范围 0 到 255" "$IR" "^CHAR_BIT=8 CHAR_MIN=0 CHAR_MAX=255$"
has "RISC-V：(char)0xff 为 255" "$IR" "^\(char\)0xff=255$"
has "x86-64 加 -funsigned-char 后 (char)0xff 为 255" "$IU" "^\(char\)0xff=255$"
has "x86-64 加 -funsigned-char 后 char 的范围是 0 到 255" "$IU" "^CHAR_BIT=8 CHAR_MIN=0 CHAR_MAX=255$"
has "本实现 SCHAR_MIN 为 -128" "$IG" "^SCHAR_MIN=-128 INT_MIN=-2147483648 LONG_MAX=9223372036854775807$"
has "x86-64：(signed char)200 为 -56" "$IG" "^\(signed char\)200=-56$"
has "RISC-V：(signed char)200 为 -56" "$IR" "^\(signed char\)200=-56$"
has "-8>>1 为 -4（算术右移）" "$IG" "^-8>>1=-4$"
has "-7/2 为 -3，-7%2 为 -1" "$IG" "^-7/2=-3 -7%2=-1$"
eq "两种机器除 char 那两行外输出相同" "$(grep -v -E 'CHAR_BIT|\(char\)' <<< "$IG")" "$(grep -v -E 'CHAR_BIT|\(char\)' <<< "$IR")"
PRE_X="$(gcc -dM -E - < /dev/null)"
PRE_R="$($RV-gcc -dM -E - < /dev/null)"
hasnt "x86-64 GCC 不预定义 __CHAR_UNSIGNED__" "$PRE_X" "__CHAR_UNSIGNED__"
has "RISC-V GCC 预定义 __CHAR_UNSIGNED__ 1" "$PRE_R" "^#define __CHAR_UNSIGNED__ 1$"
LIM="$(grep -n -E '#  define (CHAR_BIT|SCHAR_MIN)\b' /usr/include/limits.h)"
has "/usr/include/limits.h 定义 CHAR_BIT 8" "$LIM" $'#  define CHAR_BIT\t8$'
has "/usr/include/limits.h 定义 SCHAR_MIN (-128)" "$LIM" $'#  define SCHAR_MIN\t\\(-128\\)$'
eq "/usr/include/limits.h 第 54、57、58、61、81 行" "$(grep -n -E '#  define (CHAR_BIT|SCHAR_MIN|SCHAR_MAX|UCHAR_MAX|INT_MAX)\b' /usr/include/limits.h | tr '\n' '|')" $'54:#  define CHAR_BIT\t8|57:#  define SCHAR_MIN\t(-128)|58:#  define SCHAR_MAX\t127|61:#  define UCHAR_MAX\t255|81:#  define INT_MAX\t2147483647|'

echo "=== 第 5 节 区域特定行为 ==="
has "C99 附录 J.4 首条：基本字符集之外的源字符与执行字符" "$N1256" "Additional members of the source and execution character sets beyond the basic"
has "C99 6.4.2.1p3：标识符里可用哪些多字节字符由实现定义" "$N1256" "may allow multibyte characters that are not part of the basic source character set to"
has "C99 7.11.1.1p4：程序启动时相当于执行 setlocale(LC_ALL, \"C\")" "$N1256" '^ +setlocale\(LC_ALL, "C"\);$'
gcc -O0 locale_demo.c -o build/locale
LC_C="$(./build/locale C | tr '\n' '|')"
LC_U="$(./build/locale C.UTF-8 | tr '\n' '|')"
eq "C 区域：strlen 12，mbstowcs 失败返回 -1" "$LC_C" 'setlocale("C") -> C|strlen=12|mbstowcs=-1|'
eq "C.UTF-8 区域：strlen 12，mbstowcs 数出 4 个字符" "$LC_U" 'setlocale("C.UTF-8") -> C.UTF-8|strlen=12|mbstowcs=4|'
gcc -O0 zh.c -o build/zh.gcc
clang -O0 zh.c -o build/zh.clang 2>/dev/null
eq "GCC 编译中文标识符程序并输出" "$(./build/zh.gcc)" "一生一芯很简单"
eq "clang 编译中文标识符程序并输出" "$(./build/zh.clang)" "一生一芯很简单"
ZH89="$(gcc -std=c89 -pedantic -c zh.c -o /dev/null 2>&1)"; ZH89_RC=$?
has "GCC -std=c89 -pedantic 拒绝中文宏名" "$ZH89" "zh\.c:6:9: error: macro names must be identifiers"
eq "GCC -std=c89 -pedantic 编译失败" "$ZH89_RC" "1"
eq "GCC -std=c99 -pedantic 无诊断" "$(gcc -std=c99 -pedantic -c zh.c -o /dev/null 2>&1)" ""
gcc -O0 -c zh.c -o build/zh.o
has "目标文件里的函数符号就是 UTF-8 中文名" "$(nm build/zh.o)" "^0000000000000000 T 字符串拼接$"

echo "=== 第 6 节 未定义行为 ==="
gcc -O0 oob.c -o build/oob.sp 2>/dev/null
gcc -O0 -fno-stack-protector oob.c -o build/oob.nosp 2>/dev/null
R1="$(./build/oob.sp)"; R2="$(./build/oob.sp)"; R3="$(./build/oob.sp)"
printf '%s\n%s\n%s\n' "$R1" "$R2" "$R3" > build/oob.sp.out
echo "        实得：$R1 / $R2 / $R3"
if [ "$R1" != "$R2" ] || [ "$R2" != "$R3" ]; then ok "默认构建三次运行读出的 a[10] 不全相同"; else no "默认构建三次运行读出的 a[10] 不全相同" "三次都是 $R1"; fi
LOWB="$(for v in "$R1" "$R2" "$R3"; do n="${v##* }"; echo $(( n & 255 )); done | tr '\n' ' ')"
eq "三个值的最低字节都是 0" "$LOWB" "0 0 0 "
eq "关掉栈保护后三次都读出 0" "$(./build/oob.nosp)/$(./build/oob.nosp)/$(./build/oob.nosp)" "a[10] = 0/a[10] = 0/a[10] = 0"
gcc -O0 -S oob.c -o build/oob.s
OS="$(cat build/oob.s)"
has "汇编：从 %fs:40 取出栈保护值" "$OS" $'^\tmovq\t%fs:40, %rax$'
has "汇编：栈保护值存到 -8(%rbp)" "$OS" $'^\tmovq\t%rax, -8\\(%rbp\\)$'
has "汇编：数组从 -48(%rbp) 开始清零" "$OS" $'^\tmovaps\t%xmm0, -48\\(%rbp\\)$'
has "汇编：a[10] 读的正是 -8(%rbp)" "$OS" $'^\tmovl\t-8\\(%rbp\\), %eax$'
eq "GCC -O0 -Wall 不报数组越界" "$(gcc -O0 -Wall -c oob.c -o /dev/null 2>&1)" ""
has "GCC -O2 -Wall 报 -Warray-bounds=" "$(gcc -O2 -Wall -c oob.c -o /dev/null 2>&1)" "oob\.c:4:3: warning: array subscript 10 is above array bounds of .int\[10\]. \[-Warray-bounds=\]"
has "clang -O0 默认即报 -Warray-bounds" "$(clang -O0 -c oob.c -o /dev/null 2>&1)" "oob\.c:4:26: warning: array index 10 is past the end of the array \(that has type 'int\[10\]'\) \[-Warray-bounds\]"
gcc -O0 -g -fsanitize=address oob.c -o build/oob.asan
ASAN="$(./build/oob.asan 2>&1)"; ASAN_RC=$?
printf '%s\n' "$ASAN" > build/oob.asan.out
has "ASan 报 stack-buffer-overflow" "$ASAN" "ERROR: AddressSanitizer: stack-buffer-overflow on address"
has "ASan 报读 4 字节" "$ASAN" "^READ of size 4 at "
has "ASan 指到 oob.c 第 4 行" "$ASAN" "in main .*/oob\.c:4$"
eq "ASan 让程序以退出码 1 结束" "$ASAN_RC" "1"
gcc -O2 -S ub_opt.c -o build/ub_opt.O2.s
gcc -O2 -fwrapv -S ub_opt.c -o build/ub_opt.wrapv.s
gcc -O0 -S ub_opt.c -o build/ub_opt.O0.s
gcc -O0 -fdump-tree-original -c ub_opt.c -o build/ub_opt.O0.o -dumpbase build/ub_opt
ORIG="$(cat build/ub_opt.006t.original)"
fn() { sed -n "/^$2:/,/^\t\.cfi_endproc/p" "$1"; }
eq "-O2：x + 1 > x 折叠成常数 1" "$(fn build/ub_opt.O2.s plus_one_greater | grep -E $'^\t[a-z]' | grep -v endbr64 | tr '\n' '|')" $'\tmovl\t$1, %eax|\tret|'
has "-O2 -fwrapv：改为与 INT_MAX 比较" "$(fn build/ub_opt.wrapv.s plus_one_greater)" $'^\tcmpl\t\\$2147483647, %edi$'
has "-O2：无符号版本与 -1 比较" "$(fn build/ub_opt.O2.s plus_one_greater_u)" $'^\tcmpl\t\\$-1, %edi$'
eq "-O2：deref_then_check 只剩一次读内存，空指针检查消失" "$(fn build/ub_opt.O2.s deref_then_check | grep -E $'^\t[a-z]' | grep -v endbr64 | tr '\n' '|')" $'\tmovl\t(%rdi), %eax|\tret|'
has "-O0：deref_then_check 保留与 0 的比较" "$(fn build/ub_opt.O0.s deref_then_check)" $'^\tcmpq\t\\$0, -24\\(%rbp\\)$'
CU="$(fn build/ub_opt.O2.s count_up)"
has "-O2：count_up 在 n > 0 时进入标号 .L7" "$CU" '^\.L7:$'
has "-O2：count_up 的循环体是 jmp .L7" "$CU" $'^\tjmp\t\\.L7$'
ORIG_P="$(sed -n '/^;; Function plus_one_greater (null)$/,/^}$/p' <<< "$ORIG" | tr -d '\n')"
has "前端 .original 里 plus_one_greater 已是 return 1" "$ORIG_P" "\{  return 1;\}$"
has "-O0 汇编里 plus_one_greater 也只剩 movl \$1" "$(fn build/ub_opt.O0.s plus_one_greater)" $'^\tmovl\t\\$1, %eax$'
has "前端 .original 里 deref_then_check 保留空指针检查" "$ORIG" "if \(p == 0B\)"
hasnt "-O2 -fwrapv：count_up 不再有死循环" "$(fn build/ub_opt.wrapv.s count_up)" $'^\tjmp\t'
gcc -O2 -fno-delete-null-pointer-checks -S ub_opt.c -o build/ub_opt.nonull.s
has "-O2 -fno-delete-null-pointer-checks：deref_then_check 保留空指针检查" "$(fn build/ub_opt.nonull.s deref_then_check)" $'^\ttestq\t%rdi, %rdi$'
$RV-gcc -O2 -S ub_opt.c -o build/ub_opt.rv.O2.s
eq "RISC-V -O2：plus_one_greater 也折叠成 li a0,1" "$(fn build/ub_opt.rv.O2.s plus_one_greater | grep -E $'^\t[a-z]' | tr '\n' '|')" $'\tli\ta0,1|\tret|'
eq "RISC-V -O2：deref_then_check 也只剩一次读内存" "$(fn build/ub_opt.rv.O2.s deref_then_check | grep -E $'^\t[a-z]' | tr '\n' '|')" $'\tlw\ta0,0(a0)|\tret|'
has "RISC-V -O2：count_up 也是死循环 j .L7" "$(fn build/ub_opt.rv.O2.s count_up)" $'^\tj\t\.L7$'
has "glibc dl-osinfo.h 第 40 行把栈保护值最低字节清零" "$(sed -n 40p "$SRC/glibc-2.43/sysdeps/generic/dl-osinfo.h")" "ret\.num &= ~\(uintptr_t\) 0xff;"
gcc -O0 ub_run.c -o build/ubrun.O0
gcc -O2 ub_run.c -o build/ubrun.O2
gcc -O0 -fsanitize=undefined ub_run.c -o build/ubrun.ubsan
gcc -O0 -fsanitize=undefined ub_opt.c -c -o build/ub_opt.ubsan.o
clang -O2 ub_run.c -o build/ubrun.clang2
eq "-O0：拆成两条语句后 plus_one_greater(INT_MAX) 为 0" "$(./build/ubrun.O0 2147483647)" "plus_one_greater(2147483647) = 0"
eq "-O2：plus_one_greater(INT_MAX) 为 1" "$(./build/ubrun.O2 2147483647)" "plus_one_greater(2147483647) = 1"
eq "clang -O2：plus_one_greater(INT_MAX) 为 1" "$(./build/ubrun.clang2 2147483647)" "plus_one_greater(2147483647) = 1"
objdump -dr build/ub_opt.ubsan.o > build/ub_opt.ubsan.dis
UBF="$(sed -n '/<plus_one_greater>:/,/^$/p' build/ub_opt.ubsan.dis)"
has "UBSan 构建里单表达式版本仍是 mov \$0x1,%eax" "$UBF" 'mov +\$0x1,%eax'
hasnt "UBSan 构建里单表达式版本没有溢出检查调用" "$UBF" "__ubsan_handle_add_overflow"
UBR="$(./build/ubrun.ubsan 2147483647 2>&1)"
has "两条语句版本的 UBSan 构建插入了溢出检查调用" "$(nm build/ubrun.ubsan)" "U __ubsan_handle_add_overflow"
has "UBSan 报有符号整数溢出" "$UBR" "ub_run\.c:4:7: runtime error: signed integer overflow: 2147483647 \+ 1 cannot be represented in type 'int'"
has "UBSan 报告后程序继续运行" "$UBR" "^plus_one_greater\(2147483647\) = 0$"

echo "=== 第 7 节 ABI ==="
pdftotext -layout "$SRC/riscv/riscv-abi.pdf" build/riscv-abi.txt
ABI="$(cat build/riscv-abi.txt)"
has "RISC-V psABI：char is unsigned." "$ABI" "^ *char is unsigned\.$"
has "RISC-V psABI：CHAR_BIT is 8." "$ABI" "^ *CHAR_BIT is 8\.$"
has "RISC-V psABI：结构体按最严格成员对齐" "$ABI" "Structs and unions are aligned to the alignment of their most strictly aligned member"
has "RISC-V psABI：RV32 的 long 为 4 字节" "$ABI" "^ +long +4 +4$"
has "RISC-V psABI：EF_RISCV_FLOAT_ABI_DOUBLE 为 0x0004" "$ABI" "EF_RISCV_FLOAT_ABI_DOUBLE \(0x0004\)"
has "RISC-V psABI：EF_RISCV_FLOAT_ABI_SINGLE 为 0x0002" "$ABI" "EF_RISCV_FLOAT_ABI_SINGLE \(0x0002\)"
has "RISC-V psABI：EF_RISCV_FLOAT_ABI_QUAD 为 0x0006" "$ABI" "EF_RISCV_FLOAT_ABI_QUAD \(0x0006\)"
has "RISC-V psABI：EF_RISCV_RVC 为 0x0001" "$ABI" "EF_RISCV_RVC \(0x0001\)"
has "登记文件：psABI v1.0 发布日期 2022-11-08" "$(cat "$REG/riscv-psabi-source.json")" "\"publishedUtc\": \"2022-11-08\""
has "RISC-V psABI：浮点 ABI 字段不同的目标文件链接时应报错" "$ABI" "Linker should report errors if object files of different value for float ABI field"
AMMK="$LAB_DIR/../../../../../../../ysyx-workbench/abstract-machine/scripts/riscv32-nemu.mk"
if [ -f "$AMMK" ]; then has "AM 的 riscv32-nemu 用 -march=rv32im_zicsr -mabi=ilp32" "$(cat "$AMMK")" "-march=rv32im_zicsr -mabi=ilp32"; else skip "AM 的 riscv32-nemu 用 -march=rv32im_zicsr -mabi=ilp32"; fi
layout() { awk '/^[a-z_]+:$/{n=$1} /^\t\.(word|long)\t/{if(n!=""){sub(":","",n); print n"="$2; n=""}}' "$1" | sort | tr '\n' ' '; }
gcc -O1 -S abi_layout.c -o build/layout.x86.s
$RV-gcc -O1 -S abi_layout.c -o build/layout.rv64.s
$RV-gcc -march=rv32imac -mabi=ilp32 -O1 -S abi_layout.c -o build/layout.rv32.s
LX="$(layout build/layout.x86.s)"; L64="$(layout build/layout.rv64.s)"; L32="$(layout build/layout.rv32.s)"
echo "        x86-64: $LX"; echo "        rv64:   $L64"; echo "        rv32:   $L32"
eq "x86-64 布局" "$LX" "al_double=8 char_ff=-1 off_d=8 off_s=16 sz_int=4 sz_llong=8 sz_long=8 sz_mix=24 sz_ptr=8 "
eq "RV64 LP64D 布局" "$L64" "al_double=8 char_ff=255 off_d=8 off_s=16 sz_int=4 sz_llong=8 sz_long=8 sz_mix=24 sz_ptr=8 "
eq "RV32 ILP32 布局" "$L32" "al_double=8 char_ff=255 off_d=8 off_s=16 sz_int=4 sz_llong=8 sz_long=4 sz_mix=24 sz_ptr=4 "
$RV-gcc -O1 -march=rv64imac -mabi=lp64 -c abi_half.c -o build/half.soft.o
$RV-gcc -O1 -march=rv64gc -mabi=lp64d -c abi_half.c -o build/half.hard.o
$RV-gcc -O1 -march=rv64gc -mabi=lp64d -c abi_use.c -o build/use.hard.o
gcc -O1 -c abi_half.c -o build/half.x86.o
$RV-objdump -dr build/half.soft.o > build/half.soft.dis
$RV-objdump -dr build/half.hard.o > build/half.hard.dis
$RV-objdump -dr build/use.hard.o > build/use.hard.dis
objdump -d build/half.x86.o > build/half.x86.dis
HS="$(cat build/half.soft.dis)"; HH="$(cat build/half.hard.dis)"; HX="$(cat build/half.x86.dis)"
has "软浮点 ABI：x/2 交给库函数 __muldf3" "$HS" $'R_RISCV_CALL_PLT\t__muldf3$'
hasnt "软浮点 ABI：没有浮点寄存器指令" "$HS" $'\tf[a-z.]+\tf'
has "双精度硬浮点 ABI：x 在 fa0 里直接 fmul.d" "$HH" $'\tfmul\\.d\tfa0,fa0,fa5$'
has "x86-64：x 在 %xmm0 里 mulsd" "$HX" "mulsd +0x0\(%rip\),%xmm0"
FS="$($RV-readelf -h build/half.soft.o | grep Flags)"
FH="$($RV-readelf -h build/use.hard.o | grep Flags)"
has "软浮点目标文件 e_flags 0x1" "$FS" "Flags: +0x1, RVC, soft-float ABI$"
has "硬浮点目标文件 e_flags 0x5" "$FH" "Flags: +0x5, RVC, double-float ABI$"
LDO="$($RV-ld -r build/half.soft.o build/use.hard.o -o build/mixed.o 2>&1)"; LD_RC=$?
has "链接器拒绝混合两种浮点 ABI" "$LDO" "use\.hard\.o: can't link double-float modules with soft-float modules"
eq "混合链接退出码 1" "$LD_RC" "1"
$RV-ld -r build/half.hard.o build/use.hard.o -o build/same.o 2>/dev/null
eq "同一 ABI 的两个目标文件可以合并" "$?" "0"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
