#include <stdio.h>
#include <stdlib.h>
#include <string.h>

__attribute__((noinline)) static int sum_oob(int *a, int n) {
  int total = 0;
  for (int i = 0; i <= n; i++) {
    total += a[i];
  }
  return total;
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "stack";
  if (strcmp(mode, "stack") == 0) {
    int a[4] = {10, 20, 30, 40};
    printf("stack_sum=%d\n", sum_oob(a, 4));
    return 0;
  }
  if (strcmp(mode, "heap") == 0) {
    int *p = malloc(4 * sizeof(int));
    for (int i = 0; i < 4; i++) p[i] = i + 1;
    int v = p[4];
    printf("heap_oob=%d\n", v);
    free(p);
    return 0;
  }
  if (strcmp(mode, "uaf") == 0) {
    int *p = malloc(sizeof(int));
    *p = 42;
    free(p);
    printf("uaf_val=%d\n", *p);
    return 0;
  }
  if (strcmp(mode, "leak") == 0) {
    int *p = malloc(64);
    p[0] = 7;
    printf("leak_first=%d\n", p[0]);
    return 0;
  }
  if (strcmp(mode, "intra") == 0) {
    struct {
      int data[4];
      int guard;
    } box = {{1, 2, 3, 4}, 999};
    int s = sum_oob(box.data, 4);
    printf("intra_sum=%d\n", s);
    return 0;
  }
  return 2;
}
