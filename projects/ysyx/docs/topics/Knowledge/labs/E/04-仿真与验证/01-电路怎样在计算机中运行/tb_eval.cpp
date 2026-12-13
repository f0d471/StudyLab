#include <cstdio>
#include "Vtop.h"
#include "verilated.h"

int main() {
  VerilatedContext ctx;
  Vtop top(&ctx);

  top.a = 0;
  top.b = 0;
  top.eval();
  printf("after_eval_00=%d\n", top.f);

  top.b = 1;
  printf("before_eval_01=%d\n", top.f);

  top.eval();
  printf("after_eval_01=%d\n", top.f);

  top.a = 1;
  top.b = 1;
  top.eval();
  printf("after_eval_11=%d\n", top.f);

  top.final();
  return 0;
}
