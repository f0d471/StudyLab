#include <stdio.h>
#include "demo_conf.h"

/* 反面教材：单跳探针。
 * 首版 IS_DEFINED 只有一跳：_GET_2ND_ARG 直接抱着粘贴调用。
 * 实参先按源文本收集、再展开，展开结果里带出的逗号不会再切分本层实参，
 * 于是第二个形参永远只拿到末尾的字面 0。
 * 与 demo_conf.h（由 check.sh 放成"CONFIG_A 与 CONFIG_TRACE 都为 1"的版本）一起编译，
 * 即使 CONFIG_A 已定义为 1，输出仍是 0。
 */

#define __CAT_(a, b) a##b
#define CAT(a, b) __CAT_(a, b)
#define _GET_2ND_ARG(_, arg, ...) arg
#define _PROBE_1 dummy, 1
#define IS_DEFINED_1HOP(x) _GET_2ND_ARG(CAT(_PROBE_, x), 0)

int main(void) {
  printf("CONFIG_A -> %d\n", IS_DEFINED_1HOP(CONFIG_A));
  printf("CONFIG_B -> %d\n", IS_DEFINED_1HOP(CONFIG_B));
  printf("literal 1 -> %d\n", IS_DEFINED_1HOP(1));
  return 0;
}
