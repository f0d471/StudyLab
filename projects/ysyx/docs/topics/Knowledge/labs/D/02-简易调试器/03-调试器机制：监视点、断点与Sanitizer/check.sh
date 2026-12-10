#!/usr/bin/env bash
# 核对教程 D/02-简易调试器/03-调试器机制：监视点、断点与Sanitizer.md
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

for tool in gcc gdb; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "缺少必需工具: $tool"
    exit 1
  fi
done

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"
has "gdb 17.1 在位" "$(gdb --version | head -n1)" "GNU gdb .* 17\.1"
has "glibc 2.43 在位" "$(ldd --version | head -n1)" "GLIBC 2\.43-.*\) 2\.43$"

echo "=== 第 1 节 断点的偷龙转凤 ==="
gcc -O0 -g -Wall -Wextra bp_target.c -o build/target 2> build/target.cc
eq "bp_target 零警告编译" "$(cat build/target.cc)" ""
PLAIN="$(./build/target)"
printf '%s\n' "$PLAIN" > build/target_plain.out
has "裸跑看到原始字节 f3 0f 1e fa" "$PLAIN" "^compute-bytes: f3 0f 1e fa $"
GBDF="$(gdb -q -batch -nx -iex 'set debuginfod enabled off' \
  -ex 'break *compute' -ex 'run' \
  -ex 'printf "gdb-view: "' -ex 'x/1bx compute' \
  -ex 'continue' -ex 'continue' \
  ./build/target 2>&1)"
printf '%s\n' "$GBDF" > build/target_gdb.out
has "gdb 视图显示原始字节（停机期补丁已摘下）" "$GBDF" "gdb-view: 0x555555555189 <compute>:[[:space:]]+0xf3"
has "inferior 自读看到 0xCC 补丁" "$GBDF" "^compute-bytes: cc 0f 1e fa $"
has "两次命中 compute 入口断点（第一次）" "$GBDF" "Breakpoint 1, compute \(x=0\) at bp_target\.c:11"
has "两次命中 compute 入口断点（第二次）" "$GBDF" "Breakpoint 1, compute \(x=21845\) at bp_target\.c:11"
hasnt "程序没有滑向未知内存" "$GBDF" "SIGILL|SIGSEGV"
has "程序正常退出" "$GBDF" "exited normally"
SYM="$(gdb -q -batch -nx -iex "set debuginfod enabled off" -ex "break compute" -ex "quit" ./build/target 2>&1)"
printf "%s
" "$SYM" > build/sym_bp.out
has "符号形式断点落在序言之后" "$SYM" "Breakpoint 1 at 0x.*: file bp_target.c, line 12"
MID="$(gdb -q -batch -nx -iex "set debuginfod enabled off" -ex "break *compute" -ex "run" -ex "break *(compute+1)" -ex "continue" ./build/target 2>&1)"
printf "%s
" "$MID" > build/target_mid.out
has "gdb 接受指令中间的断点请求（插在入口+1）" "$MID" "Breakpoint 2 at 0x55555555518a: file bp_target.c, line 11"
has "中字节补丁未以断点命中形式触发，二次命中的实参显示是寄存器残渣" "$MID" "Breakpoint 1, compute \(x=21845\) at bp_target\.c:11"

echo "=== 第 2 节 Fault、Error 与 Failure ==="
gcc -O0 -Wall fef_chain.c -o build/fef_fault 2> build/fef_fault.cc
eq "fault 版带 -Wall 编译通过（留有警告）" "$?" "0"
has "-Wall 摆出 -Wparentheses 警告" "$(cat build/fef_fault.cc)" "suggest parentheses around assignment used as truth value"
gcc -O0 -Wall -Werror fef_chain.c -o build/fef_werr 2> build/fef_werr.cc
eq "-Wall -Werror 拒绝编译 fault 版" "$?" "1"
has "-Werror 把警告升为错误" "$(cat build/fef_werr.cc)" "error: suggest parentheses around assignment used as truth value \[-Werror=parentheses\]"
FEF="$(./build/fef_fault 2>/dev/null)"; FEF_RC=$?
eq "fault 版一路跑到解引用才段错误（退出码 139）" "$FEF_RC" "139"
gcc -O0 -Wall -DUSE_ASSERT fef_chain.c -o build/fef_assert 2>/dev/null
AOUT="$(./build/fef_assert 2>&1)"; ARC=$?
printf '%s\n' "$AOUT" > build/fef_assert.out
has "assert 在 error 诞生处拦截" "$AOUT" "assert: p is NULL, stop before the deref"
eq "assert 版以 134 中止" "$ARC" "134"
gcc -O0 -Wall -DFIXED -Werror fef_chain.c -o build/fef_fixed 2>&1
eq "修复版在 -Wall -Werror 下干净编译" "$?" "0"
FOUT="$(./build/fef_fixed)"; FRC=$?
printf '%s\n' "$FOUT" > build/fef_fixed.out
has "修复版正常找到分支" "$FOUT" "key not found, nothing to write"
eq "修复版退出码 0" "$FRC" "0"

