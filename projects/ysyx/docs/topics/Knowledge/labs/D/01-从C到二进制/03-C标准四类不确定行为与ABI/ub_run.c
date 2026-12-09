#include <stdio.h>
#include <stdlib.h>
static int plus_one_greater(int x) {
  int y = x + 1;
  return y > x;
}
int main(int argc, char **argv) {
  int x = argc > 1 ? atoi(argv[1]) : 0;
  printf("plus_one_greater(%d) = %d\n", x, plus_one_greater(x));
  return 0;
}
