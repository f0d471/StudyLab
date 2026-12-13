#ifndef RV_FREESTANDING
#include <stdio.h>
#endif

#define SCALE_FACTOR 3

static int helper_mul(int x, int y) {
  int tmp = x * SCALE_FACTOR + y;
  return tmp + 1;
}

__attribute__((noinline)) int leaf_work(int a, int b) {
  int mid = helper_mul(a, b);
  return mid * 2;
}

#ifndef RV_FREESTANDING
int main(void) {
  int r = leaf_work(5, 7);
  printf("r=%d\n", r);
  return 0;
}
#endif
