#include <stdio.h>
#include <string.h>

__attribute__((noinline)) int sum(int *a, int n) {
  int result = 0;
  for (int i = 0; i <= n; i++) {
    result += a[i];
  }
  return result;
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "stack";
  if (strcmp(mode, "lucky") == 0) {
    struct {
      int a[4];
      int neighbor;
    } frame = {{10, 20, 30, 40}, 0};
    printf("sum=%d\n", sum(frame.a, 4));
    return 0;
  }
  if (strcmp(mode, "broken") == 0) {
    struct {
      int a[4];
      int neighbor;
    } frame = {{10, 20, 30, 40}, 77};
    printf("sum=%d\n", sum(frame.a, 4));
    return 0;
  }
  if (strcmp(mode, "stack") == 0) {
    int a[4] = {10, 20, 30, 40};
    printf("sum=%d\n", sum(a, 4));
    return 0;
  }
  return 2;
}
