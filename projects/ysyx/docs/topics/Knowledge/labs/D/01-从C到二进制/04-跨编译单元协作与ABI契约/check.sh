#!/usr/bin/env bash
# 核对教程 D/01-从C到二进制/04-跨编译单元协作与ABI契约.md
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

for tool in gcc riscv64-linux-gnu-gcc riscv64-linux-gnu-objdump riscv64-linux-gnu-readelf riscv64-linux-gnu-ld \
            riscv64-linux-gnu-nm objdump pdftotext awk; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "缺少必需工具: $tool"
    exit 1
  fi
done

RV=riscv64-linux-gnu
rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本与贯穿程序坐标 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"
has "RISC-V 交叉 GCC 15.2.0 在位" "$($RV-gcc --version | head -n1)" "riscv64-linux-gnu-gcc .* 15\.2\.0"
gcc -O1 trace_prog.c -o build/trace_prog
eq "贯穿程序 trace_prog 在宿主机运行输出 ans=23" "$(./build/trace_prog)" "ans=23"

echo "=== 第 1-2 节 psABI 规范与数据模型、结构体布局 ==="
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

layout() { awk '/^[a-z_]+:$/{n=$1} /^\t\.(word|long)\t/{if(n!=""){sub(":","",n); print n"="$2; n=""}}' "$1" | sort | tr '\n' ' '; }
gcc -O1 -S abi_layout.c -o build/layout.x86.s
$RV-gcc -O1 -S abi_layout.c -o build/layout.rv64.s
$RV-gcc -march=rv32imac -mabi=ilp32 -O1 -S abi_layout.c -o build/layout.rv32.s
LX="$(layout build/layout.x86.s)"; L64="$(layout build/layout.rv64.s)"; L32="$(layout build/layout.rv32.s)"
eq "x86-64 布局" "$LX" "al_double=8 char_ff=-1 off_d=8 off_s=16 sz_int=4 sz_llong=8 sz_long=8 sz_mix=24 sz_ptr=8 "
eq "RV64 LP64D 布局" "$L64" "al_double=8 char_ff=255 off_d=8 off_s=16 sz_int=4 sz_llong=8 sz_long=8 sz_mix=24 sz_ptr=8 "
eq "RV32 ILP32 布局" "$L32" "al_double=8 char_ff=255 off_d=8 off_s=16 sz_int=4 sz_llong=8 sz_long=4 sz_mix=24 sz_ptr=4 "

echo "=== 第 3 节 调用约定、浮点 ABI 与链接兼容性 ==="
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

AMMK="${AMMK_PATH:-$LAB_DIR/../../../../../../../ysyx-workbench/abstract-machine/scripts/riscv32-nemu.mk}"
if [ -f "$AMMK" ]; then
  has "AM 的 riscv32-nemu 用 -march=rv32im_zicsr -mabi=ilp32" "$(cat "$AMMK")" "-march=rv32im_zicsr -mabi=ilp32"
else
  skip "AM 的 riscv32-nemu 用 -march=rv32im_zicsr -mabi=ilp32"
fi

echo "=== 第 4 节 跨目标对照：x86-64 vs RV32I vs RV32IM ==="
gcc -O1 -fno-asynchronous-unwind-tables -S isa_compare.c -o build/isa_x86.s
$RV-gcc -march=rv32i -mabi=ilp32 -O1 -fno-asynchronous-unwind-tables -S isa_compare.c -o build/isa_rv32i.s
$RV-gcc -march=rv32im -mabi=ilp32 -O1 -fno-asynchronous-unwind-tables -S isa_compare.c -o build/isa_rv32im.s
$RV-gcc -march=rv32i -mabi=ilp32 -O1 -c isa_compare.c -o build/isa_rv32i.o
$RV-gcc -march=rv32im -mabi=ilp32 -O1 -c isa_compare.c -o build/isa_rv32im.o
$RV-nm build/isa_rv32i.o > build/isa_rv32i.nm
$RV-nm build/isa_rv32im.o > build/isa_rv32im.nm

