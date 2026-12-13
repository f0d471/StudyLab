#include <cstdio>
#include "Vpipe_demo.h"

int main() {
  Vpipe_demo top;
  top.a = 0x15;
  top.b = 0x05;
  top.eval();
  printf("pipe_y=%u\n", top.y);
  return 0;
}
