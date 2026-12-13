#!/usr/bin/env bash
# 核对教程 D/01-从C到二进制/02-汇编链接与程序真起点.md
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

for tool in gcc riscv64-linux-gnu-gcc riscv64-linux-gnu-objdump riscv64-linux-gnu-readelf riscv64-linux-gnu-nm \
            objdump readelf nm clang llvm-objdump gdb strace qemu-riscv64 file dd od man; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "缺少必需工具: $tool"
    exit 1
  fi
done

RV=riscv64-linux-gnu
RVLIB=/usr/riscv64-linux-gnu
GDB="LC_ALL=C.UTF-8 gdb -q -batch -nx -iex 'set debuginfod enabled off'"

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"
has "RISC-V 交叉 GCC 15.2.0 在位" "$($RV-gcc --version | head -n1)" "riscv64-linux-gnu-gcc .* 15\.2\.0"
has "交叉 Binutils 2.46 在位" "$($RV-as --version | head -n1)" "GNU assembler .* 2\.46$"
has "clang 21.1.8 在位" "$(clang --version | head -n1)" "clang version 21\.1\.8"
has "GDB 17.1 在位" "$(gdb --version | head -n1)" "GNU gdb .* 17\.1$"
has "strace 6.19 在位" "$(strace -V | head -n1)" "strace -- version 6\.19$"
has "qemu-riscv64 10.2.1 在位" "$(qemu-riscv64 --version | head -n1)" "qemu-riscv64 version 10\.2\.1"
has "glibc 2.43 在位" "$(ldd --version | head -n1)" "GLIBC 2\.43-.*\) 2\.43$"
has "系统为 Ubuntu 26.04 LTS" "$(grep '^PRETTY_NAME=' /etc/os-release)" '^PRETTY_NAME="Ubuntu 26\.04 LTS"$'
has "内核 6.6.114.1-microsoft-standard-WSL2" "$(uname -r)" "^6\.6\.114\.1-microsoft-standard-WSL2$"
echo "        运行日期（UTC）：$(date -u +%F)"

echo "=== 第 1 节 汇编：文本指令变成二进制编码 ==="
$RV-gcc -O1 -S sum.c -o build/sum.s
SUM_S="$(cat build/sum.s)"
has "sum.s 中 main 用伪指令 call 调用 sum_to" "$SUM_S" $'^\tcall\tsum_to$'
has "sum.s 中用伪指令 lla 取字符串地址 .LC0" "$SUM_S" $'^\tlla\ta1,.LC0$'
has "sum.s 中 printf 被换成 __printf_chk" "$SUM_S" $'^\tcall\t__printf_chk@plt$'
has "sum.s 中字符串放在 .rodata 类节" "$SUM_S" $'^\t.section\t.rodata.str1.8'
has "sum.s 用 .globl 声明 sum_to 为全局符号" "$SUM_S" $'^\t.globl\tsum_to$'
has "sum.s 用 .globl 声明 main 为全局符号" "$SUM_S" $'^\t.globl\tmain$'
has "sum.s 代码放在 .text 节" "$SUM_S" $'^\t.text$'
ARCH_S="$(grep -E '^\s*\.attribute arch' build/sum.s)"
has "默认目标的 .attribute arch 含 B 扩展" "$ARCH_S" "_c2p0_b1p0_"
has "默认目标的 .attribute arch 含 Zba、Zbb" "$ARCH_S" "_zba1p0_zbb1p0_"
has "默认目标的 .attribute arch 含 Zcb" "$ARCH_S" "_zcb1p0_"

FORT_O1="$($RV-gcc -O1 -dM -E - < /dev/null | grep FORTIFY || true)"
FORT_O0="$($RV-gcc -O0 -dM -E - < /dev/null | grep FORTIFY || true)"
eq "-O1 时编译器预定义 _FORTIFY_SOURCE 3" "$FORT_O1" "#define _FORTIFY_SOURCE 3"
eq "-O0 时不定义 _FORTIFY_SOURCE" "$FORT_O0" ""

$RV-gcc -c build/sum.s -o build/sum.o
has "sum.o 是可重定位目标文件" "$(file build/sum.o)" "ELF 64-bit LSB relocatable, UCB RISC-V, RVC"
$RV-objdump -d build/sum.o > build/sum.o.dis
$RV-objdump -dr build/sum.o > build/sum.o.rdis
$RV-readelf -r build/sum.o > build/sum.o.rel
$RV-nm build/sum.o > build/sum.o.nm
$RV-readelf -S -W build/sum.o > build/sum.o.sec
SUM_O_DIS="$(cat build/sum.o.dis)"
SUM_O_RDIS="$(cat build/sum.o.rdis)"
SUM_O_REL="$(cat build/sum.o.rel)"
SUM_O_NM="$(cat build/sum.o.nm)"
has "sum.o 中 li a0,100 的编码为 06400513" "$SUM_O_DIS" $'^  1e:\t06400513 +\tli\ta0,100$'
W=$((0x$(awk -F'\t' '$1=="  1e:"{gsub(/ /,"",$2); print $2}' build/sum.o.dis)))
DEC="opcode=$((W & 0x7f)) rd=$(((W >> 7) & 31)) funct3=$(((W >> 12) & 7)) rs1=$(((W >> 15) & 31)) imm=$(((W >> 20) & 0xfff))"
eq "独立解码偏移 0x1e 处的指令字：opcode 19、rd 10、funct3 0、rs1 0、imm 100" "$DEC" "opcode=19 rd=10 funct3=0 rs1=0 imm=100"
has "sum.o 中 2 字节压缩指令 1141 为 addi sp,sp,-16" "$SUM_O_DIS" $'^  1a:\t1141 +\taddi\tsp,sp,-16$'
has "sum.o 中调用 sum_to 处为 auipc ra,0x0" "$SUM_O_DIS" $'^  22:\t00000097 +\tauipc\tra,0x0$'
has "sum.o 中调用 sum_to 的 jalr 偏移为 0" "$SUM_O_DIS" $'^  26:\t000080e7 +\tjalr\tra # 22 <main\\+0x8>$'
has "sum.o 中取字符串地址处为 auipc a1,0x0 + mv a1,a1" "$SUM_O_DIS" $'^  30:\t00058593 +\tmv\ta1,a1$'
has "重定位 R_RISCV_CALL_PLT 指向 sum_to（偏移 0x22）" "$SUM_O_RDIS" $'22: R_RISCV_CALL_PLT\tsum_to$'
has "重定位 R_RISCV_CALL_PLT 指向 __printf_chk（偏移 0x36）" "$SUM_O_RDIS" $'36: R_RISCV_CALL_PLT\t__printf_chk$'
has "重定位 R_RISCV_PCREL_HI20 指向 .LC0（偏移 0x2c）" "$SUM_O_RDIS" $'2c: R_RISCV_PCREL_HI20\t.LC0$'
has "R_RISCV_PCREL_LO12_I 的符号值是 auipc 所在偏移 2c" "$SUM_O_REL" "^000000000030 .* R_RISCV_PCREL_LO1 000000000000002c \.L0"
eq  "sum.o 的 .rela.text 共 10 项" "$(grep -c "^0000000000[0-9a-f]\{2\} " <<< "$(sed -n '/.rela.text/,/^$/p' build/sum.o.rel)")" "10"
eq  "sum.o 中 R_RISCV_BRANCH 共 2 项" "$(grep -c 'R_RISCV_BRANCH' build/sum.o.rel)" "2"
has "nm：__printf_chk 未定义 (U)" "$SUM_O_NM" "^ +U __printf_chk$"
has "nm：main 定义在 .text 偏移 0x1a" "$SUM_O_NM" "^000000000000001a T main$"
has "nm：sum_to 定义在 .text 偏移 0" "$SUM_O_NM" "^0000000000000000 T sum_to$"
has ".rodata.str1.8 节存放 8 字节字符串" "$(cat build/sum.o.sec)" "\.rodata\.str1\.8 +PROGBITS +0000000000000000 [0-9a-f]+ 000008 "
has ".rodata.str1.8 节按 8 字节对齐" "$(cat build/sum.o.sec)" "\.rodata\.str1\.8 .* 8$"

