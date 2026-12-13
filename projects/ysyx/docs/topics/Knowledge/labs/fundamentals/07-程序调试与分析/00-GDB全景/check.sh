#!/usr/bin/env bash
# 核对 fundamentals/07-程序调试与分析/00-GDB全景.md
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

if ! command -v gdb >/dev/null 2>&1 || ! command -v qemu-riscv32 >/dev/null 2>&1; then
  echo "缺少必需工具（gdb 与 qemu-user）"
  exit 1
fi

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主 gdb 17.1 在位" "$(gdb --version | head -n1)" "GNU gdb .* 17\.1"
if command -v gdb-multiarch >/dev/null 2>&1; then
  ok "gdb-multiarch 在位（RV32 远程调试用）"
else
  no "gdb-multiarch 在位（RV32 远程调试用）"
fi

echo "=== 第 1 节 断点与运行 ==="
gcc -g -O0 dbg_target.c -o build/dbg_target 2>/dev/null
BT="$(gdb -q -batch -nx -ex 'break accumulate' -ex 'run' -ex 'info breakpoints' -ex 'info locals' -ex 'print n' build/dbg_target 2>&1)"
printf '%s\n' "$BT" > build/breakpoints.log
has "断点落在 accumulate 函数" "$BT" "Breakpoint 1, accumulate \\(n=3\\) at dbg_target\\.c:13"
has "断点已命中一次的标记" "$BT" "breakpoint already hit 1 time"
has "info breakpoints 列出启用状态" "$BT" "1 +breakpoint +keep +y"
has "info locals 列局部变量" "$BT" "buf = "
has "print n 求值参数" "$BT" "\\\$1 = 3"

echo "=== 第 2 节 单步 ==="
ST="$(gdb -q -batch -nx -ex 'break accumulate' -ex 'run' -ex 'nexti 3' -ex 'info registers pc' build/dbg_target 2>&1)"
printf '%s\n' "$ST" > build/stepi.log
has "nexti 3 条指令后 pc 停在 accumulate+30" "$ST" "<accumulate\\+30>"

echo "=== 第 3 节 监视点 ==="
WP="$(gdb -q -batch -nx -ex 'break accumulate' -ex 'run' -ex 'watch acc' -ex 'continue' -ex 'continue' build/dbg_target 2>&1)"
printf '%s\n' "$WP" > build/watch.log
has "watch 建硬件监视点" "$WP" "Hardware watchpoint 2: acc"
has "第一次触发：acc 0 变 2" "$WP" "New value = 2$"
has "第二次触发：acc 2 变 6" "$WP" "New value = 6"

echo "=== 第 4 节 栈帧 ==="
FR="$(gdb -q -batch -nx -ex 'break scale' -ex 'run' -ex 'bt' -ex 'frame 1' -ex 'info args' -ex 'info locals' build/dbg_target 2>&1)"
printf '%s\n' "$FR" > build/frame.log
has "bt 列出三帧（scale/accumulate/main）" "$FR" "#0[[:space:]]+scale \\(v=1\\)"
has "bt 第二帧是 accumulate" "$FR" "#1 .* in accumulate \\(n=3\\)"
has "bt 第三帧是 main" "$FR" "#2 .* in main \\(\\)"
has "frame 1 切换到调用方帧" "$FR" "acc \\+= scale\\(buf\\[i\\]\\)"
has "调用方帧的参数 n=3" "$FR" "n = 3"
has "调用方帧的局部数组原值" "$FR" "buf = \\{1, 2, 3, 4\\}"

echo "=== 第 5 节 表达式与类型 ==="
EX="$(gdb -q -batch -nx -ex 'print 2 + 3 * 4' -ex 'print sizeof(int)' -ex 'ptype accumulate' build/dbg_target 2>&1)"
printf '%s\n' "$EX" > build/expr.log
has "print 求值遵守 C 优先级（14）" "$EX" "\\\$1 = 14"
has "sizeof(int) 为 4" "$EX" "\\\$2 = 4"
has "ptype 报函数类型 int (int)" "$EX" "type = int \\(int\\)"

echo "=== 第 6 节 内存检查 ==="
XM="$(gdb -q -batch -nx -ex 'break accumulate' -ex 'run' -ex 'next 2' -ex 'x/4xw buf' -ex 'x/4dw buf' -ex 'x/1s buf' build/dbg_target 2>&1)"
printf '%s\n' "$XM" > build/xmem.log
has "next 2 过初始化行后 x/4xw 读出 1 2 3 4（小端字）" "$XM" "0x00000001[[:space:]]+0x00000002[[:space:]]+0x00000003[[:space:]]+0x00000004"
has "x/4dw 按十进制有符号字读出 1 2 3 4" "$XM" "1[[:space:]]+2[[:space:]]+3[[:space:]]+4"
has "x/1s 读 buf 首字节（非打印显示 \\001）" "$XM" "\\\\001"

echo "=== 第 7 节 starti：从第一条指令开始 ==="
SI="$(gdb -q -batch -nx -ex 'starti' -ex 'info registers pc' -ex 'x/2i $pc' build/dbg_target 2>&1)"
printf '%s\n' "$SI" > build/starti.log
has "starti 停在动态链接器入口（非 main）" "$SI" "ld-linux-x86-64.so.2"
has "x/2i 反汇编当前 pc 的两条指令" "$SI" "=> 0x.*:"

echo "=== 第 8 节 RV32 远程调试：qemu gdbstub ==="
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -g -O0 -nostdlib -static rv_target.c -o build/rv_target 2>/dev/null
GDBBIN=$(command -v gdb-multiarch)
qemu-riscv32 -g 12345 ./build/rv_target >/dev/null 2>&1 &
QPID=$!
sleep 1
RM="$("$GDBBIN" -q -batch -nx \
  -ex 'set architecture riscv:rv32' \
  -ex 'target remote :12345' \
  -ex 'break rv_target.c:6' \
  -ex 'continue' \
  -ex 'print x' \
  -ex 'break rv_target.c:8' \
  -ex 'continue' \
  -ex 'print x' \
  -ex 'x/1xw &x' \
  -ex 'info registers pc' \
  -ex 'detach' \
  build/rv_target 2>&1)"
kill $QPID >/dev/null 2>&1
wait $QPID >/dev/null 2>&1
printf '%s\n' "$RM" > build/remote.log
has "远程协议连上并设架构 riscv:rv32" "$RM" 'riscv:rv32'
has "远程断点命中 rv_target.c:6" "$RM" "Breakpoint 1, main \\(\\) at rv_target\\.c:6"
has "远程读变量 x 初值 0" "$RM" "\\\$1 = 0"
has "第二个断点后 x=0x1235（十进制 4661）" "$RM" "\\\$2 = 4661"
has "远程读寄存器 pc" "$RM" "pc[[:space:]]+0x"
has "detach 干净脱开" "$RM" "detached"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
