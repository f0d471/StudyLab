#include <cstdio>
#include "Vlight.h"
#include "Vlight___024root.h"
#include "verilated.h"

static Vlight* dut;

static void single_cycle() {
  dut->clk = 0; dut->eval();
  dut->clk = 1; dut->eval();
}

static void reset(int n) {
  dut->rst = 1;
  while (n-- > 0) single_cycle();
  dut->rst = 0;
}

int main(int argc, char** argv) {
  VerilatedContext ctx;
  ctx.commandArgs(argc, argv);
  dut = new Vlight{&ctx};

  if (argc > 1) {
    printf("no_reset led=%04x count=%u\n", dut->led, dut->rootp->light__DOT__count);
  } else {
    reset(10);
    printf("after_reset led=%04x count=%u\n", dut->led, dut->rootp->light__DOT__count);
  }

  single_cycle();
  printf("cycle1 led=%04x count=%u\n", dut->led, dut->rootp->light__DOT__count);
  for (int step = 1; step <= 2; step++) {
    for (unsigned i = 0; i < 5000001; i++) single_cycle();
    printf("step%d led=%04x count=%u\n", step, dut->led, dut->rootp->light__DOT__count);
  }

  dut->final();
  delete dut;
  return 0;
}
