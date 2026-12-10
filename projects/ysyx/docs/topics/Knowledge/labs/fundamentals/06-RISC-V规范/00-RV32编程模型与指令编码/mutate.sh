#!/usr/bin/env bash
# 验证 00-RV32编程模型与指令编码 check.sh 的注错拦截能力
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
  cp "$LAB_DIR/"*.S "$LAB_DIR/"*.c "$LAB_DIR/check.sh" "$d/" 2>/dev/null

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

mut m00 ""
mut m01 "31 个寄存器累加和经退出码验证（240）" regs_probe.S 's/li x31, 31/li x31, 30/'
mut m02 "试图写 x0 的指令仍在指令流（显示为 li zero,5）" regs_probe.S '/addi x0, x0, 5/d'
mut m03 "objdump 把 .word 区域按数据标注（mapping symbol 行为）|汇编条目与手织条目同字节（02a00593 出现 2 次）|rd 错位覆盖 x5，退出码变 23|翻车 trace 里有 addi t0,zero,42（错码真身）" enc_probe.S 's/0x02a00593/0x02a005b3/'
mut m04 "S 型手织读回 sw（别名寄存器名）" enc_probe.S 's/0x0062a423/0x0062a425/'
mut m05 "循环、链接跳转全走对，陷阱未踩（退出码 3）" imm_probe.S 's/li a0, 3/li a0, 4/'
mut m06 "循环、链接跳转全走对，陷阱未踩（退出码 3）" imm_probe.S 's/bnez x29, bad/beqz x29, bad/'
mut m07 "三重证据一行齐（lb=78、lhu=5678、parcel=0113）|li 展开次条 addi t0,t0,1656（0x678）" endian_probe.S 's/li x5, 0x12345678/li x5, 0x12345677/'
mut m08 "endian_probe 构建成功|三重证据一行齐（lb=78、lhu=5678、parcel=0113）|endian_probe 退出码 0|首条指令机器码 ff010113（parcel=0113 的来源）|lb 读回最低字节是探针自证|li 展开首条 lui t0,0x12345|li 展开次条 addi t0,t0,1656（0x678）" endian_probe.S 's/sb a3, 0[(]sp[)]/sb a3, 1[(]sp[)]/'
mut m09 "手织结果累进退出码验证（131）|objdump 把 .word 区域按数据标注（mapping symbol 行为）|汇编条目与手织条目同字节（02a00593 出现 2 次）" enc_probe.S 's/0x02a00593/0x02a00293/'
mut m10 "J 型手织字节在列（jal 目标即其后）" enc_probe.S 's/0x008000ef/0x008001ef/'

echo
echo "OK=$OK BAD=$BAD"
[ "$BAD" -eq 0 ]
