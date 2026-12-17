#include <stdio.h>
int total = 42;
__attribute__((noinline)) int mix_step(int a, int b) {
  int p = a * b;
  int r = p > 10 ? p + 3 : a + b;
  total += r;
  return r;
}
int main(void) {
  int v = mix_step(4,5);
  printf("result=%d total=%d\n", v, total);
}
