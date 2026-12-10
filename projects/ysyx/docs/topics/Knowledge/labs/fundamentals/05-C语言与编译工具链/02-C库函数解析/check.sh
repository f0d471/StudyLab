#!/usr/bin/env bash
# 核对 fundamentals/05-C语言与编译工具链/02-C库函数解析.md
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
  echo "缺少必需工具"
  exit 1
fi

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"
has "man 手册系统在位" "$(man --version 2>/dev/null | head -n1)" "man 2\.13"

echo "=== 第 1 节 strtok：改写原串与静态状态 ==="
gcc -std=c23 -O0 -Wall -Wextra strtok_probe.c -o build/strtok_probe 2> build/strtok.cc
eq "strtok_probe 零警告编译" "$(cat build/strtok.cc)" ""
T="$(./build/strtok_probe)"
has "tok_1=a（前导分隔符不存在）" "$T" "^tok_1=a$"
has "tok_2=b：连续分隔符当一个用，b 是正常 token" "$T" "^tok_2=b$"
has "tok_3=c：b 与 c 间双逗号没有产生空 token" "$T" "^tok_3=c$"
eq "token 恰 3 个" "$(grep -cE '^tok_[0-9]+' <<< "$T")" "3"
has "原串逐字节：两个逗号被换成 0，其余原样" "$T" "^tok_bytes=97,0,98,0,44,99,0,$"
S="$(./build/strtok_probe state)"
has "交错切两路：第二路劫走内部状态（b2 冒名 b1 位）" "$S" "^mix_b1=b2$"
has "静态状态只认最后一次调用：mix_b2=c2" "$S" "^mix_b2=c2$"
hasnt "第一路的 b1 再也回不来" "$S" "mix_b1=b1"

echo "=== 第 2 节 strtol：endptr 与溢出 ==="
gcc -std=c23 -O0 -Wall -Wextra strtol_probe.c -o build/strtol_probe 2> build/strtol.cc
eq "strtol_probe 零警告编译" "$(cat build/strtol.cc)" ""
L="$(./build/strtol_probe)"
has "纯数字：42 全消费（endchar=0 即 NUL）" "$L" "^plain_42 val=42 consumed=2 endchar=0 errno=0$"
has "前导空白被跳过" "$L" "^space_42 val=42 consumed=5 endchar=0 errno=0$"
has "endptr 停在 abc：消费 3 字符、endchar=97（a）" "$L" "^tail_abc val=123 consumed=3 endchar=97 errno=0$"
has "base=0 认出 0x 前缀：31" "$L" "^hex_auto val=31 consumed=4 endchar=0 errno=0$"
has "base=0 认出 0b 二进制前缀（C23，glibc 2.38+）：5" "$L" "^bin_auto val=5 consumed=5 endchar=0 errno=0$"
has "base=0 认出八进制 017：15" "$L" "^oct_auto val=15 consumed=3 endchar=0 errno=0$"
has "base=36 认出 zz：1295" "$L" "^base36 val=1295 consumed=2 endchar=0 errno=0$"
has "无数字可解析：val=0 consumed=0" "$L" "^no_digit val=0 consumed=0 endchar=104 errno=0$"
O="$(./build/strtol_probe overflow)"
has "正溢出钳到 LONG_MAX 且 errno=ERANGE(34)" "$O" "^ovf_big val=9223372036854775807 consumed=23 endchar=0 errno=34$"
has "负溢出钳到 LONG_MIN" "$O" "^ovf_small val=-9223372036854775808 consumed=24 endchar=0 errno=34$"

echo "=== 第 3 节 sscanf：返回值三态与 %n ==="
gcc -std=c23 -O0 -Wall -Wextra sscanf_probe.c -o build/sscanf_probe 2> build/sscanf.cc
eq "sscanf_probe 零警告编译" "$(cat build/sscanf.cc)" ""
F="$(./build/sscanf_probe)"
has "全部匹配：返回 2" "$F" "^full got=2 cmd=si a=4$"
has "部分匹配：返回 2，b 保持原值 -1" "$F" "^partial got=2 cmd=si a=4 b=-1$"
has "匹配失败：返回 0，目标变量保持原值" "$F" "^match_fail got=0 a=-1$"
has "%n 记下已消费字符数 6" "$F" "^npos got=1 cmd=hello n=6$"
has "域宽 %3d 截断成 123" "$F" "^width got=1 a=123$"
has "%*d 抑制赋值：跳过 2 取 3" "$F" "^suppress got=2 a=1 b=3$"
has "format 里一个空格吞掉全部连续空白（5 个空格，n=10）" "$F" "^spaces got=1 cmd=hello n=10$"
X="$(./build/sscanf_probe x)"
has "%x 读 0x 前缀十六进制：16" "$X" "^hexx got=1 val=16$"

