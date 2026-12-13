#include <limits.h>
#include <stdio.h>
#include <string.h>

__attribute__((noinline)) static int add_overflow(int x) {
  return x + 1;
}

__attribute__((noinline)) static int shift_overflow(int s) {
  return 1 << s;
}

__attribute__((noinline)) static int decayed_oob(int *p, int idx) {
  return p[idx];
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "overflow";
  if (strcmp(mode, "overflow") == 0) {
    printf("ovf=%d\n", add_overflow(INT_MAX));
    return 0;
  }
  if (strcmp(mode, "shift") == 0) {
    printf("sh=%d\n", shift_overflow(31));
    return 0;
  }
  if (strcmp(mode, "decayed") == 0) {
    int arr[4] = {1, 2, 3, 4};
    volatile int k = 4;
    printf("decayed=%d\n", decayed_oob(arr, k));
    return 0;
  }
  return 2;
}
