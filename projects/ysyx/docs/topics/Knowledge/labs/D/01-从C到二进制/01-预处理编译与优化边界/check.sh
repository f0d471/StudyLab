#!/usr/bin/env bash
# 核对教程 D/01-从C到二进制/01-预处理编译与优化边界.md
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

for tool in gcc riscv64-linux-gnu-gcc nm objdump; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "缺少必需工具: $tool"
    exit 1
  fi
done

rm -rf build && mkdir -p build

echo "=== 第 0 节 基线与工具版本 ==="
GCC_VER="$(gcc --version | head -n1)"
RV_VER="$(riscv64-linux-gnu-gcc --version | head -n1)"
STDC_VER="$(echo | gcc -dM -E - | awk '/__STDC_VERSION__/ {print $3}')"
has "宿主机 GCC 15.2.0 在位" "$GCC_VER" "gcc .* 15\.2\.0"
has "RISC-V 交叉 GCC 15.2.0 在位" "$RV_VER" "riscv64-linux-gnu-gcc .* 15\.2\.0"
eq  "GCC 15 默认语言标准为 C23 (202311L)" "$STDC_VER" "202311L"

echo "=== 第 1 节 预处理：文本整理与展开规则 ==="
gcc -E prep_basic.c -o build/prep_basic.i
BASIC_I="$(cat build/prep_basic.i)"
BASIC_SRC_LINES="$(wc -l < prep_basic.c | tr -d ' ')"
BASIC_I_LINES="$(wc -l < build/prep_basic.i | tr -d ' ')"
eq  "prep_basic.c 源码共 12 行" "$BASIC_SRC_LINES" "12"
[ "$BASIC_I_LINES" -gt 500 ] && ok "展开 stdio.h 后 prep_basic.i 超过 500 行 (实得 ${BASIC_I_LINES} 行)" || no "展开后行数不足" "实得 ${BASIC_I_LINES}"
has   "MUL_BAD(1 + 2, 3) 纯文本展开为 1 + 2 * 3" "$BASIC_I" "int bad = 1 \+ 2 \* 3;"
has   "MUL_GOOD(1 + 2, 3) 展开为 ((1 + 2) * (3))" "$BASIC_I" "int good = \(\(1 \+ 2\) \* \(3\)\);"
has   "BASE_VAL 替换为常量 10" "$BASIC_I" "int next = add_one\(10\);"
hasnt "注释已在预处理阶段被移除" "$BASIC_I" "comment removed during preprocessing"
eq    "重复 #include 同一头文件时 add_one 只展开一次" "$(grep -c 'static inline int add_one' build/prep_basic.i)" "1"

gcc prep_basic.c -o build/prep_basic
./build/prep_basic > build/prep_basic.out
eq  "prep_basic 运行退出码为 0" "$?" "0"
has "prep_basic 输出 bad=7 good=9 next=11" "$(cat build/prep_basic.out)" "^bad=7 good=9 next=11$"

mkdir -p build/noguard
cp prep_basic.c build/noguard/
grep -vE '^#(ifndef|define DEMO_MATH_H|endif)' demo_math.h > build/noguard/demo_math.h
NOGUARD_ERR="$(gcc -fsyntax-only build/noguard/prep_basic.c 2>&1 || true)"
has "去掉 #ifndef 保护后重复包含报 redefinition of 'add_one'" "$NOGUARD_ERR" "error: redefinition of 'add_one'"

gcc -E prep_demo.c -o build/prep_sys.i
SYS_I="$(cat build/prep_sys.i)"
has "单层粘贴宏 RAW_CAT 未展开参数变为 PREFIXNAME" "$SYS_I" "^int PREFIXNAME = 10;"
has "双层展开宏 EXPAND_CAT 展开并粘贴为 cfg_watchpoint" "$SYS_I" "^int cfg_watchpoint = 20;"
has "注释替换为单个空格且未把 int 与标识符粘连" "$SYS_I" "int PREFIXNAME = 10;"
has "物理断行反斜杠在阶段 2 已被拼接进同一逻辑串" "$SYS_I" 'puts\("Hello " "Compiler!\\n"'
has "宿主机预定义下走 #else 分支得到 NATIVE" "$SYS_I" 'puts\("TARGET=HOST " "NATIVE"\);'
has "系统 stdio.h 来源记录存在" "$SYS_I" '/usr/include/stdio\.h'

