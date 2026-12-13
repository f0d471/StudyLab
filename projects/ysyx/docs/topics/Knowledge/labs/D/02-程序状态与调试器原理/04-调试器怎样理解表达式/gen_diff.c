#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "minilex.h"

/* 随机差分测试的生成端与独立对照实现。
 *
 * 三方对照的结构：
 *   1. gen_diff gen N seed  生成 N 条表达式，每行 "期望值<TAB>表达式"，
 *      期望值由本程序内的两栈求值器算出（独立实现一）。
 *   2. gen_diff code N seed 生成一段等价的 C 程序文本（同一 seed 生成
 *      完全相同的表达式序列），交给宿主 gcc 编译运行得到期望值
 *      （独立实现二是 gcc 本身）。
 *   3. rd_eval（独立实现三，递归下降）对同一批表达式求值。
 *   check.sh 把三方结果两两比对：gcc 校验两栈求值器，两栈校验递归下降。
 *
 * 生成语法的优先级与 C 一致（单目 > - > & > ^ > |），数值字面量都
 * 不超过 0xffff，表达式整棵树的数量级在 2^21 以内，C 的 int 运算
 * 与 uint32 运算逐位相同，因此 gcc 的 int 语义可直接当参照。
 */

/* ---------- 可复现的伪随机数（LCG，与库 rand 的实现无关） ---------- */
static uint32_t rng_state;

static uint32_t rnd(void) {
  rng_state = rng_state * 1664525u + 1013904223u;
  return rng_state >> 16;
}

/* ---------- 生成器：边生成边写到缓冲 ---------- */
#define GBUF 4096

static int gen_expr(char *buf, int cap, int *len, int depth) {
  /* 返回 1 成功；缓冲不够返回 0 */
  uint32_t c = rnd() % 6;
  if (depth <= 0 || c <= 1) {
    /* 数：十进制 0..9999 或十六进制 0x0..0xffff */
    char num[16];
    if (rnd() % 3 == 0) {
      snprintf(num, sizeof(num), "0x%x", rnd() % 0x10000u);
    } else {
      snprintf(num, sizeof(num), "%u", rnd() % 10000u);
    }
    int n = (int)strlen(num);
    if (*len + n + 2 > cap) return 0;
    memcpy(buf + *len, num, (size_t)n);
    *len += n;
    return 1;
  }
  if (c == 2) {
    if (*len + 4 > cap) return 0;
    memcpy(buf + *len, "( ", 2);
    *len += 2;
    if (!gen_expr(buf, cap, len, depth - 1)) return 0;
    if (*len + 3 > cap) return 0;
    memcpy(buf + *len, " )", 2);
    *len += 2;
    return 1;
  }
  if (c == 3) {
    if (*len + 3 > cap) return 0;
    buf[(*len)++] = '~';
    buf[(*len)++] = ' ';
    return gen_expr(buf, cap, len, depth - 1);
  }
  if (c == 4) {
    if (*len + 3 > cap) return 0;
    buf[(*len)++] = '-';
    buf[(*len)++] = ' ';
    return gen_expr(buf, cap, len, depth - 1);
  }
  /* 双目：左表达式 运算符 右表达式 */
  if (!gen_expr(buf, cap, len, depth - 1)) return 0;
  const char *ops[] = {" - ", " & ", " ^ ", " | "};
  const char *op = ops[rnd() % 4];
  if (*len + 5 > cap) return 0;
  memcpy(buf + *len, op, 3);
  *len += 3;
  return gen_expr(buf, cap, len, depth - 1);
}

static int gen_top(char *buf, int cap) {
  int len = 0;
  int ok = gen_expr(buf, cap, &len, 5);
  buf[len] = '\0';
  return ok;
}

/* ---------- 两栈求值器：与递归下降相互独立的另一套实现 ---------- */
typedef struct {
  uint32_t v[256];
  int n;
} vstack;

typedef struct {
  int kind[256]; /* 0 = LP, 1 = 双目, 2 = 单目 */
  int op[256];   /* kind 为 1/2 时存 xtype */
  int n;
} ostack;

static uint32_t apply_bin(int op, uint32_t a, uint32_t b) {
  switch (op) {
    case X_MINUS: return a - b;
    case X_AND: return a & b;
    case X_XOR: return a ^ b;
    default: return a | b;
  }
}