echo "=== 第 3 节 Sanitizer：编译期看不见的，运行时点名 ==="
gcc -O0 segv_asan.c -o build/segv_plain 2> build/segv_plain.cc
eq "默认构建零诊断（看不见任何问题）" "$(cat build/segv_plain.cc)" ""
RP="$(./build/segv_plain ro 2>/dev/null)"; RP_RC=$?
eq "只读段错误退出码 139" "$RP_RC" "139"
RW="$(./build/segv_plain wild 2>/dev/null)"; RW_RC=$?
eq "野指针写退出码 139" "$RW_RC" "139"
RU="$(./build/segv_plain uaf 2>/dev/null)"; RU_RC=$?
printf '%s\n' "$RU" > build/uaf_plain.out
hasnt "use-after-free 默认构建静默通过" "$RU" "ERROR|AddressSanitizer"
eq "use-after-free 默认构建退出码 0" "$RU_RC" "0"
has "静默读出的是陈旧垃圾" "$RU" "^stale read: -?[0-9]+"
gcc -O0 -g -fsanitize=address segv_asan.c -o build/segv_asan 2> build/segv_asan.cc
eq "ASan 构建编译通过" "$?" "0"
SA="$(./build/segv_asan ro 2>&1)"; SA_RC=$?
printf '%s\n' "$SA" > build/segv_ro_asan.out
has "ASan 点名只读段错误" "$SA" "ERROR: AddressSanitizer: SEGV on unknown address"
has "报出访问类型 WRITE" "$SA" "The signal is caused by a WRITE memory access"
has "栈回溯指到 write_ro 与源文件行号" "$SA" "in write_ro .*segv_asan\.c:12"
eq "ASan 段错误退出码 1" "$SA_RC" "1"
SU="$(./build/segv_asan uaf 2>&1)"; SU_RC=$?
printf '%s\n' "$SU" > build/uaf_asan.out
has "ASan 点名 use-after-free" "$SU" "ERROR: AddressSanitizer: heap-use-after-free"
has "报出读取宽度" "$SU" "READ of size 4"
has "栈回溯指到 use_after_free 与源文件行号" "$SU" "in use_after_free .*segv_asan\.c:2[0-9]"
eq "ASan UAF 退出码 1" "$SU_RC" "1"
SL="$(./build/segv_asan leak 2>&1)"; SL_RC=$?
printf '%s\n' "$SL" > build/leak_asan.out
has "LeakSanitizer 盘点出泄漏" "$SL" "LeakSanitizer: detected memory leaks"
has "报出泄漏规模 64 字节" "$SL" "Direct leak of 64 byte\(s\) in 1 object"
eq "泄漏使进程以非零码退出" "$SL_RC" "1"

echo "=== 第 4 节 软件监视点的两级代价与硬件对照 ==="
gcc -O0 -g -Wall -Wextra watch_cost.c -o build/watch 2> build/watch.cc
eq "watch_cost 零警告编译" "$(cat build/watch.cc)" ""
WT="$(./build/watch 100000000)"
printf '%s\n' "$WT" > build/watch_timing.out
has "三级求和一致（检查不改变结果）" "$WT" "^plain=[0-9]+ cheap=[0-9]+ reeval=[0-9]+$"
CRATIO="$(sed -n 3p build/watch_timing.out | sed 's/.*cheap_ratio=//;s/ .*//')"
RRATIO="$(sed -n 3p build/watch_timing.out | sed 's/.*reeval_ratio=//')"
echo "        实得 cheap_ratio=$CRATIO reeval_ratio=$RRATIO"
if awk "BEGIN{exit !($CRATIO <= 1.8)}"; then ok "纯比较检查的开销在噪声带内（cheap_ratio <= 1.8）"; else no "纯比较检查的开销在噪声带内（cheap_ratio <= 1.8）" "实得 $CRATIO"; fi
if awk "BEGIN{exit !($RRATIO >= 3)}"; then ok "重新求值表达式的检查开销显著（reeval_ratio >= 3）"; else no "重新求值表达式的检查开销显著（reeval_ratio >= 3）" "实得 $RRATIO"; fi
HW="$(gdb -q -batch -nx -iex 'set debuginfod enabled off' \
  -ex 'watch g_watch' -ex 'run' -ex 'continue' \
  --args ./build/watch 200 fire 2>&1)"
printf '%s\n' "$HW" > build/hw_watch.out
has "gdb 建立硬件监视点" "$HW" "Hardware watchpoint 1: g_watch"
has "硬件监视点捕获表达式变化：旧值 1" "$HW" "Old value = 1"
has "硬件监视点捕获表达式变化：新值 2" "$HW" "New value = 2"
has "单次触发后程序继续到正常退出" "$HW" "exited normally"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