$RV-gcc -O1 -mno-relax -c sum.c -o build/sum_norelax.o
$RV-readelf -r build/sum_norelax.o > build/sum_norelax.o.rel
eq  "-mno-relax 时 R_RISCV_BRANCH 为 0 项" "$(grep -c 'R_RISCV_BRANCH' build/sum_norelax.o.rel)" "0"
eq  "-mno-relax 时 R_RISCV_RELAX 为 0 项" "$(grep -c 'R_RISCV_RELAX' build/sum_norelax.o.rel)" "0"
has "-mno-relax 时 .rela.text 只剩 4 项" "$(cat build/sum_norelax.o.rel)" "^Relocation section '\.rela\.text' at offset 0x[0-9a-f]+ contains 4 entries:$"
has "glibc 头文件把 printf 改写成 __printf_chk (__USE_FORTIFY_LEVEL - 1, ...)" "$(cat $RVLIB/include/bits/stdio2.h)" "^  __printf_chk \(__USE_FORTIFY_LEVEL - 1, __VA_ARGS__\)$"
eq "这句改写在 bits/stdio2.h 第 146 行" "$(sed -n 146p $RVLIB/include/bits/stdio2.h)" "  __printf_chk (__USE_FORTIFY_LEVEL - 1, __VA_ARGS__)"
eq "features.h 第 459 行定义级别 3" "$(sed -n 459p $RVLIB/include/features.h)" "#  define __USE_FORTIFY_LEVEL 3"

clang -O1 -c sum.c --target=riscv64-linux-gnu -o build/sum_clang.o
has "clang 目标文件的 arch 属性同样含 Zba、Zbb、Zcb" "$($RV-readelf -A build/sum_clang.o | grep Tag_RISCV_arch)" "_zcb1p0_.*_zba1p0_zbb1p0_"
llvm-objdump -d build/sum_clang.o > build/sum_clang.o.dis
llvm-objdump -dr build/sum_clang.o > build/sum_clang.o.rdis
CL_DIS="$(cat build/sum_clang.o.dis)"
has "clang 目标文件同为 elf64-littleriscv" "$CL_DIS" "file format elf64-littleriscv"
has "clang -O1 用乘法闭式替换求和循环" "$CL_DIS" $'\tmul\ta1, a1, a2$'
has "clang -O1 把 sum_to(100) 折叠成 lui a1, 0x1" "$CL_DIS" $'\tlui\ta1, 0x1$'
has "clang -O1 再加 0x3ba" "$CL_DIS" $'\taddi\ta1, a1, 0x3ba$'
CL_LO="$(grep -oE $'\taddi\ta1, a1, 0x[0-9a-f]+$' build/sum_clang.o.dis | grep -oE '0x[0-9a-f]+$')"
eq  "独立核算 0x1000 加 addi 立即数等于 5050" "$((0x1000 + ${CL_LO:-0}))" "5050"
eq  "clang -O1 不预定义 _FORTIFY_SOURCE" "$(clang -O1 --target=riscv64-linux-gnu -dM -E - < /dev/null | grep -c FORTIFY)" "0"
clang -O1 sum.c --target=riscv64-linux-gnu -o build/sum_clang -v 2> build/clang_v.log
CL_LINK="$(grep -E 'riscv64-linux-gnu-ld"' build/clang_v.log)"
has "clang 链接时调用 GNU ld" "$CL_LINK" '^ *"/usr/bin/riscv64-linux-gnu-ld"'
has "clang 链接时同样加入 Scrt1.o" "$CL_LINK" "riscv64-linux-gnu/lib/Scrt1\.o"
eq  "clang 产物运行输出 sum=5050" "$(qemu-riscv64 -L $RVLIB build/sum_clang)" "sum=5050"
has "clang 目标文件直接调用 printf" "$(cat build/sum_clang.o.rdis)" "R_RISCV_CALL_PLT[[:space:]]+printf$"

