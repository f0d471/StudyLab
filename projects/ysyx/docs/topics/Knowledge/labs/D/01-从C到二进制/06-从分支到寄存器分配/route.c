#include <stdio.h>
extern int cross(int);
int route(int a, int b) {
  int p = a * b;
  int r;
  if (p > 10) r = p + 3;
  else r = a + b;
  return cross(r) + p;
}
int main(void) {
  printf("%d %d %d\n", route(4,5), route(1,2), route(5,2));
}