fn_s() { sed -n "/^$2:/,/^\t\.size\t$2,/p" "$1"; }
X86_ADD="$(fn_s build/isa_x86.s add_vals)"
X86_MUL="$(fn_s build/isa_x86.s mul_vals)"
X86_BR="$(fn_s build/isa_x86.s branch_pick)"
X86_CALL="$(fn_s build/isa_x86.s call_chain)"
RVI_ADD="$(fn_s build/isa_rv32i.s add_vals)"
RVI_MUL="$(fn_s build/isa_rv32i.s mul_vals)"
RVI_BR="$(fn_s build/isa_rv32i.s branch_pick)"
RVI_CALL="$(fn_s build/isa_rv32i.s call_chain)"
RVIM_ADD="$(fn_s build/isa_rv32im.s add_vals)"
RVIM_MUL="$(fn_s build/isa_rv32im.s mul_vals)"
RVIM_BR="$(fn_s build/isa_rv32im.s branch_pick)"
RVIM_CALL="$(fn_s build/isa_rv32im.s call_chain)"

has "RV32I 汇编声明架构属性 rv32i2p1" "$(cat build/isa_rv32i.s)" '\.attribute arch, "rv32i2p1"'
has "RV32IM 汇编声明架构属性含 m2p0" "$(cat build/isa_rv32im.s)" '\.attribute arch, "rv32i2p1_m2p0'
has "x86-64 add_vals 使用 leal (%rdi,%rsi), %eax" "$X86_ADD" 'leal[[:space:]]+\(%rdi,%rsi\), %eax'
has "RV32I add_vals 使用三操作数 add a0,a0,a1" "$RVI_ADD" 'add[[:space:]]+a0,a0,a1'
has "RV32IM add_vals 使用三操作数 add a0,a0,a1" "$RVIM_ADD" 'add[[:space:]]+a0,a0,a1'
has "x86-64 mul_vals 使用硬件乘法指令 imull" "$X86_MUL" 'imull[[:space:]]+%esi, %eax'
has "RV32IM mul_vals 使用单条硬件乘法 mul a0,a0,a1" "$RVIM_MUL" 'mul[[:space:]]+a0,a0,a1'
hasnt "RV32IM mul_vals 为叶子函数不开辟栈帧" "$RVIM_MUL" 'addi[[:space:]]+sp,sp,'
has "RV32I mul_vals 无硬件乘法，改为调用 __mulsi3" "$RVI_MUL" 'call[[:space:]]+__mulsi3@plt'
has "RV32I mul_vals 因需调用辅助函数而开辟栈帧并保存 ra" "$RVI_MUL" 'sw[[:space:]]+ra,12\(sp\)'
has "RV32I 目标文件符号表存在未定义外部符号 U __mulsi3" "$(cat build/isa_rv32i.nm)" '^[[:space:]]+U __mulsi3$'
hasnt "RV32IM 目标文件符号表不引用 __mulsi3" "$(cat build/isa_rv32im.nm)" '__mulsi3'
has "x86-64 branch_pick 使用 cmpl 加条件传送 cmovg 消除跳转" "$X86_BR" 'cmovg[[:space:]]+%edx, %eax'
has "RV32I branch_pick 使用比较并跳转指令 bgt" "$RVI_BR" 'bgt[[:space:]]+a0,a1,\.L'
has "RV32IM branch_pick 使用比较并跳转指令 bgt" "$RVIM_BR" 'bgt[[:space:]]+a0,a1,\.L'
has "x86-64 call_chain 用 pushq 保存被调者保存寄存器并 call leaf_step" "$X86_CALL" 'call[[:space:]]+leaf_step'
has "RV32I call_chain 保存 ra/s0/s1 后依次调用 __mulsi3 与 leaf_step" "$RVI_CALL" 'call[[:space:]]+__mulsi3@plt'
has "RV32IM call_chain 用 mul 替代 __mulsi3 后直接 call leaf_step" "$RVIM_CALL" 'mul[[:space:]]+a0,a0,a1'

echo ""
echo "${PASS} PASS / ${FAIL} FAIL / ${SKIP} SKIP"
[ "$FAIL" -eq 0 ]