echo "=== 第 2 节 链接：符号解析与重定位 ==="
$RV-gcc -O1 -c link_main.c -o build/link_main.o
$RV-gcc -O1 -c link_add.c -o build/link_add.o
has "link_main.o 中 add3 未定义 (U)" "$($RV-nm build/link_main.o)" "^ +U add3$"
has "link_add.o 中 add3 已定义 (T)" "$($RV-nm build/link_add.o)" "^0000000000000000 T add3$"
$RV-objdump -dr build/link_main.o > build/link_main.o.rdis
has "link_main.o 偏移 0x6 处是带 R_RISCV_CALL_PLT add3 的 auipc" "$(cat build/link_main.o.rdis)" $'^\t\t\t6: R_RISCV_CALL_PLT\tadd3$'
LINK_MISS="$($RV-gcc build/link_main.o -o build/link_miss 2>&1)"; LINK_MISS_RC=$?
printf '%s\n' "$LINK_MISS" > build/link_miss.log
has "只链接 link_main.o 报 undefined reference to add3" "$LINK_MISS" "undefined reference to \`add3'"
[ "$LINK_MISS_RC" -ne 0 ] && ok "缺定义时链接失败 (退出码 $LINK_MISS_RC)" || no "缺定义时链接失败"
LINK_DUP="$($RV-gcc build/link_main.o build/link_add.o build/link_add.o -o build/link_dup 2>&1)"; LINK_DUP_RC=$?
printf '%s\n' "$LINK_DUP" > build/link_dup.log
has "重复链接 link_add.o 报 multiple definition of add3" "$LINK_DUP" "multiple definition of \`add3'"
[ "$LINK_DUP_RC" -ne 0 ] && ok "重复定义时链接失败 (退出码 $LINK_DUP_RC)" || no "重复定义时链接失败"
$RV-gcc build/link_main.o build/link_add.o -o build/link_ok
eq "两个目标文件链接后运行输出 add3(4)=7" "$(qemu-riscv64 -L $RVLIB build/link_ok)" "add3(4)=7"

$RV-gcc -O1 sum.c -o build/sum
$RV-objdump -d build/sum > build/sum.dis
SUM_DIS="$(cat build/sum.dis)"
SUM_MAIN="$(sed -n '/<main>:/,/^$/p' build/sum.dis)"
printf '%s\n' "$SUM_MAIN" > build/sum.main.dis
sed -n '/<sum_to>:/,/^$/p' build/sum.dis > build/sum.sum_to.dis
has "可执行文件中调用 sum_to 变成 jal 6a2" "$SUM_MAIN" $'^ 6c4:\tfdfff0ef +\tjal\t6a2 <sum_to>$'
W=$((0x$(awk -F'\t' '$1==" 6c4:"{gsub(/ /,"",$2); print $2}' build/sum.dis)))
JOFF=$(( (((W >> 31) & 1) << 20) | (((W >> 12) & 0xff) << 12) | (((W >> 20) & 1) << 11) | (((W >> 21) & 0x3ff) << 1) ))
[ "$JOFF" -ge $((1 << 20)) ] && JOFF=$((JOFF - (1 << 21)))
eq "独立解码 0x6c4 处 jal 指令字的跳转偏移为 -34" "$JOFF" "-34"
eq "0x6c4 + (-34) 等于 sum_to 的地址 0x6a2" "$(printf '%x' $((0x6c4 + JOFF)))" "$($RV-nm build/sum | awk '$3=="sum_to"{sub(/^0+/,"",$1); print $1}')"
has "可执行文件中取字符串地址为 auipc a1,0x0 + addi a1,a1,30" "$SUM_MAIN" $'^ 6ce:\t01e58593 +\taddi\ta1,a1,30 # 6e8'
has "可执行文件中调用 __printf_chk 变成 jal 5a0 <__printf_chk@plt>" "$SUM_MAIN" $'^ 6d4:\tecdff0ef +\tjal\t5a0 <__printf_chk@plt>$'
$RV-readelf -l -W build/sum > build/sum.phdr
has "第一个 LOAD 段文件偏移 0 映射到虚拟地址 0" "$(cat build/sum.phdr)" "LOAD +0x000000 0x0000000000000000 "
STR_AT="$(dd if=build/sum bs=1 skip=$((0x6ca + 30)) count=7 2>/dev/null | od -An -c | tr -s ' ')"
eq "文件偏移 0x6e8 处 7 字节为 sum=%d 换行" "$STR_AT" " s u m = % d \n"
$RV-objdump -s -j .rodata build/sum > build/sum.rodata
has ".rodata 转储里 0x6e8 起为 sum=%d" "$(cat build/sum.rodata)" "^ 06e0 01000200 00000000 73756d3d 25640a00"

$RV-gcc -O1 -Wl,--no-relax sum.c -o build/sum_norelax
sed -n '/<main>:/,/^$/p' <($RV-objdump -d build/sum_norelax) > build/sum_norelax.main.dis
NR_MAIN="$(cat build/sum_norelax.main.dis)"
has "--no-relax 时调用 sum_to 保持 auipc + jalr" "$NR_MAIN" $'\tjalr\t-34\\(ra\\) # 6b4 <sum_to>$'
MAIN_SZ="$($RV-nm -S build/sum | awk '$4=="main"{print $2}')"
NR_MAIN_SZ="$($RV-nm -S build/sum_norelax | awk '$4=="main"{print $2}')"
eq "松弛后 main 长 0x24 字节" "$MAIN_SZ" "0000000000000024"
eq "不松弛时 main 长 0x2c 字节" "$NR_MAIN_SZ" "000000000000002c"
$RV-nm -n build/sum | grep -E ' [tT] ' > build/sum.text.nm
$RV-nm -n build/sum_norelax | grep -E ' [tT] ' > build/sum_norelax.text.nm
SHIFT="$(join -1 3 -2 3 <(sort -k3 build/sum.text.nm) <(sort -k3 build/sum_norelax.text.nm) | awk '{printf "%s:%d\n", $1, strtonum("0x"$4) - strtonum("0x"$2)}' | sort -t: -k2,2n -k1,1 | tr '\n' ' ')"
echo "        不松弛版各函数后移字节数：$SHIFT"
eq "不松弛时 _start 不动，其后各函数依次后移" "$SHIFT" "_start:0 __do_global_dtors_aux:8 deregister_tm_clones:8 load_gp:8 register_tm_clones:8 frame_dummy:12 main:18 sum_to:18 "

