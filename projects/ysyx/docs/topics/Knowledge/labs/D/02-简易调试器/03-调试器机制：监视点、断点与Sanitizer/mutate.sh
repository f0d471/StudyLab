#!/usr/bin/env bash
# 验证 D/02-简易调试器/03-调试器机制：监视点、断点与Sanitizer check.sh 的注错拦截能力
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
  cp "$LAB_DIR/"*.c "$LAB_DIR/"*.h "$LAB_DIR/check.sh" "$d/" 2>/dev/null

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

mut "01-断点改跳序言形式" \
  "inferior 自读看到 0xCC 补丁|两次命中 compute 入口断点（第一次）|两次命中 compute 入口断点（第二次）|中字节补丁未以断点命中形式触发，二次命中的实参显示是寄存器残渣" \
  "check.sh" "s/break \\*compute/break compute/"

mut "02-自读字节数改2" \
  "裸跑看到原始字节 f3 0f 1e fa|inferior 自读看到 0xCC 补丁" \
  "bp_target.c" 's/\(const void \*\)compute, 4\)/ (const void *)compute, 2)/'

mut "03-fault修复成比较" \
  "-Wall 摆出 -Wparentheses 警告|-Wall -Werror 拒绝编译 fault 版|-Werror 把警告升为错误|fault 版一路跑到解引用才段错误（退出码 139）" \
  "fef_chain.c" 's/if \(p = NULL\)/if (p == NULL)/'

mut "04-assert措辞改动" \
  "assert 在 error 诞生处拦截" \
  "fef_chain.c" 's/stop before the deref/stop early/'

mut "05-悬挂读改成安全读" \
  "ASan 点名 use-after-free|报出读取宽度|栈回溯指到 use_after_free 与源文件行号|ASan UAF 退出码 1" \
  "segv_asan.c" 's/printf\("stale read: %d\\n", p\[0\]\);/printf("stale read: %d\\n", 0);/'

mut "06-ASan开关被删" \
  "ASan 点名只读段错误|报出访问类型 WRITE|栈回溯指到 write_ro 与源文件行号|ASan 段错误退出码 1|ASan 点名 use-after-free|报出读取宽度|栈回溯指到 use_after_free 与源文件行号|ASan UAF 退出码 1|LeakSanitizer 盘点出泄漏|报出泄漏规模 64 字节|泄漏使进程以非零码退出" \
  "check.sh" 's/ -fsanitize=address//'

mut "07-演示去掉fire参数" \
  "硬件监视点捕获表达式变化：旧值 1|硬件监视点捕获表达式变化：新值 2" \
  "check.sh" "s|--args \./build/watch 200 fire|--args ./build/watch 200|"

mut "08-cheap阈值收紧到0.5" \
  "纯比较检查的开销在噪声带内（cheap_ratio <= 1.8）" \
  "check.sh" 's/\$CRATIO <= 1\.8/\$CRATIO <= 0.5/'

mut "09-重新求值体短路成0" \
  "watch_cost 零警告编译" \
  "watch_cost.c" 's/strtoul\(\(const char \*\)s, NULL, 10\)/strtoul("0", NULL, 10)/'

mut "10-自读打印恒定字节" \
  "bp_target 零警告编译|裸跑看到原始字节 f3 0f 1e fa|inferior 自读看到 0xCC 补丁" \
  "bp_target.c" 's/printf\("%02x ", p\[i\]\);/printf("%02x ", 0xf3);/'

echo ""
echo "${OK} OK / ${BAD} BAD"
[ "$BAD" -eq 0 ]
