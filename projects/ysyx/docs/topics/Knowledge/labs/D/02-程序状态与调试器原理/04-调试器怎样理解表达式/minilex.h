#ifndef MINILEX_H
#define MINILEX_H

/* 位运算布尔计算器的共享词法器。
 * 语法元素：十进制数、0x 十六进制数、~ - & ^ | ( )，空白串。
 * - 既可当双目减也可当单目负号，词法阶段统一记为 TK_MINUS，
 *   求值前再按上下文消歧。
 * HEX 排在 DEC 之前：位置匹配按规则顺序试，0x10 必须先被 HEX
 * 吃掉，轮到 DEC 时只剩 0。
 */

#include <regex.h>
#include <stdint.h>
#include <string.h>

typedef enum {
  TK_DEC,
  TK_HEX,
  TK_NOT,   /* ~ */
  TK_MINUS, /* -（词法阶段不区分单双目） */
  TK_AND,   /* & */
  TK_XOR,   /* ^ */
  TK_OR,    /* | */
  TK_LP,    /* ( */
  TK_RP,    /* ) */
  TK_NONE,  /* 空白串，识别后丢弃 */
} tktype;

static inline const char *tk_name(tktype t) {
  switch (t) {
    case TK_DEC: return "DEC";
    case TK_HEX: return "HEX";
    case TK_NOT: return "~";
    case TK_MINUS: return "-";
    case TK_AND: return "&";
    case TK_XOR: return "^";
    case TK_OR: return "|";
    case TK_LP: return "(";
    case TK_RP: return ")";
    default: return "WS";
  }
}

typedef struct {
  const char *pattern;
  tktype type;
} rule;

static rule rules[] = {
  {"0[xX][0-9a-fA-F]+", TK_HEX},
  {"[0-9]+", TK_DEC},
  {"~", TK_NOT},
  {"-", TK_MINUS},
  {"&", TK_AND},
  {"\\^", TK_XOR},
  {"\\|", TK_OR},
  {"\\(", TK_LP},
  {"\\)", TK_RP},
  {" +", TK_NONE},
};

#define NRULES (sizeof(rules) / sizeof(rules[0]))
#define MAXTOK 128

typedef struct {
  tktype type;
  char str[32];
} token;

static regex_t regs[NRULES];

static inline int mini_regex_init(void) {
  for (size_t i = 0; i < NRULES; i++) {
    if (regcomp(&regs[i], rules[i].pattern, REG_EXTENDED) != 0) {
      return 0;
    }
  }
  return 1;
}

static inline int make_tokens(const char *e, token tokens[], int *nr_token, int *err_pos) {
  int pos = 0;
  int n = 0;
  regmatch_t pm;
  while (e[pos] != '\0') {
    int matched = 0;
    for (size_t i = 0; i < NRULES; i++) {
      if (regexec(&regs[i], e + pos, 1, &pm, 0) == 0 && pm.rm_so == 0) {
        int len = (int)pm.rm_eo;
        if (rules[i].type != TK_NONE) {
          if (n >= MAXTOK || len >= (int)sizeof(tokens[0].str)) {
            *err_pos = pos;
            return 0;
          }
          tokens[n].type = rules[i].type;
          memcpy(tokens[n].str, e + pos, (size_t)len);
          tokens[n].str[len] = '\0';
          n++;
        }
        pos += len;
        matched = 1;
        break;
      }
    }
    if (!matched) {
      *err_pos = pos;
      return 0;
    }
  }
  *nr_token = n;
  return 1;
}

/* 消歧后的扩充类型。前八个枚举值与 tktype 一一对应（直接收窄安全），
 * X_UMINUS 追加在末尾，只由 mini_classify 给 '-' 定性时产生。 */
typedef enum {
  X_DEC, X_HEX, X_NOT, X_MINUS, X_AND, X_XOR, X_OR, X_LP, X_RP, X_UMINUS,
} xtype;

/* 把词法结果收窄成 xtype，并按上下文给 '-' 定性：
 * 位于开头，或前一个 token 是运算符/左括号 -> 单目负号；
 * 前一个 token 是数或右括号 -> 双目减。 */
static inline void mini_classify(const token t[], int n, xtype x[]) {
  for (int i = 0; i < n; i++) {
    switch (t[i].type) {
      case TK_DEC: x[i] = X_DEC; break;
      case TK_HEX: x[i] = X_HEX; break;
      case TK_NOT: x[i] = X_NOT; break;
      case TK_AND: x[i] = X_AND; break;
      case TK_XOR: x[i] = X_XOR; break;
      case TK_OR: x[i] = X_OR; break;
      case TK_LP: x[i] = X_LP; break;
      case TK_RP: x[i] = X_RP; break;
      default: /* TK_MINUS */
        if (i == 0 || t[i - 1].type == TK_NOT || t[i - 1].type == TK_MINUS ||
            t[i - 1].type == TK_AND || t[i - 1].type == TK_XOR ||
            t[i - 1].type == TK_OR || t[i - 1].type == TK_LP) {
          x[i] = X_UMINUS;
        } else {
          x[i] = X_MINUS;
        }
        break;
    }
  }
}

/* 双目运算符的优先级，数字越大结合得越早（越先运算）；
 * 单目与括号不在表内。 */
static inline int prec_of(xtype v) {
  switch (v) {
    case X_MINUS: return 4;
    case X_AND: return 3;
    case X_XOR: return 2;
    case X_OR: return 1;
    default: return 0;
  }
}

#endif
