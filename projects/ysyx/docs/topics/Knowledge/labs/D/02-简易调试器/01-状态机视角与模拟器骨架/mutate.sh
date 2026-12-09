#!/usr/bin/env bash
# 验证 D/02-简易调试器/01-状态机视角与模拟器骨架 check.sh 的注错拦截能力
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
  cp "$LAB_DIR/"*.c "$LAB_DIR/"*.h "$LAB_DIR/check.sh" "$d/"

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

mut "01-循环上界100改10" \
  "第 302 条指令后到达 (5, 5050, 100)|第 303 条指令后状态不变，仍为 (5, 5050, 100)|最终 r1 = 5050，共执行 303 条指令|trm_sim 退出码 0" \
  "trm_sim.c" 's/\{3, 0, 1, 100, 2\}/{3, 0, 1, 10, 2}/'

mut "02-add的rs改成0" \
  "继续两次转移 (4,1,1)、回到 (2,1,1)|第 302 条指令后到达 (5, 5050, 100)|第 303 条指令后状态不变，仍为 (5, 5050, 100)|最终 r1 = 5050，共执行 303 条指令|trm_sim 退出码 0" \
  "trm_sim.c" 's/\{2, 0, 1, 0, 0\}/{2, 0, 0, 0, 0}/'

mut "03-未初始化值x改成0" \
  "初始状态 (0, x, x)，x 用 -1 表示|讲义要求的前三次转移：(1,0,x)、(2,0,0)、(3,0,1)" \
  "trm_sim.c" 's/int x = -1;/int x = 0;/'

mut "04-jmp目标5改4" \
  "第 303 条指令后状态不变，仍为 (5, 5050, 100)|jmp 跳到自己，状态固定" \
  "trm_sim.c" 's/\{4, 0, 0, 0, 5\}/{4, 0, 0, 0, 4}/'

mut "05-MUX两分支对调" \
  "全关：trace option 为 OFF|全开：trace option 为 ON|全关 -E：MUXDEF 落成字符串 OFF|全开 -E：MUXDEF 落成字符串 ON" \
  "cfg_mux.c" 's/#define __MUX_1\(a, b\) a/#define __MUX_1(a, b) b/;s/#define __MUX_0\(a, b\) b/#define __MUX_0(a, b) a/'

mut "06-on配置补定义CONFIG_B" \
  "全开：CONFIG_B 仍未定义，语句不出现" \
  "check.sh" 's/#define CONFIG_TRACE 1/#define CONFIG_TRACE 1\\n#define CONFIG_B 1/'

mut "07-客户程序首字节13改14" \
  "映射后首 4 字节与写入一致 (13 05 00 00)" \
  "pmem_map.c" 's/guest_prog\[8\] = \{0x13/guest_prog[8] = {0x14/'

mut "08-越界地址改范围内" \
  "0x81000000 超出范围|越界访问被拒绝" \
  "check.sh" 's#\./build/pmem 0x81000000#./build/pmem 0x80000040#'

mut "09-负一改负二" \
  "int 的 -1 转成 uint64_t 是 UINT64_MAX|与 UINT64_MAX 相等" \
  "conv_neg.c" 's/take_u64\(-1\)/take_u64(-2)/'

mut "10-ebreak改nop" \
  "宿主把 ebreak 当 SIGTRAP，退出码 133|-strace 记录 SIGTRAP 与出错地址|-strace 运行同样以 133 结束|objdump 核对 si_addr 处的指令就是 ebreak" \
  "guest_halt.c" 's/"ebreak"/"nop"/'

mut "11-done改dome" \
  "ebreak 前输出 done|-strace 里能看到 write 输出 done" \
  "guest_halt.c" 's/done/dome/'

mut "12-探针常量化1" \
  "全关：trace option 为 OFF|全关：CONFIG_A 语句不出现|全开：CONFIG_B 仍未定义，语句不出现|全关 -E：MUXDEF 落成字符串 OFF|全关 -E：CONFIG_A 调用被展开掉" \
  "cfg_mux.c" 's/IS_DEFINED\(cond\)/1/g'

mut "13-单跳探针尾部0改1" \
  "单跳探针：已定义的 CONFIG_A 仍折成 0|单跳探针：未定义的 CONFIG_B 折成 0|单跳探针：字面 1 也折成 0" \
  "wrong_probe.c" 's/, 0\)$/, 1)/'

echo ""
echo "${OK} OK / ${BAD} BAD"
[ "$BAD" -eq 0 ]
