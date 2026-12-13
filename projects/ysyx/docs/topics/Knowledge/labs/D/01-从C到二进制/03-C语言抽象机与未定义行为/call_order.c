#include <stdio.h>
int f() { printf("in f()\n"); return 1; }
int g() { printf("in g()\n"); return 2; }
int h() { printf("in h()\n"); return 3; }
int show(int a, int b) { return a + b; }
int main(void) {
  int result = f() + g() * h();
  printf("result = %d\n", result);
  printf("---\n");
  int sum = show(f(), g());
  printf("sum = %d\n", sum);
  return 0;
}
