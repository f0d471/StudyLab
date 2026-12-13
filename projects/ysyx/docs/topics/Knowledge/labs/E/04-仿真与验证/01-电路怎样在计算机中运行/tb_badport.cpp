#include <cstdio>
#include "Vtop.h"
#include "verilated.h"

int main() {
  VerilatedContext ctx;
  Vtop top(&ctx);
  top.a = 2; /* Out of bounds for 1-bit input port 'a' */
  top.b = 0;
  top.eval();
  printf("f=%d\n", top.f);
  return 0;
}
