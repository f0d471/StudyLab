#!/usr/bin/env bash
# 核对 fundamentals/05-C语言与编译工具链/00-整数类型、转换规则与不确定行为全目录.md
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$LAB_DIR"

PASS=0; FAIL=0; SKIP=0
ok()    { PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
no()    { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; }
skip()  { SKIP=$((SKIP+1)); printf '  SKIP  %s\n' "$1"; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "期望 $3，实得 $2"; fi; }
has()   { if grep -qE -e "$3" <<< "$2"; then ok "$1"; else no "$1" "输出里找不到 $3"; fi; }
hasnt() { if grep -qE -e "$3" <<< "$2"; then no "$1" "输出里不该有 $3"; else ok "$1"; fi; }

if ! command -v gcc >/dev/null 2>&1; then
  echo "缺少必需工具: gcc"
  exit 1
fi

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"

echo "=== 第 1 节 宽度契约：<limits.h> 的承诺 ==="
gcc -std=c23 -O0 limits.c -o build/limits && ./build/limits > build/limits.out
LIM="$(cat build/limits.out)"
has "字节位数 8" "$LIM" "^char_bit=8$"
has "signed char 契约 [-128, 127]、unsigned char 上限 255" "$LIM" "^schar_min=-128 schar_max=127 uchar_max=255$"
has "char 实取有符号：[-128, 127]（实现定义，本实现选了带符号）" "$LIM" "^char_min=-128 char_max=127$"
has "short 契约 [-32768, 32767]、unsigned short 上限 65535" "$LIM" "^shrt_min=-32768 shrt_max=32767 ushrt_max=65535$"
has "int 契约 [-2147483648, 2147483647]、unsigned 上限 4294967295" "$LIM" "^int_min=-2147483648 int_max=2147483647 uint_max=4294967295$"
has "long 与 long long 同宽：[-9223372036854775808, 9223372036854775807]" "$LIM" "^long_min=-9223372036854775808 long_max=9223372036854775807 ulong_max=18446744073709551615$"
has "long long 契约同 64 位满幅" "$LIM" "^llong_min=-9223372036854775808 llong_max=9223372036854775807 ullong_max=18446744073709551615$"

echo "=== 第 2 节 编译期警告：隐式窄化与常量溢出 ==="
for f in promote conv shift overflow divzero oob uaconv warnings; do
  gcc -std=c23 -O0 -Wall -Wextra -Wconversion -c "$f.c" -o "build/$f.o" 2> "build/$f.warn.log"
done
has "常量 300 装不进 unsigned char：-Woverflow" "$(cat build/warnings.warn.log)" "unsigned conversion from .int. to .unsigned char. changes value from .300. to .44. \[-Woverflow\]"
has "常量 200 装不进 signed char：-Wconversion" "$(cat build/warnings.warn.log)" "conversion from .int. to .signed char. changes value from .200. to .-56. \[-Wconversion\]"
has "常量表达式 INT_MAX+1 整型溢出：-Woverflow" "$(cat build/warnings.warn.log)" "integer overflow in expression of type .int. results in .-2147483648. \[-Woverflow\]"
has "short s = 40000 初始化即窄化：-Wconversion" "$(cat build/promote.warn.log)" "conversion from .int. to .short int. changes value from .40000. to .-25536. \[-Wconversion\]"
has "有符号无符号混比：-Wsign-compare" "$(cat build/promote.warn.log)" "comparison of integer expressions of different signedness: .int. and .unsigned int. \[-Wsign-compare\]"
has "提升后恒真比较：-Wtype-limits" "$(cat build/promote.warn.log)" "comparison is always true due to limited range of data type \[-Wtype-limits\]"
eq "conv.c 零警告" "$(cat build/conv.warn.log)" ""
eq "shift.c 零警告" "$(cat build/shift.warn.log)" ""
eq "overflow.c 零警告" "$(cat build/overflow.warn.log)" ""
eq "divzero.c 零警告" "$(cat build/divzero.warn.log)" ""
eq "oob.c 零警告" "$(cat build/oob.warn.log)" ""
eq "uaconv.c 零警告" "$(cat build/uaconv.warn.log)" ""

gcc -std=c23 -O0 warnings.c -o build/warnings && ./build/warnings > build/warnings.out
W="$(cat build/warnings.out)"
has "常量窄化到 unsigned char 按 2^8 取模得 44" "$W" "^narrow_const_uc=44$"
has "常量窄化到 signed char 得 -56（实现定义，gcc 取模）" "$W" "^narrow_const_sc=-56$"
has "int 结果隐式落进 short 得 -15488" "$W" "^narrow_implicit=-15488$"
has "常量溢出折叠成 INT_MIN（UB 值，不是契约）" "$W" "^const_ovf_fold=-2147483648$"

echo "=== 第 3 节 整数提升：小类型运算一律先升位 ==="
gcc -std=c23 -O0 promote.c -o build/promote && ./build/promote > build/promote.out
P="$(cat build/promote.out)"
has "'a' 这个字符常量的类型是 int（宽 4）" "$P" "^sizeof_char_expr=4$"
has "char+char 在 int 里算" "$P" "^sizeof_char_plus=4$"
has "unsigned char+unsigned char 也在 int 里算" "$P" "^sizeof_uchar_plus=4$"
has "signed char 移位前先提升成 int" "$P" "^sizeof_schar_shift=4$"
has "相等比较的结果类型是 int" "$P" "^sizeof_eq_expr=4$"
has "200+200 在 int 里得 400（提升救了它）" "$P" "^uc_plus_uc=400$"
has "回窄才绕回：144" "$P" "^uc_wrap_back=144$"
has "-100+-100 在 int 里得 -200" "$P" "^sc_plus_sc=-200$"
has "回窄才绕回：56" "$P" "^sc_wrap_back=56$"
has "s 已在初始化时窄化成 -25536，相加得 -51072" "$P" "^s_plus_s=-51072$"
has "装得下的 30000+30000 提升后得 60000" "$P" "^s2_plus_s2=60000$"
has "-51072 回窄 short 得 14464（mod 2^16）" "$P" "^short_wrap_back=14464$"
has "60000+60000 提升后 int 装得下" "$P" "^us_plus_us=120000$"
has "int 与 unsigned 比：-1 换成 UINT_MAX 身份" "$P" "^int_lt_unsigned=0$"
has "signed char 与 int 比：提升后值保留" "$P" "^schar_lt_int=1$"
has "200 与 -100 都升成 int 再比" "$P" "^uchar_lt_int=0$"

echo "=== 第 4 节 转换取值规则：取模、截断、实现定义 ==="
gcc -std=c23 -O0 conv.c -o build/conv && ./build/conv > build/conv.out
C="$(cat build/conv.out)"
has "0u-1 按 2^32 取模得 UINT_MAX" "$C" "^unsigned_zero_minus_one=4294967295$"
has "-1 到 unsigned char 得 255" "$C" "^uchar_from_minus1=255$"
has "300 到 unsigned char 得 44" "$C" "^uchar_from_300=44$"
has "65537 到 unsigned short 得 1" "$C" "^ushort_from_65537=1$"
has "200 到 signed char 得 -56（实现定义）" "$C" "^schar_from_200=-56$"
has "100000 到 short 得 -31072（实现定义）" "$C" "^short_from_100000=-31072$"
has "任何非零落到 _Bool 都是 1" "$C" "^bool_from_two=1$"
has "浮点朝零截断：1.9 得 1" "$C" "^trunc_pos=1$"
has "浮点朝零截断：-1.9 得 -1" "$C" "^trunc_neg=-1$"
has "-1.5 截断得 -1（不是四舍五入）" "$C" "^trunc_half=-1$"
has "1e10 在 unsigned long 值域内，转换有定义" "$C" "^ulong_from_1e10=10000000000$"

echo "=== 第 5 节 移位：有定义的部分 ==="
gcc -std=c23 -O0 shift.c -o build/shift && ./build/shift > build/shift.out
S="$(cat build/shift.out)"
has "1u<<31 无符号左移永不溢出" "$S" "^unsigned_1sh31=2147483648$"
has "1<<30 在 int 里可表示，有定义" "$S" "^signed_1sh30=1073741824$"
has "-1>>1 是实现定义（gcc 算术移位得 -1）" "$S" "^neg_right=-1$"
has "-5>>1 同为实现定义（得 -3）" "$S" "^neg_right_2=-3$"
has "无符号右移补零：UINT_MAX>>1 得 2147483647" "$S" "^uminus_right=2147483647$"
has "200<<1 先提升成 int 再移得 400" "$S" "^uchar_promo_shift=400$"

echo "=== 第 6 节 溢出与除法的有定义对照 ==="
gcc -std=c23 -O0 overflow.c -o build/overflow && ./build/overflow > build/overflow.out
O="$(cat build/overflow.out)"
has "同样的加法落到 unsigned 就是取模" "$O" "^uadd_wrap=2147483648$"
has "0u-1 得 UINT_MAX" "$O" "^usub_wrap=4294967295$"
has "INT_MAX*2 落到 unsigned 得 4294967294" "$O" "^umul_wrap=4294967294$"
has "商朝零截断：-7/2 得 -3" "$O" "^trunc_div_neg=-3$"
has "余数跟被除数同号：-7%2 得 -1" "$O" "^mod_sign=-1$"

echo "=== 第 7 节 通常算术转换矩阵 ==="
gcc -std=c23 -O0 uaconv.c -o build/uaconv && ./build/uaconv > build/uaconv.out
U="$(cat build/uaconv.out)"
has "宽度表：1/1/1、2/2/4/4、8/8/8/8（LP64）" "$U" "^sizeof_char=1 sizeof_schar=1 sizeof_uchar=1$"
has "宽度表第二行" "$U" "^sizeof_short=2 sizeof_ushort=2 sizeof_int=4 sizeof_uint=4$"
has "宽度表第三行：long 与 long long 同宽 8" "$U" "^sizeof_long=8 sizeof_ulong=8 sizeof_ll=8 sizeof_ull=8$"
has "unsigned char + int -> int（小无符号升位后值保留）" "$U" "^unsigned char[[:space:]]+\+[[:space:]]+int[[:space:]]+-> int$"
has "unsigned short + int -> int" "$U" "^unsigned short[[:space:]]+\+[[:space:]]+int[[:space:]]+-> int$"
has "unsigned int + int -> unsigned int（同宽 unsigned 赢）" "$U" "^unsigned int[[:space:]]+\+[[:space:]]+int[[:space:]]+-> unsigned int$"
has "unsigned int + long -> long（LP64 的 long 装得下全部 uint）" "$U" "^unsigned int[[:space:]]+\+[[:space:]]+long[[:space:]]+-> long$"
has "unsigned int + unsigned long -> unsigned long" "$U" "^unsigned int[[:space:]]+\+[[:space:]]+unsigned long[[:space:]]+-> unsigned long$"
has "long + unsigned int -> long（对称行）" "$U" "^long[[:space:]]+\+[[:space:]]+unsigned int[[:space:]]+-> long$"
has "unsigned long + long -> unsigned long（long 装不下，取对应无符号）" "$U" "^unsigned long[[:space:]]+\+[[:space:]]+long[[:space:]]+-> unsigned long$"
has "unsigned int + long long -> long long" "$U" "^unsigned int[[:space:]]+\+[[:space:]]+long long[[:space:]]+-> long long$"
has "long long + unsigned long -> unsigned long long" "$U" "^long long[[:space:]]+\+[[:space:]]+unsigned long[[:space:]]+-> unsigned long long$"
has "unsigned long + long long -> unsigned long long（对称行）" "$U" "^unsigned long[[:space:]]+\+[[:space:]]+long long[[:space:]]+-> unsigned long long$"
has "int + unsigned long long -> unsigned long long" "$U" "^int[[:space:]]+\+[[:space:]]+unsigned long long[[:space:]]+-> unsigned long long$"
eq "矩阵规模 121 行齐全" "$(grep -c -- ' -> ' build/uaconv.out)" "121"

echo "=== 第 8 节 UB 用例：普通构建的现场表现 ==="
gcc -std=c23 -O0 divzero.c -o build/divzero 2>/dev/null
A="$(./build/overflow add 2>&1)"; rc=$?
has "INT_MAX+1 静默回绕成 INT_MIN" "$A" "^ovf_add=-2147483648$"
eq "普通构建对加法溢出零反应（rc=0）" "$rc" "0"
B="$(./build/overflow sub 2>&1)"
has "INT_MIN-1 静默回绕成 INT_MAX" "$B" "^ovf_sub=2147483647$"
M="$(./build/overflow mul 2>&1)"
has "INT_MAX*2 静默回绕成 -2" "$M" "^ovf_mul=-2$"
N="$(./build/overflow minint -2147483648 2>&1)"; nrc=$?
has "INT_MIN/-1 编译成取负，静默得 INT_MIN" "$N" "^ovf_minint_div=-2147483648$"
eq "取负路径同样零反应（rc=0）" "$nrc" "0"
D1="$(./build/divzero div 2>&1)"; d1rc=$?
eq "整数除零普通构建死在 SIGFPE（136）" "$d1rc" "136"
D2="$(./build/divzero mod 2>&1)"; d2rc=$?
eq "模零同样 SIGFPE（136）" "$d2rc" "136"
W32="$(./build/shift wide 32 2>&1)"
has "移位计数超宽：x86 用低 5 位，1u<<32 实得 1" "$W32" "^shift_wide=1$"
NG="$(./build/shift neg 2>&1)"
has "负计数被掩成 31，1u<<-1 实得 2147483648" "$NG" "^shift_neg=2147483648$"
SF="$(./build/shift soff 2>&1)"
has "1<<31 静默折叠成 INT_MIN" "$SF" "^shift_signed_oob=-2147483648$"
FB="$(./build/conv foob 2>&1)"
has "(int)1e10 得 x86 整数不定值 -2147483648" "$FB" "^float_to_int_oob=-2147483648$"

echo "=== 第 9 节 UBSan 构建：同一个用例逐个点名 ==="
gcc -std=c23 -O0 -g -fsanitize=undefined,float-cast-overflow overflow.c -o build/overflow_ubsan 2>/dev/null
gcc -std=c23 -O0 -g -fsanitize=undefined,float-cast-overflow divzero.c -o build/divzero_ubsan 2>/dev/null
gcc -std=c23 -O0 -g -fsanitize=undefined,float-cast-overflow shift.c -o build/shift_ubsan 2>/dev/null
gcc -std=c23 -O0 -g -fsanitize=undefined,float-cast-overflow conv.c -o build/conv_ubsan 2>/dev/null
UA="$(./build/overflow_ubsan add 2>&1)"
has "UBSan 点名加法溢出" "$UA" "signed integer overflow: 2147483647 \+ 1 cannot be represented in type .int."
UB="$(./build/overflow_ubsan sub 2>&1)"
has "UBSan 点名减法溢出" "$UB" "signed integer overflow: -2147483648 - 1 cannot be represented in type .int."
UM="$(./build/overflow_ubsan mul 2>&1)"
has "UBSan 点名乘法溢出" "$UM" "signed integer overflow: 2147483647 \* 2 cannot be represented in type .int."
UN="$(./build/overflow_ubsan minint -2147483648 2>&1)"
has "UBSan 点名 INT_MIN/-1 的除法" "$UN" "division of -2147483648 by -1 cannot be represented in type .int."
has "第二条报错暴露 gcc 把除法编译成了取负" "$UN" "negation of -2147483648 cannot be represented in type .int."
UD1="$(./build/divzero_ubsan div 2>&1)"
has "UBSan 点名除零（随后硬件照旧点火）" "$UD1" "runtime error: division by zero"
UD2="$(./build/divzero_ubsan mod 2>&1)"
has "UBSan 点名模零" "$UD2" "runtime error: division by zero"
UW="$(./build/shift_ubsan wide 32 2>&1)"
has "UBSan 点名移位计数超宽" "$UW" "shift exponent 32 is too large for 32-bit type .unsigned int."
UG="$(./build/shift_ubsan neg 2>&1)"
has "UBSan 点名负计数" "$UG" "shift exponent -1 is negative"
US="$(./build/shift_ubsan soff 2>&1)"
has "UBSan 点名有符号左移溢出" "$US" "left shift of 1 by 31 places cannot be represented in type .int."
UF="$(./build/conv_ubsan foob 2>&1)"
has "UBSan 点名浮点转整越界" "$UF" "1e\+10 is outside the range of representable values of type .int."

echo "=== 第 10 节 ASan：越界下标的两种命运 ==="
gcc -std=c23 -O0 oob.c -o build/oob_plain 2>/dev/null
OP="$(./build/oob_plain)"
has "合法路径：最后一个元素读出 40" "$OP" "^in_range_last=40$"
has "尾后一位置可以形成，只是不可解引用" "$OP" "^one_past_addr_ok=1$"
OP2="$(./build/oob_plain oob 2>&1)"; oprc=$?
has "越界写在普通构建静默通过（a[3] 读回不变）" "$OP2" "^oob_write_done=40$"
eq "普通构建对越界写零反应（rc=0）" "$oprc" "0"
gcc -std=c23 -O0 -g -fsanitize=address oob.c -o build/oob_asan 2>/dev/null
OA="$(./build/oob_asan oob 2>&1)"
has "ASan 点名 stack-buffer-overflow" "$OA" "ERROR: AddressSanitizer: stack-buffer-overflow on address 0x"
has "越界的是一次 4 字节写" "$OA" "WRITE of size 4"
has "报告指到具体对象与偏移" "$OA" "overflows this variable"
has "SUMMARY 行收口到源文件行号" "$OA" "SUMMARY: AddressSanitizer: stack-buffer-overflow .*oob\.c:12 in main"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
