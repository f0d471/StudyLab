#!/usr/bin/env bash
# 验证 D/01-从C到二进制/01-预处理编译与优化边界 check.sh 的注错拦截能力
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MUT_ROOT="$LAB_DIR/build/mut"
OK=0; BAD=0

mut() {
  local name="$1"; shift
  local expect="$1"; shift
  local d="$MUT_ROOT/$name"
  rm -rf "$d" && mkdir -p "$d"
  cp -r "$LAB_DIR/fake_inc" "$LAB_DIR/"*.c "$LAB_DIR/"*.h "$LAB_DIR/check.sh" "$d/"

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
  got="$(bash "$d/check.sh" 2>/dev/null | grep '^  FAIL  ' | sed 's/^  FAIL  //' | tr '\n' '|' | sed 's/|$//')"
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

mut "00b-给MUL_BAD补上括号" \
  "MUL_BAD(1 + 2, 3) 纯文本展开为 1 + 2 * 3|prep_basic 输出 bad=7 good=9 next=11" \
  "demo_math.h" 's/#define MUL_BAD\(a, b\) a \* b/#define MUL_BAD(a, b) ((a) * (b))/'

mut "01-取消双层宏展开" \
  "双层展开宏 EXPAND_CAT 展开并粘贴为 cfg_watchpoint|prep_demo 运行退出码为 0|prep_demo 运行打印 TARGET=HOST NATIVE" \
  "prep_demo.c" 's/#define EXPAND_CAT\(a, b\) CAT_INNER\(a, b\)/#define EXPAND_CAT(a, b) a##b/'

mut "02-禁用-I优先目录" \
  "-I fake_inc 优先命中本地伪装 stdio.h|-I fake_inc 后不再读取系统 /usr/include/stdio.h|头文件搜索列表首个目录为 fake_inc" \
  "check.sh" 's/gcc -E -I fake_inc/gcc -E/g'

mut "03-用普通-Wall代替-fanalyzer" \
  "跨函数 UAF 在 -fanalyzer -O0 下被精准捕获 (CWE-416)|-fanalyzer 诊断路径追踪到 release_buf 中的 free(q)" \
  "check.sh" 's/gcc -fanalyzer -O0/gcc -Wall -O0/'

mut "04-去掉volatile修饰" \
  "sum_volatile 在 -O2 下保留 {v} 读写语义不折叠" \
  "opt_contract.c" 's/volatile int/int/g'

mut "05-把static内联函数改成外部链接" \
  "内部链接 static 函数 local_add 内联后从符号表彻底消失" \
  "opt_contract.c" 's/static int local_add/int local_add/'

mut "06-把codegen的O1退化回O0" \
  "expr_ast 在 RV64 -O1 下翻译为 slliw + addw|expr_ast 第二条 RV64 指令为 addw a0,a1,a0|add_const 在 RV64 -O1 下占 3 行 (标签+addiw+ret)|RV64 -O1 add_const 直接用 addiw a0,a0,20 计算|RV64 -O1 mul_pow2 强度削减为左移 slliw a0,a0,2|RV64 -O1 默认 Zba 扩展将寻址合成 sh2add|RV64 -O1 -march=rv64imac 下 load_elem 用 slli + add + lw 寻址|x86-64 -O1 add_const 使用 leal 20(%rdi), %eax 三操作数技巧|x86-64 -O1 mul_pow2 使用 leal 0(,%rdi,4), %eax 计算 4 倍乘|x86-64 -O1 load_elem 使用单条比例变址访存 movl (%rdi,%rsi,4), %eax" \
  "check.sh" 's/(riscv64-linux-gnu-gcc|gcc) -O1 /\1 -O0 /g'

mut "07-把trace_prog的FACTOR改成9" \
  "trace_prog.i 将宏 FACTOR 展开为字面量 3" \
  "trace_prog.c" 's/#define FACTOR 3/#define FACTOR 9/'

echo ""
echo "${OK} OK / ${BAD} BAD"
[ "$BAD" -eq 0 ]
