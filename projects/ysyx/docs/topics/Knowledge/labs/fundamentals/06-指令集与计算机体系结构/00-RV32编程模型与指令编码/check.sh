#!/usr/bin/env bash
# 核对 fundamentals/06-指令集与计算机体系结构/00-RV32编程模型与指令编码.md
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

if ! command -v riscv64-linux-gnu-gcc >/dev/null 2>&1 || ! command -v qemu-riscv32 >/dev/null 2>&1; then
  echo "缺少必需工具（交叉工具链与 qemu-user）"
  exit 1
fi

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "交叉 GCC 15.2.0 在位" "$(riscv64-linux-gnu-gcc --version | head -n1)" "riscv64-linux-gnu-gcc .* 15\.2\.0"
has "qemu-riscv32 在位" "$(qemu-riscv32 --version | head -n1)" "qemu-riscv32 version"
has "交叉 Binutils 2.46 在位" "$(riscv64-linux-gnu-as --version | head -n1)" "GNU assembler .* 2\.46"

echo "=== 第 1 节 编程模型：32 个寄存器与硬连线零 ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static regs_probe.S -o build/regs_probe 2> build/regs.cc
eq "regs_probe 构建成功" "$(cat build/regs.cc)" ""
qemu-riscv32 ./build/regs_probe 2>/dev/null; RRC=$?
eq "31 个寄存器累加和经退出码验证（240）" "$RRC" "240"
riscv64-linux-gnu-objdump -d build/regs_probe > build/regs_dump.txt 2>&1
RD="$(cat build/regs_dump.txt)"
has "反汇编用 ABI 名：li t0,5（x5）" "$RD" "li[[:space:]]t0,5"
has "试图写 x0 的指令仍在指令流（显示为 li zero,5）" "$RD" "li[[:space:]]zero,5"
has "累加用 add 串可见（ABI 名混排）" "$RD" "add[[:space:]]ra,ra,sp"

echo "=== 第 2 节 六格式：汇编路径与手织路径同码 ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static enc_probe.S -o build/enc_probe 2> build/enc.cc
eq "enc_probe 构建成功" "$(cat build/enc.cc)" ""
qemu-riscv32 -d in_asm -D build/enc_trace.log ./build/enc_probe >/dev/null 2>&1; ERC=$?
eq "手织结果累进退出码验证（131）" "$ERC" "131"
TRACE="$(cat build/enc_trace.log)"
has "手织 addi 解码回 addi a1,zero,42" "$TRACE" "addi +a1,zero,42"
has "手织 add 解码回 add a2,t0,t0" "$TRACE" "add +a2,t0,t0"
has "手织 lui 解码回 lui t2,74565" "$TRACE" "lui +t2,74565"
riscv64-linux-gnu-objdump -d build/enc_probe > build/enc_dump.txt 2>&1
EN="$(cat build/enc_dump.txt)"
has "objdump 把 .word 区域按数据标注（mapping symbol 行为）" "$EN" "\.word[[:space:]]+0x02a00593"
eq "汇编条目与手织条目同字节（02a00593 出现 2 次）" "$(grep -c '02a00593' build/enc_dump.txt)" "2"

