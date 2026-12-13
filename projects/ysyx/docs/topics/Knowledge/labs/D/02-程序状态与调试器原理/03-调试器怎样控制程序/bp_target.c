#include <stdio.h>
#include <stdlib.h>
#include <time.h>

/* 断点字节靶：helper 在运行中读自己的 compute 代码字节并打印。
 * 裸跑：看到的是编译器给出的原始字节；
 * 在 gdb 里给 compute 设断点后再跑：第一个字节已被换成 0xCC。
 * inferior 读自己的内存，看到的是真实字节，不做任何还原。
 */

__attribute__((noinline)) int compute(int x) {
  return x * 3 + 1;
}

static void dump_bytes(const char *name, const unsigned char *p, int n) {
  printf("%s: ", name);
  for (int i = 0; i < n; i++) {
    printf("%02x ", p[i]);
  }
  printf("\n");
}

__attribute__((noinline)) void helper(void) {
  dump_bytes("compute-bytes", (const unsigned char *)(const void *)compute, 4);
  printf("helper done\n");
}

int main(void) {
  int a = compute(1);
  printf("compute(1) = %d\n", a);
  helper();
  int b = compute(2);
  printf("compute(2) = %d\n", b);
  return 0;
}