gcc prep_demo.c -o build/prep_demo
./build/prep_demo > build/prep_demo.out
eq  "prep_demo 运行退出码为 0" "$?" "0"
has "prep_demo 运行打印 TARGET=HOST NATIVE" "$(cat build/prep_demo.out)" "^TARGET=HOST NATIVE$"

gcc -E -I fake_inc prep_demo.c -o build/prep_fake.i
FAKE_I="$(cat build/prep_fake.i)"
has   "-I fake_inc 优先命中本地伪装 stdio.h" "$FAKE_I" '"fake_inc/stdio\.h"'
hasnt "-I fake_inc 后不再读取系统 /usr/include/stdio.h" "$FAKE_I" '/usr/include/stdio\.h'

INC_TRACE="$(gcc -E -I fake_inc prep_demo.c -v -o /dev/null 2>&1)"
INC_LIST="$(printf '%s\n' "$INC_TRACE" | sed -n '/#include "\.\.\." search starts here:/,/End of search list\./p')"
printf '%s\n' "$INC_LIST" > build/inc_search.log
has "头文件搜索列表首个目录为 fake_inc" "$INC_LIST" "^ fake_inc$"

riscv64-linux-gnu-gcc -E prep_demo.c -o build/prep_rv.i
RV_I="$(cat build/prep_rv.i)"
has   "交叉预处理走 #ifdef __riscv 分支得到 RV64" "$RV_I" 'puts\("TARGET=RISCV " "RV64"\);'
hasnt "交叉预处理不进入 #else HOST 分支" "$RV_I" 'TARGET=HOST'

HOST_MACROS="$(echo | gcc -dM -E -)"
RV_MACROS="$(echo | riscv64-linux-gnu-gcc -dM -E -)"
HOST_MACRO_CNT="$(printf '%s\n' "$HOST_MACROS" | wc -l | tr -d ' ')"
RV_MACRO_CNT="$(printf '%s\n' "$RV_MACROS" | wc -l | tr -d ' ')"
printf '%s\n' "$RV_MACROS" | grep -E '^#define __riscv' | sort | head -n 10 > build/rv_macros_top10.log
eq    "宿主机预定义宏数量为 414" "$HOST_MACRO_CNT" "414"
eq    "交叉编译器预定义宏数量为 436" "$RV_MACRO_CNT" "436"
has   "宿主机预定义宏含 __x86_64__" "$HOST_MACROS" '^#define __x86_64__ 1$'
hasnt "宿主机预定义宏不含 __riscv" "$HOST_MACROS" '^#define __riscv '
has   "交叉编译器预定义宏含 __riscv_xlen 64" "$RV_MACROS" '^#define __riscv_xlen 64$'
has   "交叉编译器预定义双精度浮点 ABI 宏" "$RV_MACROS" '^#define __riscv_float_abi_double 1$'

echo "=== 第 2 节 编译前端与静态分析 ==="
gcc -fdump-tree-original -fdump-tree-gimple -dumpbase build/expr_ast -c expr_ast.c -o build/expr_ast.o
EXPR_ORIG="$(cat build/expr_ast.*.original)"
EXPR_GIMPLE="$(cat build/expr_ast.*.gimple)"
has "expr_ast 语法树正确保持先乘后加 b * 2 + a" "$EXPR_ORIG" "int r = b \* 2 \+ a;"
has "expr_ast 拆平为两条三地址语句 _1 = b * 2 与 r = a + _1" "$EXPR_GIMPLE" "_1 = b \* 2;"
has "expr_ast 第二条三地址语句为 r = a + _1" "$EXPR_GIMPLE" "r = a \+ _1;"

UNDECL_ERR="$(gcc -DUSE_UNDECLARED -fsyntax-only expr_ast.c 2>&1 || true)"
has "未声明变量在语义检查阶段报 undeclared" "$UNDECL_ERR" "'unknown_val' undeclared"