echo "=== 第 4 节 printf：转换说明与 -Wformat 最早信号 ==="
gcc -std=c23 -O0 -Wall -Wextra printf_probe.c -o build/printf_probe 2> build/printf.cc
eq "printf_probe 零警告编译" "$(cat build/printf.cc)" ""
P="$(./build/printf_probe)"
has "宽度 %5d 左补空格" "$P" "^d5=\[   42\]$"
has "零填充 %05d 连负号一起补" "$P" "^d05=\[-0042\]$"
has "精度 %.2f 四舍五入" "$P" "^f2=\[3\.14\]$"
has "字符串精度 %.3s 截断" "$P" "^s3=\[hel\]$"
has "%% 转出百分号" "$P" "^pct=\[100%\]$"
has "星宽 %*d 由参数给宽度" "$P" "^star=\[    42\]$"
has "%#x 带 0x 前缀" "$P" "^xh=\[0xff\]$"
has "%c 转换出单字符" "$P" "^c=\[A\]$"
has "printf 返回输出字符数 14（含换行符）" "$P" "^ret=14$"
gcc -std=c23 -O0 -Wall -Wformat -c format_bad.c -o build/format_bad.o 2> build/format_bad.log
has "-Wformat 抓参数不匹配（double 对 %d）" "$(cat build/format_bad.log)" "format '%d' expects argument of type 'int', but argument 2 has type 'double'"

echo "=== 第 5 节 readline：管道模式三态 ==="
gcc -std=c23 -O0 -Wall -Wextra readline_probe.c -o build/readline_probe -lreadline 2> build/readline.cc
eq "readline_probe 零警告编译（-lreadline 链接）" "$(cat build/readline.cc)" ""
R="$(printf 'a\n\nb\n' | ./build/readline_probe 2>/dev/null)"
has "普通行原样返回" "$R" "^read_1=\[a\]$"
has "空行返回空串不是 NULL" "$R" "^read_2=\[\]$"
has "提示符也走 stdout（非 tty 可见）" "$R" "^mini> a$"
has "EOF 且行空返回 NULL" "$R" "read_4=NULL$"

echo "=== 第 6 节 getopt_long：optind 推进与三态返回 ==="
gcc -std=c23 -O0 -Wall -Wextra getopt_probe.c -o build/getopt_probe 2> build/getopt.cc
eq "getopt_probe 零警告编译" "$(cat build/getopt.cc)" ""
G1="$(./build/getopt_probe -n 4 -x foo arg1 2>/dev/null)"
has "短选项带参：n=4 x=foo" "$G1" "^n=4 x=foo help=0$"
has "解析完 optind 指向首个非选项 arg1" "$G1" "^first_nonopt=arg1$"
has "optind 精确值 5（arg1 经 permute 落在末位）" "$G1" "^optind=5$"
G2="$(./build/getopt_probe --input=bar --help z 2>/dev/null)"
has "长选项等号写法：--input=bar 生效" "$G2" "^n=-1 x=bar help=1$"
has "长选项后剩余 z 是首个非选项" "$G2" "^first_nonopt=z$"
has "optind 精确值 3" "$G2" "^optind=3$"
G5="$(./build/getopt_probe -n 1 -- zz 2>/dev/null)"
has "'--' 终止选项解析：zz 成首个非选项" "$G5" "^first_nonopt=zz$"
has "'--' 后 optind 停在 4" "$G5" "^optind=4$"
G3="$(./build/getopt_probe -q 2>/dev/null)"
has "未知选项返回 '?' 且 optopt 记下 q" "$G3" "^unknown_opt char=q$"
G4="$(./build/getopt_probe -n 2>/dev/null)"
has "缺参数同样走 '?'，optopt 记下 n" "$G4" "^unknown_opt char=n$"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