$RV-gcc -O1 sum.c -o build/sum_v -v 2> build/gcc_v.log
grep collect2 build/gcc_v.log | tr ' ' '\n' | grep -E 'crt[^/]*\.o$|^-lc$|\.o$' > build/link_inputs.txt
LINK_INPUTS="$(sed -E 's#.*/##' build/link_inputs.txt | tr '\n' ' ')"
eq "链接输入顺序 Scrt1 crti crtbeginS 本文件 -lc crtendS crtn" "$(sed -E 's/cc[A-Za-z0-9]+\.o/SRC.o/' <<< "$LINK_INPUTS")" "Scrt1.o crti.o crtbeginS.o SRC.o -lc crtendS.o crtn.o "
$RV-nm $RVLIB/lib/Scrt1.o > build/Scrt1.nm
$RV-nm -S $RVLIB/lib/Scrt1.o > build/Scrt1.nmS
has "Scrt1.o 定义 4 字节的只读数据 _IO_stdin_used" "$(cat build/Scrt1.nmS)" "^0000000000000000 0000000000000004 R _IO_stdin_used$"
$RV-gcc -dumpspecs > build/specs.txt
has "specs：-static 时用 crt1.o" "$(cat build/specs.txt)" "static:crt1\.o%s;"
has "specs：生成 PIE 时用 Scrt1.o" "$(cat build/specs.txt)" "!no-pie:Scrt1\.o%s;"
$RV-nm /usr/lib/gcc-cross/riscv64-linux-gnu/15/crtbeginS.o > build/crtbeginS.nm
CRTB="$(cat build/crtbeginS.nm)"
has "crtbeginS.o 定义 frame_dummy" "$CRTB" " t frame_dummy$"
has "crtbeginS.o 定义 __do_global_dtors_aux" "$CRTB" " t __do_global_dtors_aux$"
has "crtbeginS.o 定义 __frame_dummy_init_array_entry" "$CRTB" " d __frame_dummy_init_array_entry$"
has "crtbeginS.o 定义 __do_global_dtors_aux_fini_array_entry" "$CRTB" " d __do_global_dtors_aux_fini_array_entry$"
SCRT_NM="$(cat build/Scrt1.nm)"
COLLECT="$(grep collect2 build/gcc_v.log)"
has "gcc 驱动给链接器加上 -pie" "$COLLECT" " -pie "
has "gcc 驱动给链接器加上 -z now" "$COLLECT" " -z now "
has "链接命令里有 -lgcc" "$COLLECT" " -lgcc "
$RV-gcc -O1 sum.c -o build/sum_map -Wl,-Map=build/sum.map
ARCH_MEM="$(sed -n '/^Archive member included/,/^$/p' build/sum.map)"
printf '%s\n' "$ARCH_MEM" > build/sum.map.members
hasnt "链接映射里没有从 libgcc.a 取出的成员" "$ARCH_MEM" "libgcc\.a"
has "Scrt1.o 定义 _start" "$SCRT_NM" "^0000000000000002 T _start$"
has "Scrt1.o 引用未定义的 main" "$SCRT_NM" "^ +U main$"
has "Scrt1.o 引用未定义的 __libc_start_main" "$SCRT_NM" "^ +U __libc_start_main$"
$RV-objdump -d $RVLIB/lib/Scrt1.o > build/Scrt1.dis
CRTI_DIS="$($RV-objdump -d /usr/lib/gcc-cross/riscv64-linux-gnu/15/crti.o)"
hasnt "RISC-V 的 crti.o 没有可反汇编的代码" "$CRTI_DIS" "Disassembly of section"
has "x86-64 的 crti.o 含 _init 函数开头" "$(objdump -d /usr/lib/x86_64-linux-gnu/crti.o)" "<_init>:"
$RV-readelf -S -W build/sum > build/sum.sec
has "可执行文件 .init_array 只有 8 字节 (一项)" "$(cat build/sum.sec)" "\.init_array +INIT_ARRAY +0000000000001db8 [0-9a-f]+ 000008 "
START_LINK="$($RV-gcc -O1 rv_start.c -o build/rv_start_crt 2>&1)"
printf '%s\n' "$START_LINK" > build/rv_start_crt.log
has "自带 _start 再按默认方式链接报 _start 重复定义" "$START_LINK" "multiple definition of \`_start'; .*Scrt1\.o"
has "同时报 Scrt1.o 找不到 main" "$START_LINK" "undefined reference to \`main'"

echo "=== 第 3 节 静态链接与动态链接 ==="
$RV-gcc -O1 -static sum.c -o build/sum_static
FILE_DYN="$(file build/sum)"; FILE_STA="$(file build/sum_static)"
printf '%s\n%s\n' "$FILE_DYN" "$FILE_STA" > build/file_types.log
has "默认产物是动态链接的 PIE" "$FILE_DYN" "pie executable, UCB RISC-V.*dynamically linked, interpreter /lib/ld-linux-riscv64-lp64d\.so\.1"
has "-static 产物是静态链接" "$FILE_STA" "LSB executable, UCB RISC-V.*statically linked"
SZ_DYN="$(stat -c %s build/sum)"; SZ_STA="$(stat -c %s build/sum_static)"
NM_DYN="$($RV-nm build/sum | wc -l)"; NM_STA="$($RV-nm build/sum_static | wc -l)"
printf 'size dyn=%s static=%s\nnm dyn=%s static=%s\n' "$SZ_DYN" "$SZ_STA" "$NM_DYN" "$NM_STA" > build/static_vs_dyn.log
[ "$SZ_DYN" -lt 20000 ] && [ "$SZ_STA" -gt 500000 ] && ok "动态版小于 20000 字节，静态版大于 500000 字节 (实得 $SZ_DYN / $SZ_STA)" || no "动态版小于 20000 字节，静态版大于 500000 字节" "实得 $SZ_DYN / $SZ_STA"
[ "$NM_DYN" -lt 100 ] && [ "$NM_STA" -gt 1000 ] && ok "动态版符号少于 100 个，静态版多于 1000 个 (实得 $NM_DYN / $NM_STA)" || no "动态版符号少于 100 个，静态版多于 1000 个" "实得 $NM_DYN / $NM_STA"
sed -n '/<main>:/,/^$/p' <($RV-objdump -d build/sum_static) > build/sum_static.main.dis
has "静态版 main 直接 jal 到 ___printf_chk" "$(cat build/sum_static.main.dis)" $'\tjal\t1718c <___printf_chk>$'
$RV-objdump -d -j .plt build/sum > build/sum.plt
has "PLT 桩从 0x1fd0 读出跳转目标" "$(sed -n '/<__printf_chk@plt>:/,/^$/p' build/sum.plt)" $'\tld\tt3,-1488\\(t3\\) # 1fd0 <__printf_chk@GLIBC_2.27>$'
$RV-readelf -r build/sum > build/sum.rel
$RV-objdump -s -j .got build/sum > build/sum.got
has "文件里 0x1fc8、0x1fd0 两个 GOT 槽预填 PLT 头地址 0x570" "$(cat build/sum.got)" "^ 1fc8 70050000 00000000 70050000 00000000 "
has "PLT 头从 0x570 开始" "$(cat build/sum.plt)" "^0000000000000570 <\.plt>:$"
eq ".rela.dyn 共 8 项" "$(grep -oE "'\.rela\.dyn' at offset 0x[0-9a-f]+ contains [0-9]+ entries" build/sum.rel | awk '{print $NF-0, $(NF-1)}')" "0 8"
SUM_REL="$(cat build/sum.rel)"
has ".rela.plt 在 0x1fd0 登记 __printf_chk 的 JUMP_SLOT" "$SUM_REL" "^000000001fd0 .* R_RISCV_JUMP_SLOT .* __printf_chk@GLIBC_2\.27"
$RV-readelf -d build/sum > build/sum.dyn
has "动态段带 BIND_NOW 标志 (-z now)" "$(cat build/sum.dyn)" "\(FLAGS\) +BIND_NOW"
has "动态段声明依赖 libc.so.6" "$(cat build/sum.dyn)" "\(NEEDED\) +Shared library: \[libc\.so\.6\]"
has "INTERP 段请求 /lib/ld-linux-riscv64-lp64d.so.1" "$(cat build/sum.phdr)" "Requesting program interpreter: /lib/ld-linux-riscv64-lp64d\.so\.1"
QNOL="$(qemu-riscv64 build/sum 2>&1)"; QNOL_RC=$?
printf '%s\nrc=%s\n' "$QNOL" "$QNOL_RC" > build/qemu_nolib.log
has "不给 -L 时动态版找不到解释器" "$QNOL" "Could not open '/lib/ld-linux-riscv64-lp64d\.so\.1'"
[ "$QNOL_RC" -ne 0 ] && ok "不给 -L 时退出码非 0 (实得 $QNOL_RC)" || no "不给 -L 时退出码非 0"
eq "给 -L 后动态版输出 sum=5050" "$(qemu-riscv64 -L $RVLIB build/sum)" "sum=5050"
eq "静态版不给 -L 也输出 sum=5050" "$(qemu-riscv64 build/sum_static)" "sum=5050"
eq "本沙箱直接执行 RISC-V 静态版也输出 sum=5050" "$(./build/sum_static 2>&1)" "sum=5050"
has "本沙箱直接执行 RISC-V 动态版报的是 qemu-riscv64 的错" "$(./build/sum 2>&1)" "^qemu-riscv64: Could not open '/lib/ld-linux-riscv64-lp64d\.so\.1'"
eq "沙箱内 /proc/sys/fs/binfmt_misc 是空目录" "$(ls -A /proc/sys/fs/binfmt_misc 2>/dev/null | wc -l)" "0"

