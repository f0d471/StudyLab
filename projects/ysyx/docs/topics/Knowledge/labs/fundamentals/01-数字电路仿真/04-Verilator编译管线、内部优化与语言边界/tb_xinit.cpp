#include <cstdio>
#include "Vx_init_demo.h"
#include "verilated.h"

int main(int argc, char **argv) {
  VerilatedContext ctx;
  ctx.commandArgs(argc, argv);
  Vx_init_demo top(&ctx);
  top.clk = 0;
  top.en = 0;
  top.din = 0xaa;
  top.eval();
  printf("init_q=0x%02x\n", top.q);
  top.en = 1;
  top.clk = 1;
  top.eval();
  printf("loaded_q=0x%02x\n", top.q);
  return 0;
}
