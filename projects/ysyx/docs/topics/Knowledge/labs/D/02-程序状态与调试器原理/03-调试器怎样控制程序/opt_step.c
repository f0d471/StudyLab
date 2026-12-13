#include <stdio.h>

static int scale_add(int x, int y) {
  int tmp = x * 3 + y;
  return tmp + 1;
}

__attribute__((noinline)) int eval_pair(int a, int b) {
  int mid = scale_add(a, b);
  return mid * 2;
}

int main(void) {
  printf("eval=%d\n", eval_pair(5, 7));
  return 0;
}