riscv64-linux-gnu-gcc -O1 -S expr_ast.c -o build/expr_ast_rv.s
EXPR_RV_S="$(cat build/expr_ast_rv.s)"
has "expr_ast 在 RV64 -O1 下翻译为 slliw + addw" "$EXPR_RV_S" "slliw\s+a1,a1,1"
has "expr_ast 第二条 RV64 指令为 addw a0,a1,a0" "$EXPR_RV_S" "addw\s+a0,a1,a0"

gcc -fdump-tree-original -dumpbase build/frontend_demo -c frontend_demo.c -o build/frontend_demo.o
ORIG_DUMP="$(cat build/frontend_demo.*.original)"
has "AST 层已完成整数提升 (int) a + (int) b" "$ORIG_DUMP" '\(int\) a \+ \(int\) b'

TYPE_ERR_OUT="$(gcc -DUSE_TYPE_ERR -fsyntax-only frontend_demo.c 2>&1 || true)"
has "结构体与整数相加在语义阶段报错" "$TYPE_ERR_OUT" "invalid operands to binary \+ \(have 'struct Box' and 'int'\)"

UAF_INTRA_WALL="$(gcc -Wall -O1 -c uaf_intra.c -o build/uaf_intra.o 2>&1 || true)"
has "函数内 UAF 在普通 -Wall -O1 下被捕获" "$UAF_INTRA_WALL" "\[-Wuse-after-free\]"

UAF_INTER_WALL="$(gcc -Wall -O1 -c uaf_inter.c -o build/uaf_inter_wall.o 2>&1 || true)"
eq  "跨函数 UAF 在普通 -Wall -O1 下静默漏报" "$UAF_INTER_WALL" ""

UAF_INTER_ANALYZER="$(gcc -fanalyzer -O0 -c uaf_inter.c -o build/uaf_inter_an.o 2>&1 || true)"
has "跨函数 UAF 在 -fanalyzer -O0 下被精准捕获 (CWE-416)" "$UAF_INTER_ANALYZER" "CWE-416.*-Wanalyzer-use-after-free"
has "-fanalyzer 诊断路径追踪到 release_buf 中的 free(q)" "$UAF_INTER_ANALYZER" "calling 'release_buf' from 'main'"

echo "=== 第 3 节 中间表示 (IR) 与 SSA ==="
gcc -O1 -fdump-tree-gimple -fdump-tree-ssa -dumpbase build/ir_ssa_demo -c ir_ssa_demo.c -o build/ir_ssa_demo.o
GIMPLE_DUMP="$(cat build/ir_ssa_demo.*.gimple)"
SSA_DUMP="$(cat build/ir_ssa_demo.*.ssa)"
has "GIMPLE 保留原局部变量名 x 的多次赋值" "$GIMPLE_DUMP" "x = x \* 2;"
has "SSA 将每次定值重命名为独立版本号 x_3 / x_4 / x_5" "$SSA_DUMP" "x_4 = x_3 \* 2;"
has "SSA 在分支汇合基本块插入 PHI 节点" "$SSA_DUMP" "x_1 = PHI <x_3\(2\), x_4\(3\)>"

echo "=== 第 4 节 优化法律边界：抽象机与可观测行为 ==="
gcc -O2 -fdump-tree-optimized -dumpbase build/opt_contract -c opt_contract.c -o build/opt_contract.o
nm build/opt_contract.o > build/opt_contract.nm
NM_OUT="$(cat build/opt_contract.nm)"

SUM_PLAIN_FN="$(sed -n '/^int sum_plain/,/^}/p' build/opt_contract.*.optimized)"
SUM_VOL_FN="$(sed -n '/^int sum_volatile/,/^}/p' build/opt_contract.*.optimized)"
has "sum_plain 在 -O2 下常量折叠为 return 30" "$SUM_PLAIN_FN" "return 30;"
has "sum_volatile 在 -O2 下保留 {v} 读写语义不折叠" "$SUM_VOL_FN" "=\{v\}"

