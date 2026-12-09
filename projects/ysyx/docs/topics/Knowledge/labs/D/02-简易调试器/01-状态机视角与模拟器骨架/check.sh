#!/usr/bin/env bash
# 核对教程 D/02-简易调试器/01-状态机视角与模拟器骨架.md
set -u
export LC_ALL=C

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$LAB_DIR"
SRC="${SOURCES_DIR:-$(cd "$LAB_DIR/../../../../../../sources" && pwd)}"

PASS=0; FAIL=0; SKIP=0
ok()    { PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
no()    { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; }
skip()  { SKIP=$((SKIP+1)); printf '  SKIP  %s\n' "$1"; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "期望 $3，实得 $2"; fi; }
has()   { if grep -qE -e "$3" <<< "$2"; then ok "$1"; else no "$1" "输出里找不到 $3"; fi; }
hasnt() { if grep -qE -e "$3" <<< "$2"; then no "$1" "输出里不该有 $3"; else ok "$1"; fi; }

for tool in gcc riscv64-linux-gnu-gcc qemu-riscv64 pdftotext; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "缺少必需工具: $tool"
    exit 1
  fi
done

RV=riscv64-linux-gnu

rm -rf build && mkdir -p build

echo "=== 第 0 节 工具版本 ==="
has "宿主机 GCC 15.2.0 在位" "$(gcc --version | head -n1)" "gcc .* 15\.2\.0"
has "RISC-V 交叉 GCC 15.2.0 在位" "$($RV-gcc --version | head -n1)" "riscv64-linux-gnu-gcc .* 15\.2\.0"
has "qemu-riscv64 10.2.1 在位" "$(qemu-riscv64 --version | head -n1)" "qemu-riscv64 version 10\.2\.1"
has "glibc 2.43 在位" "$(ldd --version | head -n1)" "GLIBC 2\.43-.*\) 2\.43$"

echo "=== 第 1 节 状态机：TRM 与 (PC, R, M) ==="
gcc -O0 -Wall -Wextra trm_sim.c -o build/trm_sim 2> build/trm_sim.cc
eq "trm_sim 零警告编译" "$(cat build/trm_sim.cc)" ""
TRM="$(./build/trm_sim)"; TRM_RC=$?
printf '%s\n' "$TRM" > build/trm_sim.out
eq "初始状态 (0, x, x)，x 用 -1 表示" "$(sed -n 1p build/trm_sim.out)" "initial (PC, r1, r2) = (0, -1, -1)"
eq "讲义要求的前三次转移：(1,0,x)、(2,0,0)、(3,0,1)" "$(sed -n '2,4p' build/trm_sim.out | tr '\n' '|')" "after   1 inst: (1, 0, -1)|after   2 inst: (2, 0, 0)|after   3 inst: (3, 0, 1)|"
eq "继续两次转移 (4,1,1)、回到 (2,1,1)" "$(sed -n '5,6p' build/trm_sim.out | tr '\n' '|')" "after   4 inst: (4, 1, 1)|after   5 inst: (2, 1, 1)|"
has "第 302 条指令后到达 (5, 5050, 100)" "$TRM" "after 302 inst: \(5, 5050, 100\)"
has "第 303 条指令后状态不变，仍为 (5, 5050, 100)" "$TRM" "after 303 inst: \(5, 5050, 100\)"
has "jmp 跳到自己，状态固定" "$TRM" "self-jump at PC=5, state fixed"
eq "最终 r1 = 5050，共执行 303 条指令" "$(tail -n 1 build/trm_sim.out)" "1+2+...+100 = r1 = 5050, after 303 instructions"
eq "trm_sim 退出码 0" "$TRM_RC" "0"

echo "=== 第 2 节 Kconfig 与粘贴宏 ==="
pdftotext -layout "$SRC/c-standard/n1256.pdf" build/n1256.txt
N1256="$(cat build/n1256.txt)"
has "C99 6.3.1.3p2：转换到无符号类型，反复加减最大值加一直到装得下" "$N1256" "converted by repeatedly adding or"
has "C99 6.3.1.3p3：转换到装不下的有符号类型，实现定义" "$N1256" "result is implementation-defined or an implementation-defined signal is raised"
gcc -O0 -Wall -Wextra cfg_mux.c -o build/mux_off 2> build/mux_off.cc
eq "全关版本零警告编译" "$(cat build/mux_off.cc)" ""
OFF="$(./build/mux_off)"; OFF_RC=$?
printf '%s\n' "$OFF" > build/mux_off.out
has "全关：trace option 为 OFF" "$OFF" "^trace option: OFF$"
hasnt "全关：CONFIG_A 语句不出现" "$OFF" "CONFIG_A is on"
eq "全关版本退出码 0" "$OFF_RC" "0"
mkdir -p build/on
printf '#define CONFIG_A 1\n#define CONFIG_TRACE 1\n' > build/on/demo_conf.h
cp cfg_mux.c build/on/
gcc -O0 -Wall -Wextra build/on/cfg_mux.c -o build/mux_on 2> build/mux_on.cc
eq "全开版本零警告编译" "$(cat build/mux_on.cc)" ""
ON="$(./build/mux_on)"; ON_RC=$?
printf '%s\n' "$ON" > build/mux_on.out
has "全开：CONFIG_A 语句被保留" "$ON" "^CONFIG_A is on, this call is kept$"
hasnt "全开：CONFIG_B 仍未定义，语句不出现" "$ON" "CONFIG_B is on"
has "全开：trace option 为 ON" "$ON" "^trace option: ON$"
eq "全开版本退出码 0" "$ON_RC" "0"
EOFF="$(gcc -E cfg_mux.c)"
printf '%s\n' "$EOFF" > build/mux_off.i
has "全关 -E：MUXDEF 落成字符串 OFF" "$EOFF" 'printf\("trace option: %s\\n", "OFF"\);'
hasnt "全关 -E：CONFIG_A 调用被展开掉" "$EOFF" "CONFIG_A is on"
EON="$(gcc -E build/on/cfg_mux.c)"
printf '%s\n' "$EON" > build/mux_on.i
has "全开 -E：CONFIG_A 调用保留在展开结果里" "$EON" 'printf\("CONFIG_A is on, this call is kept\\n"\);'
has "全开 -E：MUXDEF 落成字符串 ON" "$EON" 'printf\("trace option: %s\\n", "ON"\);'
SRCN=$(grep -c -E '#[[:space:]]*if' cfg_mux.c)
eq "cfg_mux.c 源码零条件编译指令" "$SRCN" "0"
cp wrong_probe.c build/on/
gcc -O0 -Wall -Wextra build/on/wrong_probe.c -o build/wrong_probe 2> build/wrong_probe.cc
eq "wrong_probe 零警告编译" "$(cat build/wrong_probe.cc)" ""
WP="$(./build/wrong_probe)"
printf '%s\n' "$WP" > build/wrong_probe.out
eq "单跳探针：已定义的 CONFIG_A 仍折成 0" "$(sed -n 1p build/wrong_probe.out)" "CONFIG_A -> 0"
eq "单跳探针：未定义的 CONFIG_B 折成 0" "$(sed -n 2p build/wrong_probe.out)" "CONFIG_B -> 0"
eq "单跳探针：字面 1 也折成 0" "$(sed -n 3p build/wrong_probe.out)" "literal 1 -> 0"

echo "=== 第 3 节 客户机内存映射 ==="
gcc -O0 -Wall -Wextra pmem_map.c -o build/pmem 2> build/pmem.cc
eq "pmem_map 零警告编译" "$(cat build/pmem.cc)" ""
IN="$(./build/pmem 0x80000000)"; IN_RC=$?
printf '%s\n' "$IN" > build/pmem.in.out
has "映射后首 4 字节与写入一致 (13 05 00 00)" "$IN" "^first 4 bytes at 0x80000000: 13 05 00 00$"
has "写读往返一致" "$IN" "^roundtrip: ok$"
has "0x80000000 在内存范围内" "$IN" "^addr 0x80000000 in_pmem: yes$"
eq "范围内退出码 0" "$IN_RC" "0"
OUT="$(./build/pmem 0x81000000)"; OUT_RC=$?
printf '%s\n' "$OUT" > build/pmem.out.out
has "0x81000000 超出范围" "$OUT" "^addr 0x81000000 in_pmem: no$"
has "越界访问被拒绝" "$OUT" "^out of range, refuse to access$"
eq "越界退出码 0" "$OUT_RC" "0"

echo "=== 第 4 节 cpu_exec(-1) 与整数转换 ==="
gcc -O0 -Wall -Wextra conv_neg.c -o build/conv 2> build/conv.cc
eq "conv_neg 零警告编译" "$(cat build/conv.cc)" ""
CONV="$(./build/conv)"
printf '%s\n' "$CONV" > build/conv.out
has "int 的 -1 转成 uint64_t 是 UINT64_MAX" "$CONV" "^\(uint64_t\)\(-1\) = 18446744073709551615 = 0xffffffffffffffff$"
has "与 UINT64_MAX 相等" "$CONV" "^equal: yes$"
has "对照：200 转 int8_t 装不下，结果实现定义" "$CONV" "^\(int8_t\)200   = -56 \(implementation-defined\)$"

echo "=== 第 5 节 客户机的停机指令 ==="
$RV-gcc -O1 -nostdlib -static guest_halt.c -o build/halt 2> build/halt.cc
eq "guest_halt 零警告编译" "$(cat build/halt.cc)" ""
HALT_OUT="$(timeout 10 qemu-riscv64 build/halt 2>&1)"; HALT_RC=$?
printf '%s\n' "$HALT_OUT" > build/halt.out
eq "ebreak 前输出 done" "$HALT_OUT" "done"
eq "宿主把 ebreak 当 SIGTRAP，退出码 133" "$HALT_RC" "133"
timeout 10 qemu-riscv64 -strace build/halt > build/halt.strace 2>&1; STR_RC=$?
has "-strace 里能看到 write 输出 done" "$(cat build/halt.strace)" "write\(1,0x[0-9a-f]+,5\)done"
has "-strace 记录 SIGTRAP 与出错地址" "$(cat build/halt.strace)" "SIGTRAP \{si_signo=SIGTRAP, si_code=1, si_addr=0x[0-9a-f]+\}"
eq "-strace 运行同样以 133 结束" "$STR_RC" "133"
$RV-objdump -d build/halt > build/halt.dis
has "objdump 核对 si_addr 处的指令就是 ebreak" "$(cat build/halt.dis)" "10158:.*ebreak"

echo
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
