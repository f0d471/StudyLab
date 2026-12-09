#include <stdio.h>

int sum_to(int n) {
  int s = 0;
  for (int i = 1; i <= n; i++) {
    s += i;
  }
  return s;
}

int main(void) {
  printf("sum=%d\n", sum_to(100));
  return 0;
}