DEAD_EXT_FN="$(sed -n '/^int test_dead_store_ext/,/^}/p' build/opt_contract.*.optimized)"
DEAD_CONST_FN="$(sed -n '/^int test_dead_store_const/,/^}/p' build/opt_contract.*.optimized)"
has   "外部副作用函数调用 ext_effect() 不可被死代码消除" "$DEAD_EXT_FN" "ext_effect \(\);"
hasnt "pure_calc(__attribute__((const))) 返回值弃用后整次调用被消除" "$DEAD_CONST_FN" "pure_calc"

LICM_EXT_FN="$(sed -n '/^int test_licm_ext/,/^}/p' build/opt_contract.*.optimized)"
LICM_CONST_FN="$(sed -n '/^int test_licm_const/,/^}/p' build/opt_contract.*.optimized)"
has   "循环内未知副作用函数 ext_query() 保留循环与逐次调用" "$LICM_EXT_FN" "ext_query \("
has   "const 纯函数循环累加被外提且化简掉循环回边" "$LICM_CONST_FN" "v_6 = pure_calc"
hasnt "test_licm_const 中不再出现回跳 goto 循环" "$LICM_CONST_FN" "goto <bb"

has   "外部链接函数 exported_add 内联后仍留存目标文件符号表" "$NM_OUT" " T exported_add$"
hasnt "内部链接 static 函数 local_add 内联后从符号表彻底消失" "$NM_OUT" "local_add"

CSE_FN="$(sed -n '/^void test_cse/,/^}/p' build/opt_contract.*.optimized)"
has "test_cse 提取公共子表达式 a * b 到单一临时变量" "$CSE_FN" "= a_[0-9]+\(D\) \* b_[0-9]+\(D\);"
has "test_cse 仅保留 1 次乘法而非 2 次乘法" "$CSE_FN" "^\s*(_[0-9]+|x_[0-9]+) = a_[0-9]+\(D\) \* b_[0-9]+\(D\);"
[ "$(printf '%s\n' "$CSE_FN" | grep -c '\* b_')" -eq 1 ] && ok "test_cse 中 a * b 乘法只计算 1 次" || no "test_cse 中 a * b 出现次数不是 1"

OPT_O0_CNT="$(gcc -Q --help=optimizers -O0 | grep -c '\[enabled\]')"
OPT_OG_CNT="$(gcc -Q --help=optimizers -Og | grep -c '\[enabled\]')"
OPT_O1_CNT="$(gcc -Q --help=optimizers -O1 | grep -c '\[enabled\]')"
OPT_O2_CNT="$(gcc -Q --help=optimizers -O2 | grep -c '\[enabled\]')"
OPT_O3_CNT="$(gcc -Q --help=optimizers -O3 | grep -c '\[enabled\]')"
OPT_OS_CNT="$(gcc -Q --help=optimizers -Os | grep -c '\[enabled\]')"
OPT_OFAST_CNT="$(gcc -Q --help=optimizers -Ofast | grep -c '\[enabled\]')"
printf 'O0=%s Og=%s O1=%s O2=%s O3=%s Os=%s Ofast=%s\n' \
  "$OPT_O0_CNT" "$OPT_OG_CNT" "$OPT_O1_CNT" "$OPT_O2_CNT" "$OPT_O3_CNT" "$OPT_OS_CNT" "$OPT_OFAST_CNT" > build/opt_counts.log
if [ "$OPT_O0_CNT" -lt "$OPT_OG_CNT" ] && [ "$OPT_OG_CNT" -lt "$OPT_O1_CNT" ] && [ "$OPT_O1_CNT" -lt "$OPT_O2_CNT" ] && [ "$OPT_O2_CNT" -lt "$OPT_O3_CNT" ]; then
  ok "优化器启用 pass 数随等级递增 (-O0:$OPT_O0_CNT < -Og:$OPT_OG_CNT < -O1:$OPT_O1_CNT < -O2:$OPT_O2_CNT < -O3:$OPT_O3_CNT; -Os:$OPT_OS_CNT -Ofast:$OPT_OFAST_CNT)"
else
  no "优化器启用 pass 数未递增" "-O0=$OPT_O0_CNT -Og=$OPT_OG_CNT -O1=$OPT_O1_CNT -O2=$OPT_O2_CNT -O3=$OPT_O3_CNT"
fi