echo "=== 第 4 节 执行：从 execve 到 main ==="
gcc -O1 sum.c -o build/sum_x86
gcc -O1 -static sum.c -o build/sum_x86_static
cat > build/ehdr.c <<'C'
#include <elf.h>
#include <stddef.h>
#include <stdio.h>
int main(void) {
  printf("%zu %d %d %d\n", offsetof(Elf64_Ehdr, e_machine), EM_NONE, EM_X86_64, EM_RISCV);
  return 0;
}
C
gcc build/ehdr.c -o build/ehdr
eq "elf.h：e_machine 在文件头偏移 18，EM_NONE 0、EM_X86_64 62、EM_RISCV 243" "$(./build/ehdr)" "18 0 62 243"
has "x86-64 版 e_machine 为 X86-64" "$(readelf -h build/sum_x86 | grep Machine)" "Machine: +Advanced Micro Devices X86-64$"
cp build/sum_x86 build/badmach
printf '\x00\x00' | dd of=build/badmach bs=1 seek=18 conv=notrunc 2>/dev/null
has "改坏后 e_machine 为 None" "$(readelf -h build/badmach | grep Machine)" "Machine: +None$"
BAD_RUN="$( (./build/badmach) 2>&1 )"; BAD_RC=$?
printf '%s\nrc=%s\n' "$BAD_RUN" "$BAD_RC" > build/badmach.run
has "shell 报告无法执行二进制文件" "$BAD_RUN" "cannot execute binary file: Exec format error$"
eq "执行 e_machine 错误的文件退出码 126" "$BAD_RC" "126"
strace ./build/badmach > build/badmach.strace 2>&1
BINFMT="$SRC/linux-6.6/fs/binfmt_elf.c"
eq "binfmt_elf.c 第 846 行预设 -ENOEXEC" "$(sed -n 846p "$BINFMT")" $'\tretval = -ENOEXEC;'
eq "binfmt_elf.c 第 853 行检查 e_machine" "$(sed -n 853p "$BINFMT")" $'\tif (!elf_check_arch(elf_ex))'
eq "binfmt_elf.c 第 1226 行算出程序入口" "$(sed -n 1226p "$BINFMT")" $'\te_entry = elf_ex->e_entry + load_bias;'
eq "binfmt_elf.c 第 1249 行装载解释器" "$(sed -n 1249p "$BINFMT")" $'\t\telf_entry = load_elf_interp(interp_elf_ex,'
eq "binfmt_elf.c 第 1259 行入口改为解释器入口" "$(sed -n 1259p "$BINFMT")" $'\t\t\telf_entry += interp_elf_ex->e_entry;'
eq "binfmt_elf.c 第 266 行写 AT_BASE" "$(sed -n 266p "$BINFMT")" $'\tNEW_AUX_ENT(AT_BASE, interp_load_addr);'
eq "binfmt_elf.c 第 270 行写 AT_ENTRY" "$(sed -n 270p "$BINFMT")" $'\tNEW_AUX_ENT(AT_ENTRY, e_entry);'
eq "binfmt_elf.c 第 1347 行 START_THREAD" "$(sed -n 1347p "$BINFMT")" $'\tSTART_THREAD(elf_ex, regs, elf_entry, bprm->p);'
has "strace：execve 直接返回 ENOEXEC" "$(head -n1 build/badmach.strace)" "^execve\(\"\./build/badmach\", \[\"\./build/badmach\"\], .*\) = -1 ENOEXEC \(Exec format error\)$"

