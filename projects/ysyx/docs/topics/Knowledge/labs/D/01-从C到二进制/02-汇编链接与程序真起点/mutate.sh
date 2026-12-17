#!/usr/bin/env bash
# 验证 D/01-从C到二进制/02-汇编链接与程序真起点 check.sh 的注错拦截能力
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MUT_ROOT="$LAB_DIR/build/mut"
export SOURCES_DIR="$(cd "$LAB_DIR/../../../../../../sources" && pwd)"
OK=0; BAD=0

mut() {
  local name="$1"; shift
  local expect="$1"; shift
  local d="$MUT_ROOT/$name"
  rm -rf "$d" && mkdir -p "$d"
  cp "$LAB_DIR/"*.c "$LAB_DIR/check.sh" "$d/"

  if [ "$#" -gt 0 ]; then
    local f="$1"; local expr="$2"
    local before
    before="$(cat "$d/$f")"
    sed -i -E "$expr" "$d/$f"
    if [ "$before" = "$(cat "$d/$f")" ]; then
      echo "  BAD   $name (sed 未改到 $f)"
      BAD=$((BAD+1))
      return
    fi
  fi

  local got
  local rc=0 expected_rc=0
  bash "$d/check.sh" >"$d/check.log" 2>&1 || rc=$?
  if [ -n "$expect" ]; then expected_rc=1; fi
  if [ "$rc" != "$expected_rc" ] || ! tail -1 "$d/check.log" | grep -Eq '^(PASS=[0-9]+ FAIL=[0-9]+ SKIP=0|[0-9]+ PASS / [0-9]+ FAIL / 0 SKIP)$'; then
    echo "  BAD   $name (rc=$rc, inspect $d/check.log)"
    tail -3 "$d/check.log"
    BAD=$((BAD+1))
    return
  fi
  got="$(cat "$d/check.log" | grep '^  FAIL  ' | sed 's/^  FAIL  //' | sed -E 's/ \(实得 [^)]*\)$//' | tr '\n' '|' | sed 's/|$//')"
  if [ "$got" = "$expect" ]; then
    echo "  OK    $name"
    OK=$((OK+1))
  else
    echo "  BAD   $name (期望 '$expect'，实得 '$got')"
    BAD=$((BAD+1))
  fi
}

rm -rf "$MUT_ROOT"
mut "00-原样对照" ""

mut "01-求和上限改成99" \
  "sum.o 中 li a0,100 的编码为 06400513|独立解码偏移 0x1e 处的指令字：opcode 19、rd 10、funct3 0、rs1 0、imm 100|clang -O1 再加 0x3ba|独立核算 0x1000 加 addi 立即数等于 5050|clang 产物运行输出 sum=5050|给 -L 后动态版输出 sum=5050|静态版不给 -L 也输出 sum=5050|本沙箱直接执行 RISC-V 静态版也输出 sum=5050" \
  "sum.c" 's/sum_to\(100\)/sum_to(99)/'

mut "02-把add3改名为add4" \
  "link_add.o 中 add3 已定义 (T)|重复链接 link_add.o 报 multiple definition of add3|两个目标文件链接后运行输出 add3(4)=7" \
  "link_add.c" 's/add3/add4/'

mut "03-删掉atexit注册" \
  "atexit 注册的函数在 main 返回后运行|顺序：先写 fd 2 (atexit)，再写 fd 1 (刷缓冲)，最后 exit_group" \
  "atexit_demo.c" '/atexit\(bye\);/d'

mut "04-_start退出码改成0" \
  "rv_start 退出码 7|qemu -strace 记录 exit_group(7)" \
  "rv_start.c" 's/a0 = 7;/a0 = 0;/'

mut "05-静态版去掉-static" \
  "-static 产物是静态链接|动态版小于 20000 字节，静态版大于 500000 字节|动态版符号少于 100 个，静态版多于 1000 个|静态版 main 直接 jal 到 ___printf_chk|静态版不给 -L 也输出 sum=5050|本沙箱直接执行 RISC-V 静态版也输出 sum=5050" \
  "check.sh" 's/\$RV-gcc -O1 -static sum\.c/$RV-gcc -O1 sum.c/'

mut "06-关掉past-main回溯" \
  "回溯：main 的调用者在 libc 中|回溯：再往上是 __libc_start_main|回溯：最外层是 _start" \
  "check.sh" 's/set backtrace past-main on/set backtrace past-main off/'

mut "07-链接时不关松弛" \
  "--no-relax 时调用 sum_to 保持 auipc + jalr|不松弛时 main 长 0x2c 字节|不松弛时 _start 不动，其后各函数依次后移" \
  "check.sh" 's/ -Wl,--no-relax//'

mut "08-汇编时不关松弛" \
  "-mno-relax 时 R_RISCV_BRANCH 为 0 项|-mno-relax 时 R_RISCV_RELAX 为 0 项|-mno-relax 时 .rela.text 只剩 4 项" \
  "check.sh" 's/ -mno-relax -c/ -c/'

mut "09-三个优化等级都用O0" \
  "-O1 循环体在寄存器里累加|-O1 循环体不访问栈|-O2 循环每次加两项|-O2 循环变量每次加 2" \
  "check.sh" 's/gcc -O\$o perf_sum\.c/gcc -O0 perf_sum.c/'

mut "10-e_machine保持x86-64" \
  "改坏后 e_machine 为 None|shell 报告无法执行二进制文件|执行 e_machine 错误的文件退出码 126|strace：execve 直接返回 ENOEXEC" \
  "check.sh" "s/printf '\\\\x00\\\\x00' \\| dd/printf '\\\\x3e\\\\x00' | dd/"

mut "11-GDB版本期望值改成17.2" \
  "GDB 17.1 在位" \
  "check.sh" 's/GNU gdb \.\* 17\\\.1\$/GNU gdb .* 17\\.2$/'

mut "12-返回地址处改看当前指令" \
  "main 的返回地址处先把返回值 %eax 搬进 %edi|紧接着调用 exit" \
  "check.sh" 's#^x/2i \*\(void \*\*\)\$sp$#x/2i $pc#'

mut "13-ELF头改坏位置挪到偏移20" \
  "改坏后 e_machine 为 None|shell 报告无法执行二进制文件|执行 e_machine 错误的文件退出码 126|strace：execve 直接返回 ENOEXEC" \
  "check.sh" 's/bs=1 seek=18 conv=notrunc/bs=1 seek=20 conv=notrunc/'

mut "14-多给一个环境变量" \
  "envp[1] 为空指针|auxv 第一项类型 33 (AT_SYSINFO_EHDR)|auxv 第一项的值与 info auxv 一致" \
  "check.sh" 's/^set environment DEMO=1$/set environment DEMO=1\nset environment X=2/'

mut "15-内核源码行号错一行" \
  "binfmt_elf.c 第 853 行检查 e_machine" \
  "check.sh" 's/sed -n 853p/sed -n 854p/'

mut "16-GOT转储换成data节" \
  "文件里 0x1fc8、0x1fd0 两个 GOT 槽预填 PLT 头地址 0x570" \
  "check.sh" 's/-s -j \.got build\/sum > build\/sum\.got/-s -j .data build\/sum > build\/sum.got/'

mut "17-把trace_prog的FACTOR改成10" \
  "trace_prog 链接运行输出 ans=23|trace_prog strace 记录向 fd 1 写出 ans=23" \
  "trace_prog.c" 's/#define FACTOR 3/#define FACTOR 10/'

echo ""
echo "${OK} OK / ${BAD} BAD"
[ "$BAD" -eq 0 ]
