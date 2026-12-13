#include <stdio.h>

__attribute__((noinline)) int inspect_array(int *a, int n) {
  int acc = 0;
  for (int i = 0; i < n; i++) {
    acc += a[i];
  }
  return acc;
}

int main(void) {
  int a[4] = {10, 20, 30, 40};
  printf("acc=%d\n", inspect_array(a, 4));
  return 0;
}