readelf -h build/sum_x86 > build/sum_x86.hdr
has "x86-64 版入口地址 0x1060" "$(cat build/sum_x86.hdr)" "Entry point address: +0x1060$"
NM_X86="$(nm build/sum_x86)"
has "x86-64 版 _start 在 0x1060" "$NM_X86" "^0000000000001060 T _start$"
has "x86-64 版 main 在 0x1183" "$NM_X86" "^0000000000001183 T main$"
readelf -l -W build/sum_x86 > build/sum_x86.phdr
has "x86-64 版 INTERP 请求 /lib64/ld-linux-x86-64.so.2" "$(cat build/sum_x86.phdr)" "Requesting program interpreter: /lib64/ld-linux-x86-64\.so\.2"
sed -n '/<_start>:/,/^$/p' <(objdump -d build/sum_x86) > build/sum_x86.start.dis
X86_START="$(cat build/sum_x86.start.dis)"
has "x86-64 _start：pop %rsi 取 argc" "$X86_START" $'\tpop +%rsi$'
has "x86-64 _start：mov %rsp,%rdx 取 argv" "$X86_START" $'\tmov +%rsp,%rdx$'
has "x86-64 _start：lea 取 main 地址" "$X86_START" "lea +0x104\(%rip\),%rdi +# 1183 <main>$"
has "x86-64 _start：调用 __libc_start_main" "$X86_START" "call +\*0x2f53\(%rip\) +# 3fd8 <__libc_start_main@GLIBC_2\.34>$"
has "x86-64 _start：末尾 hlt" "$X86_START" $'\thlt$'
has "x86-64 _start：xor %ebp,%ebp" "$X86_START" $'\txor +%ebp,%ebp$'
has "x86-64 _start：mov %rdx,%r9" "$X86_START" $'\tmov +%rdx,%r9$'
has "x86-64 _start：push %rax" "$X86_START" $'\tpush +%rax$'
has "x86-64 _start：push %rsp" "$X86_START" $'\tpush +%rsp$'
GS="$SRC/glibc-2.43"
X86S="$(sed -n '68,76p' "$GS/sysdeps/x86_64/start.S")"
has "start.S 注释：main 在 %rdi" "$X86S" $'main:\t\t%rdi'
has "start.S 注释：rtld_fini 在 %r9" "$X86S" $'rtld_fini:\t%r9'
has "start.S 注释：stack_end 在栈上" "$X86S" $'stack_end:\tstack\\.'
eq "riscv start.S 第 52 行注释" "$(sed -n 52p "$GS/sysdeps/riscv/start.S")" $'\t/* main may be in a shared library.  */'
eq "libc-start.c 第 130 行：DT_PREINIT_ARRAY 不在这里处理" "$(sed -n 130p "$GS/csu/libc-start.c")" "  /* DT_PREINIT_ARRAY is not processed here.  It is already handled in"
has "dl-init.c 的 _dl_init 执行 preinit_array" "$(sed -n '80,106p' "$GS/elf/dl-init.c")" "preinit_array = main_map->l_info\[DT_PREINIT_ARRAY\]"
eq "libc-start.c 第 312 行用 __cxa_atexit 登记 rtld_fini" "$(sed -n 312p "$GS/csu/libc-start.c")" "    __cxa_atexit ((void (*) (void *)) rtld_fini, NULL, NULL);"
eq "dl-fini.c 第 120 行调用 _dl_call_fini" "$(sed -n 120p "$GS/elf/dl-fini.c" | tr -d '\t ')" "_dl_call_fini(l);"
has "dl-call_fini.c 处理 DT_FINI_ARRAY" "$(cat "$GS/elf/dl-call_fini.c")" "fini_array = map->l_info\[DT_FINI_ARRAY\]"
has "dl-machine.h 第 127 行把 _dl_fini 装进 a0" "$(sed -n 127p "$GS/sysdeps/riscv/dl-machine.h")" "lla a0, _dl_fini"

cat > build/starti.gdb <<'G'
set pagination off
show disable-randomization
set startup-with-shell off
unset environment
set environment DEMO=1
starti
x/2i $pc
info auxv
x/gd $sp
x/s *(char **)($sp + 8)
x/s *(char **)($sp + 16)
x/s *(char **)($sp + 24)
printf "sp+32 argv[3]     = %ld\n", *(long *)($sp + 32)
printf "sp+40 envp[0]     = %s\n", *(char **)($sp + 40)
printf "sp+48 envp[1]     = %ld\n", *(long *)($sp + 48)
printf "sp+56 auxv[0].a_type = %ld\n", *(long *)($sp + 56)
printf "sp+64 auxv[0].a_val  = %#lx\n", *(long *)($sp + 64)
info proc mappings
set backtrace past-main on
break main
continue
bt
x/2i *(void **)$sp
G
eval "$GDB -x build/starti.gdb --args build/sum_x86 alpha beta" > build/starti.log 2>&1
STARTI="$(cat build/starti.log)"
has "GDB 默认关闭被调试进程的地址随机化" "$STARTI" "^Disabling randomization of debuggee's virtual address space is on\.$"
has "starti 停在 ld-linux 的第一条指令" "$STARTI" "^0x00007ffff7fe32c0 in \?\? \(\) from /lib64/ld-linux-x86-64\.so\.2$"
LDSO_ENTRY="$(readelf -h /lib64/ld-linux-x86-64.so.2 | awk '/Entry point/{print $4}')"
eq "ld-linux-x86-64.so.2 入口偏移 0x232c0" "$LDSO_ENTRY" "0x232c0"
AT_BASE="$(awk '$2=="AT_BASE"{print $NF}' build/starti.log)"
AT_ENTRY="$(awk '$2=="AT_ENTRY"{print $NF}' build/starti.log)"
eq "AT_BASE 为 0x7ffff7fc0000" "$AT_BASE" "0x7ffff7fc0000"
eq "AT_BASE + 解释器入口偏移 = starti 停下的地址" "$(printf '0x%x' $((AT_BASE + LDSO_ENTRY)))" "0x7ffff7fe32c0"
eq "AT_ENTRY 为 0x555555555060" "$AT_ENTRY" "0x555555555060"
PROG_BASE="$(awk '/sum_x86 *$/ && $4=="0x0" {print $1; exit}' build/starti.log)"
eq "程序映射基址 0x555555554000" "$PROG_BASE" "0x0000555555554000"
eq "程序基址 + 0x1060 = AT_ENTRY" "$(printf '0x%x' $((PROG_BASE + 0x1060)))" "$AT_ENTRY"
has "栈顶是 argc = 3" "$STARTI" $'^0x7fffffff[0-9a-f]+:\t3$'
has "argv[1] 为 alpha" "$STARTI" '^0x7fffffff[0-9a-f]+:[[:space:]]+"alpha"$'
has "argv[2] 为 beta" "$STARTI" '^0x7fffffff[0-9a-f]+:[[:space:]]+"beta"$'
has "argv[3] 为空指针" "$STARTI" "^sp\+32 argv\[3\]     = 0$"
has "envp[0] 为 DEMO=1" "$STARTI" "^sp\+40 envp\[0\]     = DEMO=1$"
has "envp[1] 为空指针" "$STARTI" "^sp\+48 envp\[1\]     = 0$"
has "auxv 第一项类型 33 (AT_SYSINFO_EHDR)" "$STARTI" "^sp\+56 auxv\[0\]\.a_type = 33$"
EHDR="$(awk '$2=="AT_SYSINFO_EHDR"{print $NF}' build/starti.log)"
has "auxv 第一项的值与 info auxv 一致" "$STARTI" "^sp\+64 auxv\[0\]\.a_val  = ${EHDR:-none}$"
has "回溯：main 的调用者在 libc 中" "$STARTI" "^#1  0x00007ffff7c2a601 in \?\? \(\) from /usr/lib/x86_64-linux-gnu/libc\.so\.6$"
has "回溯：再往上是 __libc_start_main" "$STARTI" "^#2  0x00007ffff7c2a718 in __libc_start_main \(\)"
has "回溯：最外层是 _start" "$STARTI" "^#3  0x0000555555555085 in _start \(\)$"
has "main 的返回地址处先把返回值 %eax 搬进 %edi" "$STARTI" $'^   0x7ffff7c2a601:\tmov +%eax,%edi$'
has "紧接着调用 exit" "$STARTI" $'^   0x7ffff7c2a603:\tcall +0x7ffff7c486a0 <exit>$'

