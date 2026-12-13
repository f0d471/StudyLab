#include <cstdio>
#include "Vloop.h"
#include "verilated.h"

int main() {
  VerilatedContext ctx;
  Vloop top(&ctx);
  top.eval();
  printf("y=%d\n", top.y);
  return 0;
}
