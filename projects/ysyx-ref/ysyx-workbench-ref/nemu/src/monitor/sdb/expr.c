/***************************************************************************************
* Copyright (c) 2014-2024 Zihao Yu, Nanjing University
*
* NEMU is licensed under Mulan PSL v2.
* You can use this software according to the terms and conditions of the Mulan PSL v2.
* You may obtain a copy of Mulan PSL v2 at:
*          http://license.coscl.org.cn/MulanPSL2
*
* THIS SOFTWARE IS PROVIDED ON AN "AS IS" BASIS, WITHOUT WARRANTIES OF ANY KIND,
* EITHER EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO NON-INFRINGEMENT,
* MERCHANTABILITY OR FIT FOR A PARTICULAR PURPOSE.
*
* See the Mulan PSL v2 for more details.
***************************************************************************************/

#include <isa.h>
#include <memory/paddr.h>
#include <memory/vaddr.h>
#include <errno.h>
#include <regex.h>
#include "sdb.h"

enum {
  TK_NOTYPE = 256,
  TK_EQ,
  TK_NEQ,
  TK_AND,
  TK_DEC,
  TK_HEX,
  TK_REG,
  TK_NEG,
  TK_DEREF,
};

static struct rule {
  const char *regex;
  int token_type;
} rules[] = {
  {" +", TK_NOTYPE},                        // spaces
  {"0[xX][0-9a-fA-F]+[uU]?", TK_HEX},       // hexadecimal integer
  {"[0-9]+[uU]?", TK_DEC},                  // decimal integer
  {"\\$(\\$0|[a-zA-Z0-9]+)", TK_REG},       // register name ($0, $ra, $pc, ...)
  {"==", TK_EQ},                            // equal
  {"!=", TK_NEQ},                           // not equal
  {"&&", TK_AND},                           // logical and
  {"\\+", '+'},                             // plus
  {"-", '-'},                               // minus or unary negation
  {"\\*", '*'},                             // multiply or pointer dereference
  {"/", '/'},                               // divide
  {"\\(", '('},                             // left parenthesis
  {"\\)", ')'},                             // right parenthesis
};

#define NR_REGEX ARRLEN(rules)
#define MAX_TOKENS 4096
#define MAX_TOKEN_STR 64

static regex_t re[NR_REGEX] = {};

void init_regex() {
  char error_msg[128];
  for (int i = 0; i < NR_REGEX; i++) {
    int ret = regcomp(&re[i], rules[i].regex, REG_EXTENDED);
    if (ret != 0) {
      regerror(ret, &re[i], error_msg, sizeof(error_msg));
      panic("regex compilation failed: %s\n%s", error_msg, rules[i].regex);
    }
  }
}

typedef struct token {
  int type;
  char str[MAX_TOKEN_STR];
} Token;

static Token tokens[MAX_TOKENS] = {};
static int nr_token = 0;

static bool make_token(char *e) {
  int position = 0;
  regmatch_t pmatch;

  nr_token = 0;

  while (e[position] != '\0') {
    int i;
    for (i = 0; i < NR_REGEX; i++) {
      if (regexec(&re[i], e + position, 1, &pmatch, 0) == 0 && pmatch.rm_so == 0) {
        char *substr_start = e + position;
        int substr_len = pmatch.rm_eo;

        position += substr_len;

        if (rules[i].token_type == TK_NOTYPE) {
          break;
        }

        if (nr_token >= MAX_TOKENS) {
          printf("Expression has too many tokens (limit %d)\n", MAX_TOKENS);
          return false;
        }
        if (substr_len >= MAX_TOKEN_STR) {
          printf("Token too long at position %d (limit %d)\n", position - substr_len, MAX_TOKEN_STR - 1);
          return false;
        }

        tokens[nr_token].type = rules[i].token_type;
        memcpy(tokens[nr_token].str, substr_start, substr_len);
        tokens[nr_token].str[substr_len] = '\0';
        nr_token++;
        break;
      }
    }

    if (i == NR_REGEX) {
      printf("no match at position %d\n%s\n%*.s^\n", position, e, position, "");
      return false;
    }
  }

  return true;
}

static bool is_value_end_token(int type) {
  return type == TK_DEC || type == TK_HEX || type == TK_REG || type == ')';
}

static bool check_parentheses(int p, int q, bool *valid) {
  int depth = 0;
  bool wrapped = (tokens[p].type == '(' && tokens[q].type == ')');

  for (int i = p; i <= q; i++) {
    if (tokens[i].type == '(') {
      depth++;
    } else if (tokens[i].type == ')') {
      depth--;
      if (depth < 0) {
        *valid = false;
        return false;
      }
    }
    if (i < q && depth == 0) {
      wrapped = false;
    }
  }

  if (depth != 0) {
    *valid = false;
    return false;
  }

  *valid = true;
  return wrapped;
}

static int op_precedence(int type) {
  switch (type) {
    case TK_AND:             return 1;
    case TK_EQ: case TK_NEQ: return 2;
    case '+':   case '-':    return 3;
    case '*':   case '/':    return 4;
    case TK_NEG:
    case TK_DEREF:           return 5;
    default:                 return 0;
  }
}

