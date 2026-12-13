#include <stdint.h>
#include <stdio.h>

/* 讲义蓝框题：cpu_exec(-1) 把 int 的 -1 传给 uint64_t 参数，是未定义行为吗？
 * 用函数调用真实复现这条路径：实参 -1 在调用前按形参类型转换。
 * C99 6.3.1.3p2：转换到装不下的无符号类型，反复加减"最大值加一"直到装得下，
 * 结果由标准唯一定义。与转换到有符号类型（实现定义）对照。
 */

static uint64_t take_u64(uint64_t n) { return n; }
static int8_t take_i8(int8_t n) { return n; }

int main(void) {
  uint64_t u = take_u64(-1);  /* int 的 -1 传给 uint64_t 形参 */
  int8_t s = take_i8(200);    /* int 的 200 传给 int8_t 形参，装不下 */
  printf("(uint64_t)(-1) = %llu = 0x%016llx\n", (unsigned long long)u,
         (unsigned long long)u);
  printf("UINT64_MAX     = %llu\n", (unsigned long long)UINT64_MAX);
  printf("equal: %s\n", u == UINT64_MAX ? "yes" : "no");
  printf("(int8_t)200   = %d (implementation-defined)\n", (int)s);
  return 0;
}
