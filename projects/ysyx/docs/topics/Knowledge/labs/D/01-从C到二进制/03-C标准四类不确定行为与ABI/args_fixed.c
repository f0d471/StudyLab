#include <stdio.h>
void f(int x, int y) {
  printf("x = %d, y = %d\n", x, y);
}
int main() {
  int i = 1;
  int x = i ++;
  int y = i ++;
  f(x, y);
  return 0;
}
