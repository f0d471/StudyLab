#!/usr/bin/env bash
# 验证 D/01-从C到二进制/04-跨编译单元协作与ABI契约 check.sh 的注错拦截能力
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MUT_ROOT="$LAB_DIR/build/mut"
export SOURCES_DIR="$(cd "$LAB_DIR/../../../../../../sources" && pwd)"
export REGISTRY_DIR="$(cd "$LAB_DIR/../../../../../../registry" && pwd)"
export AMMK_PATH="$LAB_DIR/../../../../../../../ysyx-workbench/abstract-machine/scripts/riscv32-nemu.mk"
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
  got="$(cat "$d/check.log" | grep '^  FAIL  ' | sed 's/^  FAIL  //' | tr '\n' '|' | sed 's/|$//')"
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

mut "01-改坏trace_prog的FACTOR" \
  "贯穿程序 trace_prog 在宿主机运行输出 ans=23" \
  "trace_prog.c" 's/#define FACTOR 3/#define FACTOR 5/'

mut "02-double成员改成int" \
  "x86-64 布局|RV64 LP64D 布局|RV32 ILP32 布局" \
  "abi_layout.c" 's/^  double d;$/  int d;/'

mut "03-软浮点构建改成硬浮点" \
  "软浮点 ABI：x/2 交给库函数 __muldf3|软浮点 ABI：没有浮点寄存器指令|软浮点目标文件 e_flags 0x1|链接器拒绝混合两种浮点 ABI|混合链接退出码 1" \
  "check.sh" 's/-march=rv64imac -mabi=lp64 -c abi_half\.c/-march=rv64gc -mabi=lp64d -c abi_half.c/'

mut "04-把RV32I架构参数改成RV32IM" \
  "RV32I 汇编声明架构属性 rv32i2p1|RV32I mul_vals 无硬件乘法，改为调用 __mulsi3|RV32I mul_vals 因需调用辅助函数而开辟栈帧并保存 ra|RV32I 目标文件符号表存在未定义外部符号 U __mulsi3|RV32I call_chain 保存 ra/s0/s1 后依次调用 __mulsi3 与 leaf_step" \
  "check.sh" 's/-march=rv32i -mabi=ilp32/-march=rv32im -mabi=ilp32/g'

mut "05-把isa_compare乘法改成加法" \
  "x86-64 mul_vals 使用硬件乘法指令 imull|RV32IM mul_vals 使用单条硬件乘法 mul a0,a0,a1|RV32I mul_vals 无硬件乘法，改为调用 __mulsi3|RV32I mul_vals 因需调用辅助函数而开辟栈帧并保存 ra|RV32I 目标文件符号表存在未定义外部符号 U __mulsi3|RV32I call_chain 保存 ra/s0/s1 后依次调用 __mulsi3 与 leaf_step|RV32IM call_chain 用 mul 替代 __mulsi3 后直接 call leaf_step" \
  "isa_compare.c" 's/return a \* b;/return a + b;/'

mut "06-把add_vals改成减法" \
  "x86-64 add_vals 使用 leal (%rdi,%rsi), %eax|RV32I add_vals 使用三操作数 add a0,a0,a1|RV32IM add_vals 使用三操作数 add a0,a0,a1" \
  "isa_compare.c" 's/^  return a \+ b;$/  return a - b;/'

mut "07-取消branch_pick的条件分支" \
  "x86-64 branch_pick 使用 cmpl 加条件传送 cmovg 消除跳转|RV32I branch_pick 使用比较并跳转指令 bgt|RV32IM branch_pick 使用比较并跳转指令 bgt" \
  "isa_compare.c" 's/if \(a > b\)/if (0)/'

echo ""
echo "${OK} OK / ${BAD} BAD"
[ "$BAD" -eq 0 ]
