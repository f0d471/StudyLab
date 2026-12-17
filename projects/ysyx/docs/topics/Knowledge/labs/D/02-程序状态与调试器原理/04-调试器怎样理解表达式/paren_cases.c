#include <stdio.h>
#include <string.h>

#include "minilex.h"

/* 括号判别的三种结果：被一对匹配的括号包裹 / 合法但不被包裹 / 括号失配。
 * 讲义用五个例子区分它们，这里把五个例子换到本实验的语法上演示同一区分。
 */

typedef enum { P_WRAPPED, P_NOT_WRAPPED, P_BAD } presult;

static const char *p_name(presult r) {
  switch (r) {
    case P_WRAPPED: return "wrapped";
    case P_NOT_WRAPPED: return "not-wrapped";
    default: return "bad";
  }
}

/* 判断 tokens[p..q] 是否被一对匹配的括号包裹。
 * 返回 P_BAD 表示这段序列里括号本身失配，表达式不合法；
 * P_NOT_WRAPPED 表示括号合法但首尾不是一对；
 * P_WRAPPED 表示首尾是一对匹配的括号。
 */
static presult check_paren(const token t[], int p, int q) {
  int depth = 0;
  int first_pair = (t[p].type == TK_LP && t[q].type == TK_RP);
  int pair_intact = 1; /* 深度只在结尾回到 0 时才置真 */
  for (int i = p; i <= q; i++) {
    if (t[i].type == TK_LP) depth++;
    else if (t[i].type == TK_RP) depth--;
    if (depth < 0) {
      return P_BAD;
    }
    if (depth == 0 && i < q) {
      pair_intact = 0; /* 首括号在中间就被配掉，继续扫完查负深度 */
    }
  }
  if (depth != 0) {
    return P_BAD;
  }
  return (first_pair && pair_intact) ? P_WRAPPED : P_NOT_WRAPPED;
}

static presult run(const char *expr) {
  static token tokens[MAXTOK];
  int nr = 0;
  int err_pos = -1;
  if (!make_tokens(expr, tokens, &nr, &err_pos)) {
    return P_BAD;
  }
  if (!nr) return P_BAD;
  return check_paren(tokens, 0, nr - 1);
}

static struct {
  const char *expr;
  presult want;
} cases[] = {
  {"(~1)", P_WRAPPED},
  {"(1 & (2 | 3))", P_WRAPPED},
  {"1 & (2 | 3)", P_NOT_WRAPPED},
  {"(1 & 2)) ^ ((3 | 4)", P_BAD},
  {"(1 & 2) ^ (3 | 4)", P_NOT_WRAPPED},
};

#define NCASES (sizeof(cases) / sizeof(cases[0]))

int main(void) {
  if (!mini_regex_init()) {
    printf("rule compile failed\n");
    return 2;
  }
  for (size_t i = 0; i < NCASES; i++) {
    presult got = run(cases[i].expr);
    if (got != cases[i].want) {
      fprintf(stderr, "CLASS[%zu]: expected %s, saw %s\n", i, p_name(cases[i].want), p_name(got));
      return 1;
    }
    printf("case %zu %-22s -> %s\n", i + 1, cases[i].expr, p_name(got));
  }
  return 0;
}
