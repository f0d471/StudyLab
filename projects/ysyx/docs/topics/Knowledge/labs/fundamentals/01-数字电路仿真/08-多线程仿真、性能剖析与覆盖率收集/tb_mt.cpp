#include <cstdio>
#include "Vmt_alu.h"
#include "verilated.h"

int main(int argc, char **argv) {
  VerilatedContext ctx;
  ctx.commandArgs(argc, argv);
  Vmt_alu top(&ctx);
  top.a = 0x1234;
  top.b = 0x5678;
  for (int i = 0; i < 400; i++) {
    top.clk = 0; top.eval(); ctx.timeInc(1);
    top.clk = 1; top.eval(); ctx.timeInc(1);
  }
  printf("mt_done x=0x%08x y=0x%08x time=%llu\n",
         top.x, top.y, (unsigned long long)ctx.time());
  return 0;
}