cat > build/starti_static.gdb <<'G'
set pagination off
starti
x/2i $pc
info symbol $pc
G
eval "$GDB -x build/starti_static.gdb build/sum_x86_static" > build/starti_static.log 2>&1
has "静态版 starti 直接停在程序自己的 _start" "$(cat build/starti_static.log)" "^0x0000000000401720 in _start \(\)$"
strace -e trace=execve,openat ./build/sum_x86 > /dev/null 2> build/strace_dyn.log
strace -e trace=execve,openat ./build/sum_x86_static > /dev/null 2> build/strace_sta.log
has "动态版启动时打开 libc.so.6" "$(cat build/strace_dyn.log)" "openat\(AT_FDCWD, \"/usr/lib/x86_64-linux-gnu/libc\.so\.6\""
hasnt "静态版启动时不打开任何文件" "$(cat build/strace_sta.log)" "openat"

sed -n '/<_start>:/,/^$/p' build/sum.dis > build/sum.start.dis
RV_START="$(cat build/sum.start.dis)"
has "RV _start：ld a1,0(sp) 取 argc" "$RV_START" $'\tld\ta1,0\\(sp\\)$'
has "RV _start：addi a2,sp,8 取 argv" "$RV_START" $'\taddi\ta2,sp,8$'
has "RV _start：从 GOT 0x1fe8 取 main 地址" "$RV_START" $'\tld\ta0,-1486\\(a0\\) # 1fe8'
has "RV _start：末尾 ebreak" "$RV_START" $'\tebreak$'
has ".rela.dyn 让 0x1fe8 在运行时填成 基址+0x6bc (main)" "$SUM_REL" "^000000001fe8 .* R_RISCV_RELATIVE +6bc$"
has ".preinit_array (0x1db0) 运行时填成 基址+0x5d2" "$SUM_REL" "^000000001db0 .* R_RISCV_RELATIVE +5d2$"
has ".init_array (0x1db8) 运行时填成 基址+0x692" "$SUM_REL" "^000000001db8 .* R_RISCV_RELATIVE +692$"
has ".fini_array (0x1dc0) 运行时填成 基址+0x654" "$SUM_REL" "^000000001dc0 .* R_RISCV_RELATIVE +654$"
SUM_NM="$($RV-nm build/sum)"
has "0x5d2 是 load_gp" "$SUM_NM" "^00000000000005d2 t load_gp$"
has "0x692 是 frame_dummy" "$SUM_NM" "^0000000000000692 t frame_dummy$"
has "0x654 是 __do_global_dtors_aux" "$SUM_NM" "^0000000000000654 t __do_global_dtors_aux$"

man 2 syscall > build/man_syscall.txt 2>/dev/null
MANSC="$(cat build/man_syscall.txt)"
has "man 2 syscall：riscv 用 ecall，调用号在 a7，返回值在 a0" "$MANSC" "^ +riscv +ecall +a7 +a0 +a1 +-"
has "man 2 syscall：riscv 参数依次在 a0 到 a5" "$MANSC" "^ +riscv +a0 +a1 +a2 +a3 +a4 +a5 +-"
UNISTD="$(grep -E '^#define __NR_(write|exit_group) ' $RVLIB/include/asm-generic/unistd.h)"
has "asm-generic/unistd.h：write 为 64" "$UNISTD" "^#define __NR_write 64$"
has "asm-generic/unistd.h：exit_group 为 94" "$UNISTD" "^#define __NR_exit_group 94$"
$RV-gcc -O1 -nostdlib -static rv_start.c -o build/rv_start
$RV-objdump -d build/rv_start > build/rv_start.dis
has "rv_start 入口等于 _start 地址 0x10144" "$($RV-readelf -h build/rv_start | grep Entry)" "0x10144$"
has "rv_start 反汇编：a7=64 发起 write" "$(cat build/rv_start.dis)" $'\tli\ta7,64$'
has "rv_start 反汇编：a7=94 发起 exit_group" "$(cat build/rv_start.dis)" $'\tli\ta7,94$'
RVS_OUT="$(qemu-riscv64 build/rv_start)"; RVS_RC=$?
eq "rv_start 输出 hello from _start" "$RVS_OUT" "hello from _start"
eq "rv_start 退出码 7" "$RVS_RC" "7"
qemu-riscv64 -strace build/rv_start > build/rv_start.strace 2>&1
has "qemu -strace 记录 exit_group(7)" "$(cat build/rv_start.strace)" "exit_group\(7\)$"
$RV-gcc -O1 -nostdlib -static -DNO_EXIT rv_start.c -o build/rv_noexit
sed -n '/<_start>:/,/^$/p' <($RV-objdump -d build/rv_noexit) > build/rv_noexit.dis
has "rv_noexit 的 _start 以 ret 结尾" "$(cat build/rv_noexit.dis)" $'\tret$'
bash -c 'qemu-riscv64 -strace build/rv_noexit; exit $?' > build/rv_noexit.strace 2>&1; NOEXIT_RC=$?
has "rv_noexit 先输出 hello" "$(cat build/rv_noexit.strace)" "hello from _start"
has "rv_noexit 返回后跳到地址 0 收到 SIGSEGV" "$(cat build/rv_noexit.strace)" "SIGSEGV \{si_signo=SIGSEGV, si_code=1, si_addr=NULL\}"
eq "rv_noexit 退出码 139 (128+11)" "$NOEXIT_RC" "139"

