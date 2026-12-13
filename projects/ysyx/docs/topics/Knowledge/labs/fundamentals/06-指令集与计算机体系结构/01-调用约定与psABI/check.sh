#!/usr/bin/env bash
# 核对 fundamentals/06-指令集与计算机体系结构/01-调用约定与psABI.md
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

echo "=== 第 1 节 保存责任：t 系随便踩、s 系 callee 保全 ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static preserve_probe.S -o build/preserve_probe 2> build/preserve.cc
eq "preserve_probe 构建成功" "$(cat build/preserve.cc)" ""
qemu-riscv32 ./build/preserve_probe 2>/dev/null; PRC=$?
eq "三项保存责任验证全对（退出码 0）" "$PRC" "0"
riscv64-linux-gnu-objdump -d build/preserve_probe > build/preserve_dump.txt 2>&1
PD="$(cat build/preserve_dump.txt)"
has "好callee 的保存恢复对（sw s0 与 lw s0）" "$PD" "sw[[:space:]]s0,12\(sp\)"
has "坏callee 直接踩 s0（对照，li 展开两条）" "$PD" "addi[[:space:]]s0,s0,1092"
has "t0 的踩法在指令流（destroy_t0）" "$PD" "addi[[:space:]]t0,t0,546"

echo "=== 第 2 节 参数传递：八寄存器用满后走栈 ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static args_probe.S -o build/args_probe 2> build/args.cc
eq "args_probe 构建成功" "$(cat build/args.cc)" ""
qemu-riscv32 ./build/args_probe 2>/dev/null; ARC=$?
eq "十参数求和全收（a0-a7 加栈上两个，退出码 55）" "$ARC" "55"
riscv64-linux-gnu-objdump -d build/args_probe > build/args_dump.txt 2>&1
AD="$(cat build/args_dump.txt)"
has "调用方压栈第九个参数" "$AD" "sw[[:space:]]t0,0\(sp\)"
has "callee 从栈上读第九个参数" "$AD" "lw[[:space:]]t0,0\(sp\)"
has "寄存器对参数低位走 a2（take_pair）" "$AD" "mv[[:space:]]a0,a2"

echo "=== 第 3 节 栈对齐：sp 按 16 字节 ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -nostdlib -static align_probe.S -o build/align_probe 2> build/align.cc
eq "align_probe 构建成功" "$(cat build/align.cc)" ""
qemu-riscv32 ./build/align_probe 2>/dev/null; LRC=$?
eq "入口与压栈后两处 16 字节断言通过（退出码 0）" "$LRC" "0"
riscv64-linux-gnu-objdump -d build/align_probe > build/align_dump.txt 2>&1
AL="$(cat build/align_dump.txt)"
has "对齐断言在指令流（andi sp,15）" "$AL" "andi[[:space:]]t0,sp,15"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
