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

#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <stdarg.h>
#include <time.h>
#include <assert.h>
#include <string.h>
#include <unistd.h>

#define MAX_BUF 4096
#define MAX_CBUF 16384
#define MAX_GEN_DEPTH 6
#define BATCH_SIZE 200

/* `buf` holds the raw expression emitted to stdout for NEMU.
 * `cbuf` wraps every subexpression in `((uint32_t)(...))` so C relational/logical
 * operators (`==`, `!=`, `&&` which return signed `int` in C) never trigger signed
 * integer division on expressions like `(1u == 1u) / -(1u == 1u)`.
 */
static char buf[MAX_BUF] = {};
static char cbuf[MAX_CBUF] = {};
static size_t buf_pos = 0;
static size_t cbuf_pos = 0;
static bool buf_overflow = false;

static char batch_raw[BATCH_SIZE][MAX_BUF];
static char batch_c[BATCH_SIZE][MAX_CBUF];

static uint32_t choose(uint32_t n) {
  return (uint32_t)(rand() % (int)n);
}

static void emit_raw(const char *fmt, ...) {
  if (buf_overflow) return;
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(buf + buf_pos, sizeof(buf) - buf_pos, fmt, ap);
  va_end(ap);
  if (n < 0 || (size_t)n >= sizeof(buf) - buf_pos) {
    buf_overflow = true;
    return;
  }
  buf_pos += (size_t)n;
}

static void emit_c(const char *fmt, ...) {
  if (buf_overflow) return;
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(cbuf + cbuf_pos, sizeof(cbuf) - cbuf_pos, fmt, ap);
  va_end(ap);
  if (n < 0 || (size_t)n >= sizeof(cbuf) - cbuf_pos) {
    buf_overflow = true;
    return;
  }
  cbuf_pos += (size_t)n;
}

static void maybe_spaces(void) {
  uint32_t k = choose(3);
  for (uint32_t i = 0; i < k; i++) {
    emit_raw(" ");
    emit_c(" ");
  }
}

static void gen_num(void) {
  char lit[32];
  maybe_spaces();
  uint32_t v = choose(100);
  if (choose(4) == 0) {
    snprintf(lit, sizeof(lit), "0x%xu", v);
  } else {
    snprintf(lit, sizeof(lit), "%uu", v);
  }
  emit_raw("%s", lit);
  emit_c("((uint32_t)%s)", lit);
  maybe_spaces();
}

static const char* pick_rand_op(void) {
  static const char *ops[] = { "+", "-", "*", "/", "==", "!=", "&&" };
  return ops[choose(7)];
}

static void gen_expr_rec(int depth) {
  if (depth >= MAX_GEN_DEPTH || buf_pos > 1024 || cbuf_pos > 4096) {
    gen_num();
    return;
  }

  switch (choose(4)) {
    case 0:
      gen_num();
      break;
    case 1:
      maybe_spaces();
      emit_raw("(");
      emit_c("((uint32_t)(");
      gen_expr_rec(depth + 1);
      emit_raw(")");
      emit_c("))");
      maybe_spaces();
      break;
    case 2:
      if (choose(3) == 0) {
        maybe_spaces();
        emit_raw("-");
        /* Trailing space in C prevents `--` decrement token on nested unary `-`,
         * while preserving exact C/NEMU unary `-` precedence.
         */
        emit_c("- ");
        gen_expr_rec(depth + 1);
        break;
      }
      /* fall through */
    default: {
      const char *op = pick_rand_op();
      /* Since `==`, `!=`, and `&&` have strictly lower precedence than `+`, `-`,
       * `*`, `/`, and unary `-`, they can only feed arithmetic operators when
       * parenthesized (`case 1`), which already casts to `uint32_t` in `cbuf`.
       */
      gen_expr_rec(depth + 1);
      maybe_spaces();
      emit_raw("%s", op);
      emit_c(" %s ", op);
      maybe_spaces();
      gen_expr_rec(depth + 1);
      break;
    }
  }
}

static void gen_rand_expr(void) {
  while (true) {
    buf[0] = '\0';
    cbuf[0] = '\0';
    buf_pos = 0;
    cbuf_pos = 0;
    buf_overflow = false;
    gen_expr_rec(0);
    if (buf_overflow || buf_pos == 0) {
      continue;
    }
    if (strstr(buf, "--") != NULL) {
      continue;
    }
    break;
  }
}

static int eval_batch_with_gcc(const char *tmpdir, int count, int *emitted, int target) {
  char src_path[256], bin_path[256], cmd[600];
  snprintf(src_path, sizeof(src_path), "%s/batch.c", tmpdir);
  snprintf(bin_path, sizeof(bin_path), "%s/batch.out", tmpdir);

  FILE *fp = fopen(src_path, "w");
  assert(fp != NULL);
  fprintf(fp,
          "#define _POSIX_C_SOURCE 200809L\n"
          "#include <stdio.h>\n"
          "#include <stdint.h>\n"
          "#include <signal.h>\n"
          "#include <setjmp.h>\n"
          "static sigjmp_buf jmp_env;\n"
          "static void trap_handler(int sig) { (void)sig; siglongjmp(jmp_env, 1); }\n"
          "int main(void) {\n"
          "  struct sigaction sa = {0};\n"
          "  sa.sa_handler = trap_handler;\n"
          "  sigaction(SIGFPE, &sa, NULL);\n"
          "  sigaction(SIGILL, &sa, NULL);\n"
          "  volatile uint32_t res = 0;\n");

  for (int i = 0; i < count; i++) {
    fprintf(fp,
            "  if (sigsetjmp(jmp_env, 1) == 0) {\n"
            "    res = (uint32_t)(%s);\n"
            "    printf(\"%d %%u\\n\", (unsigned int)res);\n"
            "  }\n",
            batch_c[i], i);
  }
  fprintf(fp, "  return 0;\n}\n");
  fclose(fp);

  snprintf(cmd, sizeof(cmd),
           "gcc -O0 -w -fsanitize=integer-divide-by-zero -fsanitize-undefined-trap-on-error '%s' -o '%s'",
           src_path, bin_path);
  int rc = system(cmd);
  assert(rc == 0);

  fp = popen(bin_path, "r");
  assert(fp != NULL);

  int idx = -1;
  unsigned int val = 0;
  int good = 0;
  while (fscanf(fp, "%d %u", &idx, &val) == 2) {
    if (idx >= 0 && idx < count && *emitted < target) {
      printf("%u %s\n", val, batch_raw[idx]);
      (*emitted)++;
      good++;
    }
  }
  pclose(fp);
  unlink(src_path);
  unlink(bin_path);
  return good;
}

int main(int argc, char *argv[]) {
  unsigned int seed = (unsigned int)time(0);
  srand(seed);
  int target = 1;
  if (argc > 1) {
    sscanf(argv[1], "%d", &target);
  }

  char tmp_tpl[] = "/tmp/nemu-gen-expr.XXXXXX";
  char *tmpdir = mkdtemp(tmp_tpl);
  assert(tmpdir != NULL);

  int emitted = 0;
  while (emitted < target) {
    for (int i = 0; i < BATCH_SIZE; i++) {
      gen_rand_expr();
      snprintf(batch_raw[i], sizeof(batch_raw[i]), "%s", buf);
      snprintf(batch_c[i], sizeof(batch_c[i]), "%s", cbuf);
    }
    eval_batch_with_gcc(tmpdir, BATCH_SIZE, &emitted, target);
  }

  rmdir(tmpdir);
  return 0;
}
