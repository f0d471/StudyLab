#include <stdio.h>

#define FACTOR 3

__attribute__((noinline))
int mix_step(int a, int b) {
  int p = a * b;
  if (p > 10) {
    return p + FACTOR;
  }
  return a + b;
}

int main(void) {
  volatile int x = 4;
  volatile int y = 5;
  int ans = mix_step(x, y);
  printf("ans=%d\n", ans);
  return 0;
}