echo "=== 第 5 节 main 返回之后 ==="
cat > build/exit.gdb <<'G'
set pagination off
catch syscall exit_group
run
bt
G
eval "$GDB -x build/exit.gdb build/sum_x86" > build/exit.log 2>&1
EXIT_BT="$(cat build/exit.log)"
has "catch 在 exit_group 处停下" "$EXIT_BT" "^Catchpoint 1 \(call to syscall exit_group\), .* in _exit \(\)"
has "回溯 #2 为 exit" "$EXIT_BT" "^#2  0x[0-9a-f]+ in exit \(\)"
has "回溯 #4 为 __libc_start_main" "$EXIT_BT" "^#4  0x[0-9a-f]+ in __libc_start_main \(\)"
has "回溯 #5 为 _start" "$EXIT_BT" "^#5  0x0000555555555085 in _start \(\)$"

gcc -O1 atexit_demo.c -o build/atexit
./build/atexit > build/atexit.out 2> build/atexit.err; AT_RC=$?
eq "return 3 退出码为 3" "$AT_RC" "3"
eq "缓冲在 stdout 的半行在退出时写出" "$(cat build/atexit.out)" "main: buffered line without flush"
eq "atexit 注册的函数在 main 返回后运行" "$(cat build/atexit.err)" "atexit: bye runs after main returned"
strace -e trace=write,exit_group ./build/atexit > /dev/null 2> build/atexit.strace
AT_TRACE="$(grep -E '^(write|exit_group)' build/atexit.strace | sed -E 's/^([a-z_]+)\(([0-9]+).*/\1(\2)/' | tr '\n' ' ')"
eq "顺序：先写 fd 2 (atexit)，再写 fd 1 (刷缓冲)，最后 exit_group" "$AT_TRACE" "write(2) write(1) exit_group(3) "
gcc -O1 -DUSE_UNDERSCORE_EXIT atexit_demo.c -o build/atexit_raw
./build/atexit_raw > build/atexit_raw.out 2> build/atexit_raw.err; RAW_RC=$?
eq "_exit(3) 退出码为 3" "$RAW_RC" "3"
eq "_exit 不刷 stdout：0 字节" "$(stat -c %s build/atexit_raw.out)" "0"
eq "_exit 不运行 atexit：stderr 0 字节" "$(stat -c %s build/atexit_raw.err)" "0"
strace -e trace=write,exit_group ./build/atexit_raw > /dev/null 2> build/atexit_raw.strace
eq "_exit 时没有任何 write 系统调用" "$(grep -c '^write' build/atexit_raw.strace)" "0"
qemu-riscv64 -strace -L $RVLIB build/sum > build/sum_rv.strace 2>&1
has "RISC-V 版最后一个系统调用是 exit_group(0)" "$(tail -n1 build/sum_rv.strace)" "exit_group\(0\)$"

echo "=== 第 6 节 优化等级与运行时间 ==="
N=1000000000
EXPECT="sum=$((N * (N + 1) / 2))"
for o in 0 1 2; do
  gcc -O$o perf_sum.c -o build/perf_O$o
  objdump -d build/perf_O$o | sed -n '/<sum_to>:/,/^$/p' > build/perf_O$o.sum_to.dis
  { time ./build/perf_O$o $N > build/perf_O$o.out; } 2> build/perf_O$o.time
  eq "-O$o 结果与独立公式 n(n+1)/2 一致" "$(cat build/perf_O$o.out)" "$EXPECT"
done
sec() { awk '/^real/{split($2,a,"m"); sub("s","",a[2]); print a[1]*60+a[2]}' "$1"; }
T0="$(sec build/perf_O0.time)"; T1="$(sec build/perf_O1.time)"; T2="$(sec build/perf_O2.time)"
printf 'O0=%s O1=%s O2=%s\n' "$T0" "$T1" "$T2" > build/perf_times.log
if awk -v a="$T0" -v b="$T1" 'BEGIN{exit !(a > 3*b)}'; then ok "-O0 用时超过 -O1 的 3 倍 (实得 ${T0}s / ${T1}s)"; else no "-O0 用时超过 -O1 的 3 倍" "实得 ${T0}s / ${T1}s"; fi
if awk -v b="$T1" -v c="$T2" 'BEGIN{exit !(c < 1.5*b && b < 1.5*c)}'; then ok "-O1 与 -O2 用时相差不到 1.5 倍 (实得 ${T1}s / ${T2}s)"; else no "-O1 与 -O2 用时相差不到 1.5 倍" "实得 ${T1}s / ${T2}s"; fi
has "-O0 循环体把累加和写回栈内存" "$(cat build/perf_O0.sum_to.dis)" $'\tadd +%rax,-0x10\\(%rbp\\)$'
has "-O1 循环体在寄存器里累加" "$(cat build/perf_O1.sum_to.dis)" $'\tadd +%rax,%rdx$'
hasnt "-O1 循环体不访问栈" "$(cat build/perf_O1.sum_to.dis)" "%rbp"
has "-O2 循环每次加两项" "$(cat build/perf_O2.sum_to.dis)" $'\tlea +0x1\\(%rdx,%rax,2\\),%rdx$'
has "-O2 循环变量每次加 2" "$(cat build/perf_O2.sum_to.dis)" $'\tadd +\\$0x2,%rax$'

echo "=== 贯穿程序坐标：trace_prog.c（从目标文件到进程退出） ==="
gcc -O1 -c trace_prog.c -o build/trace_prog.o
objdump -dr build/trace_prog.o > build/trace_prog.o.dis
has "trace_prog.o 中对 mix_step 的调用带有 R_X86_64_PLT32 重定位" "$(cat build/trace_prog.o.dis)" "R_X86_64_PLT32[[:space:]]+mix_step-0x4"
has "trace_prog.o 中对 printf 的调用带有未解析重定位" "$(cat build/trace_prog.o.dis)" "R_X86_64_PLT32[[:space:]]+(__printf_chk|printf)-0x4"
gcc -O1 trace_prog.c -o build/trace_prog
eq  "trace_prog 链接运行输出 ans=23" "$(./build/trace_prog)" "ans=23"
strace -e trace=execve,write,exit_group ./build/trace_prog > /dev/null 2> build/trace_prog.strace
has "trace_prog strace 记录向 fd 1 写出 ans=23" "$(cat build/trace_prog.strace)" 'write\(1, "ans=23\\n", 7\) *= 7'
has "trace_prog strace 以 exit_group(0) 退出" "$(cat build/trace_prog.strace)" '^exit_group\(0\)'

echo ""
echo "${PASS} PASS / ${FAIL} FAIL / ${SKIP} SKIP"
[ "$FAIL" -eq 0 ]