echo "=== 第 5 节 目标代码生成与架构指令对照 ==="
riscv64-linux-gnu-gcc -O0 -S codegen_isa.c -o build/codegen_rv_o0.s
riscv64-linux-gnu-gcc -O1 -S codegen_isa.c -o build/codegen_rv_o1.s
riscv64-linux-gnu-gcc -O1 -march=rv64imac -mabi=lp64 -S codegen_isa.c -o build/codegen_rv_imac_o1.s
gcc -O1 -S codegen_isa.c -o build/codegen_x86_o1.s

RV_ADD_O0="$(sed -n '/^add_const:/,/\.size\s\+add_const/p' build/codegen_rv_o0.s | grep -v '^\s*\.' | wc -l)"
RV_ADD_O1="$(sed -n '/^add_const:/,/\.size\s\+add_const/p' build/codegen_rv_o1.s | grep -v '^\s*\.' | wc -l)"
RV_O1_TEXT="$(cat build/codegen_rv_o1.s)"
RV_IMAC_TEXT="$(cat build/codegen_rv_imac_o1.s)"
X86_O1_TEXT="$(cat build/codegen_x86_o1.s)"

eq  "add_const 在 RV64 -O0 下占 19 行 (标签+18条指令/栈操作)" "$RV_ADD_O0" "19"
eq  "add_const 在 RV64 -O1 下占 3 行 (标签+addiw+ret)" "$RV_ADD_O1" "3"
has "RV64 -O1 add_const 直接用 addiw a0,a0,20 计算" "$RV_O1_TEXT" "addiw\s+a0,a0,20"
has "RV64 -O1 mul_pow2 强度削减为左移 slliw a0,a0,2" "$RV_O1_TEXT" "slliw\s+a0,a0,2"
has "RV64 -O1 默认 Zba 扩展将寻址合成 sh2add" "$RV_O1_TEXT" "sh2add\s+a1,a1,a0"
has "RV64 -O1 -march=rv64imac 下 load_elem 用 slli + add + lw 寻址" "$RV_IMAC_TEXT" "slli\s+a1,a1,2"
has "x86-64 -O1 add_const 使用 leal 20(%rdi), %eax 三操作数技巧" "$X86_O1_TEXT" "leal\s+20\(%rdi\), %eax"
has "x86-64 -O1 mul_pow2 使用 leal 0(,%rdi,4), %eax 计算 4 倍乘" "$X86_O1_TEXT" "leal\s+0\(,%rdi,4\), %eax"
has "x86-64 -O1 load_elem 使用单条比例变址访存 movl (%rdi,%rsi,4), %eax" "$X86_O1_TEXT" "movl\s+\(%rdi,%rsi,4\), %eax"

echo "=== 贯穿程序坐标：trace_prog.c（从源码到汇编） ==="
gcc -E trace_prog.c -o build/trace_prog.i
TRACE_SRC_LINES="$(wc -l < trace_prog.c)"
TRACE_I_LINES="$(wc -l < build/trace_prog.i)"
eq  "贯穿程序 trace_prog.c 原始行数为 20" "$TRACE_SRC_LINES" "20"
[ "$TRACE_I_LINES" -gt 500 ] && ok "trace_prog.c 展开 stdio.h 后超过 500 行 (实得 ${TRACE_I_LINES} 行)" || no "trace_prog.c 展开行数过少" "$TRACE_I_LINES"
has "trace_prog.i 将宏 FACTOR 展开为字面量 3" "$(tail -n 20 build/trace_prog.i)" "return p \+ 3;"
gcc -O2 -fdump-tree-ssa -S trace_prog.c -o build/trace_prog_o2.s -dumpbase build/trace_prog
has "trace_prog SSA 中保留 mix_step 条件分支与 PHI 汇合" "$(cat build/trace_prog.*.ssa)" "PHI <"
has "trace_prog -O2 汇编中 mix_step 使用 imul 与条件传送" "$(sed -n '/^mix_step:/,/\.size\s\+mix_step/p' build/trace_prog_o2.s)" "imull"

echo ""
echo "${PASS} PASS / ${FAIL} FAIL / ${SKIP} SKIP"
[ "$FAIL" -eq 0 ]