/* 对 tokens[0..nr) 求值；出错返回 0 */
static int stack_eval(const token t[], int nr, uint32_t *out) {
  static xtype x[MAXTOK];
  mini_classify(t, nr, x);
  vstack vs = {.n = 0};
  ostack os = {.n = 0};
  for (int i = 0; i < nr; i++) {
    if (x[i] == X_DEC || x[i] == X_HEX) {
      uint32_t v = (uint32_t)strtoul(t[i].str, NULL, t[i].type == TK_HEX ? 16 : 10);
      while (os.n > 0 && os.kind[os.n - 1] == 2) {
        os.n--;
        v = os.op[os.n] == X_NOT ? (uint32_t)~v : (uint32_t)(0u - v);
      }
      vs.v[vs.n++] = v;
    } else if (x[i] == X_NOT || x[i] == X_UMINUS) {
      os.op[os.n] = x[i];
      os.kind[os.n] = 2;
      os.n++;
    } else if (x[i] == X_LP) {
      os.kind[os.n] = 0;
      os.n++;
    } else if (x[i] == X_RP) {
      /* 三态循环：双目就回缩，LP 就弹出并吸收组外的单目链，
       * 单目直接顶着右括号（形如 "( - )"）才算不合法。 */
      int done = 0;
      while (os.n > 0 && !done) {
        if (os.kind[os.n - 1] == 1) {
          if (vs.n < 2) return 0;
          os.n--;
          uint32_t b = vs.v[--vs.n];
          uint32_t a = vs.v[--vs.n];
          vs.v[vs.n++] = apply_bin(os.op[os.n], a, b);
        } else if (os.kind[os.n - 1] == 0) {
          os.n--; /* 弹掉 LP */
          while (os.n > 0 && os.kind[os.n - 1] == 2) {
            os.n--;
            uint32_t v = vs.v[--vs.n];
            vs.v[vs.n++] = os.op[os.n] == X_NOT ? (uint32_t)~v : (uint32_t)(0u - v);
          }
          done = 1;
        } else {
          return 0;
        }
      }
      if (!done) return 0;
    } else { /* 双目 */
      while (os.n > 0 && os.kind[os.n - 1] == 1 && prec_of((xtype)os.op[os.n - 1]) >= prec_of(x[i])) {
        if (vs.n < 2) return 0;
        os.n--;
        uint32_t b = vs.v[--vs.n];
        uint32_t a = vs.v[--vs.n];
        vs.v[vs.n++] = apply_bin(os.op[os.n], a, b);
      }
      os.op[os.n] = x[i];
      os.kind[os.n] = 1;
      os.n++;
    }
  }
  while (os.n > 0) {
    if (os.kind[os.n - 1] != 1) return 0; /* 剩余 LP 或单目都算不合法 */
    if (vs.n < 2) return 0;
    os.n--;
    uint32_t b = vs.v[--vs.n];
    uint32_t a = vs.v[--vs.n];
    vs.v[vs.n++] = apply_bin(os.op[os.n], a, b);
  }
  if (vs.n != 1) return 0;
  *out = vs.v[0];
  return 1;
}

/* ---------- 主程序 ---------- */
static int run_line(const char *expr, uint32_t *out) {
  static token tokens[MAXTOK];
  int nr = 0;
  int err_pos = -1;
  if (!make_tokens(expr, tokens, &nr, &err_pos)) {
    return 0;
  }
  return stack_eval(tokens, nr, out);
}

int main(int argc, char **argv) {
  if (argc < 4) {
    printf("usage: %s gen|code N seed\n", argv[0]);
    return 2;
  }
  if (!mini_regex_init()) {
    printf("rule compile failed\n");
    return 2;
  }
  int n = atoi(argv[2]);
  rng_state = (uint32_t)strtoul(argv[3], NULL, 10);
  int code_mode = strcmp(argv[1], "code") == 0;

  if (code_mode) {
    printf("#include <stdio.h>\n");
    printf("int main(void) {\n");
  }
  for (int i = 0; i < n; i++) {
    char buf[GBUF];
    if (!gen_top(buf, sizeof(buf))) {
      printf("generate failed at %d\n", i);
      return 2;
    }
    uint32_t v;
    if (!run_line(buf, &v)) {
      printf("eval failed at %d: %s\n", i, buf);
      return 2;
    }
    if (code_mode) {
      printf("  printf(\"%%u\\n\", (unsigned)((%s)));\n", buf);
    } else {
      printf("%u\t%s\n", v, buf);
    }
  }
  if (code_mode) {
    printf("  return 0;\n}\n");
  }
  return 0;
}
