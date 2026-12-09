#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "minilex.h"

/* 递归下降求值。
 * 消歧与优先级表在 minilex.h（mini_classify 与 prec_of）。
 * 主运算符规则：括号外、优先级最低的运算符中最右的那个
 * （双目全部左结合）。
 *
 * 两种用法：
 *   rd_eval "<expr>"      求值一个表达式，打印十进制值或 bad expression
 *   rd_eval               从 stdin 逐行读表达式，每行输出一个结果
 *   rd_eval -t "<expr>"   先打印消歧后的 token 分类，再求值
 */

static const char *x_name(xtype v) {
  switch (v) {
    case X_DEC: return "DEC";
    case X_HEX: return "HEX";
    case X_NOT: return "~";
    case X_UMINUS: return "u-";
    case X_MINUS: return "b-";
    case X_AND: return "&";
    case X_XOR: return "^";
    case X_OR: return "|";
    case X_LP: return "(";
    default: return ")";
  }
}

static uint32_t parse_num(const token *tk) {
  return (uint32_t)strtoul(tk->str, NULL, tk->type == TK_HEX ? 16 : 10);
}

static int eval(const token t[], const xtype x[], int p, int q, uint32_t *out) {
  if (p > q) {
    return 0;
  }
  if (p == q) {
    if (x[p] == X_DEC || x[p] == X_HEX) {
      *out = parse_num(&t[p]);
      return 1;
    }
    return 0;
  }
  /* 被一对匹配括号包裹：剥掉外层括号 */
  if (x[p] == X_LP && x[q] == X_RP) {
    int depth = 0;
    int intact = 1;
    for (int i = p; i <= q; i++) {
      if (x[i] == X_LP) depth++;
      else if (x[i] == X_RP) depth--;
      if (depth < 0) return 0;
      if (depth == 0 && i < q) intact = 0;
    }
    if (depth == 0 && intact) {
      return eval(t, x, p + 1, q - 1, out);
    }
    if (depth != 0) return 0;
  }
  /* 主运算符：括号外优先级最低者；同为最低取最右（左结合）。
   * 从右往左扫，严格小于才替换，恰好保留同优先级里最右的那个。
   * 单目不在候选之列（prec_of 为 0）。 */
  int depth = 0;
  int op = -1;
  int op_prec = 0;
  for (int i = q; i >= p; i--) {
    if (x[i] == X_RP) depth++;
    else if (x[i] == X_LP) depth--;
    else if (depth == 0) {
      int pr = prec_of(x[i]);
      if (pr > 0 && (op < 0 || pr < op_prec)) {
        op = i;
        op_prec = pr;
      }
    }
    if (depth < 0) return 0;
  }
  if (op >= 0) {
    uint32_t a, b;
    if (!eval(t, x, p, op - 1, &a) || !eval(t, x, op + 1, q, &b)) {
      return 0;
    }
    switch (x[op]) {
      case X_MINUS: *out = a - b; return 1;
      case X_AND: *out = a & b; return 1;
      case X_XOR: *out = a ^ b; return 1;
      case X_OR: *out = a | b; return 1;
      default: return 0;
    }
  }
  /* 没有二元主运算符：若开头是前缀单目，它作用于其后整段。
   * 此时后续不会有二元运算符（否则已被主运算符分裂）。 */
  if (x[p] == X_NOT || x[p] == X_UMINUS) {
    uint32_t v;
    if (!eval(t, x, p + 1, q, &v)) {
      return 0;
    }
    *out = x[p] == X_NOT ? (uint32_t)~v : (uint32_t)(0u - v);
    return 1;
  }
  return 0;
}

static int run_one(const char *expr, uint32_t *out, int dump) {
  static token tokens[MAXTOK];
  static xtype x[MAXTOK];
  int nr = 0;
  int err_pos = -1;
  if (!make_tokens(expr, tokens, &nr, &err_pos)) {
    return 0;
  }
  mini_classify(tokens, nr, x);
  if (dump) {
    for (int i = 0; i < nr; i++) {
      printf("tok[%d] %-4s %s\n", i, x_name(x[i]), tokens[i].str);
    }
  }
  return eval(tokens, x, 0, nr - 1, out);
}

static int eval_line(char *line, uint32_t *out) {
  /* 去掉行尾换行后整行作为表达式 */
  size_t len = strlen(line);
  while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
    line[--len] = '\0';
  }
  return run_one(line, out, 0);
}

int main(int argc, char **argv) {
  if (!mini_regex_init()) {
    printf("rule compile failed\n");
    return 2;
  }
  if (argc >= 2 && strcmp(argv[1], "-t") == 0 && argc >= 3) {
    uint32_t v;
    if (!run_one(argv[2], &v, 1)) {
      printf("bad expression\n");
      return 1;
    }
    printf("value=%u\n", v);
    return 0;
  }
  if (argc >= 2) {
    uint32_t v;
    if (!run_one(argv[1], &v, 0)) {
      printf("bad expression\n");
      return 1;
    }
    printf("%u\n", v);
    return 0;
  }
  /* 批量模式：stdin 每行一个表达式，输出一行一个值或 BAD */
  char line[4096];
  while (fgets(line, sizeof(line), stdin) != NULL) {
    uint32_t v;
    if (eval_line(line, &v)) {
      printf("%u\n", v);
    } else {
      printf("BAD\n");
    }
  }
  return 0;
}
