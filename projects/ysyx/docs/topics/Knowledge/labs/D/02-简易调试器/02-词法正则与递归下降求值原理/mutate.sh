#!/usr/bin/env bash
# 验证 D/02-简易调试器/02-词法正则与递归下降求值原理 check.sh 的注错拦截能力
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

mut "01-括号例3改成带括号" \
  "五例逐行输出" \
  "paren_cases.c" 's/\{"1 & \(2 \| 3\)", P_NOT_WRAPPED\}/{"(1 \& 2 | 3)", P_NOT_WRAPPED}/'

mut "02-not-wrapped改名" \
  "五例逐行输出" \
  "paren_cases.c" 's/"not-wrapped"/"NOT-WRAPPED"/'

mut "03-主运算符平级取最左" \
  "向量 10 - 2 - 3 求值为 5|两栈参照 vs 递归下降：5000 例 0 失配|换种子重跑：2000 例 0 失配" \
  "rd_eval.c" 's/pr < op_prec/pr <= op_prec/'

mut "04-单目两分支对调" \
  "向量 ~0 求值为 4294967295|向量 1 | 2 ^ 3 & ~0 求值为 1|向量 ~(3 | 4) - -1 求值为 4294967289|向量 ~0 & 1 求值为 1|向量 - 5 - 3 求值为 4294967288|3 - -2 求值 5|两栈参照 vs 递归下降：5000 例 0 失配|换种子重跑：2000 例 0 失配" \
  "rd_eval.c" 's/x\[p\] == X_NOT \? \(uint32_t\)~v : \(uint32_t\)\(0u - v\)/x[p] == X_NOT ? (uint32_t)(0u - v) : (uint32_t)~v/'

mut "05-两栈减法改加法" \
  "两栈参照 vs 递归下降：5000 例 0 失配|换种子重跑：2000 例 0 失配|gcc 参照校验两栈求值器：100 例逐值一致" \
  "gen_diff.c" 's/case X_MINUS: return a - b;/case X_MINUS: return a + b;/'

mut "06-十六进制按十进制解析" \
  "向量 0xff & 0x0f 求值为 15|两栈参照 vs 递归下降：5000 例 0 失配|换种子重跑：2000 例 0 失配" \
  "rd_eval.c" 's/tk->type == TK_HEX \? 16 : 10/tk->type == TK_HEX ? 10 : 10/'

mut "07-批量例数4999" \
  "批量用例行数 5000|批量求值输出行数 5000" \
  "check.sh" 's/gen gen 5000 42/gen gen 4999 42/'

mut "08-对照列取错列" \
  "gcc 参照校验两栈求值器：100 例逐值一致" \
  "check.sh" 's/cut -f1 build\/g100\.txt/cut -f2 build\/g100.txt/'

mut "09-token名宽度改3" \
  "token 表（括号、~、数、&、十六进制、)、|、数）|0x10 被一条 HEX 规则整体吃掉|16 被认成 DEC" \
  "regex_lex.c" 's/%-4s/%-3s/'

mut "10-报错措辞改动" \
  "非法字符报出位置 2|残缺十六进制 0x 在位置 1 报错" \
  "regex_lex.c" 's/at position/near position/'

mut "11-消歧分类标注改写" \
  "3 - -2 的分类：b- 在前 UU 在后|--2 两个都归类 UU" \
  "check.sh" 's/u-/UU/g'

echo ""
echo "${OK} OK / ${BAD} BAD"
[ "$BAD" -eq 0 ]