static int find_dominant_op(int p, int q) {
  int depth = 0;
  int op = -1;
  int best_prec = 100;

  for (int i = p; i <= q; i++) {
    int t = tokens[i].type;
    if (t == '(') {
      depth++;
      continue;
    }
    if (t == ')') {
      depth--;
      continue;
    }
    if (depth > 0) {
      continue;
    }

    int prec = op_precedence(t);
    if (prec == 0) {
      continue;
    }

    /* Binary operators (prec <= 4) are left-associative -> rightmost wins.
     * Unary operators (prec == 5) are right-associative -> leftmost wins.
     */
    if (prec < best_prec || (prec == best_prec && prec <= 4)) {
      best_prec = prec;
      op = i;
    }
  }

  return op;
}

/* When `dry_run` is true (short-circuited RHS of `&&`), syntax and register
 * names are still validated, while runtime division-by-zero and memory reads
 * are skipped without side effects.
 */
static word_t eval(int p, int q, bool *ok, bool dry_run) {
  if (!*ok) {
    return 0;
  }

  if (p > q) {
    *ok = false;
    return 0;
  }

  if (p == q) {
    switch (tokens[p].type) {
      case TK_DEC: {
        errno = 0;
        unsigned long long v = strtoull(tokens[p].str, NULL, 10);
        if (errno == ERANGE || v > (word_t)-1) {
          printf("Integer literal overflow: '%s'\n", tokens[p].str);
          *ok = false;
          return 0;
        }
        return (word_t)v;
      }
      case TK_HEX: {
        errno = 0;
        unsigned long long v = strtoull(tokens[p].str, NULL, 16);
        if (errno == ERANGE || v > (word_t)-1) {
          printf("Hex literal overflow: '%s'\n", tokens[p].str);
          *ok = false;
          return 0;
        }
        return (word_t)v;
      }
      case TK_REG: {
        bool reg_ok = false;
        word_t val = isa_reg_str2val(tokens[p].str, &reg_ok);
        if (!reg_ok) {
          printf("Unknown register '%s'\n", tokens[p].str);
          *ok = false;
          return 0;
        }
        return val;
      }
      default:
        *ok = false;
        return 0;
    }
  }

  bool paren_valid = true;
  if (check_parentheses(p, q, &paren_valid)) {
    return eval(p + 1, q - 1, ok, dry_run);
  }
  if (!paren_valid) {
    printf("Unmatched parentheses in expression\n");
    *ok = false;
    return 0;
  }

  int op = find_dominant_op(p, q);
  if (op < 0) {
    *ok = false;
    return 0;
  }

  int op_type = tokens[op].type;
  if (op_type == TK_NEG || op_type == TK_DEREF) {
    if (op != p) {
      *ok = false;
      return 0;
    }
    word_t val = eval(op + 1, q, ok, dry_run);
    if (!*ok || dry_run) {
      return 0;
    }
    if (op_type == TK_NEG) {
      return (word_t)(0u - val);
    }
    paddr_t addr = (paddr_t)val;
    if (!in_pmem_range(addr, sizeof(word_t))) {
      printf("Dereference address " FMT_PADDR " out of physical memory bounds\n", addr);
      *ok = false;
      return 0;
    }
    word_t dval = 0;
    if (!paddr_peek(addr, sizeof(word_t), &dval)) {
      printf("Dereference address " FMT_PADDR " out of physical memory bounds\n", addr);
      *ok = false;
      return 0;
    }
    return dval;
  }

  if (op == p || op == q) {
    *ok = false;
    return 0;
  }

  if (op_type == TK_AND) {
    word_t lhs = eval(p, op - 1, ok, dry_run);
    if (!*ok) {
      return 0;
    }
    if (lhs == 0) {
      /* Validate RHS syntax/registers without executing runtime div/deref. */
      (void)eval(op + 1, q, ok, true);
      return 0;
    }
    word_t rhs = eval(op + 1, q, ok, dry_run);
    if (!*ok) {
      return 0;
    }
    return rhs != 0;
  }

  word_t val1 = eval(p, op - 1, ok, dry_run);
  if (!*ok) {
    return 0;
  }
  word_t val2 = eval(op + 1, q, ok, dry_run);
  if (!*ok || dry_run) {
    return 0;
  }

  switch (op_type) {
    case '+':    return val1 + val2;
    case '-':    return val1 - val2;
    case '*':    return val1 * val2;
    case '/':
      if (val2 == 0) {
        printf("Division by zero in expression\n");
        *ok = false;
        return 0;
      }
      return val1 / val2;
    case TK_EQ:  return val1 == val2;
    case TK_NEQ: return val1 != val2;
    default:
      *ok = false;
      return 0;
  }
}

word_t expr(char *e, bool *success) {
  if (e == NULL || !make_token(e) || nr_token == 0) {
    *success = false;
    return 0;
  }

  for (int i = 0; i < nr_token; i++) {
    if (tokens[i].type == '*' && (i == 0 || !is_value_end_token(tokens[i - 1].type))) {
      tokens[i].type = TK_DEREF;
    } else if (tokens[i].type == '-' && (i == 0 || !is_value_end_token(tokens[i - 1].type))) {
      tokens[i].type = TK_NEG;
    }
  }

  bool ok = true;
  word_t res = eval(0, nr_token - 1, &ok, false);
  *success = ok;
  return ok ? res : 0;
}