echo "=== 第 2 节（续）死区读名：-b binary 绕过 mapping symbol ==="
TXT_LINE=$(riscv64-linux-gnu-readelf -SW build/enc_probe | awk '$3==".text" {print $5, $6, $7}')
TXT_ADDR=$(printf '%d' "0x${TXT_LINE%% *}")
_REST=${TXT_LINE#* }
TXT_OFF=$(printf '%d' "0x${_REST%% *}")
TXT_SIZE=$(printf '%d' "0x${_REST##* }")
DZVMA=$((16#100f0))
DZ=$((TXT_OFF + DZVMA - TXT_ADDR))
dd if=build/enc_probe of=build/deadzone.bin bs=1 skip=$DZ count=12 status=none 2>/dev/null
DZOUT="$(riscv64-linux-gnu-objdump -D -b binary -m riscv:rv32 --adjust-vma=0x100f0 build/deadzone.bin)"
printf '%s
' "$DZOUT" > build/deadzone_dump.txt
has "S 型手织读回 sw（别名寄存器名）" "$DZOUT" "0062a423"
has "B 型手织读回 beqz 别名（跳 8）" "$DZOUT" "beqz[[:space:]]zero,0x100fc"
has "J 型手织字节在列（jal 目标即其后）" "$DZOUT" "008000ef"

echo "=== 第 3 节（续）翻车复现：rd 位段错位覆盖 x5 ==="
sed 's/0x02a00593/0x02a00293/' enc_probe.S > build/enc_bad.S
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static build/enc_bad.S -o build/enc_bad 2> build/enc_bad.cc
eq "错位版构建成功" "$(cat build/enc_bad.cc)" ""
qemu-riscv32 -d in_asm -D build/enc_trace_bad.log ./build/enc_bad >/dev/null 2>&1; BRC=$?
eq "rd 错位覆盖 x5，退出码变 23" "$BRC" "23"
BADTRACE="$(cat build/enc_trace_bad.log)"
has "翻车 trace 里有 addi t0,zero,42（错码真身）" "$BADTRACE" "addi +t0,zero,42"
echo "=== 第 3 节 立即数拼接：B 型负偏移与 J 型链接 ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static imm_probe.S -o build/imm_probe 2> build/imm.cc
eq "imm_probe 构建成功" "$(cat build/imm.cc)" ""
qemu-riscv32 ./build/imm_probe 2>/dev/null; IRC=$?
eq "循环、链接跳转全走对，陷阱未踩（退出码 3）" "$IRC" "3"
riscv64-linux-gnu-objdump -d build/imm_probe > build/imm_dump.txt 2>&1
IM="$(cat build/imm_dump.txt)"
has "B 型负偏移回跳在指令流（blt 到 loop）" "$IM" "blt[[:space:]]a0,a1"
has "J 型链接跳转在指令流（jal 省略 rd 到 forward）" "$IM" "jal[[:space:]]100d4 <forward>"

echo "=== 第 4 节 字节序：访存小端与指令 parcel 小端 ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static endian_probe.S -o build/endian_probe 2> build/endian.cc
eq "endian_probe 构建成功" "$(cat build/endian.cc)" ""
EOUT="$(qemu-riscv32 ./build/endian_probe 2>/dev/null)"; ERC=$?
eq "三重证据一行齐（lb=78、lhu=5678、parcel=0113）" "$(grep -oE '^E=[0-9a-f]+' <<< "$EOUT")" "E=007856780113"
eq "endian_probe 退出码 0" "$ERC" "0"
riscv64-linux-gnu-objdump -d build/endian_probe > build/endian_dump.txt 2>&1
EN2="$(cat build/endian_dump.txt)"
has "首条指令机器码 ff010113（parcel=0113 的来源）" "$EN2" "addi[[:space:]]sp,sp,-16"
has "lb 读回最低字节是探针自证" "$EN2" "lb[[:space:]]t1,0\(sp\)"

echo "=== 第 5 节 伪指令：li 的糖衣在反汇编里是两条 ==="
has "li 展开首条 lui t0,0x12345" "$(cat build/endian_dump.txt)" "lui[[:space:]]t0,0x12345"
has "li 展开次条 addi t0,t0,1656（0x678）" "$(cat build/endian_dump.txt)" "addi[[:space:]]t0,t0,1656"

echo "=== 第 6 节 ecall 行为：write 后 a3 保持不变 ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static ecall_probe.S -o build/ecall_probe 2> build/ecall.cc
eq "ecall_probe 构建成功" "$(cat build/ecall.cc)" ""
qemu-riscv32 ./build/ecall_probe >/dev/null 2>/dev/null; CRC=$?
eq "a3 在 write 后保持写入值（退出码 0）" "$CRC" "0"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
