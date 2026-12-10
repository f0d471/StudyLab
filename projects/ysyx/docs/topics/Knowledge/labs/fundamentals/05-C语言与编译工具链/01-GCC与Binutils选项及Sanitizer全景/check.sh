#!/usr/bin/env bash
# 核对 fundamentals/05-C语言与编译工具链/01-GCC与Binutils选项及Sanitizer全景.md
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

if ! command -v gcc >/dev/null 2>&1 || ! command -v nm >/dev/null 2>&1; then
  echo "缺少必需工具"
  exit 1
fi

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"
has "Binutils 2.46 汇编器在位" "$(as --version | head -n1)" "GNU assembler .* 2\.46"
has "Binutils 2.46 nm 在位" "$(nm --version | head -n1)" "GNU nm .* 2\.46"

echo "=== 第 1 节 编译四阶段：一条命令三个进程 ==="
gcc -v stage_probe.c -o build/stage > build/stage_v.log 2>&1
V="$(cat build/stage_v.log)"
has "cc1 进程在链上（预处理与编译一体）" "$V" "/cc1 .*stage_probe\.c"
has "cc1 把汇编写到临时文件" "$V" "/cc1 .*-o /tmp/[A-Za-z0-9_]+\.s"
has "as 进程吃进临时汇编" "$V" "x86_64-linux-gnu-as .* /tmp/[A-Za-z0-9_]+\.s"
has "collect2 进程负责链接" "$V" "/collect2 .*-o .*build/stage"
has "发行版默认加固：-fstack-protector-strong" "$V" "-fstack-protector-strong"
has "发行版默认加固：-fcf-protection" "$V" "-fcf-protection"
has "默认 PIE：链接行带 -pie" "$V" " -pie "
gcc --save-temps stage_probe.c -o build/stage_st > /dev/null 2>&1
eq "save-temps 落盘 .i 预处理件" "$([ -f build/stage_st-stage_probe.i ] && echo yes)" "yes"
eq "save-temps 落盘 .s 汇编件" "$([ -f build/stage_st-stage_probe.s ] && echo yes)" "yes"
eq "save-temps 落盘 .o 目标件" "$([ -f build/stage_st-stage_probe.o ] && echo yes)" "yes"
eq "落盘链产出的可执行文件照常运行" "$(./build/stage_st)" "stage=ok"
gcc -v -E stage_probe.c -o build/stage_e.i > build/stage_e_v.log 2>&1
EV="$(cat build/stage_e_v.log)"
has "-E 时仍是 cc1（预处理模式）" "$EV" "/cc1 .*-E"
hasnt "-E 日志里没有独立 cpp 进程" "$EV" "/cpp "
eq "-E 产物 .i 落盘" "$([ -f build/stage_e.i ] && echo yes)" "yes"

echo "=== 第 3 节 警告分级：-Q --help=warnings 数出的阶梯 ==="
gcc -Q --help=warnings > build/warn_base.txt 2>&1
gcc -Q --help=warnings -Wall > build/warn_wall.txt 2>&1
gcc -Q --help=warnings -Wall -Wextra > build/warn_wextra.txt 2>&1
gcc -Q --help=warnings -Wall -Wextra -Wconversion -Wpedantic > build/warn_conv.txt 2>&1
eq "默认档启用 116 项警告" "$(grep -c '\[enabled\]' build/warn_base.txt)" "116"
eq "-Wall 档启用 170 项" "$(grep -c '\[enabled\]' build/warn_wall.txt)" "170"
eq "-Wall -Wextra 档启用 190 项" "$(grep -c '\[enabled\]' build/warn_wextra.txt)" "190"
eq "再加 -Wconversion -Wpedantic 达 197 项" "$(grep -c '\[enabled\]' build/warn_conv.txt)" "197"
gcc -std=c23 -O0 -Wall -c warn_probe.c -o build/wp.o 2> build/wp_wall.log
gcc -std=c23 -O0 -Wall -Wextra -c warn_probe.c -o build/wp.o 2> build/wp_wextra.log
gcc -std=c23 -O0 -Wall -Wextra -Wconversion -c warn_probe.c -o build/wp.o 2> build/wp_conv.log
eq "-Wall 档只踩 1 条（静态未用变量）" "$(grep -c 'warning:' build/wp_wall.log)" "1"
has "-Wall 抓 -Wunused-variable" "$(cat build/wp_wall.log)" "\[-Wunused-variable\]"
hasnt "-Wall 在 C 里不抓有符号无符号混比" "$(cat build/wp_wall.log)" "Wsign-compare"
eq "-Wextra 档踩 2 条" "$(grep -c 'warning:' build/wp_wextra.log)" "2"
has "-Wextra 抓 -Wsign-compare" "$(cat build/wp_wextra.log)" "\[-Wsign-compare\]"
eq "-Wconversion 档踩 3 条" "$(grep -c 'warning:' build/wp_conv.log)" "3"
has "-Wconversion 抓隐式窄化" "$(cat build/wp_conv.log)" "\[-Wconversion\]"

