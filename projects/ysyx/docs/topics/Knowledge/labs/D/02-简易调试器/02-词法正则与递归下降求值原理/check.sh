#!/usr/bin/env bash
# 核对教程 D/02-简易调试器/02-词法正则与递归下降求值原理.md
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$LAB_DIR"
SRC="${SOURCES_DIR:-$(cd "$LAB_DIR/../../../../../../sources" && pwd)}"

PASS=0; FAIL=0; SKIP=0
ok()    { PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
no()    { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; }
skip()  { SKIP=$((SKIP+1)); printf '  SKIP  %s\n' "$1"; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "期望 $3，实得 $2"; fi; }
has()   { if grep -qE -e "$3" <<< "$2"; then ok "$1"; else no "$1" "输出里找不到 $3"; fi; }
hasnt() { if grep -qE -e "$3" <<< "$2"; then no "$1" "输出里不该有 $3"; else ok "$1"; fi; }

for tool in gcc pdftotext; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "缺少必需工具: $tool"
    exit 1
  fi
done

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"
has "glibc 2.43 在位" "$(ldd --version | head -n1)" "GLIBC 2\.43-.*\) 2\.43$"
has "pdftotext 在位" "$(pdftotext -v 2>&1 | head -n1)" "^pdftotext version [0-9]"

echo "=== 第 1 节 词法分析：正则切 token ==="
gcc -O0 -Wall -Wextra regex_lex.c -o build/lex 2> build/lex.cc
eq "regex_lex 零警告编译" "$(cat build/lex.cc)" ""
LEX="$(./build/lex '(~1 & 0x0f) | 2')"
printf '%s\n' "$LEX" > build/lex_table.out
eq "token 个数 8" "$(sed -n 1p build/lex_table.out)" "nr_token=8"
eq "token 表（括号、~、数、&、十六进制、)、|、数）" "$(tail -n 8 build/lex_table.out | tr '\n' '|')" \
  "tok[0] (    (|tok[1] ~    ~|tok[2] DEC  1|tok[3] &    &|tok[4] HEX  0x0f|tok[5] )    )|tok[6] |    ||tok[7] DEC  2|"
HX="$(./build/lex '0x10')"
eq "0x10 被一条 HEX 规则整体吃掉" "$(tr '\n' '|' <<< "$HX")" "nr_token=1|tok[0] HEX  0x10|"
DC="$(./build/lex '16')"
eq "16 被认成 DEC" "$(tr '\n' '|' <<< "$DC")" "nr_token=1|tok[0] DEC  16|"
WS="$(./build/lex '  12   &   3  ')"
hasnt "空白串被识别后丢弃，不进 token 表" "$WS" "WS"
eq "带空白输入的 token 个数 3" "$(sed -n 1p <<< "$WS")" "nr_token=3"
LE="$(./build/lex '1 # 2')"; LE_RC=$?
eq "非法字符报出位置 2" "$LE" "lex error at position 2"
eq "词法失败退出码 1" "$LE_RC" "1"
EQ1="$(./build/lex '0x')"; EQ1_RC=$?
eq "残缺十六进制 0x 在位置 1 报错" "$(sed -n 1p <<< "$EQ1") (rc=$EQ1_RC)" "lex error at position 1 (rc=1)"

echo "=== 第 2 节 括号判别的三种结果 ==="
gcc -O0 -Wall -Wextra paren_cases.c -o build/paren 2> build/paren.cc
eq "paren_cases 零警告编译" "$(cat build/paren.cc)" ""
PAR="$(./build/paren)"
printf '%s\n' "$PAR" > build/paren.out
eq "五例逐行输出" "$(tr '\n' '|' <<< "$PAR")" \
  "case 1 (~1)                   -> wrapped|case 2 (1 & (2 | 3))          -> wrapped|case 3 1 & (2 | 3)            -> not-wrapped|case 4 (1 & 2)) ^ ((3 | 4)    -> bad|case 5 (1 & 2) ^ (3 | 4)      -> not-wrapped|"

echo "=== 第 3 节 递归下降求值 ==="
gcc -O0 -Wall -Wextra rd_eval.c -o build/rd 2> build/rd.cc
eq "rd_eval 零警告编译" "$(cat build/rd.cc)" ""
: > build/vectors.out
vec() {
  local e="$1"; local want="$2"
  local got
  got="$(./build/rd "$e")"
  printf '%s => %s\n' "$e" "$got" >> build/vectors.out
  eq "向量 $e 求值为 $want" "$got" "$want"
}
vec '~0' '4294967295'
vec '1 | 2 ^ 3 & ~0' '1'
vec '10 - 2 - 3' '5'
vec '(1 | 2) ^ 3' '0'
vec '0xff & 0x0f' '15'
vec '~(3 | 4) - -1' '4294967289'
vec '~0 & 1' '1'
vec '- 5 - 3' '4294967288'
BAD1="$(./build/rd '(1 &')"; BAD1_RC=$?
eq "截断表达式报 bad expression" "$BAD1" "bad expression"
eq "截断表达式退出码 1" "$BAD1_RC" "1"
eq "空括号对是不合法表达式" "$(./build/rd '()')" "bad expression"
eq "空表达式不合法" "$(./build/rd '')" "bad expression"
eq "悬空双目不合法" "$(./build/rd '3 & |')" "bad expression"

echo "=== 第 4 节 单双目消歧 ==="
D1="$(./build/rd -t '3 - -2')"
printf '%s\n' "$D1" > build/dump1.out
eq "3 - -2 的分类：b- 在前 u- 在后" "$(sed -n '2,3p' build/dump1.out | tr '\n' '|')" "tok[1] b-   -|tok[2] u-   -|"
eq "3 - -2 求值 5" "$(sed -n 5p build/dump1.out)" "value=5"
D2="$(./build/rd -t '--2')"
printf '%s\n' "$D2" > build/dump2.out
eq "--2 两个都归类 u-" "$(sed -n '1,2p' build/dump2.out | tr '\n' '|')" "tok[0] u-   -|tok[1] u-   -|"
eq "--2 求值 2" "$(sed -n 4p build/dump2.out)" "value=2"

echo "=== 第 5 节 随机差分与三方对照 ==="
pdftotext -layout "$SRC/c-standard/n1256.pdf" build/n1256.txt
N1256="$(cat build/n1256.txt)"
has "C99 6.3.1.3p2：无符号转换反复加减最大值加一，结果唯一" "$N1256" "converted by repeatedly adding or"
has "C99 6.3.1.3p3：有符号装不下是实现定义或信号" "$N1256" "result is implementation-defined or an implementation-defined signal is raised"
gcc -O0 -Wall -Wextra gen_diff.c -o build/gen 2> build/gen.cc
eq "gen_diff 零警告编译" "$(cat build/gen.cc)" ""
./build/gen gen 5000 42 > build/cases5000.txt
eq "批量用例行数 5000" "$(wc -l < build/cases5000.txt)" "5000"
cut -f2 build/cases5000.txt | ./build/rd > build/got5000.txt
eq "批量求值输出行数 5000" "$(wc -l < build/got5000.txt)" "5000"
MIS="$(paste <(cut -f1 build/cases5000.txt) build/got5000.txt | awk -F'\t' '$1!=$2' | wc -l)"
eq "两栈参照 vs 递归下降：5000 例 0 失配" "$MIS" "0"
./build/gen gen 2000 1234 > build/cases2000.txt
cut -f2 build/cases2000.txt | ./build/rd > build/got2000.txt
MIS2="$(paste <(cut -f1 build/cases2000.txt) build/got2000.txt | awk -F'\t' '$1!=$2' | wc -l)"
eq "换种子重跑：2000 例 0 失配" "$MIS2" "0"
./build/gen gen 100 7 > build/g100.txt
./build/gen code 100 7 > build/g100.c
gcc -O0 build/g100.c -o build/g100run 2> build/g100cc.txt
eq "gcc 对照程序零警告编译" "$(cat build/g100cc.txt)" ""
./build/g100run > build/g100.ref
cut -f1 build/g100.txt > build/g100.exp
if cmp -s build/g100.exp build/g100.ref; then ok "gcc 参照校验两栈求值器：100 例逐值一致"; else no "gcc 参照校验两栈求值器：100 例逐值一致" "diff 见 build/g100.exp 与 build/g100.ref"; fi
printf '%s\n' "$(sed -n 1p build/g100.txt)" > build/g100.first
FMT="$(awk -F'\t' 'NF==2 && $1 ~ /^[0-9]+$/ && $2 != "" {print "ok"}' build/g100.first)"
eq "样例用例的格式为 期望值<TAB>表达式" "$FMT" "ok"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
