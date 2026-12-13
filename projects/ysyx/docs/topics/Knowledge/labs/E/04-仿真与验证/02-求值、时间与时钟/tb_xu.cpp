#include <cstdio>
#include "Vxu.h"
#include "verilated.h"

int main(int argc, char **argv) {
  VerilatedContext ctx;
  ctx.commandArgs(argc, argv);
  Vxu top(&ctx);
  top.clk = 0; top.en = 0; top.d = 0x5;
  top.eval();
  printf("vl_init_q=0x%x\n", top.q);
  top.en = 1; top.clk = 1;
  top.eval();
  printf("vl_loaded_q=0x%x\n", top.q);
  return 0;
}