echo "=== 第 4 节 -g 系列：调试指令的阶梯 ==="
gcc -std=c23 -O0 -g0 -S dbg_probe.c -o build/dbg_g0.s 2>/dev/null
gcc -std=c23 -O0 -g -S dbg_probe.c -o build/dbg_g1.s 2>/dev/null
gcc -std=c23 -O0 -g3 -S dbg_probe.c -o build/dbg_g3.s 2>/dev/null
eq "-g0 汇编里零条 .loc" "$(grep -c '\.loc' build/dbg_g0.s)" "0"
eq "-g 汇编里 8 条 .loc" "$(grep -c '\.loc' build/dbg_g1.s)" "8"
eq "-g3 汇编里同样 8 条 .loc" "$(grep -c '\.loc' build/dbg_g3.s)" "8"
eq "-g 档 .file 声明 3 条" "$(grep -c '\.file' build/dbg_g1.s)" "3"
eq "-g3 多一条 .file（宏信息节）" "$(grep -c '\.file' build/dbg_g3.s)" "4"

echo "=== 第 5 节 Sanitizer：选项如何改链接行 ==="
gcc -v -fsanitize=address,undefined sym_probe.c -o build/sym_san > build/sym_san_v.log 2>&1
SAN="$(cat build/sym_san_v.log)"
has "cc1 收到 -fsanitize=address,undefined 插桩指令" "$SAN" "/cc1 .*-fsanitize=address,undefined"
has "链接行拉入 libasan 预初始化对象" "$SAN" "libasan_preinit\.o"
has "链接行挂 -lasan 且 --no-as-needed 保护" "$SAN" "--no-as-needed -lasan"
has "链接行挂 -lubsan" "$SAN" "-lubsan"

echo "=== 第 6 节 Binutils：符号三视图与 strip ==="
gcc -std=c23 -O0 sym_probe.c -o build/sym 2>/dev/null
NM="$(nm build/sym)"
has "nm 视图：exported 是全局文本符号 T" "$NM" "^0*[0-9a-f]+ T exported$"
has "nm 视图：hidden 是局部文本符号 t" "$NM" "^0*[0-9a-f]+ t hidden$"
has "nm 视图：global_used 是全局数据 D" "$NM" "^0*[0-9a-f]+ D global_used$"
has "nm 视图：static_used 是局部数据 d" "$NM" "^0*[0-9a-f]+ d static_used$"
has "nm 大小排序：exported 24 字节（0x18）" "$(nm -S --size-sort build/sym)" "^0*[0-9a-f]+ 0*18 T exported$"
OT="$(objdump -t build/sym)"
has "objdump -t：hidden 带局部标志 l F .text" "$OT" "l +F \.text[[:space:]]+0*10[[:space:]]+hidden"
has "objdump -t：exported 带全局标志 g F .text" "$OT" "g +F \.text[[:space:]]+0*18[[:space:]]+exported"
RE="$(readelf -s build/sym 2>/dev/null)"
has "readelf -s：.dynsym 只列 7 条动态符号" "$RE" "Symbol table '\.dynsym' contains 7 entries:"
has "readelf -s：.symtab 列全 41 条" "$RE" "Symbol table '\.symtab' contains 41 entries:"
cp build/sym build/sym_stripped && strip build/sym_stripped 2>/dev/null
has "strip 后 nm 报 no symbols" "$(nm build/sym_stripped 2>&1)" "no symbols"
has "strip 后 ELF 头还在（仍是 PIE）" "$(readelf -h build/sym_stripped 2>/dev/null)" "Type: +DYN \(Position-Independent Executable file\)"
has "strip 后 objdump -d 照样反汇编" "$(objdump -d build/sym_stripped 2>/dev/null)" "Disassembly of section \.text"
hasnt "strip 后反汇编不再有函数名标签" "$(objdump -d build/sym_stripped 2>/dev/null)" "<exported>:"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
