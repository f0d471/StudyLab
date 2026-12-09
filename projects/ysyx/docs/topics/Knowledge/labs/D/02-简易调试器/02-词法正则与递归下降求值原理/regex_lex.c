#include <stdio.h>

#include "minilex.h"

/* 词法分析演示：把一个表达式串切成 token 表，逐行打印。 */

int main(int argc, char **argv) {
  if (argc < 2) {
    printf("usage: %s <expression>\n", argv[0]);
    return 2;
  }
  if (!mini_regex_init()) {
    printf("rule compile failed\n");
    return 2;
  }

  token tokens[MAXTOK];
  int nr_token = 0;
  int err_pos = -1;
  if (!make_tokens(argv[1], tokens, &nr_token, &err_pos)) {
    printf("lex error at position %d\n", err_pos);
    return 1;
  }
  printf("nr_token=%d\n", nr_token);
  for (int i = 0; i < nr_token; i++) {
    printf("tok[%d] %-4s %s\n", i, tk_name(tokens[i].type), tokens[i].str);
  }
  return 0;
}
